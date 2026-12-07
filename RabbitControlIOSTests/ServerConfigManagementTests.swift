import Foundation
import Testing
@testable import RabbitControlIOS

struct ServerConfigManagementTests {

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "com.rabbitcontrol.test.servercfg.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (defaults, suiteName)
    }

    @Test("已登录修改当前服务器的信令与中继端口：立即更新目标、触发重连且不产生重复条目")
    @MainActor
    func editingPortsWhileLoggedInRebuildsRuntimeAndDeduplicates() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initialTarget = AuthService.ServerTarget(
            host: "rc.example.com",
            useHTTPS: true,
            caCertPem: "CERT-PEM",
            caFingerprintSha256: "AA:BB",
            apiPort: 21118,
            signalPort: 21116,
            relayPort: 21117
        )
        let session = AuthService.Session(
            accessToken: "tok",
            refreshToken: "ref",
            email: "user@example.com",
            displayName: "Tester",
            serverHost: "rc.example.com",
            useHTTPS: true,
            userID: "u-1",
            expiresAt: Date.now.timeIntervalSince1970 + 3600,
            mustChangePassword: false,
            apiPort: 21118
        )
        let saved = AuthService.SavedServer(name: "办公室", target: initialTarget, email: "user@example.com")

        var syncedCalls: [(AuthService.ServerTarget, Bool)] = []
        let auth = AuthService(
            defaults: defaults,
            initialTarget: initialTarget,
            initialSaved: [saved],
            initialSession: session
        ) { _, target, rebuild in
            syncedCalls.append((target, rebuild))
        }

        var updated = initialTarget
        updated.signalPort = 31116
        updated.relayPort = 31117

        #expect(!auth.editingCurrentServerRequiresRelogin(replacing: saved, newTarget: updated))

        let outcome = auth.saveServer(name: "办公室", target: updated, replacing: saved)
        #expect(outcome == .appliedAndReconnected)
        #expect(auth.isLoggedIn)
        #expect(auth.serverTarget.effectiveSignalPort == 31116)
        #expect(auth.serverTarget.effectiveRelayPort == 31117)
        #expect(auth.savedServers.count == 1)
        #expect(auth.savedServers.first?.email == "user@example.com")
        #expect(syncedCalls.count == 1)
        #expect(syncedCalls.first?.0.effectiveSignalPort == 31116)
        #expect(syncedCalls.first?.0.effectiveRelayPort == 31117)
        #expect(syncedCalls.first?.1 == true)
    }

    @Test("已登录修改当前服务器的 HTTPS 协议、API 端口或主机时提示退出并应用新配置")
    @MainActor
    func editingEndpointWhileLoggedInRequiresReloginAndAppliesOnConfirm() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initialTarget = AuthService.ServerTarget(
            host: "rc.example.com",
            useHTTPS: true,
            caCertPem: "CERT-PEM",
            caFingerprintSha256: "AA:BB",
            apiPort: 21118,
            signalPort: 21116,
            relayPort: 21117
        )
        let session = AuthService.Session(
            accessToken: "tok",
            refreshToken: "ref",
            email: "user@example.com",
            displayName: "Tester",
            serverHost: "rc.example.com",
            useHTTPS: true,
            userID: "u-1",
            expiresAt: Date.now.timeIntervalSince1970 + 3600,
            mustChangePassword: false,
            apiPort: 21118
        )
        let saved = AuthService.SavedServer(name: "办公室", target: initialTarget, email: "user@example.com")

        let auth = AuthService(
            defaults: defaults,
            initialTarget: initialTarget,
            initialSaved: [saved],
            initialSession: session
        )

        // 1. 关闭 HTTPS 需重新登录，确认后登出并切换（同时保留 CA 供 mTLS 会话使用）
        var httpTarget = initialTarget
        httpTarget.useHTTPS = false
        httpTarget.signalPort = 31116
        #expect(auth.editingCurrentServerRequiresRelogin(replacing: saved, newTarget: httpTarget))

        let outcome = auth.saveServer(
            name: "办公室",
            target: httpTarget,
            replacing: saved,
            applyAsCurrent: true,
            logoutOnEndpointChange: true
        )
        #expect(outcome == .loggedOutAndApplied)
        #expect(!auth.isLoggedIn)
        #expect(!auth.serverTarget.useHTTPS)
        #expect(auth.serverTarget.caCertPem == "CERT-PEM")
        #expect(auth.serverTarget.caFingerprintSha256 == "AA:BB")
        #expect(auth.serverTarget.effectiveSignalPort == 31116)
        #expect(auth.savedServers.count == 1)
        #expect(auth.rememberedEmail == "user@example.com")

        // 2. 更改 API 端口或主机也应要求重新登录
        var apiChanged = initialTarget
        apiChanged.apiPort = 28443
        let auth2 = AuthService(
            defaults: defaults,
            initialTarget: initialTarget,
            initialSaved: [saved],
            initialSession: session
        )
        #expect(auth2.editingCurrentServerRequiresRelogin(replacing: saved, newTarget: apiChanged))

        var hostChanged = initialTarget
        hostChanged.host = "rc2.example.com"
        #expect(auth2.editingCurrentServerRequiresRelogin(replacing: saved, newTarget: hostChanged))
    }

    @Test("deduplicatedServers 合并同主机端口下的协议/大小写/空端口重复项并保留备注与邮箱")
    func deduplicatesServersAcrossProtocolCaseAndDefaultPort() {
        let httpBare = AuthService.SavedServer(
            name: nil,
            target: AuthService.ServerTarget(host: " RC.Example.COM ", useHTTPS: false, apiPort: nil),
            email: "a@example.com"
        )
        let httpsExplicit = AuthService.SavedServer(
            name: "公司",
            target: AuthService.ServerTarget(
                host: "rc.example.com",
                useHTTPS: true,
                caCertPem: "PEM",
                caFingerprintSha256: "FP",
                apiPort: 21118
            ),
            email: nil
        )
        let other = AuthService.SavedServer(
            name: "家里",
            target: AuthService.ServerTarget(host: "home.example.com", useHTTPS: true, apiPort: 8443),
            email: "b@example.com"
        )

        let deduped = AuthService.deduplicatedServers([httpsExplicit, httpBare, other])
        #expect(deduped.count == 2)
        #expect(deduped[0].displayName == "公司")
        #expect(deduped[0].email == "a@example.com")
        #expect(deduped[0].target.useHTTPS)
        #expect(deduped[0].target.caCertPem == "PEM")
        #expect(deduped[1].target.host == "home.example.com")
    }

    @Test("rememberServer 在 HTTP 自动升级 HTTPS 或固定 CA 后原地替换，不产生重复")
    @MainActor
    func rememberServerAfterTLSUpgradeReplacesInPlace() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initial = AuthService.ServerTarget(host: "10.0.0.5", useHTTPS: false, apiPort: nil)
        let auth = AuthService(
            defaults: defaults,
            initialTarget: initial,
            initialSaved: [AuthService.SavedServer(name: "内网", target: initial, email: nil)]
        )

        let upgraded = AuthService.ServerTarget(
            host: "10.0.0.5",
            useHTTPS: true,
            caCertPem: "PEM-1",
            caFingerprintSha256: "SHA-1",
            apiPort: 21118
        )
        auth.rememberServer(upgraded, email: "admin@lan.local")

        #expect(auth.savedServers.count == 1)
        #expect(auth.savedServers.first?.displayName == "内网")
        #expect(auth.savedServers.first?.email == "admin@lan.local")
        #expect(auth.savedServers.first?.target.useHTTPS == true)
        #expect(auth.savedServers.first?.target.caFingerprintSha256 == "SHA-1")
    }

    @Test("编辑非当前服务器不会影响当前连接与会话")
    @MainActor
    func editingNonCurrentServerLeavesCurrentUntouched() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let current = AuthService.ServerTarget(host: "127.0.0.1", useHTTPS: false)
        let secondary = AuthService.SavedServer(
            name: "备用",
            target: AuthService.ServerTarget(host: "backup.example.com", useHTTPS: true, apiPort: 21118),
            email: "bak@example.com"
        )
        let session = AuthService.Session(
            accessToken: "tok",
            refreshToken: "ref",
            email: "cur@example.com",
            displayName: "Current",
            serverHost: "127.0.0.1",
            useHTTPS: false,
            userID: "u-1",
            expiresAt: Date.now.timeIntervalSince1970 + 3600,
            mustChangePassword: false,
            apiPort: 21118
        )

        var syncCount = 0
        let auth = AuthService(
            defaults: defaults,
            initialTarget: current,
            initialSaved: [secondary],
            initialSession: session
        ) { _, _, _ in
            syncCount += 1
        }

        var editedSecondary = secondary.target
        editedSecondary.signalPort = 41116
        let outcome = auth.saveServer(name: "备用-新", target: editedSecondary, replacing: secondary)

        #expect(outcome == .savedOnly)
        #expect(auth.isLoggedIn)
        #expect(auth.serverTarget == current)
        #expect(syncCount == 0)
        #expect(auth.savedServers.first(where: { $0.id == secondary.id })?.target.effectiveSignalPort == 41116)
    }

    @Test("HTTP 模式下 ServerTarget.payload 与 runtimePayload 保留已锚定 CA 证书与指纹以支持 mTLS")
    func httpPayloadPreservesCertificatesForMtls() {
        let target = AuthService.ServerTarget(
            host: "192.168.1.2",
            useHTTPS: false,
            caCertPem: "CA-PEM",
            caFingerprintSha256: "CA-FP",
            apiPort: 21118,
            signalPort: 31116,
            relayPort: 31117
        )
        #expect(target.payload["ca_cert_pem"] as? String == "CA-PEM")
        #expect(target.runtimePayload["ca_cert_pem"] as? String == "CA-PEM")
        #expect(target.runtimePayload["ca_fingerprint_sha256"] as? String == "CA-FP")
        #expect(target.runtimePayload["signal_port"] as? UInt16 == 31116)
        #expect(target.runtimePayload["relay_port"] as? UInt16 == 31117)
    }

    @Test("IPv6 括号主机名归一化与去重、空主机过滤")
    func ipv6BracketNormalizationAndEmptyHostFiltering() {
        #expect(NetworkAddress.normalizedHost(" [::1] ") == "::1")
        #expect(NetworkAddress.normalizedHost("[2001:db8::1]") == "2001:db8::1")
        #expect(NetworkAddress.hostPort("[2001:db8::1]", port: 21118) == "[2001:db8::1]:21118")

        let bracketed = AuthService.SavedServer(
            name: "IPv6 节点",
            target: AuthService.ServerTarget(host: "[2001:db8::1]", useHTTPS: true, apiPort: 21118),
            email: nil
        )
        let bare = AuthService.SavedServer(
            name: nil,
            target: AuthService.ServerTarget(host: "2001:DB8::1", useHTTPS: true, apiPort: 21118),
            email: "v6@example.com"
        )
        let empty = AuthService.SavedServer(
            name: "无效",
            target: AuthService.ServerTarget(host: "   ", useHTTPS: true, apiPort: 21118),
            email: nil
        )

        let deduped = AuthService.deduplicatedServers([empty, bracketed, bare])
        #expect(deduped.count == 1)
        #expect(deduped[0].target.host == "2001:db8::1")
        #expect(deduped[0].displayName == "IPv6 节点")
        #expect(deduped[0].email == "v6@example.com")
    }

    @Test("通过新增或非当前项覆盖当前 host:apiPort 且修改协议时，仍需退出重登")
    @MainActor
    func overwritingCurrentSlotRequiresRelogin() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let currentTarget = AuthService.ServerTarget(host: "rc.example.com", useHTTPS: true, apiPort: 21118)
        let session = AuthService.Session(
            accessToken: "tok",
            refreshToken: "ref",
            email: "user@example.com",
            displayName: "Tester",
            serverHost: "rc.example.com",
            useHTTPS: true,
            userID: "u-1",
            expiresAt: Date.now.timeIntervalSince1970 + 3600,
            mustChangePassword: false,
            apiPort: 21118
        )
        let auth = AuthService(
            defaults: defaults,
            initialTarget: currentTarget,
            initialSaved: [AuthService.SavedServer(name: "当前", target: currentTarget, email: "user@example.com")],
            initialSession: session
        )

        let conflictingNew = AuthService.ServerTarget(host: "rc.example.com", useHTTPS: false, apiPort: 21118)
        #expect(auth.editingCurrentServerRequiresRelogin(replacing: nil, newTarget: conflictingNew))
    }

    @Test("HTTPS 模式下清除已固定 CA 证书时需退出重登")
    @MainActor
    func clearingPinnedCertificateOnHttpsRequiresRelogin() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let currentTarget = AuthService.ServerTarget(
            host: "rc.example.com",
            useHTTPS: true,
            caCertPem: "CERT-PEM",
            caFingerprintSha256: "AA:BB",
            apiPort: 21118
        )
        let saved = AuthService.SavedServer(name: "HTTPS", target: currentTarget, email: "user@example.com")
        let session = AuthService.Session(
            accessToken: "tok",
            refreshToken: "ref",
            email: "user@example.com",
            displayName: "Tester",
            serverHost: "rc.example.com",
            useHTTPS: true,
            userID: "u-1",
            expiresAt: Date.now.timeIntervalSince1970 + 3600,
            mustChangePassword: false,
            apiPort: 21118
        )
        let auth = AuthService(
            defaults: defaults,
            initialTarget: currentTarget,
            initialSaved: [saved],
            initialSession: session
        )

        var cleared = currentTarget
        cleared.caCertPem = nil
        cleared.caFingerprintSha256 = nil
        #expect(auth.editingCurrentServerRequiresRelogin(replacing: saved, newTarget: cleared))

        let outcome = auth.saveServer(
            name: "HTTPS",
            target: cleared,
            replacing: saved,
            applyAsCurrent: true,
            logoutOnEndpointChange: true
        )
        #expect(outcome == .loggedOutAndApplied)
        #expect(!auth.isLoggedIn)
        #expect(auth.serverTarget.caCertPem == nil)
    }

    @Test("extractCAFingerprint 兼容 ca_fingerprint_sha256 与 fingerprint_sha256")
    func extractsCAFingerprintFromProbeBundle() {
        #expect(AuthService.extractCAFingerprint(from: ["ca_fingerprint_sha256": "abc123"]) == "abc123")
        #expect(AuthService.extractCAFingerprint(from: ["fingerprint_sha256": "def456"]) == "def456")
        #expect(AuthService.extractCAFingerprint(from: ["ca_fingerprint_sha256": "  ", "fingerprint_sha256": "fallback"]) == "fallback")
        #expect(AuthService.extractCAFingerprint(from: [:]) == nil)
    }
}
