#!/usr/bin/env python3
"""把最新上传的 TestFlight 构建分发给外部测试组，并确保测试员都在组里。

由 `just testflight` 在上传完成后调用，也可以单独运行：

    python3 scripts/testflight-distribute.py --since 2026-12-06T07:00:00Z

App Store Connect API 密钥从环境变量读取（APP_STORE_CONNECT_KEY_ID、
APP_STORE_CONNECT_ISSUER_ID、APP_STORE_CONNECT_PRIVATE_KEY_PATH），未设置时读取
~/.appstoreconnect/testflight-automation.env。测试员邮箱每行一个，默认读取
~/.appstoreconnect/testflight-testers.txt，不纳入版本控制；也可用 TESTFLIGHT_TESTERS
（逗号分隔）或 --tester 指定。只依赖 Python 标准库与系统 openssl。
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

API = "https://api.appstoreconnect.apple.com/v1"
CONFIG_DIR = Path.home() / ".appstoreconnect"
TOKEN_LIFETIME_SECONDS = 1200
POLL_INTERVAL_SECONDS = 30
WHATS_NEW_LIMIT = 4000


def load_credentials():
    env_file = CONFIG_DIR / "testflight-automation.env"
    values = dict(os.environ)
    if env_file.exists():
        for line in env_file.read_text().splitlines():
            key, sep, value = line.strip().partition("=")
            if sep and not key.startswith("#"):
                values.setdefault(key.strip(), value.strip().strip('"').strip("'"))
    try:
        key_path = Path(values["APP_STORE_CONNECT_PRIVATE_KEY_PATH"]).expanduser()
        return values["APP_STORE_CONNECT_KEY_ID"], values["APP_STORE_CONNECT_ISSUER_ID"], key_path
    except KeyError as missing:
        sys.exit(f"error: 缺少 App Store Connect API 配置 {missing}")


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw_signature(der):
    """openssl 输出 DER 编码的 ECDSA 签名，JWT ES256 需要 32 字节 r 与 s 拼接。"""
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        length = der[index + 1]
        value = der[index + 2:index + 2 + length].lstrip(b"\0")
        parts.append(value.rjust(32, b"\0"))
        index += 2 + length
    return b"".join(parts)


class Client:
    def __init__(self):
        self.key_id, self.issuer_id, self.key_path = load_credentials()
        self.token, self.token_expiry = "", 0.0

    def bearer(self):
        now = time.time()
        if now > self.token_expiry - 60:
            header = b64url(json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}).encode())
            payload = b64url(json.dumps({
                "iss": self.issuer_id,
                "iat": int(now),
                "exp": int(now) + TOKEN_LIFETIME_SECONDS,
                "aud": "appstoreconnect-v1",
            }).encode())
            signing_input = f"{header}.{payload}".encode()
            der = subprocess.run(
                ["openssl", "dgst", "-sha256", "-sign", str(self.key_path)],
                input=signing_input, capture_output=True, check=True,
            ).stdout
            self.token = f"{header}.{payload}.{b64url(der_to_raw_signature(der))}"
            self.token_expiry = now + TOKEN_LIFETIME_SECONDS
        return self.token

    def request(self, method, path, body=None, query=None):
        url = path if path.startswith("http") else API + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(url, data=data, method=method, headers={
            "Authorization": f"Bearer {self.bearer()}",
            "Content-Type": "application/json",
        })
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                raw = response.read()
                return response.status, json.loads(raw) if raw else {}
        except urllib.error.HTTPError as error:
            raw = error.read()
            return error.code, json.loads(raw) if raw else {}


def describe_errors(payload):
    return "; ".join(e.get("detail") or e.get("title", "") for e in payload.get("errors", [])) or json.dumps(payload)


def require(status, payload, action):
    if status >= 300:
        sys.exit(f"error: {action}失败（HTTP {status}）：{describe_errors(payload)}")
    return payload


def find_app(client, bundle_id):
    payload = require(*client.request("GET", "/apps", query={"filter[bundleId]": bundle_id}), "查询 App ")
    apps = payload.get("data", [])
    if not apps:
        sys.exit(f"error: App Store Connect 中没有 bundle ID 为 {bundle_id} 的 App")
    return apps[0]["id"]


def ensure_group(client, app_id, name):
    payload = require(*client.request("GET", f"/apps/{app_id}/betaGroups", query={"limit": 200}), "查询测试组")
    for group in payload.get("data", []):
        attributes = group["attributes"]
        if attributes.get("name") == name and not attributes.get("isInternalGroup"):
            return group["id"]
    payload = require(*client.request("POST", "/betaGroups", {"data": {
        "type": "betaGroups",
        "attributes": {"name": name},
        "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
    }}), "创建测试组")
    print(f"已创建外部测试组「{name}」")
    return payload["data"]["id"]


def ensure_testers(client, app_id, group_id, emails):
    payload = require(*client.request("GET", f"/betaGroups/{group_id}/betaTesters", query={"limit": 200}), "查询测试员")
    existing = {t["attributes"].get("email", "").lower() for t in payload.get("data", [])}
    for email in emails:
        if email.lower() in existing:
            print(f"测试员已在组内：{email}")
            continue
        status, created = client.request("POST", "/betaTesters", {"data": {
            "type": "betaTesters",
            "attributes": {"email": email},
            "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group_id}]}},
        }})
        if status < 300:
            print(f"已邀请测试员：{email}")
            continue
        # 测试员已在本 App 的其他组里：查出后加入本组
        found = require(*client.request("GET", "/betaTesters", query={
            "filter[email]": email, "filter[apps]": app_id,
        }), f"查询测试员 {email} ")
        testers = found.get("data", [])
        if not testers:
            sys.exit(f"error: 邀请测试员 {email} 失败（HTTP {status}）：{describe_errors(created)}")
        require(*client.request("POST", f"/betaGroups/{group_id}/relationships/betaTesters", {
            "data": [{"type": "betaTesters", "id": testers[0]["id"]}],
        }), f"把 {email} 加入测试组")
        print(f"已把测试员加入测试组：{email}")


def wait_for_build(client, app_id, since, wait_minutes):
    deadline = time.time() + wait_minutes * 60
    while True:
        payload = require(*client.request("GET", "/builds", query={
            "filter[app]": app_id, "sort": "-uploadedDate", "limit": 5, "include": "preReleaseVersion",
        }), "查询构建")
        versions = {v["id"]: v["attributes"]["version"] for v in payload.get("included", [])}
        for build in payload.get("data", []):
            attributes = build["attributes"]
            uploaded = datetime.fromisoformat(attributes["uploadedDate"].replace("Z", "+00:00"))
            if uploaded < since:
                continue
            version_id = build["relationships"]["preReleaseVersion"]["data"]["id"]
            label = f"{versions.get(version_id, '?')} ({attributes['version']})"
            state = attributes.get("processingState")
            if state == "VALID":
                return build["id"], label
            if state in ("FAILED", "INVALID"):
                sys.exit(f"error: 构建 {label} 处理失败：{state}")
            print(f"构建 {label} 处理中（{state}），{POLL_INTERVAL_SECONDS} 秒后重试…")
            break
        else:
            print("尚未看到新上传的构建，等待 App Store Connect 收到…")
        if time.time() > deadline:
            sys.exit(f"error: {wait_minutes} 分钟内新构建未处理完成，稍后重新运行本脚本即可")
        time.sleep(POLL_INTERVAL_SECONDS)


def set_whats_new(client, build_id, locale, text):
    payload = require(*client.request("GET", f"/builds/{build_id}/betaBuildLocalizations"), "查询测试说明")
    for localization in payload.get("data", []):
        if localization["attributes"].get("locale") == locale:
            require(*client.request("PATCH", f"/betaBuildLocalizations/{localization['id']}", {"data": {
                "type": "betaBuildLocalizations", "id": localization["id"], "attributes": {"whatsNew": text},
            }}), "更新测试说明")
            return
    require(*client.request("POST", "/betaBuildLocalizations", {"data": {
        "type": "betaBuildLocalizations",
        "attributes": {"locale": locale, "whatsNew": text},
        "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
    }}), "填写测试说明")


def default_whats_new():
    message = subprocess.run(["git", "log", "-1", "--pretty=%B"], capture_output=True, text=True).stdout
    lines = [line for line in message.splitlines()
             if not line.startswith(("Generated with", "Co-Authored-By"))]
    return "\n".join(lines).strip()[:WHATS_NEW_LIMIT] or "常规更新与问题修复。"


def read_testers(args):
    emails = list(args.tester)
    if not emails and os.environ.get("TESTFLIGHT_TESTERS"):
        emails = os.environ["TESTFLIGHT_TESTERS"].split(",")
    if not emails and args.testers_file.expanduser().exists():
        emails = args.testers_file.expanduser().read_text().split()
    return [e.strip() for e in emails if e.strip() and not e.startswith("#")]


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bundle-id", default="com.rabbitcontrol.ios")
    parser.add_argument("--group", default="RabbitControl 外部测试")
    parser.add_argument("--tester", action="append", default=[], help="测试员邮箱，可重复")
    parser.add_argument("--testers-file", type=Path, default=CONFIG_DIR / "testflight-testers.txt")
    parser.add_argument("--since", help="只分发此 UTC 时间之后上传的构建（ISO 8601），默认取最新构建")
    parser.add_argument("--whats-new", help="测试说明，默认取最近一次提交信息")
    parser.add_argument("--locale", default="zh-Hans")
    parser.add_argument("--wait-minutes", type=int, default=45)
    args = parser.parse_args()

    since = (datetime.fromisoformat(args.since.replace("Z", "+00:00")) if args.since
             else datetime.fromtimestamp(0, timezone.utc))
    emails = read_testers(args)
    if not emails:
        sys.exit(f"error: 没有测试员邮箱，请写入 {args.testers_file} 或使用 --tester")

    client = Client()
    app_id = find_app(client, args.bundle_id)
    group_id = ensure_group(client, app_id, args.group)
    ensure_testers(client, app_id, group_id, emails)
    build_id, label = wait_for_build(client, app_id, since, args.wait_minutes)
    set_whats_new(client, build_id, args.locale, args.whats_new or default_whats_new())
    require(*client.request("POST", f"/betaGroups/{group_id}/relationships/builds", {
        "data": [{"type": "builds", "id": build_id}],
    }), "把构建加入测试组")
    print(f"构建 {label} 已加入测试组「{args.group}」")

    status, payload = client.request("POST", "/betaAppReviewSubmissions", {"data": {
        "type": "betaAppReviewSubmissions",
        "relationships": {"build": {"data": {"type": "builds", "id": build_id}}},
    }})
    if status < 300:
        print(f"已提交外部测试审核：{payload['data']['attributes'].get('betaReviewState')}")
    elif status == 409:
        print(f"外部测试审核无需重复提交：{describe_errors(payload)}")
    else:
        sys.exit(f"error: 提交外部测试审核失败（HTTP {status}）：{describe_errors(payload)}")


if __name__ == "__main__":
    main()
