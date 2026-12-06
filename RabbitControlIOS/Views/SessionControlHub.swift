import SwiftUI
import UIKit

/// 控制中心导航目标：分类二级页与会话内远程工具。
enum SessionControlRoute: Hashable {
    case quality
    case displays
    case input
    case clipboard
    case audio
    case security
    case connection
    case layout
    case diagnostics
    case files
    case terminal
    case portMapping
    case keyboard
    case debugLog

    init?(quickTool: DeviceDetailView.QuickTool?) {
        switch quickTool {
        case .files: self = .files
        case .terminal: self = .terminal
        case .portMapping: self = .portMapping
        case .hub, nil: return nil
        }
    }

    var identifier: String {
        switch self {
        case .quality: "quality"
        case .displays: "displays"
        case .input: "input"
        case .clipboard: "clipboard"
        case .audio: "audio"
        case .security: "security"
        case .connection: "connection"
        case .layout: "layout"
        case .diagnostics: "diagnostics"
        case .files: "files"
        case .terminal: "terminal"
        case .portMapping: "portMapping"
        case .keyboard: "keyboard"
        case .debugLog: "debugLog"
        }
    }

    /// 会话内远程工具（iPad 检查器中切换为独立标签页）。
    var isTool: Bool {
        switch self {
        case .files, .terminal, .portMapping, .keyboard: true
        default: false
        }
    }
}

/// 打开控制中心的请求；`token` 递增保证重复请求同一页面也能再次导航。
struct SessionControlRequest: Equatable {
    var route: SessionControlRoute?
    var token = 0
}

/// 会话控制中心：顶部状态卡 + 快捷开关 + 远程工具 + 按 画面 / 交互 / 会话 / 通用 分组的二级页。
struct SessionControlHub: View {
    var session: SessionService
    var device: Device
    var watchOnly: Bool
    var startedAt: Date = .now
    @Binding var keyboardVisible: Bool
    var request = SessionControlRequest()
    var embeddedInInspector = false
    /// iPad 检查器中选择远程工具时切换到对应标签页。
    var onSelectInspectorTool: ((SessionControlRoute) -> Void)? = nil
    /// 底部面板进入二级页时请求展开到全屏高度。
    var onRequestExpand: (() -> Void)? = nil
    var onSwitchConnectionMode: ((ConnectionMode) -> Void)? = nil
    var onReplayGuide: (() -> Void)? = nil
    var onClose: () -> Void = {}
    var onExit: () -> Void

    @State private var prefs = PrefsStore.shared
    @State private var input = InteractionPrefs.shared
    @State private var navPath: [SessionControlRoute] = []
    @State private var confirmExit = false

    private var effectiveWatchOnly: Bool { watchOnly || session.effectiveWatchOnly }
    private var canControl: Bool { session.isConnected && !effectiveWatchOnly }
    private var interactive: Bool { session.isConnected || AuthService.uiTestingMock }

    var body: some View {
        NavigationStack(path: $navPath) {
            List {
                statusSection
                quickToggleSection
                if !effectiveWatchOnly {
                    toolsSection
                }
                categorySections
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .rcGroupedPage()
            .navigationTitle(effectiveWatchOnly ? "观看设置" : "控制中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(embeddedInInspector ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !embeddedInInspector {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("结束", role: .destructive) { confirmExit = true }
                            .tint(RCColor.danger)
                            .accessibilityLabel("结束远程协助")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成", action: onClose)
                    }
                }
            }
            .navigationDestination(for: SessionControlRoute.self) { route in
                destination(route)
            }
            .confirmationDialog("结束本次远程协助？", isPresented: $confirmExit, titleVisibility: .visible) {
                Button("结束会话", role: .destructive, action: onExit)
            } message: {
                Text(prefs.lockRemoteOnDisconnect ? "结束后将自动锁定「\(device.name)」的屏幕。" : "将断开与「\(device.name)」的连接。")
            }
        }
        .onAppear {
            if canControl, let sid = session.sessionID {
                ToolService.shared.start(sessionID: sid)
            }
            open(request.route)
        }
        .onChange(of: request) { _, newValue in
            open(newValue.route)
        }
        .onChange(of: navPath.count) { oldCount, newCount in
            if newCount > oldCount { onRequestExpand?() }
        }
        .onChange(of: session.toolPermissions) { _, _ in
            if let last = navPath.last, last.isTool, !isAllowed(last) {
                navPath.removeLast()
            }
        }
    }

    private func open(_ route: SessionControlRoute?) {
        guard let route else { return }
        if route.isTool {
            guard !effectiveWatchOnly, isAllowed(route) else { return }
            if let onSelectInspectorTool {
                onSelectInspectorTool(route)
                return
            }
        }
        if navPath.last != route {
            navPath = [route]
        }
    }

    private func isAllowed(_ route: SessionControlRoute) -> Bool {
        switch route {
        case .files: session.toolPermissions.allowFileTransfer
        case .terminal: session.toolPermissions.allowTerminal
        case .portMapping: session.toolPermissions.allowPortMap
        default: true
        }
    }

    // MARK: - 状态卡

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                RCIconTile(icon: device.kind.icon, tint: RCColor.accent, size: 44, filled: true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(device.name)
                            .font(.headline)
                            .foregroundStyle(RCColor.textPrimary)
                            .lineLimit(1)
                        if session.mutuallyAuthenticated == true {
                            securityBadge
                        }
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(stateColor)
                            .frame(width: 7, height: 7)
                        Text(statusLine)
                            .font(.caption)
                            .foregroundStyle(RCColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                if session.isConnected {
                    TimelineView(.periodic(from: startedAt, by: 1)) { clock in
                        Text(Self.elapsedText(from: startedAt, to: clock.date))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(RCColor.textSecondary)
                    }
                    .accessibilityLabel("会话时长")
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hub.status")

            if !statusChips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(statusChips, id: \.text) { chip in
                        RCStatusChip(text: chip.text, tone: chip.tone)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var securityBadge: some View {
        Button {
            navPath = [.security]
        } label: {
            HStack(spacing: 3) {
                RabbitIcon(.security, size: 11)
                Text("已加密")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(RCColor.online)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RCColor.online.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("端到端加密已验证，查看安全详情")
        .accessibilityIdentifier("hub.securityShield")
    }

    private var stateColor: Color {
        if session.isConnected { return RCColor.online }
        if case .ended = session.state { return RCColor.danger }
        return RCColor.warning
    }

    private var statusLine: String {
        guard session.isConnected else {
            return AuthService.uiTestingMock ? "会话预览" : session.state.displayText
        }
        let route = SessionHUD.resolvedTransportLabel(from: session.hud, fallbackTransport: session.activeTransport)
        let signal = SessionSignalSnapshot(hud: session.hud)
        return ["已连接", route == "—" ? nil : route, signal.rttMs == nil ? nil : signal.latencyText]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var statusChips: [(text: String, tone: RCStatusChip.Tone)] {
        var chips: [(String, RCStatusChip.Tone)] = []
        if session.peerWatchOnly {
            chips.append(("对方仅允许观看", .accent))
        } else if effectiveWatchOnly {
            chips.append(("观看模式", .accent))
        }
        if session.hostScreenLocked { chips.append(("远端已锁屏", .warning)) }
        if session.privacyState?.enabled == true { chips.append(("防窥已开启", .positive)) }
        if session.isDragLocked { chips.append(("左键拖拽中", .accent)) }
        return chips.map { (text: $0.0, tone: $0.1) }
    }

    static func elapsedText(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    }

    // MARK: - 快捷开关

    private var quickToggleSection: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 14) {
                if effectiveWatchOnly {
                    audioToggle
                    hudToggle
                    refreshToggle
                    if canSwitchWatchMode { watchToggle }
                } else {
                    QuickToggleTile(
                        title: "触控板",
                        state: input.touchMode == .trackpad ? "已开启" : "直点触控",
                        icon: input.touchMode == .trackpad ? .mouse : .cursor,
                        active: input.touchMode == .trackpad,
                        identifier: "hub.toggle.trackpad"
                    ) {
                        input.touchMode = input.touchMode == .trackpad ? .directTouch : .trackpad
                    }
                    QuickToggleTile(
                        title: "键盘",
                        state: keyboardVisible ? "已显示" : "已隐藏",
                        icon: .keyboard,
                        active: keyboardVisible,
                        enabled: interactive,
                        identifier: "hub.toggle.keyboard"
                    ) {
                        keyboardVisible.toggle()
                    }
                    QuickToggleTile(
                        title: "鼠标工具",
                        state: input.mousePaletteVisible ? "已显示" : "已隐藏",
                        icon: .cursor,
                        active: input.mousePaletteVisible,
                        identifier: "hub.toggle.mousePalette"
                    ) {
                        withAnimation(.snappy(duration: 0.2)) { input.mousePaletteVisible.toggle() }
                    }
                    watchToggle
                    audioToggle
                    QuickToggleTile(
                        title: "剪贴板",
                        state: session.clipboardEnabled ? "同步中" : "未同步",
                        icon: .clipboard,
                        active: session.clipboardEnabled,
                        enabled: canControl,
                        identifier: "hub.toggle.clipboard"
                    ) {
                        session.setClipboardEnabled(!session.clipboardEnabled)
                    }
                    hudToggle
                    refreshToggle
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("快捷开关")
        }
    }

    private var canSwitchWatchMode: Bool { !watchOnly && !session.peerWatchOnly }

    private var watchToggle: some View {
        QuickToggleTile(
            title: "观看模式",
            state: session.localWatchOnly ? "只看不控" : "已关闭",
            icon: .eye,
            active: session.localWatchOnly,
            enabled: session.isConnected,
            identifier: "hub.toggle.watch"
        ) {
            session.setWatchOnly(!session.localWatchOnly)
            ToastCenter.shared.show(session.localWatchOnly ? "已进入观看模式，不再发送键鼠操作" : "已恢复远程控制")
        }
    }

    private var audioToggle: some View {
        QuickToggleTile(
            title: "远端声音",
            state: session.audioMuted ? "已静音" : "播放中",
            icon: .speaker,
            active: !session.audioMuted && session.isConnected,
            enabled: session.isConnected,
            identifier: "hub.toggle.audio"
        ) {
            session.setAudioMuted(!session.audioMuted)
        }
    }

    private var hudToggle: some View {
        QuickToggleTile(
            title: "网络统计",
            state: prefs.showHUD ? "显示中" : "已隐藏",
            icon: .info,
            active: prefs.showHUD,
            identifier: "hub.toggle.hud"
        ) {
            prefs.showHUD.toggle()
        }
    }

    private var refreshToggle: some View {
        QuickToggleTile(
            title: "刷新画面",
            state: "重新同步",
            icon: .restart,
            active: false,
            enabled: session.isConnected,
            identifier: "hub.toggle.refresh"
        ) {
            if session.requestIDR() {
                ToastCenter.shared.show("已请求刷新画面")
            }
        }
    }

    // MARK: - 远程工具

    private var toolsSection: some View {
        Section {
            HStack(alignment: .top, spacing: 4) {
                toolTile(.files, title: "文件传输", icon: .fileTransfer, tint: RCTint.blue)
                toolTile(.terminal, title: "远程终端", icon: .terminal, tint: RCTint.indigo)
                toolTile(.portMapping, title: "端口映射", icon: .portMap, tint: RCTint.teal)
                toolTile(.keyboard, title: "远程键盘", icon: .keyboard, tint: RCTint.purple)
            }
            .padding(.vertical, 6)
        } header: {
            Text("远程工具")
        }
    }

    private func toolTile(_ route: SessionControlRoute, title: String, icon: RabbitIcon.Name, tint: Color) -> some View {
        let allowed = isAllowed(route)
        let enabled = canControl || AuthService.uiTestingMock
        return Button {
            guard allowed else {
                RCErrorCenter.shared.present(CoreClient.resolveUiError(code: RCErrorCodes.toolForbidden))
                return
            }
            if let onSelectInspectorTool {
                onSelectInspectorTool(route)
            } else {
                navPath.append(route)
            }
        } label: {
            VStack(spacing: 6) {
                RCIconTile(icon: icon, tint: allowed ? tint : RCTint.slate, size: 44, filled: allowed)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(allowed ? RCColor.textPrimary : RCColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !allowed {
                    Text("对方已禁用")
                        .font(.caption2)
                        .foregroundStyle(RCColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(title)
        .accessibilityValue(allowed ? "" : "对方已禁用")
        .accessibilityIdentifier(allowed ? "hub.tool.\(route.identifier)" : "hub.toolDisabled.\(route.identifier)")
    }

    // MARK: - 分类二级页

    @ViewBuilder private var categorySections: some View {
        if !effectiveWatchOnly {
            Section("画面") {
                categoryRow(.quality, icon: .display, tint: RCTint.blue, title: "画质与分辨率", value: qualitySummary)
                if session.displaysState != nil {
                    categoryRow(.displays, icon: .computer, tint: RCTint.indigo, title: "显示器", value: displaySummary)
                }
            }
            Section("交互") {
                categoryRow(.input, icon: .mouse, tint: RCTint.purple, title: "操控与输入", value: inputSummary)
                categoryRow(.clipboard, icon: .clipboard, tint: RCTint.teal, title: "剪贴板", value: session.clipboardEnabled ? "同步中" : "未开启")
            }
        }
        Section("会话") {
            categoryRow(.audio, icon: .speaker, tint: RCTint.pink, title: "声音", value: audioSummary)
            categoryRow(.security, icon: .security, tint: RCTint.green, title: "安全与隐私", value: securitySummary)
            if !session.peerWatchOnly {
                categoryRow(.connection, icon: .server, tint: RCTint.orange, title: "连接与网络", value: connectionSummary)
            }
        }
        Section("通用") {
            categoryRow(.layout, icon: .appearance, tint: RCTint.slate, title: "界面与布局", value: "工具条\(input.toolbarDock.label)")
            categoryRow(.diagnostics, icon: .info, tint: RCTint.red, title: "诊断与维护", value: diagnosticsSummary)
            if let onReplayGuide {
                Button(action: onReplayGuide) {
                    RCSettingsLabel(icon: .watchScreen, tint: RCTint.blue, title: "手势操作指南")
                }
                .accessibilityIdentifier("hub.replayGuide")
            }
        }
    }

    private func categoryRow(
        _ route: SessionControlRoute,
        icon: RabbitIcon.Name,
        tint: Color,
        title: String,
        value: String?
    ) -> some View {
        NavigationLink(value: route) {
            RCSettingsLabel(icon: icon, tint: tint, title: title, value: value)
        }
        .accessibilityIdentifier("hub.route.\(route.identifier)")
    }

    private var qualitySummary: String {
        guard let display = session.display else { return prefs.qualityPreset.rawValue }
        return "\(prefs.qualityPreset.rawValue) · \(display.fps) fps"
    }

    private var displaySummary: String? {
        guard let state = session.displaysState, let active = state.activeDisplay else { return nil }
        return state.displays.count > 1 ? "\(active.name) · 共 \(state.displays.count) 屏" : active.name
    }

    private var inputSummary: String {
        input.touchMode == .trackpad
            ? "触控板 · \(String(format: "%.2g", input.pointerSensitivity))×"
            : "直点触控"
    }

    private var audioSummary: String {
        if !session.isConnected { return "—" }
        return session.audioMuted ? "本机静音" : "本机播放"
    }

    private var securitySummary: String {
        if session.privacyState?.enabled == true { return "防窥已开启" }
        if session.mutuallyAuthenticated == true { return "已加密" }
        return session.isConnected ? "未验证" : "—"
    }

    private var connectionSummary: String {
        let route = SessionHUD.resolvedTransportLabel(from: session.hud, fallbackTransport: session.activeTransport)
        return route == "—" ? prefs.connectionMode.shortLabel : "\(prefs.connectionMode.shortLabel) · \(route)"
    }

    private var diagnosticsSummary: String? {
        if let progress = session.remoteUpdateStatus, progress.isInProgress { return "升级中" }
        if DebugLogStore.shared.isEnabled { return "日志记录中" }
        return session.hostInfo.map { "v\($0.version)" }
    }

    @ViewBuilder private func destination(_ route: SessionControlRoute) -> some View {
        switch route {
        case .files, .terminal, .portMapping:
            page(route)
        default:
            // 从工具条菜单直达的二级页也能一键关闭控制中心；文件 / 终端 / 端口保留各自的工具栏按钮。
            page(route)
                .toolbar {
                    if !embeddedInInspector {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成", action: onClose)
                        }
                    }
                }
        }
    }

    @ViewBuilder private func page(_ route: SessionControlRoute) -> some View {
        switch route {
        case .quality:
            SessionQualityPage(session: session)
        case .displays:
            SessionDisplaysPage(session: session)
        case .input:
            SessionInputPage(session: session, keyboardVisible: $keyboardVisible, onReplayGuide: onReplayGuide)
        case .clipboard:
            SessionClipboardPage(session: session)
        case .audio:
            SessionAudioPage(session: session, watchOnly: effectiveWatchOnly)
        case .security:
            SessionSecurityPage(session: session, watchSession: watchOnly)
        case .connection:
            SessionConnectionPage(session: session, onSwitchConnectionMode: onSwitchConnectionMode)
        case .layout:
            SessionLayoutPage(watchOnly: effectiveWatchOnly)
        case .diagnostics:
            SessionDiagnosticsPage(session: session, device: device, watchOnly: effectiveWatchOnly)
        case .files:
            FileTransferView(device: device).modifier(ConnectedTool(session: session))
        case .terminal:
            TerminalView().modifier(ConnectedTool(session: session))
        case .portMapping:
            PortMappingView(device: device).modifier(ConnectedTool(session: session))
        case .keyboard:
            RemoteKeyboard(session: session, deviceKind: device.kind).modifier(ConnectedTool(session: session))
        case .debugLog:
            DebugLogViewerView()
        }
    }

    /// 包含被控端原生刷新率（如 75 或 165 Hz），裁去超出上限的档位。
    static func fpsOptions(display: SessionService.DisplayConfig) -> [Int] {
        let cap = display.maxFps
        return Set([30, 60, 90, 120, 144, display.fps, cap].filter { $0 > 0 && $0 <= cap }).sorted()
    }
}

/// iOS 控制中心风格的快捷开关：圆形图标 + 名称 + 当前状态。
struct QuickToggleTile: View {
    var title: String
    var state: String
    var icon: RabbitIcon.Name
    var active: Bool
    var enabled = true
    var identifier: String
    var action: () -> Void

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        } label: {
            VStack(spacing: 6) {
                RabbitIcon(icon, size: 20)
                    .foregroundStyle(active ? Color.white : RCColor.textPrimary)
                    .frame(width: 48, height: 48)
                    .background(active ? RCColor.accent : RCColor.bgHover, in: Circle())
                VStack(spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RCColor.textPrimary)
                    Text(state)
                        .font(.caption2)
                        .foregroundStyle(active ? RCColor.accent : RCColor.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(state)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}

struct ConnectedTool: ViewModifier {
    var session: SessionService
    func body(content: Content) -> some View {
        if session.isConnected && !session.effectiveWatchOnly {
            content
        } else {
            ContentUnavailableView {
                Label("连接已结束", rabbitIcon: .disconnected)
            } description: {
                Text("请返回会话页重新连接。")
            }
        }
    }
}
