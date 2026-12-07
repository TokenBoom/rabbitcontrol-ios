import SwiftUI
import UIKit

enum ProfileRoute: String, CaseIterable, Identifiable, Hashable {
    case display, control, session, servers, proxy, password, appLock, localDevice, diagnostics, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .display: "画质与显示"
        case .control: "操控方式"
        case .session: "会话与连接"
        case .servers: "服务器管理"
        case .proxy: "网络代理"
        case .password: "修改密码"
        case .appLock: "本地应用锁"
        case .localDevice: "本机设备"
        case .diagnostics: "诊断日志"
        case .about: "关于 RabbitControl"
        }
    }

    var icon: RabbitIcon.Name {
        switch self {
        case .display: .display
        case .control: .mouse
        case .session: .remoteAssist
        case .servers: .server
        case .proxy: .portMap
        case .password: .security
        case .appLock: .lock
        case .localDevice: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        case .diagnostics: .terminalFollow
        case .about: .info
        }
    }

    var tint: Color {
        switch self {
        case .display, .localDevice: RCTint.blue
        case .control: RCTint.purple
        case .session: RCTint.teal
        case .servers: RCTint.green
        case .proxy: RCTint.orange
        case .password: RCTint.indigo
        case .appLock: RCTint.red
        case .diagnostics, .about: RCTint.slate
        }
    }

    var accessibilityID: String {
        switch self {
        case .display: "profile.设置"
        case .control: "profile.操控方式"
        case .session: "profile.会话与连接"
        case .servers: "profile.服务器设置"
        case .proxy: "profile.网络代理"
        case .password: "profile.修改密码"
        case .appLock: "profile.应用锁"
        case .localDevice: "profile.本机设备"
        case .diagnostics: "profile.诊断日志"
        case .about: "profile.关于"
        }
    }

    func summary(localDeviceName: String) -> (text: String?, tint: Color?) {
        switch self {
        case .display:
            let prefs = PrefsStore.shared
            return ("\(prefs.qualityPreset.rawValue) · \(prefs.preferredCodec.shortLabel)", nil)
        case .control:
            return (InteractionPrefs.shared.touchMode.label, nil)
        case .session:
            let mode = PrefsStore.shared.connectionMode
            return (mode == .auto ? "自动路由" : mode.shortLabel, nil)
        case .servers:
            return (AuthService.shared.currentServerName, nil)
        case .proxy:
            return (ProxyConfigStore.shared.config.summaryText, nil)
        case .password:
            return (nil, nil)
        case .appLock:
            return AppLockStore.shared.isEnabled ? ("已启用", RCColor.online) : ("未启用", nil)
        case .localDevice:
            return (localDeviceName, nil)
        case .diagnostics:
            return DebugLogStore.shared.isEnabled ? ("记录中", RCColor.online) : ("未开启", nil)
        case .about:
            return ("v\(ProfileView.appVersion)", nil)
        }
    }
}

extension AuthService {
    var currentServerName: String {
        if let name = savedServers.first(where: { isCurrentServer($0) })?.name?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if serverTarget.matchesHostPort(.local) { return "本机调试服务" }
        return serverTarget.host.isEmpty ? "未配置" : serverTarget.host
    }
}

struct ProfileRouteDestination: View {
    var route: ProfileRoute

    var body: some View {
        switch route {
        case .display: DisplaySettingsView()
        case .control: ControlSettingsView()
        case .session: SessionSettingsView()
        case .servers: ServerConfigSheet(embedded: true)
        case .proxy: ProxySettingsView(embedded: true)
        case .password: ChangePasswordSheet(embedded: true)
        case .appLock: AppLockSettingsView()
        case .localDevice: LocalDeviceSettingsView()
        case .diagnostics: DebugLogViewerView()
        case .about: AboutDiagnosticsSheet(embedded: true)
        }
    }
}

struct ProfileRouteLabel: View {
    var route: ProfileRoute
    var value: String?
    var valueTint: Color?
    var selected = false

    var body: some View {
        HStack(spacing: 12) {
            if route == .about {
                LoginBrandMark(size: 30)
            } else {
                RCIconTile(icon: route.icon, tint: route.tint)
            }
            Text(route.title)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? RCColor.accent : RCColor.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(selected ? RCColor.accent.opacity(0.85) : (valueTint ?? RCColor.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .contentShape(Rectangle())
    }
}

struct ProfileMenuSections<Row: View>: View {
    @ViewBuilder var row: (ProfileRoute) -> Row
    @State private var input = InteractionPrefs.shared

    var body: some View {
        Section("远控偏好") {
            row(.display)
            row(.control)
            row(.session)
        }
        Section("账号与网络") {
            row(.servers)
            row(.proxy)
            if AuthService.shared.isLoggedIn {
                row(.password)
            }
        }
        Section("安全与通用") {
            row(.appLock)
            Picker(selection: $input.themeMode) {
                ForEach(AppThemeMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            } label: {
                HStack(spacing: 12) {
                    RCIconTile(icon: .appearance, tint: RCTint.pink)
                    Text("外观")
                        .foregroundStyle(RCColor.textPrimary)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("profile.外观主题")
            row(.localDevice)
            row(.diagnostics)
            row(.about)
        }
    }
}

struct ProfileHeroCard: View {
    var compact = false
    var onShowDevices: (() -> Void)?
    var onShowServers: (() -> Void)?

    private var auth: AuthService { .shared }
    private var runtime: RuntimeService { .shared }

    private var displayName: String {
        if let name = auth.session?.displayName.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let prefix = auth.session?.email.split(separator: "@").first, !prefix.isEmpty {
            return String(prefix)
        }
        return "RabbitControl 账户"
    }

    private var initial: String {
        displayName.first.map { String($0).uppercased() } ?? "R"
    }

    private var ownCode: String? {
        guard let id = runtime.deviceID?.replacingOccurrences(of: " ", with: ""), !id.isEmpty else { return nil }
        return id
    }

    private var copyCodeAction: (() -> Void)? {
        guard let code = ownCode else { return nil }
        return {
            UIPasteboard.general.string = code
            ToastCenter.shared.show("已复制本机码")
        }
    }

    private var deviceCounts: (online: Int, total: Int) {
        let list = DeviceListView.controllableDevices(
            accountDevices: auth.devices,
            peers: LANDiscoveryService.shared.peers,
            ownDeviceID: runtime.deviceID
        )
        return (list.filter(\.online).count, list.count)
    }

    private var signal: (text: String, tone: RCStatusChip.Tone) { runtime.signalStatus }

    private var signalError: String? {
        guard !runtime.signalRunning, let err = runtime.lastError, !err.isEmpty else { return nil }
        return err
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 16) {
            identityRow
            chipsRow
            if let signalError {
                Text(signalError)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            statsStrip
        }
        .padding(compact ? 14 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RCBrandBackdrop() }
        .clipShape(RoundedRectangle(cornerRadius: compact ? 18 : 24, style: .continuous))
        .shadow(color: LoginPalette.heroEnd.opacity(0.22), radius: 16, y: 8)
    }

    private var identityRow: some View {
        HStack(spacing: compact ? 12 : 14) {
            Text(initial)
                .font((compact ? Font.title3 : Font.title2).weight(.bold))
                .foregroundStyle(RCColor.accent)
                .frame(width: compact ? 46 : 58, height: compact ? 46 : 58)
                .background(Color.white.opacity(0.95), in: Circle())
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 3)
                        .padding(-4)
                }
                .padding(4)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font((compact ? Font.headline : Font.title3).weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(auth.session?.email ?? "未登录")
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("profile.phone")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var chipsRow: some View {
        HStack(spacing: 8) {
            RCStatusChip(text: signal.text, tone: signal.tone, onBrand: true, pulsing: signal.tone == .warning)
                .fixedSize()
            Button {
                onShowServers?()
            } label: {
                HStack(spacing: 5) {
                    RabbitIcon(auth.serverTarget.useHTTPS ? .security : .server, size: 12)
                    Text(auth.currentServerName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if onShowServers != nil {
                        RabbitIcon(.chevronRight, size: 10)
                            .opacity(0.8)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.18), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(onShowServers == nil)
            .accessibilityLabel("服务器：\(auth.currentServerName)")
            .accessibilityHint(auth.serverTarget.useHTTPS ? "HTTPS 加密连接" : "HTTP 未加密连接")
            .accessibilityIdentifier("profile.hero.server")
        }
    }

    private var statsStrip: some View {
        let counts = deviceCounts
        return HStack(spacing: 0) {
            statCell(
                title: "本机设备码",
                value: ownCode.map { Text(AssistView.display($0)) }
                    ?? Text("\(Text("等待分配").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.72)))"),
                icon: .clipboard,
                accessibilityLabel: ownCode.map { "本机设备码 \(AssistView.display($0))" } ?? "本机设备码等待分配",
                id: "profile.hero.copyCode",
                action: copyCodeAction
            )
            Rectangle()
                .fill(Color.white.opacity(0.2))
                .frame(width: 1)
                .padding(.vertical, 12)
            statCell(
                title: "在线设备",
                value: Text("\(counts.online)\(Text(" / \(counts.total) 台").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.7)))"),
                icon: .chevronRight,
                accessibilityLabel: "账号设备 \(counts.total) 台，\(counts.online) 台在线",
                id: "profile.hero.devices",
                action: onShowDevices
            )
        }
        .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func statCell(
        title: String,
        value: Text,
        icon: RabbitIcon.Name,
        accessibilityLabel: String,
        id: String,
        action: (() -> Void)?
    ) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if action != nil {
                    RabbitIcon(icon, size: 12)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            value
                .font((compact ? Font.headline : Font.title3).weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, compact ? 11 : 14)
        .padding(.vertical, compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(id)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier(id)
        }
    }
}

struct ProfileView: View {
    var onShowDevices: (() -> Void)?

    @State private var showChangePassword = false
    @State private var showServers = false
    @State private var showLogoutConfirm = false
    @State private var lockStore = AppLockStore.shared
    @AppStorage(LocalDeviceName.defaultsKey) private var customDeviceName = ""
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var auth: AuthService { .shared }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    private var localDeviceName: String {
        let custom = LocalDeviceName.sanitize(customDeviceName)
        return custom.isEmpty ? LocalDeviceName.defaultName : custom
    }

    var body: some View {
        List {
            Section {
                header
                    .rcClearRow(EdgeInsets(top: 0, leading: 4, bottom: 10, trailing: 4))
                ProfileHeroCard(
                    compact: verticalSizeClass == .compact,
                    onShowDevices: onShowDevices,
                    onShowServers: { showServers = true }
                )
                .rcClearRow()
            }

            ProfileMenuSections { route in
                routeRow(route)
            }

            Section {
                if auth.isLoggedIn {
                    Button(role: .destructive) {
                        showLogoutConfirm = true
                    } label: {
                        Text("退出登录")
                            .font(.body.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("profile.退出登录")
                }
            } footer: {
                Text("RabbitControl \(Self.appVersion) · Core \(CoreClient.coreVersion)")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
        }
        .listStyle(.insetGrouped)
        .rcGroupedPage()
        .contentMargins(.top, 6, for: .scrollContent)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: ProfileRoute.self) { route in
            ProfileRouteDestination(route: route)
        }
        .navigationDestination(isPresented: $showServers) {
            ProfileRouteDestination(route: .servers)
        }
        .sheet(isPresented: $showChangePassword) { ChangePasswordSheet() }
        .confirmationDialog("退出当前账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { auth.logout() }
            Button("取消", role: .cancel) {}
        } message: { Text("将断开当前会话并清除本机账号信息，不会解绑设备。") }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("我的")
                .font(.largeTitle.bold())
                .foregroundStyle(RCColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if lockStore.isEnabled {
                Button {
                    lockStore.lockNow()
                } label: {
                    HStack(spacing: 5) {
                        RabbitIcon(.lock, size: 15)
                        Text("立即锁定")
                            .font(.subheadline)
                    }
                    .foregroundStyle(RCColor.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(RCColor.bgWindow, in: Capsule())
                    .overlay { Capsule().strokeBorder(RCColor.stroke, lineWidth: 0.5) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.lockNow")
            }
        }
    }

    @ViewBuilder
    private func routeRow(_ route: ProfileRoute) -> some View {
        let summary = route.summary(localDeviceName: localDeviceName)
        if route == .password {
            Button {
                showChangePassword = true
            } label: {
                ProfileRouteLabel(route: route, value: summary.text, valueTint: summary.tint)
            }
            .accessibilityIdentifier(route.accessibilityID)
        } else {
            NavigationLink(value: route) {
                ProfileRouteLabel(route: route, value: summary.text, valueTint: summary.tint)
            }
            .accessibilityIdentifier(route.accessibilityID)
        }
    }
}

/// 版本与构建协议诊断弹层（对齐基线 §9.3 & §12.5 `CoreBuildInfo` 四端一致性核对）。
struct AboutDiagnosticsSheet: View {
    var appVersion: String = ProfileView.appVersion
    var embedded = false
    @Environment(\.dismiss) private var dismiss

    private let buildInfo = CoreClient.buildInfo

    private var diagnosticReportText: String {
        var lines: [String] = [
            "RabbitControl iOS v\(appVersion)",
            "Core Version: \(buildInfo?.coreVersion ?? CoreClient.coreVersion)",
        ]
        if let info = buildInfo {
            lines.append("Git Commit: \(info.gitCommit)")
            lines.append("Build Timestamp: \(info.buildTimestamp)")
            lines.append("ABI Version: \(info.abiVersion)")
            lines.append("Session Protocol: v\(info.sessionProtocolVersion)")
            lines.append("Punch Protocol: v\(info.punchVersion)")
            lines.append("Beacon Protocol: v\(info.beaconVersion)")
        }
        let target = AuthService.shared.serverTarget
        lines.append("Server: \(target.host) (API :\(target.effectiveAPIPort), Signal :\(target.effectiveSignalPort), Relay :\(target.effectiveRelayPort), HTTPS=\(target.useHTTPS))")
        lines.append("Connection Mode: \(PrefsStore.shared.connectionMode.rawValue)")
        lines.append("Proxy: \(ProxyConfigStore.shared.config.summaryText)")
        lines.append("AV1 HW Decode: \(VideoCodec.isHardwareAV1DecodeSupported)")
        lines.append("Debug Log: \(PrefsStore.shared.debugLogEnabled ? "enabled" : "disabled")")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        if embedded {
            diagnosticsList
        } else {
            NavigationStack {
                diagnosticsList
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }
                        }
                    }
            }
        }
    }

    private var diagnosticsList: some View {
        List {
            Section {
                brandHeader
                    .rcClearRow()
            }

            Section("客户端与核心引擎") {
                LabeledContent("iOS 应用版本", value: "v\(appVersion)（构建 \(ProfileView.buildNumber)）")
                LabeledContent("核心库版本 (Core)", value: buildInfo?.coreVersion ?? CoreClient.coreVersion)
                    .monospacedDigit()
                if let info = buildInfo {
                    LabeledContent("核心 Git Commit") {
                        Text(info.gitCommit)
                            .font(.subheadline.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    LabeledContent("核心构建时间", value: info.buildTimestamp)
                        .monospacedDigit()
                }
            }

            if let info = buildInfo {
                Section("跨端协议与 ABI 契约") {
                    LabeledContent("FFI ABI 版本", value: "v\(info.abiVersion)")
                        .monospacedDigit()
                    LabeledContent("会话协议版本 (Session)", value: "v\(info.sessionProtocolVersion)")
                        .monospacedDigit()
                    LabeledContent("打洞协议版本 (Punch)", value: "v\(info.punchVersion)")
                        .monospacedDigit()
                    LabeledContent("局域网信标版本 (Beacon)", value: "v\(info.beaconVersion)")
                        .monospacedDigit()
                }
            }

            Section("硬件媒体与网络能力") {
                capabilityRow("VideoToolbox H.265 硬解", supported: true, detail: "支持")
                capabilityRow(
                    "VideoToolbox AV1 硬解",
                    supported: VideoCodec.isHardwareAV1DecodeSupported,
                    detail: VideoCodec.isHardwareAV1DecodeSupported ? "支持" : "不支持（自动降级）"
                )
                LabeledContent("默认路由模式", value: PrefsStore.shared.connectionMode.shortLabel)
                LabeledContent("出站网络代理", value: ProxyConfigStore.shared.config.summaryText)
                LabeledContent("调试日志输出", value: PrefsStore.shared.debugLogEnabled ? "已开启" : "未开启")
            }

            Section {
                Button {
                    UIPasteboard.general.string = diagnosticReportText
                    ToastCenter.shared.show("已复制完整诊断信息")
                } label: {
                    HStack(spacing: 8) {
                        RabbitIcon(.clipboard, size: 17)
                        Text("复制完整诊断报告")
                    }
                }
                .buttonStyle(LoginPrimaryButtonStyle(enabled: true))
                .accessibilityIdentifier("about.copyDiagnostics")
                .rcClearRow()
            } footer: {
                Text("反馈问题时附上诊断报告，便于核对客户端、内核与服务器的版本一致性。RabbitControl 以 AGPL-3.0 协议开源。")
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
        }
        .rcGroupedPage()
        .navigationTitle("关于 RabbitControl")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var brandHeader: some View {
        VStack(spacing: 12) {
            LoginBrandMark(size: 72)
                .overlay {
                    RoundedRectangle(cornerRadius: 72 * 0.235, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.8), lineWidth: 2)
                }
                .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
            VStack(spacing: 4) {
                Text("RabbitControl")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("随时随地，安全掌控你的每一台电脑")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                RCStatusChip(text: "iOS v\(appVersion)", showsDot: false, onBrand: true)
                RCStatusChip(text: "Core \(buildInfo?.coreVersion ?? CoreClient.coreVersion)", showsDot: false, onBrand: true)
            }
        }
        .padding(.vertical, 26)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background { RCBrandBackdrop() }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func capabilityRow(_ title: String, supported: Bool, detail: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 5) {
                RabbitIcon(supported ? .checkmark : .close, size: 12)
                    .foregroundStyle(supported ? RCColor.online : RCColor.textDisabled)
                Text(detail)
            }
        }
    }
}
