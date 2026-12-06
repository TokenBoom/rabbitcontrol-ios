#!/usr/bin/env bash
# 从 GitHub Release 下载锁定版本的预编译 RabbitControlCore.xcframework，按锁定的 SHA-256 校验后
# 解压至 Vendor/RabbitControlCore.xcframework。本地无需 Rust 工具链，仓库也不存放二进制归档。
#
# 用法:
#   ./scripts/fetch-core-xcframework.sh [--force] [--sync-headers]
#
# 参数:
#   --force         忽略本地已缓存的同 SHA-256 版本，强制重新下载解压
#   --sync-headers  同时将 xcframework 内的 FFI 头文件同步到 Vendor/include/
#
# 环境变量:
#   RC_CORE_REPO    目标 GitHub 仓库（默认 TokenBoom/rabbitcontrol-core）
#   RC_CORE_TAG     显式选择其他 Release 做兼容性测试（如 v0.2.57 或 latest），按该 Release 附带的 .sha256 校验
#   RC_CORE_ARCHIVE 本地构建的 xcframework.tar.gz，也可用 git config --local rabbitcontrol.coreArchive 设置
#   GH_TOKEN / GITHUB_TOKEN  可选令牌（公开仓库无需配置，CI 中传入可避免限流）
set -euo pipefail

# 锁定的内核 Release 与其 iOS 归档 SHA-256（见该 Release 的 platform-ios.json）。
# 升级内核时同步修改这两项，再执行 `just sync-core` 更新 Vendor/include/ 头文件。
PINNED_CORE_TAG="v0.2.62"
PINNED_SHA="93b5498780644f278344efc26a48508343589226ce667d1f2bd9081d64538f93"

FORCE=0
SYNC_HEADERS=0
for arg in "$@"; do
    case "$arg" in
        --force) FORCE=1 ;;
        --sync-headers) SYNC_HEADERS=1 ;;
        -h|--help)
            sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "error: 未知参数: $arg" >&2
            exit 1
            ;;
    esac
done

IOS_REPO="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_DIR="$IOS_REPO/Vendor"
XCF_DIR="$VENDOR_DIR/RabbitControlCore.xcframework"
STAMP_FILE="$XCF_DIR/.release-sha256"
LOCAL_ARCHIVE="${RC_CORE_ARCHIVE:-}"
if [[ -z "$LOCAL_ARCHIVE" && -z "${RC_CORE_TAG:-}" && -z "${RC_CORE_REPO:-}" ]]; then
    LOCAL_ARCHIVE="$(git -C "$IOS_REPO" config --local --path --get rabbitcontrol.coreArchive || true)"
fi

CORE_REPO="${RC_CORE_REPO:-TokenBoom/rabbitcontrol-core}"
if [[ -z "${RC_CORE_TAG:-}" && -z "${RC_CORE_REPO:-}" ]]; then
    CORE_TAG="$PINNED_CORE_TAG"
    EXPECTED_SHA="$PINNED_SHA"
else
    CORE_TAG="${RC_CORE_TAG:-latest}"
    EXPECTED_SHA=""
fi
RELEASE_DESC="core $CORE_TAG"
ARCHIVE_NAME="RabbitControlCore.xcframework.tar.gz"
CHECKSUM_NAME="${ARCHIVE_NAME}.sha256"
META_NAME="platform-ios.json"

if [[ "$CORE_TAG" == "latest" ]]; then
    BASE_URL="https://github.com/${CORE_REPO}/releases/latest/download"
else
    BASE_URL="https://github.com/${CORE_REPO}/releases/download/${CORE_TAG}"
fi

AUTH_ARGS=()
TOKEN="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
if [[ -n "$TOKEN" ]]; then
    AUTH_ARGS=(-H "Authorization: Bearer ${TOKEN}")
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCHIVE_PATH="$TMP_DIR/$ARCHIVE_NAME"
if [[ -n "$LOCAL_ARCHIVE" ]]; then
    if [[ ! -f "$LOCAL_ARCHIVE" ]]; then
        echo "error: 找不到本地内核归档: $LOCAL_ARCHIVE" >&2
        exit 1
    fi
    ARCHIVE_PATH="$LOCAL_ARCHIVE"
    EXPECTED_SHA="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
    RELEASE_DESC="本地构建 $(basename "$LOCAL_ARCHIVE")"
elif [[ -z "$EXPECTED_SHA" ]]; then
    curl -fsSL --retry 3 ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} -o "$TMP_DIR/$CHECKSUM_NAME" "${BASE_URL}/${CHECKSUM_NAME}"
    EXPECTED_SHA="$(awk 'NR==1 {print tolower($1)}' "$TMP_DIR/$CHECKSUM_NAME")"
    if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
        echo "error: 远端校验文件格式异常: ${BASE_URL}/${CHECKSUM_NAME}" >&2
        exit 1
    fi
fi

sync_include_headers() {
    local hdr_dir="$XCF_DIR/ios-arm64/Headers"
    if [[ -d "$hdr_dir" ]]; then
        mkdir -p "$VENDOR_DIR/include"
        cp "$hdr_dir/rabbitcontrol_core.h" "$VENDOR_DIR/include/rabbitcontrol_core.h"
        if [[ -f "$hdr_dir/RCMetalRenderer.h" ]]; then
            cp "$hdr_dir/RCMetalRenderer.h" "$VENDOR_DIR/include/RCMetalRenderer.h"
        fi
        if [[ -f "$hdr_dir/module.modulemap" ]]; then
            cp "$hdr_dir/module.modulemap" "$VENDOR_DIR/include/module.modulemap"
        fi
    fi
}

# 命中缓存时不访问网络：锁定版本只比对本地戳记与锁定的 SHA-256。
if [[ "$FORCE" -eq 0 && -f "$XCF_DIR/Info.plist" && -f "$STAMP_FILE" ]]; then
    LOCAL_SHA="$(tr -d '[:space:]' < "$STAMP_FILE" | tr '[:upper:]' '[:lower:]')"
    if [[ "$LOCAL_SHA" == "$EXPECTED_SHA" ]]; then
        if [[ "$SYNC_HEADERS" -eq 1 ]]; then
            sync_include_headers
        fi
        echo "✓ RabbitControlCore.xcframework 已是所选构建 (${RELEASE_DESC}, sha256=${EXPECTED_SHA:0:12}…)"
        exit 0
    fi
fi

if [[ -z "$LOCAL_ARCHIVE" ]]; then
    if curl -fsSL --retry 2 ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} -o "$TMP_DIR/$META_NAME" "${BASE_URL}/${META_NAME}" 2>/dev/null; then
        PARSED_DESC="$(python3 - "$TMP_DIR/$META_NAME" <<'PY' 2>/dev/null || true
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
core_tag = d.get("coreTag") or ""
media_ver = d.get("version") or ""
if core_tag and media_ver:
    print(f"core {core_tag} / apple-media v{media_ver}")
elif core_tag:
    print(core_tag)
PY
)"
        if [[ -n "$PARSED_DESC" ]]; then
            RELEASE_DESC="$PARSED_DESC"
        fi
    fi

    echo "↓ 正在从 ${CORE_REPO} (${RELEASE_DESC}) 下载 ${ARCHIVE_NAME}…"
    PROGRESS_ARGS=(-s)
    if [[ -t 2 ]]; then
        PROGRESS_ARGS=(--progress-bar)
    fi
    curl -fSL --retry 3 "${PROGRESS_ARGS[@]}" ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} -o "$ARCHIVE_PATH" "${BASE_URL}/${ARCHIVE_NAME}"
    ACTUAL_SHA="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
    if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
        echo "error: ${ARCHIVE_NAME} SHA-256 校验失败（期望 ${EXPECTED_SHA}，实际 ${ACTUAL_SHA}）" >&2
        exit 1
    fi
fi

mkdir -p "$TMP_DIR/extracted" "$VENDOR_DIR"
tar -xzf "$ARCHIVE_PATH" -C "$TMP_DIR/extracted"
if [[ ! -f "$TMP_DIR/extracted/RabbitControlCore.xcframework/Info.plist" ]]; then
    echo "error: 解压产物缺少 RabbitControlCore.xcframework/Info.plist" >&2
    exit 1
fi

rm -rf "$XCF_DIR"
mv "$TMP_DIR/extracted/RabbitControlCore.xcframework" "$XCF_DIR"
printf '%s\n' "$EXPECTED_SHA" > "$STAMP_FILE"

if [[ "$SYNC_HEADERS" -eq 1 ]]; then
    sync_include_headers
fi

echo "✓ 已就绪 Vendor/RabbitControlCore.xcframework (${RELEASE_DESC}, sha256=${EXPECTED_SHA:0:12}…)"
