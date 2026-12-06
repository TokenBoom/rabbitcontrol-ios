import Testing
@testable import RabbitControlIOS

struct NetworkAddressTests {
    @Test("拼接 host:port 时对裸 IPv6 自动加方括号，已带方括号、IPv4 与域名保持原样")
    func hostPortBracketsBareIPv6() {
        #expect(NetworkAddress.hostPort("2001:db8::1", port: 21118) == "[2001:db8::1]:21118")
        #expect(NetworkAddress.hostPort(" [2001:db8::1] ", port: 21118) == "[2001:db8::1]:21118")
        #expect(NetworkAddress.hostPort("192.168.1.20", port: 7890) == "192.168.1.20:7890")
        #expect(NetworkAddress.hostPort("rc.example.com", port: 21118) == "rc.example.com:21118")
    }

    @Test("服务器、代理与端口映射展示统一使用 IPv6 方括号格式")
    func displayStringsBracketIPv6() {
        #expect(AuthService.ServerTarget(host: "fd00::10", useHTTPS: true).displayAddress == "[fd00::10]:21118")
        #expect(AuthService.ServerTarget(host: "10.0.0.8", useHTTPS: false, apiPort: 8443).displayAddress == "10.0.0.8:8443")
        var proxy = ProxyConfigStore.Config()
        proxy.mode = .manual
        proxy.proxyProtocol = .socks5
        proxy.host = "2408:8207::1"
        proxy.port = 1080
        #expect(proxy.summaryText == "SOCKS5 [2408:8207::1]:1080")
    }

    @Test("切网指纹按 IPv6 /64 前缀归一，RFC 4941 临时地址轮换不改变指纹")
    func routeFingerprintNormalizesIPv6Prefix() {
        let stable = NetworkAddress.ipv6Prefix64("2408:8207:1851:7e60:a1b2:c3d4:e5f6:1")
        #expect(stable == "2408:8207:1851:7e60::/64")
        #expect(NetworkAddress.ipv6Prefix64("2408:8207:1851:7e60:1111:2222:3333:4444") == stable)
        #expect(NetworkAddress.ipv6Prefix64("2408:8207:1851:7e61::1") != stable)
        #expect(NetworkAddress.ipv6Prefix64("fd00::20") == "fd00:0:0:0::/64")
        #expect(NetworkAddress.ipv6Prefix64("192.168.1.20") == nil)
        #expect(NetworkAddress.ipv6Prefix64("not-an-ip") == nil)
    }
}
