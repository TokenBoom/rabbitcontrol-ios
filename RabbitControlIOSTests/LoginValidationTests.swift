import Testing
@testable import RabbitControlIOS

struct LoginValidationTests {
    @Test("邮箱格式校验支持标准域名与内网主机，拦截残缺或含空白输入")
    func emailValidation() {
        #expect(LoginValidation.isValidEmail("user@example.com"))
        #expect(LoginValidation.isValidEmail("  ops+prod@company.internal  "))
        #expect(LoginValidation.isValidEmail("admin@localhost"))

        #expect(!LoginValidation.isValidEmail(""))
        #expect(!LoginValidation.isValidEmail("   "))
        #expect(!LoginValidation.isValidEmail("@"))
        #expect(!LoginValidation.isValidEmail("user@"))
        #expect(!LoginValidation.isValidEmail("@example.com"))
        #expect(!LoginValidation.isValidEmail("a@b@c.com"))
        #expect(!LoginValidation.isValidEmail("user name@example.com"))
        #expect(!LoginValidation.isValidEmail("user@.example.com"))
        #expect(!LoginValidation.isValidEmail("user@example..com"))
    }

    @Test("注册密码强度按长度与字符多样性分级")
    func passwordStrength() {
        #expect(LoginValidation.evaluatePassword("") == .empty)
        #expect(LoginValidation.evaluatePassword("12345") == .tooShort(remaining: 3))
        #expect(LoginValidation.evaluatePassword("abcdefgh") == .fair)
        #expect(LoginValidation.evaluatePassword("abcd1234") == .good)
        #expect(LoginValidation.evaluatePassword("Abcd1234!xyz") == .strong)
    }

    @Test("服务器地址解析与 core parse_server_input 规则一致，粘贴完整地址可识别协议与端口")
    func serverAddressParsing() {
        func parsed(_ raw: String) -> LoginValidation.ServerAddress? {
            try? LoginValidation.parseServerAddress(raw).get()
        }
        #expect(parsed("172.16.1.2") == .init(host: "172.16.1.2", port: nil, prefersHTTPS: nil))
        #expect(parsed("172.16.1.2:22222") == .init(host: "172.16.1.2", port: 22222, prefersHTTPS: nil))
        #expect(parsed("  http://172.16.1.2:21118/  ") == .init(host: "172.16.1.2", port: 21118, prefersHTTPS: false))
        #expect(parsed("HTTPS://rc.example.com") == .init(host: "rc.example.com", port: nil, prefersHTTPS: true))
        #expect(parsed("tcp://signal.example.com:30000") == .init(host: "signal.example.com", port: 30000, prefersHTTPS: nil))
        #expect(parsed("[::1]:21118") == .init(host: "::1", port: 21118, prefersHTTPS: nil))
        #expect(parsed("[2001:db8::1]") == .init(host: "2001:db8::1", port: nil, prefersHTTPS: nil))
        #expect(parsed("::1") == .init(host: "::1", port: nil, prefersHTTPS: nil))
        #expect(parsed("localhost") == .init(host: "localhost", port: nil, prefersHTTPS: nil))

        let failures: [(String, LoginValidation.ServerAddressIssue)] = [
            ("", .empty),
            ("   ", .empty),
            ("http://", .empty),
            ("172.16.1.2 21116", .containsWhitespace),
            ("bad host", .containsWhitespace),
            ("172.16.1.2:0", .invalidPort),
            ("172.16.1.2:70000", .invalidPort),
            ("172.16.1.2:abc", .invalidPort),
            ("172.16.1.2:", .invalidPort),
            (":21116", .invalidHost),
            ("http://172.16.1.2/api/v1", .containsPath),
            ("[::1", .invalidIPv6),
            ("[not-ipv6]:21116", .invalidIPv6),
            ("[::1]extra", .invalidIPv6),
            ("-bad.example.com", .invalidHost),
            ("bad..example.com", .invalidHost),
            ("user@rc.example.com", .invalidHost),
            ("服务器", .invalidHost),
            ("12。34。56", .invalidHost),
        ]
        for (raw, issue) in failures {
            #expect(LoginValidation.parseServerAddress(raw) == .failure(issue), "\(raw)")
        }
    }

    @Test("端口仅接受 1–65535 的半角数字")
    func portParsing() {
        #expect(LoginValidation.parsePort("21118") == 21118)
        #expect(LoginValidation.parsePort("65535") == 65535)
        #expect(LoginValidation.parsePort("0") == nil)
        #expect(LoginValidation.parsePort("65536") == nil)
        #expect(LoginValidation.parsePort("+80") == nil)
        #expect(LoginValidation.parsePort("８０") == nil)
        #expect(LoginValidation.parsePort("") == nil)
    }

    @Test("仅在仍为默认本机地址且没有已保存服务器时进入服务器引导")
    func serverSetupGate() {
        #expect(LoginValidation.needsServerSetup(current: .local, savedServers: []))
        let custom = AuthService.ServerTarget(host: "rc.example.com", useHTTPS: true, apiPort: 21118)
        #expect(!LoginValidation.needsServerSetup(current: custom, savedServers: []))
        let saved = AuthService.SavedServer(name: nil, target: .local, email: nil)
        #expect(!LoginValidation.needsServerSetup(current: .local, savedServers: [saved]))
    }

    @Test("证书指纹按 4 位分组并统一大写")
    func fingerprintFormatting() {
        #expect(LoginValidation.formattedFingerprint("ab:cd:ef:01:23:45:67:89:0a") == "ABCD EF01 2345 6789 0A")
        #expect(LoginValidation.formattedFingerprint("") == "")
    }
}
