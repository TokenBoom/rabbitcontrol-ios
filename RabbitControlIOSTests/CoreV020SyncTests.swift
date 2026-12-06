import CoreGraphics
import Darwin
import Foundation
import Security
import Testing
@testable import RabbitControlIOS

struct CoreV020SyncTests {

    @Test("核心版本与 CoreBuildInfo ABI 元数据对齐 v0.2.62+ / ABI v2 / Spec v1.0.1")
    func coreVersionAndBuildInfoRoundtrip() throws {
        let ver = CoreClient.coreVersion
        #expect(!ver.isEmpty && ver != "unknown" && ver != "0.1.0")
        let parts = ver.split(separator: ".").compactMap { Int($0) }
        #expect(parts.count == 3)
        if parts.count == 3 {
            let tuple = (parts[0], parts[1], parts[2])
            #expect(tuple >= (0, 2, 62))
        }
        #expect(RCErrorCodes.specVersion == "1.0.1")

        let info = try #require(CoreClient.buildInfo)
        #expect(info.coreVersion == ver)
        #expect(!info.gitCommit.isEmpty)
        #expect(!info.buildTimestamp.isEmpty)
        #expect(info.abiVersion >= 2)
        #expect(info.sessionProtocolVersion >= 1)
    }

    @Test("rc_ui_error_resolve 与 RCUiErrorCodec 解析标准码、wire 别名与原生系统错误")
    func uiErrorResolveAndCodecNormalization() {
        let tokenReuse = CoreClient.resolveUiError(code: RCErrorCodes.authTokenReuseDetected)
        #expect(tokenReuse.code == RCErrorCodes.authTokenReuseDetected)
        #expect(tokenReuse.suggestion.contains("钥匙串"))
        #expect(tokenReuse.action == .relogin)

        let aliased = CoreClient.resolveUiError(code: "wrong_password")
        #expect(aliased.code == RCErrorCodes.authInvalidCredentials)

        let unknown = CoreClient.resolveUiError(code: "nonexistent.future_code", detail: "diag-1")
        #expect(unknown.code == RCErrorCodes.commonUnknown)
        #expect(unknown.detail == "diag-1")

        let keychainErr = NSError(domain: NSOSStatusErrorDomain, code: Int(errSecAuthFailed))
        let mappedKeychain = RCUiErrorCodec.fromError(keychainErr)
        #expect(mappedKeychain.code == RCErrorCodes.platformIosKeychainError)

        let timeoutErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        let mappedTimeout = RCUiErrorCodec.fromError(timeoutErr)
        #expect(mappedTimeout.code == RCErrorCodes.networkTimeout)

        let snakeEnvelope: [String: Any] = [
            "error": "forbidden",
            "kind": "other",
            "ui_error": [
                "code": "tool_forbidden",
                "title": "权限受限",
                "message": "目标设备已禁用文件传输",
                "suggestion": "请在被控端开启权限",
                "severity": "warning",
                "presentation": "banner",
                "action": "none",
                "retryable": false,
            ],
        ]
        let parsedSnake = RCUiErrorCodec.extractEnvelopeError(from: snakeEnvelope)
        #expect(parsedSnake?.code == RCErrorCodes.toolForbidden)
        #expect(parsedSnake?.presentation == .banner)
    }

    @Test("RCErrorCenter 四级错误路由正确驱动 Toast / Banner / Modal")
    @MainActor
    func errorCenterRoutesAllPresentationLevels() {
        let center = RCErrorCenter.shared
        defer {
            center.dismissBanner()
            center.dismissModal()
        }

        let bannerErr = RCUiError(
            code: RCErrorCodes.networkUnreachable,
            title: "网络不可达",
            message: "无法连接信令服务",
            suggestion: "请检查网络设置",
            severity: .warning,
            presentation: .banner,
            action: .openSettings,
            retryable: true
        )
        center.present(bannerErr)
        #expect(center.banner?.error.code == RCErrorCodes.networkUnreachable)
        center.dismissBanner()
        #expect(center.banner == nil)

        let modalErr = RCUiError(
            code: RCErrorCodes.accountDisabled,
            title: "账号已禁用",
            message: "当前账号已被管理员停用",
            suggestion: "请联系管理员",
            severity: .critical,
            presentation: .modal,
            action: .contactAdmin,
            retryable: false
        )
        center.present(modalErr)
        #expect(center.modal?.error.code == RCErrorCodes.accountDisabled)
        center.dismissModal()
        #expect(center.modal == nil)
    }

    @Test("工具通道权限门控：关闭 allow_file_transfer 时立即收口目录加载并上报 tool.forbidden")
    @MainActor
    func toolPermissionsGateRevokesFileTransfer() throws {
        let session = SessionService.shared
        let tools = ToolService.shared
        defer { session.close() }

        let decoded = try #require(SessionService.ToolPermissions.decode(from: [
            "allow_file_transfer": false,
            "allow_terminal": true,
            "allow_port_map": false,
        ]))
        #expect(!decoded.allowFileTransfer)
        #expect(decoded.allowTerminal)
        #expect(!decoded.allowPortMap)

        session.applyToolPermissions(decoded)
        #expect(!session.toolPermissions.allowFileTransfer)
        #expect(tools.fileUiError?.code == RCErrorCodes.toolForbidden)
        #expect(SessionService.queryToolPermissions(sessionID: UInt64.max) == nil)
    }

    @Test("AV1 编解码解析与非对称硬件解码能力 fail-closed 校验")
    func av1CodecCapabilityAndFailClosedReconciliation() throws {
        #expect(VideoCodec.parse("av1") == .av1)
        #expect(VideoCodec.parse("AV01") == .av1)

        let payload: [String: Any] = [
            "width": 2560,
            "height": 1440,
            "fps": 60,
            "max_fps": 120,
            "presets": [],
            "codec": "hevc",
            "supported_codecs": ["h264", "hevc", "av1"],
            "client_supports_hevc": true,
        ]

        // 本机支持 AV1 硬解（如 A17 Pro+）时解锁 AV1 选项
        let av1Ready = try #require(SessionService.DisplayConfig.decode(from: payload, clientSupportsAv1: true))
        #expect(av1Ready.canUseAv1)
        #expect(av1Ready.selectableCodecs == [.av1, .hevc, .h264])
        #expect(SessionService.evaluateCodecReconciliation(
            display: av1Ready, preferred: .av1, userSelected: nil,
            didAutoAlign: false, negotiatedElapsed: 1.2
        ) == .send(.av1))

        // 本机不支持 AV1 硬解时严格 fail-closed 回退至 H.265
        let av1Blocked = try #require(SessionService.DisplayConfig.decode(from: payload, clientSupportsAv1: false))
        #expect(!av1Blocked.canUseAv1)
        #expect(av1Blocked.selectableCodecs == [.hevc, .h264])
        #expect(SessionService.evaluateCodecReconciliation(
            display: av1Blocked, preferred: .av1, userSelected: nil,
            didAutoAlign: false, negotiatedElapsed: 1.2
        ) == .markAligned)
    }

    @Test("出站代理 FFI 校验、密码钥匙串隔离存储与错误脱敏")
    @MainActor
    func outboundProxyValidationAndRedaction() async throws {
        defer {
            _ = ProxyConfigStore.applyToCoreSync(ProxyConfigStore.Config(mode: .none))
        }

        // 合法手动 SOCKS5 配置写入核心成功
        let secret = "Sup3rS3cretProxyPwd!"
        let validManual = ProxyConfigStore.Config(
            mode: .manual,
            proxyProtocol: .socks5,
            host: "127.0.0.1",
            port: 1080,
            username: "corp_user",
            password: secret
        )
        #expect(!String(reflecting: validManual).contains(secret))
        #expect(ProxyConfigStore.applyToCoreSync(validManual) == nil)

        // 非法配置（提供密码但无用户名 / 空主机）返回结构化错误且绝不泄露密码明文
        let invalidManual = ProxyConfigStore.Config(
            mode: .manual,
            proxyProtocol: .http,
            host: "",
            port: 7890,
            username: "",
            password: secret
        )
        let err = try #require(ProxyConfigStore.applyToCoreSync(invalidManual))
        #expect(!err.message.contains(secret))
        #expect(!(err.detail ?? "").contains(secret))

        // 隔离钥匙串与 UserDefaults 验证密码不进 UserDefaults
        let suiteName = "com.rabbitcontrol.test.proxy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let keychainService = "com.rabbitcontrol.test.proxykc.\(UUID().uuidString)"
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? SessionKeychain(service: keychainService).remove()
        }
        let isolatedStore = ProxyConfigStore(defaults: defaults, keychainService: keychainService)
        try await isolatedStore.apply(validManual)
        #expect(defaults.string(forKey: "proxy.password") == nil)
        let reloaded = ProxyConfigStore(defaults: defaults, keychainService: keychainService)
        #expect(reloaded.config == validManual)
    }

    @Test("AccountDevice wol_capable 与 WolAck / SignalStatus 双命名风格解码")
    func wolAndSignalStatusDecoding() throws {
        let deviceJSON = """
        {
          "device_id": "604928235",
          "formatted_id": "604 928 235",
          "hostname": "office-pc",
          "os": "windows",
          "alias": "办公室台式机",
          "allow_remote_assist": true,
          "allow_remote_control": true,
          "disabled": false,
          "online": false,
          "in_session": false,
          "wol_capable": true
        }
        """.data(using: .utf8)!
        let decodedDevice = try JSONDecoder().decode(AccountDevice.self, from: deviceJSON)
        #expect(decodedDevice.wolCapable)
        #expect(!decodedDevice.online)

        let okAck = try RuntimeService.decodeWolResponse("""
        {"targetDeviceId":"604928235","ok":true,"method":"lan_peer","message":"已通过同局域网节点发送唤醒包"}
        """)
        #expect(okAck.ok)
        #expect(okAck.method == "lan_peer")

        // 服务端返回 camelCase uiError
        #expect(throws: RCUiErrorFailure.self) {
            _ = try RuntimeService.decodeWolResponse("""
            {
              "targetDeviceId": "604928235",
              "ok": false,
              "method": "none",
              "code": "wol_no_relay_peer",
              "message": "无可用局域网唤醒节点",
              "uiError": {
                "code": "wol.no_relay_peer",
                "title": "无法发送唤醒包",
                "message": "未找到同局域网在线辅助节点",
                "suggestion": "请确保同网段至少有一台在线设备",
                "severity": "warning",
                "presentation": "toast",
                "action": "none",
                "retryable": true
              }
            }
            """)
        }

        // 信令状态成功快照（camelCase uiError）与未启动错误信封（snake_case ui_error）区分
        let snapStatus = RuntimeService.interpretSignalStatus([
            "signalState": "reconnecting",
            "uiError": [
                "code": "network.timeout",
                "title": "连接超时",
                "message": "信令重连超时",
                "suggestion": "请检查网络",
                "severity": "warning",
                "presentation": "banner",
                "action": "retry",
                "retryable": true,
            ],
        ])
        #expect(snapStatus.connected == false)
        #expect(snapStatus.uiError?.code == RCErrorCodes.networkTimeout)

        let ffiErrStatus = RuntimeService.interpretSignalStatus([
            "error": "信令未启动",
            "kind": "other",
            "ui_error": [
                "code": "signal.not_started",
                "title": "信令未就绪",
                "message": "账号信令服务尚未启动",
                "suggestion": "请稍候重试",
                "severity": "warning",
                "presentation": "toast",
                "action": "retry",
                "retryable": true,
            ],
        ])
        #expect(ffiErrStatus.connected == false)
        #expect(ffiErrStatus.uiError?.code == RCErrorCodes.signalNotStarted)
    }

    @Test("Spec v1.0.1 多端接管与被控忙错误码解析及禁自动重连门控")
    @MainActor
    func preemptionAndBusyControlledErrorGating() {
        let preempted = CoreClient.resolveUiError(code: "preempted")
        #expect(preempted.code == RCErrorCodes.sessionPreempted)
        #expect(preempted.presentation == .modal)
        #expect(!preempted.retryable)
        #expect(RCUiErrorCodec.isNonAutoReconnectError(preempted))

        let inSession = CoreClient.resolveUiError(code: "target_in_session")
        #expect(inSession.code == RCErrorCodes.signalTargetInSession)
        #expect(inSession.presentation == .modal)
        #expect(RCUiErrorCodec.isNonAutoReconnectError(inSession))

        let session = SessionService.shared
        defer { session.close() }

        session.applyUpdate([
            "kind": "disconnected",
            "data": [
                "reason": "连接已被其他设备接管",
                "preempted": true,
                "busy_controlled": false,
                "auto_reconnect_eligible": false,
            ],
        ])
        session.applyUpdate([
            "kind": "ended",
            "data": [
                "reason": "连接已被其他设备接管",
                "recoverable": true,
            ],
        ])
        #expect(session.wasPreempted)
        #expect(!session.endedRecoverable)
        #expect(session.endedUiError?.code == RCErrorCodes.sessionPreempted)
    }

    @Test("5 档自适应码率阶梯、4M 流畅档、HiDPI 双分辨率匹配与 HUD 标签对齐")
    func autoBitrateTiersAndHidpiResolutionParity() throws {
        #expect(PrefsStore.defaultAutoBitrateBps == 14_000_000)
        #expect(PrefsStore.defaultAutoFps == 60)
        #expect(PrefsStore.QualityPreset.smooth.bitrateBps == 4_000_000)
        #expect(PrefsStore.QualityPreset.flagship.bitrateBps == 100_000_000)

        // 1280×720@30 = 27.6M px/s -> 10 Mbps
        #expect(PrefsStore.recommendedAutoBitrateBps(width: 1280, height: 720, fps: 30) == 10_000_000)
        // 1920×1200@60 = 138.2M (< 150M -> 10M); 2560×1440@60 = 221.2M -> 14 Mbps
        #expect(PrefsStore.recommendedAutoBitrateBps(width: 2560, height: 1440, fps: 60) == 14_000_000)
        // 3024×1964@60 = 356.3M -> 16 Mbps
        #expect(PrefsStore.recommendedAutoBitrateBps(width: 3024, height: 1964, fps: 60) == 16_000_000)
        // 3840×2160@60 = 497.7M -> 24 Mbps
        #expect(PrefsStore.recommendedAutoBitrateBps(width: 3840, height: 2160, fps: 60) == 24_000_000)
        // 3024×1964@120 = 712.7M -> 36 Mbps
        #expect(PrefsStore.recommendedAutoBitrateBps(width: 3024, height: 1964, fps: 120) == 36_000_000)

        let hidpiPayload: [String: Any] = [
            "width": 3024,
            "height": 1964,
            "fps": 120,
            "max_fps": 120,
            "display_width": 1512,
            "display_height": 982,
            "display_hidpi": true,
            "presets": [
                ["width": 1512, "height": 982, "label": "1512 × 982 (HiDPI)", "is_native": true, "is_hidpi": true],
                ["width": 1280, "height": 832, "label": "1280 × 832", "is_native": false, "is_hidpi": false],
            ],
            "codec": "hevc",
            "supported_codecs": ["hevc", "h264"],
            "client_supports_hevc": true,
        ]
        let display = try #require(SessionService.DisplayConfig.decode(from: hidpiPayload))
        #expect(display.displayWidth == 1512)
        #expect(display.displayHeight == 982)
        #expect(display.displayHidpi)
        #expect(display.resolutionSummary == "1512 × 982 HiDPI (3024×1964)")
        #expect(display.matchesPreset(display.presets[0]))
        #expect(!display.matchesPreset(display.presets[1]))

        #expect(SessionHUD.resolvedResolutionLabel(from: [
            "resolution": "2774x1802",
            "resolution_label": "1512×982 HiDPI (2774x1802)",
        ]) == "1512×982 HiDPI (2774x1802)")
        #expect(SessionHUD.resolvedResolutionLabel(from: ["resolution": "1920x1080"]) == "1920x1080")
    }

    @Test("编码器降采样保留显示模式，帧率菜单使用被控端实际刷新上限")
    func adaptiveStreamKeepsDisplayMode() throws {
        let payload: [String: Any] = [
            "width": 1280, "height": 720, "fps": 60, "max_fps": 165,
            "adaptive_reason": "encode_overload_res", "requested_width": 1920, "requested_height": 1080,
            "capture_backend": "SCK", "encoder_hardware": true
        ]
        let display = try #require(SessionService.DisplayConfig.decode(from: payload))
        #expect(display.matchesPreset(.init(width: 1920, height: 1080, label: "1080p")))
        #expect(!display.matchesPreset(.init(width: 1280, height: 720, label: "720p")))
        #expect(display.resolutionSummary.contains("流 1280×720"))
        #expect(display.adaptiveHint != nil)
        #expect(display.updating(codec: .hevc).captureBackend == "SCK")
        #expect(display.encoderHardware == true)
        #expect(SessionControlHub.fpsOptions(display: display) == [30, 60, 90, 120, 144, 165])
        var throttled = payload
        throttled["adaptive_reason"] = "encode_overload_fps"
        throttled["requested_fps"] = 75
        throttled["max_fps"] = 75
        let limited = try #require(SessionService.DisplayConfig.decode(from: throttled))
        #expect(limited.adaptiveHint?.contains("75 降至 60") == true)
        #expect(SessionControlHub.fpsOptions(display: limited) == [30, 60, 75])
    }

    @Test("UU 智能光标 RGBA8 解码、scale_pct Retina 逻辑缩放与 (shape_id, scale_pct) 缓存隔离")
    @MainActor
    func smartCursorShapeDecodeCacheAndHotspotMetrics() throws {
        let session = SessionService.shared
        defer { session.close() }

        // 1) Terminal.app 18×36 @ scale_pct=200 Retina I-Beam -> 逻辑尺寸精确 9×18 pt，不再被放大 2 倍
        let termRgba = Data(repeating: 0xFF, count: 18 * 36 * 4).base64EncodedString()
        session.applyUpdate([
            "kind": "cursor_shape_state",
            "data": [
                "visible": true,
                "has_custom_shape": true,
                "shape_id": UInt64(9001),
                "width": 18,
                "height": 36,
                "hotspot_x": 8,
                "hotspot_y": 18,
                "scale_pct": 200,
                "rgba_b64": termRgba,
            ],
        ])
        let first = try #require(session.cursorShape)
        #expect(first.visible)
        #expect(first.hasCustomShape)
        #expect(first.shapeID == 9001)
        #expect(first.scalePct == 200)
        #expect(first.image != nil)

        let termMetrics = TouchInputUIView.cursorSpriteMetrics(for: first)
        #expect(termMetrics.size == CGSize(width: 9, height: 18))
        #expect(abs(termMetrics.anchor.x - 8.5 / 18.0) < 0.001)
        #expect(abs(termMetrics.anchor.y - 18.5 / 36.0) < 0.001)

        // 2) 同一 (shape_id, scale_pct) 后续推送省略 rgba_b64 时应命中缓存复用图像
        session.applyUpdate([
            "kind": "cursor_shape_state",
            "data": [
                "visible": true,
                "has_custom_shape": true,
                "shape_id": UInt64(9001),
                "width": 18,
                "height": 36,
                "hotspot_x": 8,
                "hotspot_y": 18,
                "scale_pct": 200,
            ],
        ])
        let cached = try #require(session.cursorShape)
        #expect(cached.hasCustomShape)
        #expect(cached.shapeID == 9001)
        #expect(cached.scalePct == 200)
        #expect(cached.image != nil)

        // 3) 不同 scale_pct 在缺少 rgba_b64 时不得串用旧 scale_pct 缓存
        session.applyUpdate([
            "kind": "cursor_shape_state",
            "data": [
                "visible": true,
                "has_custom_shape": true,
                "shape_id": UInt64(9001),
                "width": 18,
                "height": 36,
                "hotspot_x": 8,
                "hotspot_y": 18,
                "scale_pct": 100,
            ],
        ])
        let mismatchedScale = try #require(session.cursorShape)
        #expect(!mismatchedScale.hasCustomShape)
        #expect(mismatchedScale.image == nil)

        // 4) 显式 scale_pct=100 的 1× 大光标（48×48）保持精确 1× 尺寸，不被旧启发式缩半；56×80 @ 200 保持 28×40 pt
        let oneX48 = SessionService.CursorShape(
            visible: true,
            hasCustomShape: true,
            shapeID: 43,
            width: 48,
            height: 48,
            hotspotX: 10,
            hotspotY: 12,
            scalePct: 100,
            image: first.image
        )
        #expect(TouchInputUIView.cursorSpriteMetrics(for: oneX48).size == CGSize(width: 48, height: 48))

        let arrow2x = SessionService.CursorShape(
            visible: true,
            hasCustomShape: true,
            shapeID: 44,
            width: 56,
            height: 80,
            hotspotX: 8,
            hotspotY: 8,
            scalePct: 200,
            image: first.image
        )
        #expect(TouchInputUIView.cursorSpriteMetrics(for: arrow2x).size == CGSize(width: 28, height: 40))

        // 5) 旧版被控端未上报 scale_pct（0）时保持向后兼容启发式缩放
        let legacyRetinaShape = SessionService.CursorShape(
            visible: true,
            hasCustomShape: true,
            shapeID: 42,
            width: 64,
            height: 64,
            hotspotX: 8,
            hotspotY: 16,
            image: first.image
        )
        let metrics = TouchInputUIView.cursorSpriteMetrics(for: legacyRetinaShape)
        #expect(metrics.size == CGSize(width: 32, height: 32))
        #expect(abs(metrics.anchor.x - 8.5 / 64.0) < 0.001)
        #expect(abs(metrics.anchor.y - 16.5 / 64.0) < 0.001)
    }

    @Test("Route C 四阶传输通道徽标（UDP LAN / UDP P2P / TCP P2P / TCP Relay）与热切换对齐")
    @MainActor
    func routeCTransportBadgesAndLivePathSwitch() {
        #expect(SessionService.formatTransportBadge("tcp_p2p") == "TCP P2P")
        #expect(SessionService.formatTransportBadge("TCP P2P", forSecurityShield: true) == "TCP P2P")
        #expect(SessionService.isDirectTransport("TCP P2P"))
        #expect(SessionService.isDirectTransport("UDP P2P"))
        #expect(SessionService.isDirectTransport("UDP LAN"))

        #expect(SessionService.formatTransportBadge("TCP Relay") == "TCP Relay")
        #expect(SessionService.formatTransportBadge("TCP Relay", forSecurityShield: true) == "mTLS Relay")
        #expect(SessionService.formatTransportBadge("Relay", forSecurityShield: true) == "mTLS Relay")
        #expect(!SessionService.isDirectTransport("TCP Relay"))
        #expect(!SessionService.isDirectTransport(nil))

        let session = SessionService.shared
        defer { session.close() }

        // Relay-first 首包建立时 HUD 尚未推送，回退展示 Negotiated 的 TCP Relay
        session.applyUpdate([
            "kind": "negotiated",
            "data": [
                "width": 1920,
                "height": 1200,
                "fps": 60,
                "backend": "videotoolbox+metal",
                "transport": "TCP Relay",
                "mtls_active": true,
            ],
        ])
        #expect(session.activeTransport == "TCP Relay")
        #expect(SessionHUD.resolvedTransportLabel(from: nil, fallbackTransport: session.activeTransport) == "TCP Relay")

        // SwitchableTransport 无损升迁至 Tier 2b TCP P2P 后立即切换为直连标识
        session.applyUpdate([
            "kind": "negotiated",
            "data": [
                "width": 1920,
                "height": 1200,
                "fps": 60,
                "backend": "videotoolbox+metal",
                "transport": "TCP P2P",
                "mtls_active": true,
            ],
        ])
        #expect(session.activeTransport == "TCP P2P")
        #expect(SessionService.isDirectTransport(session.activeTransport))
        #expect(SessionHUD.resolvedTransportLabel(
            from: ["transport": "UDP P2P"],
            fallbackTransport: session.activeTransport
        ) == "UDP P2P")
    }

    @Test("切网重连 3 秒防抖、断网跳过重连与 Fake-IP TUN 路由接口指纹过滤")
    func networkReconnectCooldownAndFakeIpTunInterfaceFilter() {
        var lastTrigger: TimeInterval? = nil

        // 1) online -> offline 绝不触发且不污染冷却时间戳
        #expect(!NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: false,
            lastTrigger: &lastTrigger,
            now: 10.0
        ))
        #expect(lastTrigger == nil)

        // 2) 首次 online -> online 放行
        #expect(NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: true,
            lastTrigger: &lastTrigger,
            now: 10.5
        ))
        #expect(lastTrigger == 10.5)

        // 3) 3 秒冷却窗口内的连续 online -> online 抖动合并抑制
        #expect(!NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: true,
            lastTrigger: &lastTrigger,
            now: 12.0
        ))
        #expect(!NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: true,
            lastTrigger: &lastTrigger,
            now: 13.499
        ))

        // 4) 满 3 秒冷却窗口后正常放行
        #expect(NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: true,
            lastTrigger: &lastTrigger,
            now: 13.5
        ))
        #expect(lastTrigger == 13.5)

        // 5) 冷却期内先断网，再真实 offline -> online 恢复（仅间隔 0.4s）立即绕过冷却放行
        #expect(!NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: true,
            hasConnectivity: false,
            lastTrigger: &lastTrigger,
            now: 13.7
        ))
        #expect(NetworkMonitorService.shouldTriggerNetworkReconnect(
            hadConnectivity: false,
            hasConnectivity: true,
            lastTrigger: &lastTrigger,
            now: 13.9
        ))
        #expect(lastTrigger == 13.9)

        // 6) Fake-IP TUN（utun* 198.18.0.1）与蜂窝（pdp_ip*）纳入路由指纹，排除回环/链路本地/AWDL
        #expect(RuntimeService.isMonitoredRouteInterface(name: "en0", address: "192.168.1.20"))
        #expect(RuntimeService.isMonitoredRouteInterface(name: "pdp_ip0", address: "10.120.4.8"))
        #expect(RuntimeService.isMonitoredRouteInterface(name: "utun4", address: "198.18.0.1"))
        #expect(RuntimeService.isMonitoredRouteInterface(name: "ipsec0", address: "fd00::2"))
        #expect(!RuntimeService.isMonitoredRouteInterface(name: "lo0", address: "127.0.0.1"))
        #expect(!RuntimeService.isMonitoredRouteInterface(name: "en0", address: "169.254.10.2"))
        #expect(!RuntimeService.isMonitoredRouteInterface(name: "en0", address: "fe80::1234"))
        #expect(!RuntimeService.isMonitoredRouteInterface(name: "awdl0", address: "10.0.0.2"))
    }

    @Test("SIGPIPE 进程级防护：向对端已关闭的无 SO_NOSIGPIPE TCP 套接字写入返回 EPIPE 而不闪退")
    func sigpipeGuardPreventsBrokenSocketTermination() throws {
        #expect(CoreClient.installProcessSignalGuards())

        var fds: [Int32] = [-1, -1]
        let rc = Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
        #expect(rc == 0)
        defer {
            if fds[0] >= 0 { _ = Darwin.close(fds[0]) }
            if fds[1] >= 0 { _ = Darwin.close(fds[1]) }
        }

        // 显式关闭 SO_NOSIGPIPE 模拟底层 socket2 原始流套接字对端断开场景
        var zero: Int32 = 0
        _ = Darwin.setsockopt(fds[0], SOL_SOCKET, SO_NOSIGPIPE, &zero, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.close(fds[1])
        fds[1] = -1

        var byte: UInt8 = 0x42
        let written = Darwin.write(fds[0], &byte, 1)
        #expect(written == -1)
        #expect(Darwin.errno == EPIPE)
    }

    @Test("控制端调试日志开关同步、单行规范化、滚动轮转、行边界尾部读取与清理")
    @MainActor
    func debugLogStoreRotationTailAndClear() throws {
        let originalPref = PrefsStore.shared.debugLogEnabled
        defer { DebugLogStore.shared.setEnabled(originalPref) }

        DebugLogStore.shared.setEnabled(true)
        #expect(PrefsStore.shared.debugLogEnabled)
        DebugLogStore.shared.setEnabled(false)
        #expect(!PrefsStore.shared.debugLogEnabled)

        #expect(DebugLogStore.sanitizeSingleLine("a\r\nb\nc\rd") == "a b c d")
        #expect(DebugLogStore.utcTimestampNow().hasSuffix("Z"))
        #expect(DebugLogStore.formattedByteSize(0) == "暂无日志")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-debug-log-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent(DebugLogStore.clientLogFileName, isDirectory: false)
        DebugLogStore.appendLineWithRotation("2026-12-02T07:00:00.000Z [EVT CLIENT] line-1-alpha", to: logURL, maxBytes: 90)
        DebugLogStore.appendLineWithRotation("2026-12-02T07:00:01.000Z [1S CLIENT] line-2-beta-overflow", to: logURL, maxBytes: 90)
        DebugLogStore.appendLineWithRotation("2026-12-02T07:00:02.000Z [1S CLIENT] line-3-gamma", to: logURL, maxBytes: 90)

        let files = DebugLogStore.existingLogFileURLs(in: tempDir)
        #expect(files.count == 2)
        #expect(DebugLogStore.totalLogBytes(in: tempDir) > 0)

        // 限制 maxBytes 截断时自动按首个换行对齐，不返回半截残行
        let fullText = DebugLogStore.readTailText(from: logURL, maxBytes: 4096)
        #expect(fullText.contains("line-3-gamma"))

        DebugLogStore.clearLogs(in: tempDir)
        #expect(DebugLogStore.existingLogFileURLs(in: tempDir).isEmpty)
        #expect(DebugLogStore.totalLogBytes(in: tempDir) == 0)
    }
}
