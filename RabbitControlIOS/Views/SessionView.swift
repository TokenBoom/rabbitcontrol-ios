import SwiftUI
import UIKit

struct SessionView: View {
    var device: Device
    var mode: DeviceDetailView.SessionMode
    var directAddr: String?
    var connectionPassword = ""
    /// 从设备详情快捷入口进入时，连上后直接打开的工具。
    var initialTool: DeviceDetailView.QuickTool? = nil
    /// 从纯工具无头模式原地热升级进入桌面时复用现有已连接会话，不断链重连。
    var adoptExistingSession = false
    /// 从独立工具视图短暂打开内嵌桌面时，退出仅暂停视频流并回到工具视图，不断开底层会话。
    var keepSessionOnExit = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var startedAt = Date.now
    @State private var showControlHub = false
    @State private var controlRequest = SessionControlRequest()
    @State private var hubDetent: PresentationDetent = .fraction(0.64)
    @State private var confirmExit = false
    @State private var openedAttempt: Int?
    @State private var attempt = 0
    @State private var connectionError: String?
    @State private var connectionUiError: RCUiError?
    @State private var retryPassword = ""
    @State private var session = SessionService.shared
    @State private var prefs = PrefsStore.shared
    @State private var netMonitor = NetworkMonitorService.shared
    @State private var keyboardBarExpanded = InteractionPrefs.shared.keyboardBarVisible
    @State private var keyboardTyping = false
    @State private var zoomPan = ZoomPanState()
    @State private var inputPrefs = InteractionPrefs.shared
    @State private var showGuide = false
    @State private var openedTool = false
    @State private var controlsCollapsed = false
    /// 由四指轻点 / ⌃⌥⌘C 收起时不再提示手势（用户已经知道怎么呼出）。
    @State private var collapsedByGesture = false
    @State private var wasConnected = false

    // 自动指数退避重连（对齐基线 §4.3 `AutoReconnectTask` 8 次上限）
    static let maxAutoReconnectAttempts = 8
    private static let backoffScheduleSec: [Double] = [0.6, 1.2, 2.4, 4.0, 6.0, 8.0, 10.0, 12.0]
    @State private var autoReconnectAttempt = 0
    @State private var isAutoReconnecting = false
    @State private var autoReconnectReason: String?
    @State private var autoReconnectTask: Task<Void, Never>?
    @State private var nextRetryAt: Date?
    @State private var viewportSize = CGSize.zero
    @State private var stageSize = CGSize.zero

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalClass
    @Environment(\.verticalSizeClass) private var verticalClass

    private var watchMode: Bool { mode == .watch || session.effectiveWatchOnly }

    /// 已连接或 UI 测试 mock 预览：显示键鼠、画质等交互控件。
    private var interactive: Bool { session.isConnected || AuthService.uiTestingMock }

    /// 竖屏视口且（选了分屏或智能模式下处于触控板模式）时启用上下分屏；iPad 横屏绝不误触发。
    private var splitLayout: Bool {
        session.isConnected && RCLayout.shouldUseSessionSplitTrackpad(
            portraitLayout: inputPrefs.portraitLayout,
            touchMode: inputPrefs.touchMode,
            watchOnly: watchMode,
            verticalSizeClass: verticalClass,
            viewportSize: viewportSize
        )
    }

    private var controlPresentation: SessionControlPresentation {
        RCLayout.sessionControlPresentation(
            horizontalSizeClass: horizontalClass,
            verticalSizeClass: verticalClass,
            viewportSize: viewportSize
        )
    }

    private var inspectorWidth: CGFloat {
        min(376, max(324, round(viewportSize.width * 0.33)))
    }

    private var showsInspector: Bool { showControlHub && controlPresentation == .inspector }
    private var showsDrawer: Bool { showControlHub && controlPresentation == .drawer }

    private var controlSheetBinding: Binding<Bool> {
        Binding(
            get: { showControlHub && controlPresentation == .sheet },
            set: { presented in
                // 旋转切换到抽屉 / 检查器时面板会被系统收起，此时保留打开状态交给新的呈现形态。
                if !presented && controlPresentation != .sheet { return }
                showControlHub = presented
            }
        )
    }

    private var failure: String? {
        if case .ended(let reason) = session.state { return reason }
        return connectionError
    }

    private var targetSubtitle: String {
        directAddr ?? device.displayID
    }

    private var isCoreReconnectingOrSwitching: Bool {
        switch session.state {
        case .reconnecting, .switching: true
        default: false
        }
    }

    private var showsKeyboardBar: Bool {
        keyboardBarExpanded && interactive && !watchMode
    }

    private var showsMousePalette: Bool {
        inputPrefs.mousePaletteVisible && interactive && !watchMode
    }

    /// 分屏触控板占用的底部高度：鼠标工具条只在上方画面区域内居中与拖动。
    private var paletteBottomInset: CGFloat {
        splitLayout ? SessionSplitTrackpadDeck.height : 0
    }

    var body: some View {
        HStack(spacing: 0) {
            stage

            if showsInspector {
                SessionInspectorPanel(
                    session: session,
                    device: device,
                    watchOnly: mode == .watch,
                    startedAt: startedAt,
                    keyboardVisible: keyboardVisibleBinding,
                    request: controlRequest,
                    onSwitchConnectionMode: connectionModeHandler,
                    onReplayGuide: replayGuideHandler,
                    onClosePanel: closeControlCenter,
                    onExitSession: endSessionAndDismiss
                )
                .frame(width: inspectorWidth)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 0.5)
                        .ignoresSafeArea()
                }
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.22), value: showsInspector)
        .overlay {
            if showsDrawer {
                controlDrawer
            }
        }
        .animation(.snappy(duration: 0.26), value: showsDrawer)
        .onGeometryChange(for: CGSize.self) { geo in
            geo.size
        } action: { newSize in
            viewportSize = newSize
        }
        .environment(\.sessionViewportSize, viewportSize)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .overlay {
            if showGuide {
                SessionGestureGuide {
                    inputPrefs.hasSeenGestureGuide = true
                    withAnimation(.easeOut(duration: 0.2)) { showGuide = false }
                }
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            SessionOrientationLock.apply(inputPrefs.orientation)
            if !inputPrefs.hasSeenGestureGuide, !watchMode, !AuthService.uiTestingMock { showGuide = true }
            if adoptExistingSession && session.isConnected {
                wasConnected = true
                openedAttempt = attempt
                session.upgradeToDesktop()
            }
        }
        .onDisappear {
            autoReconnectTask?.cancel()
            autoReconnectTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
            SessionOrientationLock.restore()
        }
        .onChange(of: session.isConnected) {
            if session.isConnected {
                wasConnected = true
                cancelAutoReconnect()
                if !watchMode, let sid = session.sessionID {
                    ToolService.shared.start(sessionID: sid)
                }
                if let tool = initialTool, openedTool == false {
                    openedTool = true
                    openControlCenter(at: SessionControlRoute(quickTool: tool))
                }
                TargetHistory.shared.recordConnect(directAddr ?? device.id.replacingOccurrences(of: " ", with: ""))
            } else {
                // 连接中 / 断开状态下保证退出入口可见
                controlsCollapsed = false
            }
        }
        .onChange(of: controlsCollapsed) { _, collapsed in
            defer { collapsedByGesture = false }
            if collapsed, !collapsedByGesture, inputPrefs.toolbarHideWhenCollapsed, !UIAccessibility.isVoiceOverRunning {
                ToastCenter.shared.show("工具条已隐藏，四指轻点画面可重新显示", durationSeconds: 3.2)
            }
        }
        .onChange(of: session.state) { _, newState in
            evaluateAutoReconnect(for: newState)
        }
        .onChange(of: netMonitor.networkEpoch) {
            if isAutoReconnecting {
                expediteAutoReconnect()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                UIApplication.shared.isIdleTimerDisabled = true
                SessionOrientationLock.apply(inputPrefs.orientation)
                if session.isConnected {
                    session.requestIDR()
                    session.resumeAudioIfNeeded()
                } else if shouldRecoverOnForeground {
                    expediteAutoReconnect()
                }
            } else {
                session.releasePressedInput()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        .onChange(of: inputPrefs.orientation) { SessionOrientationLock.apply(inputPrefs.orientation) }
        .onChange(of: keyboardBarExpanded) { InteractionPrefs.shared.keyboardBarVisible = keyboardBarExpanded }
        .onChange(of: watchMode) { _, watching in
            if watching { setKeyboard(visible: false, typing: false) }
        }
        .task(id: attempt) {
            guard openedAttempt != attempt else { return }
            openedAttempt = attempt
            if adoptExistingSession && attempt == 0 && session.isConnected {
                session.upgradeToDesktop()
                return
            }
            await openSession()
        }
        .confirmationDialog("结束本次远程协助？", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("结束会话", role: .destructive, action: endSessionAndDismiss)
            Button("取消", role: .cancel) {}
        } message: {
            Text(prefs.lockRemoteOnDisconnect && !session.effectiveWatchOnly ? "结束后将自动锁定「\(device.name)」的屏幕。" : "将断开与「\(device.name)」的连接。")
        }
        .sheet(isPresented: controlSheetBinding) {
            SessionControlHub(
                session: session,
                device: device,
                watchOnly: mode == .watch,
                startedAt: startedAt,
                keyboardVisible: keyboardVisibleBinding,
                request: controlRequest,
                onRequestExpand: { hubDetent = .large },
                onSwitchConnectionMode: connectionModeHandler,
                onReplayGuide: replayGuideHandler,
                onClose: closeControlCenter,
                onExit: endSessionAndDismiss
            )
            .presentationDetents([.fraction(0.64), .large], selection: $hubDetent)
            .presentationDragIndicator(.visible)
            .environment(\.sessionViewportSize, viewportSize)
        }
    }

    // MARK: - 舞台与悬浮控件

    private var stage: some View {
        ZStack {
            RCColor.stageBg.ignoresSafeArea()
            if session.isConnected {
                connectedStage
            } else if AuthService.uiTestingMock {
                SessionMockPreviewStage(
                    deviceName: device.name,
                    watchMode: watchMode,
                    touchModeLabel: inputPrefs.touchMode.label
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    // 与真实会话共用同一触控层（未连接时不发送任何输入），界面回归可覆盖四指轻点等舞台手势
                    TouchInputView(
                        session: session,
                        zoomPan: zoomPan,
                        watchOnly: watchMode,
                        onToggleControls: toggleControls
                    )
                    .ignoresSafeArea()
                }
            } else if isAutoReconnecting || isCoreReconnectingOrSwitching {
                reconnectingCard
            } else if let failure {
                disconnectedCard(reason: failure)
            } else {
                SessionConnectingCard(
                    deviceName: device.name,
                    subtitle: "\(targetSubtitle) · \(watchMode ? "仅查看" : "远程控制")",
                    isDirectAddress: directAddr != nil,
                    state: session.state,
                    onCancel: {
                        cancelAutoReconnect()
                        dismiss()
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { geo in
            geo.size
        } action: { newSize in
            stageSize = newSize
        }
        .overlay(alignment: inputPrefs.mousePaletteLeading ? .leading : .trailing) {
            if showsMousePalette {
                FloatingMousePalette(session: session, availableHeight: stageSize.height - paletteBottomInset)
                    .safeAreaPadding(inputPrefs.mousePaletteLeading ? .leading : .trailing, 10)
                    .padding(.bottom, paletteBottomInset)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: showsMousePalette)
        .animation(.spring(duration: 0.3), value: inputPrefs.mousePaletteLeading)
        .overlay(alignment: .bottom) {
            if showsKeyboardBar && !splitLayout {
                keyboardBar
                    .safeAreaPadding(.bottom, verticalClass == .compact ? 4 : 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.22), value: showsKeyboardBar)
        .overlay(alignment: .top) {
            if !showsDrawer {
                topChrome
            }
        }
    }

    private var keyboardBar: some View {
        SessionKeyboardBar(
            session: session,
            typing: $keyboardTyping,
            stageWidth: stageSize.width,
            deviceKind: device.kind,
            onClose: { setKeyboard(visible: false, typing: false) }
        )
    }

    @ViewBuilder
    private var connectedStage: some View {
        if splitLayout {
            VStack(spacing: 0) {
                RemoteVideoView(
                    session: session,
                    watchOnly: watchMode,
                    zoomPan: zoomPan,
                    inputEnabled: false,
                    previewDeviceID: directAddr == nil ? device.id : nil,
                    onToggleControls: toggleControls
                )
                .layoutPriority(1)

                SessionSplitTrackpadDeck(
                    session: session,
                    zoomPan: zoomPan,
                    watchOnly: watchMode,
                    onToggleControls: toggleControls
                )

                if showsKeyboardBar {
                    keyboardBar
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(SessionChrome.deck)
                }
            }
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
        } else {
            RemoteVideoView(
                session: session,
                watchOnly: watchMode,
                zoomPan: zoomPan,
                previewDeviceID: directAddr == nil ? device.id : nil,
                onToggleControls: toggleControls
            )
            .ignoresSafeArea()
        }
    }

    private var topChrome: some View {
        let dock = inputPrefs.toolbarDock
        let wide = stageSize.width >= 600 && !dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: dock.horizontalAlignment, spacing: 6) {
            SessionToolbar(
                session: session,
                deviceKind: device.kind,
                watchMode: watchMode,
                interactive: interactive,
                zoomPan: zoomPan,
                controlCenterActive: showControlHub && controlPresentation != .sheet,
                keyboardVisible: keyboardBarExpanded,
                collapsed: $controlsCollapsed,
                onExit: requestExit,
                onToggleKeyboard: toggleKeyboard,
                onShowKeyBarOnly: { setKeyboard(visible: true, typing: false) },
                onToggleControlCenter: toggleControlCenter,
                onOpenRoute: { openControlCenter(at: $0) }
            )
            if prefs.showHUD && session.isConnected && !controlsCollapsed {
                SessionHUD(
                    startedAt: startedAt,
                    hud: session.hud,
                    codec: session.activeCodec,
                    fallbackTransport: session.activeTransport,
                    inline: wide
                )
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: dock.alignment)
        .animation(.spring(duration: 0.3), value: dock)
        .animation(.snappy(duration: 0.2), value: prefs.showHUD)
        .safeAreaPadding(.top, verticalClass == .compact ? 6 : 8)
        .safeAreaPadding(.horizontal, wide ? 14 : 12)
    }

    /// iPhone 横屏右侧抽屉：底板延伸到屏幕边缘（含刘海与 Home 条区域），内容按安全区内缩。
    private var controlDrawer: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.32)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: closeControlCenter)
                    .accessibilityLabel("关闭控制中心")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)

                SessionInspectorPanel(
                    session: session,
                    device: device,
                    watchOnly: mode == .watch,
                    startedAt: startedAt,
                    keyboardVisible: keyboardVisibleBinding,
                    request: controlRequest,
                    onSwitchConnectionMode: connectionModeHandler,
                    onReplayGuide: replayGuideHandler,
                    onClosePanel: closeControlCenter,
                    onExitSession: endSessionAndDismiss
                )
                .padding(.top, insets.top)
                .padding(.bottom, insets.bottom)
                .padding(.trailing, insets.trailing)
                .frame(width: RCLayout.sessionDrawerWidth(viewportWidth: proxy.size.width) + insets.trailing)
                .frame(maxHeight: .infinity)
                .background(RCColor.bgPage)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 24, x: -6)
                .transition(.move(edge: .trailing))
            }
            .frame(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom)
            .offset(x: -insets.leading, y: -insets.top)
        }
    }

    // MARK: - 控制中心、键盘与退出

    private var keyboardVisibleBinding: Binding<Bool> {
        Binding(
            get: { keyboardBarExpanded },
            set: { setKeyboard(visible: $0, typing: false) }
        )
    }

    private var connectionModeHandler: ((ConnectionMode) -> Void)? {
        directAddr == nil ? { switchConnectionModeAndReconnect($0) } : nil
    }

    private var replayGuideHandler: (() -> Void)? {
        guard !watchMode else { return nil }
        return {
            closeControlCenter()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                withAnimation(.easeOut(duration: 0.2)) { showGuide = true }
            }
        }
    }

    private func requestExit() {
        if keepSessionOnExit {
            showControlHub = false
            cancelAutoReconnect()
            if session.isConnected {
                session.setMediaPaused(true)
            }
            dismiss()
            return
        }
        if session.isConnected {
            confirmExit = true
        } else {
            cancelAutoReconnect()
            dismiss()
        }
    }

    private func endSessionAndDismiss() {
        showControlHub = false
        cancelAutoReconnect()
        if keepSessionOnExit {
            if session.isConnected {
                session.setMediaPaused(true)
            }
        } else {
            session.endUserSession()
        }
        dismiss()
    }

    private func toggleKeyboard() {
        if keyboardBarExpanded {
            setKeyboard(visible: false, typing: false)
        } else {
            setKeyboard(visible: true, typing: true)
        }
    }

    private func setKeyboard(visible: Bool, typing: Bool) {
        if !visible || !typing {
            keyboardTyping = false
        }
        withAnimation(.snappy(duration: 0.22)) { keyboardBarExpanded = visible }
        if visible && typing {
            keyboardTyping = true
        }
    }

    /// 四指轻点画面或外接键盘 ⌃⌥⌘C：显示 / 收起顶部工具条。
    private func toggleControls() {
        collapsedByGesture = true
        withAnimation(.snappy(duration: 0.2)) { controlsCollapsed.toggle() }
    }

    private func toggleControlCenter() {
        if showControlHub {
            closeControlCenter()
        } else {
            openControlCenter(at: nil)
        }
    }

    private func openControlCenter(at route: SessionControlRoute?) {
        session.releasePressedInput()
        keyboardTyping = false
        controlRequest = SessionControlRequest(route: route, token: controlRequest.token + 1)
        if !showControlHub {
            hubDetent = route == nil ? .fraction(0.64) : .large
        } else if route != nil {
            hubDetent = .large
        }
        withAnimation(.snappy(duration: 0.24)) { showControlHub = true }
    }

    private func closeControlCenter() {
        withAnimation(.snappy(duration: 0.24)) { showControlHub = false }
    }

    // MARK: - 自动重连与连接模式热切（§4.2 / §4.3）

    private func evaluateAutoReconnect(for newState: SessionState) {
        guard !AuthService.uiTestingMock else { return }
        switch newState {
        case .switching(let reason):
            scheduleAutoReconnect(reason: reason, immediateDelaySec: 0.8)
        case .ended(let reason):
            if wasConnected && session.endedRecoverable && autoReconnectAttempt < Self.maxAutoReconnectAttempts {
                scheduleAutoReconnect(reason: reason, immediateDelaySec: nil)
            } else if isAutoReconnecting && autoReconnectAttempt >= Self.maxAutoReconnectAttempts {
                isAutoReconnecting = false
                autoReconnectTask?.cancel()
                autoReconnectTask = nil
            } else if !session.endedRecoverable {
                cancelAutoReconnect()
            }
        default:
            break
        }
    }

    private func scheduleAutoReconnect(reason: String, immediateDelaySec: Double?) {
        autoReconnectTask?.cancel()
        let nextAttempt = min(Self.maxAutoReconnectAttempts, autoReconnectAttempt + 1)
        autoReconnectAttempt = nextAttempt
        autoReconnectReason = reason
        isAutoReconnecting = true
        let delay = immediateDelaySec ?? Self.backoffScheduleSec[min(nextAttempt - 1, Self.backoffScheduleSec.count - 1)]
        nextRetryAt = Date.now.addingTimeInterval(delay)
        autoReconnectTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled, isAutoReconnecting else { return }
            attempt += 1
        }
    }

    private func triggerReconnectNow() {
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        nextRetryAt = nil
        isAutoReconnecting = false
        autoReconnectAttempt = 0
        attempt += 1
    }

    /// 网络恢复或回到前台：立即发起下一次自动重连并重置退避预算，
    /// 但保持自动重连态，本次失败（如信令仍在重建）后继续按退避重试。
    private func expediteAutoReconnect() {
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        nextRetryAt = nil
        autoReconnectAttempt = 0
        isAutoReconnecting = true
        attempt += 1
    }

    /// 回到前台时仅对可恢复的断开自动重连；被接管、目标被控、鉴权或权限类断开不得静默重连（防抢占风暴）。
    private var shouldRecoverOnForeground: Bool {
        guard wasConnected, !AuthService.uiTestingMock, failure != nil else { return false }
        if case .ended = session.state {
            return session.endedRecoverable
        }
        if let connectionUiError {
            return !RCUiErrorCodec.isNonAutoReconnectError(connectionUiError)
        }
        return false
    }

    /// 用户手动停止重连：关闭会话后保留最近的断开原因，展示断开卡片（可返回或重新连接）。
    private func stopAutoReconnect() {
        var reason = failure ?? autoReconnectReason
        if reason == nil {
            switch session.state {
            case .reconnecting(_, _, let detail): reason = detail
            case .switching(let detail): reason = detail
            default: break
            }
        }
        let lastUiError = session.endedUiError ?? connectionUiError
        cancelAutoReconnect()
        session.close()
        connectionUiError = lastUiError
        connectionError = reason ?? "已停止自动重连。"
    }

    private func cancelAutoReconnect() {
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        nextRetryAt = nil
        isAutoReconnecting = false
        autoReconnectAttempt = 0
        autoReconnectReason = nil
    }

    private func switchConnectionModeAndReconnect(_ newMode: ConnectionMode) {
        guard newMode.isSupportedByCore else { return }
        showControlHub = false
        prefs.connectionMode = newMode
        cancelAutoReconnect()
        session.close()
        ToastCenter.shared.show("已切换至\(newMode.shortLabel)模式，正在重建连接…")
        attempt += 1
    }

    // MARK: - 连接中 / 自动重连 / 断开常驻状态卡

    static func connectionProgressStep(for state: SessionState) -> Int {
        switch state {
        case .idle:
            return 1
        case .connecting(let phase):
            switch phase {
            case "endpoint_creating": return 1
            case "connecting": return 2
            case "awaiting_welcome": return 3
            case "first_frame_pending": return 4
            default: return 2
            }
        case .reconnecting, .switching:
            return 3
        case .negotiated:
            return 4
        case .ended:
            return 0
        }
    }

    private var reconnectingCard: some View {
        let currentAttempt: Int
        let maxAttempts: Int
        let detailText: String
        switch session.state {
        case .reconnecting(let att, let maxAtt, let reason):
            currentAttempt = att
            maxAttempts = maxAtt
            detailText = reason
        case .switching(let reason):
            currentAttempt = max(1, autoReconnectAttempt)
            maxAttempts = Self.maxAutoReconnectAttempts
            detailText = reason
        default:
            currentAttempt = max(1, autoReconnectAttempt)
            maxAttempts = Self.maxAutoReconnectAttempts
            detailText = autoReconnectReason ?? "网络波动，正在尝试恢复连接…"
        }
        return SessionReconnectingCard(
            attempt: currentAttempt,
            maxAttempts: maxAttempts,
            detail: detailText,
            nextRetryAt: isAutoReconnecting ? nextRetryAt : nil,
            connectionMode: directAddr == nil ? prefs.connectionMode : nil,
            onSelectMode: switchConnectionModeAndReconnect,
            onStop: stopAutoReconnect,
            onRetryNow: triggerReconnectNow
        )
    }

    private func disconnectedCard(reason: String) -> some View {
        let preempted = session.wasPreempted
            || session.endedUiError?.code == RCErrorCodes.sessionPreempted
            || connectionUiError?.code == RCErrorCodes.sessionPreempted
        let busy = session.wasBusyControlled
            || session.endedUiError?.code == RCErrorCodes.signalTargetInSession
            || connectionUiError?.code == RCErrorCodes.signalTargetInSession
        return SessionDisconnectedCard(
            title: preempted ? "连接已被接管" : (busy ? "目标设备正在被控制" : "连接已结束"),
            deviceName: device.name,
            reason: reason,
            uiError: session.endedUiError ?? connectionUiError,
            connectionMode: directAddr == nil ? prefs.connectionMode : nil,
            password: $retryPassword,
            onSelectMode: switchConnectionModeAndReconnect,
            onBack: {
                cancelAutoReconnect()
                dismiss()
            },
            onReconnect: triggerReconnectNow
        )
    }

    private func openSession() async {
        guard !AuthService.uiTestingMock else { return }
        session.close()
        startedAt = .now
        connectionError = nil
        connectionUiError = nil
        let password = retryPassword.isEmpty ? connectionPassword : retryPassword
        if let directAddr {
            session.open(connectAddr: directAddr, password: password, watchOnly: mode == .watch)
            return
        }
        let id = device.id.replacingOccurrences(of: " ", with: "")
        let signalReady = id.count == 9 ? await RuntimeService.shared.waitForSignalReady() : false
        guard !Task.isCancelled else { return }
        if id.count == 9, signalReady {
            do {
                let result = try await RuntimeService.connect(
                    targetID: id,
                    password: password,
                    watchOnly: mode == .watch,
                    connectionMode: prefs.connectionMode
                )
                guard !Task.isCancelled else { SessionService.releaseSession(result.sessionID); return }
                session.adopt(sessionID: result.sessionID, watchOnly: mode == .watch, deviceID: device.id)
            } catch {
                if !Task.isCancelled {
                    let uiErr = (error as? AuthService.AuthError)?.uiError
                        ?? RCUiErrorCodec.fromError(error)
                    connectionUiError = uiErr
                    connectionError = uiErr.message
                    if isAutoReconnecting, autoReconnectAttempt < Self.maxAutoReconnectAttempts {
                        if RCUiErrorCodec.isNonAutoReconnectError(uiErr) {
                            cancelAutoReconnect()
                        } else {
                            scheduleAutoReconnect(reason: uiErr.message, immediateDelaySec: nil)
                        }
                    } else {
                        isAutoReconnecting = false
                    }
                }
            }
        } else {
            let uiErr = CoreClient.resolveUiError(code: RCErrorCodes.signalNotStarted)
            connectionUiError = uiErr
            connectionError = uiErr.message
            if isAutoReconnecting, autoReconnectAttempt < Self.maxAutoReconnectAttempts {
                scheduleAutoReconnect(reason: uiErr.message, immediateDelaySec: 1.5)
            } else {
                isAutoReconnecting = false
            }
        }
    }
}

struct SessionHUD: View {
    enum SignalQuality: Equatable {
        case good
        case fair
        case poor
        case unknown

        var color: Color {
            switch self {
            case .good: RCColor.online
            case .fair: RCColor.warning
            case .poor: RCColor.danger
            case .unknown: Color(hex: 0x98989D)
            }
        }
    }

    var startedAt: Date
    /// 没有测量值时显示占位符，不当作零。
    var hud: [String: Any]?
    var codec: VideoCodec? = nil
    var fallbackTransport: String? = nil
    var inline = false

    static func formatBitrate(_ kbps: Double?) -> String {
        guard let kbps else { return "—" }
        if kbps >= 1000 {
            return String(format: "%.1f Mbps", kbps / 1000.0)
        }
        return String(format: "%.0f Kbps", kbps)
    }

    static func formatFrameTime(_ ms: Double?) -> String? {
        guard let ms, ms >= 0 else { return nil }
        if ms < 10 {
            return String(format: "帧 %.1f ms", ms)
        }
        return String(format: "帧 %.0f ms", ms)
    }

    static func evaluateSignal(rttMs: Double?, lossPct: Double?) -> SignalQuality {
        guard rttMs != nil || lossPct != nil else { return .unknown }
        let rtt = rttMs ?? 0
        let loss = lossPct ?? 0
        if rtt >= 110 || loss >= 2.5 { return .poor }
        if rtt >= 45 || loss >= 0.6 { return .fair }
        return .good
    }

    static func resolvedResolutionLabel(from hud: [String: Any]?) -> String {
        if let label = (hud?["resolution_label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !label.isEmpty {
            return label
        }
        if let fallback = (hud?["resolution"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fallback.isEmpty {
            return fallback
        }
        return "—"
    }

    static func resolvedTransportLabel(from hud: [String: Any]?, fallbackTransport: String? = nil) -> String {
        if let rawHud = hud?["transport"] as? String,
           let formatted = SessionService.formatTransportBadge(rawHud, forSecurityShield: false) {
            return formatted
        }
        if let formattedFallback = SessionService.formatTransportBadge(fallbackTransport, forSecurityShield: false) {
            return formattedFallback
        }
        return "—"
    }

    private var resolutionLabel: String {
        Self.resolvedResolutionLabel(from: hud)
    }

    private var transportLabel: String {
        Self.resolvedTransportLabel(from: hud, fallbackTransport: fallbackTransport)
    }

    private var isDirectLink: Bool {
        SessionService.isDirectTransport((hud?["transport"] as? String) ?? fallbackTransport)
    }

    private var rttNumber: Double? { (hud?["rtt_ms"] as? NSNumber)?.doubleValue }
    private var frameMsNumber: Double? { (hud?["frame_ms"] as? NSNumber)?.doubleValue }
    private var lossNumber: Double? { (hud?["loss_pct"] as? NSNumber)?.doubleValue }
    private var bitrateNumber: Double? { (hud?["bitrate_kbps"] as? NSNumber)?.doubleValue }

    private func fmt(_ value: Any?, digits: Int) -> String {
        guard let number = (value as? NSNumber)?.doubleValue else { return "—" }
        return String(format: "%.\(digits)f", number)
    }

    var body: some View {
        let quality = Self.evaluateSignal(rttMs: rttNumber, lossPct: lossNumber)
        let delay = "\(fmt(hud?["rtt_ms"], digits: 0)) ms"
        let fps = "\(fmt(hud?["fps"], digits: 0)) fps"
        let rate = Self.formatBitrate(bitrateNumber).replacingOccurrences(of: " ", with: " ")
        let route = Text(verbatim: transportLabel.replacingOccurrences(of: " ", with: " "))
            .foregroundStyle(isDirectLink ? Color(hex: 0x94E8BA) : Color(hex: 0xA9C7FF))
        let primary = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(quality.color).frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            Text("\(route)   \(delay)   \(fps)   \(rate)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
        return TimelineView(.periodic(from: startedAt, by: 1)) { clock in
            let details = [
                resolutionLabel == "—" ? nil : resolutionLabel,
                codec?.shortLabel,
                Self.formatFrameTime(frameMsNumber),
                lossNumber.flatMap { $0 > 0 ? String(format: "%.1f%% 丢包", $0) : nil },
                elapsed(at: clock.date)
            ].compactMap { $0 }
            let detail = Text(verbatim: details.map { $0.replacingOccurrences(of: " ", with: " ") }
                .joined(separator: "  ·  "))
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.82))
            ViewThatFits(in: .horizontal) {
                if inline {
                    HStack(spacing: 9) {
                        primary
                        Rectangle().fill(.white.opacity(0.26)).frame(width: 1, height: 11)
                        detail
                    }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) { primary; detail }
                    .fixedSize(horizontal: false, vertical: true)
            }
            .monospacedDigit()
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RCColor.hudBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("连接统计")
            .accessibilityValue(Text("\(transportLabel)，往返延迟 \(delay)，帧率 \(fps)，码率 \(rate)，\(details.joined(separator: "，"))"))
            .accessibilityIdentifier("session.hud")
        }
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(startedAt)))
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}
