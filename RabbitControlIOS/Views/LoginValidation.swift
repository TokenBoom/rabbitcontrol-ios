import Network
import SwiftUI

/// 登录、注册与服务器引导的表单校验及密码强度评估（纯函数，便于单元测试）。
enum LoginValidation {
    enum PasswordStrength: Equatable {
        case empty
        case tooShort(remaining: Int)
        case fair
        case good
        case strong

        var filledSegments: Int {
            switch self {
            case .empty: 0
            case .tooShort: 1
            case .fair: 2
            case .good, .strong: 3
            }
        }

        var hint: String {
            switch self {
            case .empty: "密码至少 8 位"
            case .tooShort(let remaining): "还差 \(remaining) 位（至少 8 位）"
            case .fair: "长度已达标 · 建议混合字母与数字"
            case .good: "密码强度良好"
            case .strong: "密码强度高"
            }
        }

        var tint: Color {
            switch self {
            case .empty: RCColor.textDisabled
            case .tooShort: RCColor.warning
            case .fair: RCColor.accent
            case .good, .strong: RCColor.online
            }
        }
    }

    static func isValidEmail(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, !domain.isEmpty,
              !domain.hasPrefix("."), !domain.hasSuffix("."),
              !domain.contains("..") else {
            return false
        }
        return true
    }

    static func evaluatePassword(_ password: String) -> PasswordStrength {
        guard !password.isEmpty else { return .empty }
        if password.count < 8 {
            return .tooShort(remaining: 8 - password.count)
        }
        var variety = 0
        if password.contains(where: \.isLowercase) { variety += 1 }
        if password.contains(where: \.isUppercase) { variety += 1 }
        if password.contains(where: \.isNumber) { variety += 1 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { variety += 1 }

        if password.count >= 12 && variety >= 3 { return .strong }
        if variety >= 2 || password.count >= 12 { return .good }
        return .fair
    }

    // MARK: - 服务器引导

    /// 用户输入的服务器地址（规则与 core `parse_server_input` 一致）。
    struct ServerAddress: Equatable {
        var host: String
        /// 地址中显式携带的端口，按 API 端口处理。
        var port: UInt16?
        /// 地址中显式携带的协议：`https://` 为 `true`，`http://` 为 `false`，未携带为 `nil`。
        var prefersHTTPS: Bool?
    }

    enum ServerAddressIssue: Error, Equatable {
        case empty
        case containsWhitespace
        case containsPath
        case invalidPort
        case invalidIPv6
        case invalidHost

        var message: String {
            switch self {
            case .empty: "请输入服务器地址"
            case .containsWhitespace: "服务器地址不能包含空格"
            case .containsPath: "只需填写主机名或 IP（可带 :端口），不含路径"
            case .invalidPort: "端口必须是 1–65535 的整数"
            case .invalidIPv6: "IPv6 地址格式无效，带端口请使用 [IPv6]:端口"
            case .invalidHost: "主机名格式无效，仅支持字母、数字、连字符与点"
            }
        }
    }

    /// 尚未配置任何服务器（仍是默认的本机调试地址且没有已保存服务器）时，登录前先进入服务器引导。
    static func needsServerSetup(
        current: AuthService.ServerTarget,
        savedServers: [AuthService.SavedServer]
    ) -> Bool {
        savedServers.isEmpty && current == .local
    }

    /// 解析服务器地址：剥离可选的 `http://` / `https://` / `tcp://` 前缀与末尾斜杠，
    /// 支持 `host`、`host:port`、`[ipv6]`、`[ipv6]:port` 与裸 IPv6。
    static func parseServerAddress(_ raw: String) -> Result<ServerAddress, ServerAddressIssue> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        let blocked = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard !trimmed.unicodeScalars.contains(where: blocked.contains) else {
            return .failure(.containsWhitespace)
        }

        var text = Substring(trimmed)
        var prefersHTTPS: Bool?
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("https://") {
            prefersHTTPS = true
            text = text.dropFirst(8)
        } else if lowered.hasPrefix("http://") {
            prefersHTTPS = false
            text = text.dropFirst(7)
        } else if lowered.hasPrefix("tcp://") {
            text = text.dropFirst(6)
        }
        while text.hasSuffix("/") { text = text.dropLast() }
        guard !text.isEmpty else { return .failure(.empty) }
        guard !text.contains(where: { "/?#".contains($0) }) else { return .failure(.containsPath) }

        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return .failure(.invalidIPv6) }
            let inner = String(text[text.index(after: text.startIndex)..<close])
            guard IPv6Address(inner) != nil else { return .failure(.invalidIPv6) }
            let rest = text[text.index(after: close)...]
            if rest.isEmpty {
                return .success(ServerAddress(host: inner, port: nil, prefersHTTPS: prefersHTTPS))
            }
            guard rest.hasPrefix(":") else { return .failure(.invalidIPv6) }
            guard let port = parsePort(rest.dropFirst()) else { return .failure(.invalidPort) }
            return .success(ServerAddress(host: inner, port: port, prefersHTTPS: prefersHTTPS))
        }

        switch text.filter({ $0 == ":" }).count {
        case 0:
            guard isValidHost(String(text)) else { return .failure(.invalidHost) }
            return .success(ServerAddress(host: String(text), port: nil, prefersHTTPS: prefersHTTPS))
        case 1:
            let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let host = String(parts[0])
            guard isValidHost(host) else { return .failure(.invalidHost) }
            guard let port = parsePort(parts[1]) else { return .failure(.invalidPort) }
            return .success(ServerAddress(host: host, port: port, prefersHTTPS: prefersHTTPS))
        default:
            // 多个冒号：仅当整体是合法裸 IPv6 地址时接受（如 `::1`）
            guard IPv6Address(String(text)) != nil else { return .failure(.invalidIPv6) }
            return .success(ServerAddress(host: String(text), port: nil, prefersHTTPS: prefersHTTPS))
        }
    }

    /// 解析 1–65535 的纯数字端口。
    static func parsePort<S: StringProtocol>(_ raw: S) -> UInt16? {
        guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = UInt16(raw), port > 0 else {
            return nil
        }
        return port
    }

    static func isValidHost(_ host: String) -> Bool {
        if IPv4Address(host) != nil || IPv6Address(host) != nil { return true }
        guard !host.isEmpty, host.utf8.count <= 253,
              !host.hasPrefix("."), !host.hasSuffix("."), !host.contains("..") else {
            return false
        }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63
                && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
        }
    }

    /// 证书指纹按 4 位一组展示，便于与管理员逐段核对。
    static func formattedFingerprint(_ raw: String) -> String {
        let hex = raw.filter(\.isHexDigit).uppercased()
        guard !hex.isEmpty else { return raw }
        var groups: [String] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(String(hex[index..<next]))
            index = next
        }
        return groups.joined(separator: " ")
    }
}
