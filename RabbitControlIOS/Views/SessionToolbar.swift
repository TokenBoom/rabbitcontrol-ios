import SwiftUI
import UIKit

/// 会话顶部悬浮工具条：退出、键盘、触控与鼠标、画质与显示器、连接质量与控制中心入口。
/// - 键盘与触控按钮轻点执行主操作，长按弹出原生快捷菜单；画质按钮轻点直接弹出菜单；
/// - 支持左 / 中 / 右停靠（横滑工具条切换）、一键收起，以及闲置数秒后自动淡出；
/// - 开启「收起后完全隐藏」时不保留展开把手，四指轻点画面或 ⌃⌥⌘C 重新显示（旁白开启时始终保留把手）。
struct SessionToolbar: View {
    var session: SessionService
    var deviceKind: Device.Kind
    var watchMode: Bool
    /// 已连接（或 UI 测试 mock 预览）时显示键鼠、画质与连接质量等交互控件。
    var interactive: Bool
    var zoomPan: ZoomPanState
    var controlCenterActive: Bool
    var keyboardVisible: Bool
    @Binding var collapsed: Bool
    var onExit: () -> Void
    var onToggleKeyboard: () -> Void
    var onShowKeyBarOnly: () -> Void
    var onToggleControlCenter: () -> Void
    var onOpenRoute: (SessionControlRoute) -> Void

    @State private var input = InteractionPrefs.shared
    @State private var prefs = PrefsStore.shared
    @State private var faded = false
    @State private var activity = 0
    @Environment(\.verticalSizeClass) private var verticalClass
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.sessionViewportSize) private var sessionViewport

    private var compact: Bool { verticalClass == .compact }
    /// 工具条透明度（「不透明度」设置 × 闲置淡出），只作用于各元素的颜色。
    /// 不能用 `.opacity` 视图效果：对含原生菜单按钮的整组施加透明度后，叠在远端画面触控层上的整条工具条都点不中，
    /// 逐个按钮施加时淡出动画进行中的轻点也会丢失，轻点会穿透成远端点击。
    private var chromeAlpha: Double { input.hudAlpha * (faded ? 0.4 : 1) }
    private var barHeight: CGFloat { compact ? 38 : 44 }
    private var canControl: Bool { session.isConnected && !watchMode }
    private var prefersPC: Bool { session.prefersPCShortcuts(deviceKind: deviceKind) }
    private var signal: SessionSignalSnapshot { SessionSignalSnapshot(hud: session.hud) }
    private var supportsPortraitLayout: Bool { UIDevice.current.userInterfaceIdiom != .pad }

    private struct FadeKey: Hashable {
        var activity: Int
        var collapsed: Bool
        var keyboard: Bool
        var controlCenter: Bool
        var enabled: Bool
        var interactive: Bool
        var zoomed: Bool
    }

    private var fadeKey: FadeKey {
        FadeKey(
            activity: activity,
            collapsed: collapsed,
            keyboard: keyboardVisible,
            controlCenter: controlCenterActive,
            enabled: input.toolbarAutoFade,
            interactive: interactive,
            zoomed: zoomPan.isZoomed
        )
    }

    var body: some View {
        Group {
            if collapsed {
                if !input.toolbarHideWhenCollapsed || voiceOverEnabled {
                    collapsedHandle
                }
            } else {
                HStack(spacing: 8) {
                    if zoomPan.isZoomed && input.toolbarDock == .trailing { zoomChip }
                    ViewThatFits(in: .horizontal) {
                        bar(labels: .all)
                        bar(labels: .controlOnly)
                        bar(labels: .none)
                    }
                    if zoomPan.isZoomed && input.toolbarDock != .trailing { zoomChip }
                }
                .simultaneousGesture(dockSwipe)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: faded)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task(id: fadeKey) { await scheduleFade() }
    }

    // MARK: - 闲置淡出

    private func bump() {
        activity &+= 1
    }

    private func scheduleFade() async {
        if faded { faded = false }
        guard input.toolbarAutoFade, interactive, !collapsed, !controlCenterActive, !voiceOverEnabled else { return }
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled else { return }
        faded = true
    }

    private var dockSwipe: some Gesture {
        DragGesture(minimumDistance: 28)
            .onChanged { _ in
                if faded { faded = false }
            }
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 36, abs(dx) > abs(value.translation.height) else { return }
                let next = input.toolbarDock.shifted(by: dx > 0 ? 1 : -1)
                bump()
                guard next != input.toolbarDock else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.spring(duration: 0.3)) { input.toolbarDock = next }
            }
    }

    // MARK: - 工具条主体

    private enum LabelLevel {
        case all, controlOnly, none
    }

    private func bar(labels: LabelLevel) -> some View {
        HStack(spacing: 0) {
            exitButton
            separator
            if interactive && !watchMode {
                keyboardButton
                pointerButton(showsLabel: labels == .all)
                qualityButton
                separator
            }
            if interactive {
                signalChip(showsText: labels != .none || !compact)
                separator
            }
            if supportsPortraitLayout {
                rotateButton
            }
            controlCenterButton(showsLabel: labels != .none)
            collapseButton
        }
        .padding(.horizontal, 3)
        .frame(height: barHeight)
        .sessionChrome(Capsule(), opacity: chromeAlpha)
        .fixedSize()
    }

    private var separator: some View {
        Rectangle()
            .fill(SessionChrome.hairline.opacity(chromeAlpha))
            .frame(width: 1, height: compact ? 14 : 16)
            .padding(.horizontal, 4)
    }

    private func toolIcon(_ icon: RabbitIcon.Name, active: Bool, badge: String? = nil, dot: Bool = false) -> some View {
        let side = barHeight - 8
        return RabbitIcon(icon, size: compact ? 16 : 18)
            .foregroundStyle(.white.opacity(chromeAlpha))
            .frame(width: side, height: side)
            .background(active ? RCColor.accent.opacity(chromeAlpha) : .clear, in: Circle())
            .overlay(alignment: .topTrailing) {
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(chromeAlpha))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 14, minHeight: 14)
                        .background(RCColor.accent.opacity(chromeAlpha), in: Capsule())
                        .overlay { Capsule().strokeBorder(SessionChrome.fill.opacity(chromeAlpha), lineWidth: 1.5) }
                        .offset(x: 4, y: -2)
                } else if dot {
                    Circle()
                        .fill(RCColor.accent.opacity(chromeAlpha))
                        .frame(width: 7, height: 7)
                        .overlay { Circle().strokeBorder(SessionChrome.fill.opacity(chromeAlpha), lineWidth: 1.5) }
                        .offset(x: 1, y: 2)
                }
            }
            .frame(width: barHeight, height: barHeight)
            .contentShape(Rectangle())
    }

    private var exitButton: some View {
        Button {
            bump()
            onExit()
        } label: {
            RabbitIcon(.close, size: compact ? 13 : 14)
                .foregroundStyle(.white.opacity(chromeAlpha))
                .frame(width: barHeight - 12, height: barHeight - 12)
                .background(Color.white.opacity(0.14 * chromeAlpha), in: Circle())
                .frame(width: barHeight, height: barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("退出远程协助")
        .accessibilityIdentifier("session.exit")
    }

    // MARK: 键盘

    private var modifierBadge: String {
        RemoteModifierKey.ordered(prefersPC: prefersPC)
            .filter { session.modifierLatch.mode(for: $0.scancode) != nil }
            .map(\.symbol)
            .joined()
    }

    private var keyboardButton: some View {
        Menu {
            Section {
                Button {
                    bump()
                    onToggleKeyboard()
                } label: {
                    Label(keyboardVisible ? "收起键盘" : "打开键盘输入", menuIcon: .keyboard)
                }
                if !keyboardVisible {
                    Button {
                        bump()
                        onShowKeyBarOnly()
                    } label: {
                        Label("仅显示扩展按键", menuIcon: .chevronUp)
                    }
                }
            }
            Section("快捷组合键") {
                ForEach(RemoteShortcut.quick(prefersPC: prefersPC)) { shortcut in
                    Button {
                        sendShortcut(shortcut)
                    } label: {
                        Text(shortcut.title)
                        Text(shortcut.keys)
                    }
                }
            }
            Section {
                Button {
                    onOpenRoute(.keyboard)
                } label: {
                    Label("远程键盘与全部组合键…", menuIcon: .keyboard)
                }
            }
        } label: {
            toolIcon(.keyboard, active: keyboardVisible, badge: modifierBadge)
        } primaryAction: {
            bump()
            onToggleKeyboard()
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel(keyboardVisible ? "收起键盘" : "打开键盘")
        .accessibilityValue(modifierBadge.isEmpty ? "" : "已按住 \(modifierBadge)")
        .accessibilityHint("长按查看快捷组合键")
        .accessibilityIdentifier("session.keyboard")
    }

    private func sendShortcut(_ shortcut: RemoteShortcut) {
        bump()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        session.tapKey(shortcut.key, modifiers: shortcut.modifiers)
        ToastCenter.shared.show("已发送「\(shortcut.title)」\(shortcut.keys)")
    }

    // MARK: 触控与鼠标

    private var touchModeBinding: Binding<TouchInputMode> {
        Binding(
            get: { input.touchMode },
            set: { mode in
                bump()
                guard mode != input.touchMode else { return }
                input.touchMode = mode
                ToastCenter.shared.show(mode == .trackpad ? "已切换为精密触控板" : "已切换为直点触控")
            }
        )
    }

    private var paletteBinding: Binding<Bool> {
        Binding(
            get: { input.mousePaletteVisible },
            set: { visible in
                bump()
                withAnimation(.snappy(duration: 0.2)) { input.mousePaletteVisible = visible }
            }
        )
    }

    private func pointerButton(showsLabel: Bool) -> some View {
        let trackpad = input.touchMode == .trackpad
        return Menu {
            Picker("触控方式", selection: touchModeBinding) {
                Label("精密触控板", menuIcon: .mouse).tag(TouchInputMode.trackpad)
                Label("直点触控", menuIcon: .cursor).tag(TouchInputMode.directTouch)
            }
            .pickerStyle(.inline)
            Section {
                Toggle(isOn: paletteBinding) {
                    Label("悬浮鼠标条", menuIcon: .mouse)
                }
                Toggle(isOn: $input.naturalScroll) {
                    Label("自然滚动", menuIcon: .arrowDown)
                }
                if supportsPortraitLayout {
                    Picker(selection: $input.portraitLayout) {
                        ForEach(PortraitLayout.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        Label("竖屏布局", menuIcon: .display)
                    }
                    .pickerStyle(.menu)
                }
            }
            Section("鼠标按键") {
                Button {
                    bump()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.clickMouse("right")
                } label: {
                    Label("右键单击", menuIcon: .mouse)
                }
                Button {
                    bump()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.clickMouse("middle")
                } label: {
                    Label("中键单击", menuIcon: .mouse)
                }
                Button {
                    bump()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    session.toggleLeftMouseHold()
                } label: {
                    Label(session.isDragLocked ? "释放左键拖拽" : "锁定左键拖拽", menuIcon: .cursor)
                }
            }
            Section {
                Button {
                    onOpenRoute(.input)
                } label: {
                    Label("操控设置…", menuIcon: .settings)
                }
            }
        } label: {
            HStack(spacing: 0) {
                toolIcon(trackpad ? .mouse : .cursor, active: false, dot: input.mousePaletteVisible)
                if showsLabel {
                    // 预留较长文案的宽度，切换模式时工具条不跳动。
                    ZStack(alignment: .leading) {
                        Text("触控板").hidden()
                        Text(trackpad ? "触控板" : "直触")
                    }
                    .font(compact ? .caption.bold() : .subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(chromeAlpha))
                    .padding(.leading, -6)
                    .padding(.trailing, 8)
                }
            }
            .contentShape(Rectangle())
        } primaryAction: {
            toggleTouchMode()
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel("切换触控模式，当前为\(input.touchMode.label)")
        .accessibilityHint("长按查看鼠标与触控选项")
        .accessibilityIdentifier("session.quickTouchMode")
    }

    private func toggleTouchMode() {
        bump()
        UISelectionFeedbackGenerator().selectionChanged()
        let next: TouchInputMode = input.touchMode == .trackpad ? .directTouch : .trackpad
        input.touchMode = next
        ToastCenter.shared.show(next == .trackpad ? "已切换为精密触控板" : "已切换为直点触控")
    }

    // MARK: 画质与显示器

    private var presetBinding: Binding<PrefsStore.QualityPreset> {
        Binding(
            get: { prefs.qualityPreset },
            set: { preset in
                bump()
                guard preset != prefs.qualityPreset else { return }
                session.selectQualityPreset(preset)
                ToastCenter.shared.show("画质已切换为「\(preset.rawValue)」")
            }
        )
    }

    private var qualityButton: some View {
        Menu {
            qualityMenuContent
        } label: {
            toolIcon(.display, active: false)
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel("画质与显示器")
        .accessibilityIdentifier("session.qualityMenu")
    }

    @ViewBuilder private var qualityMenuContent: some View {
        Section(session.display.map(\.streamSummary) ?? "画质与显示器") {
            Picker(selection: presetBinding) {
                ForEach(PrefsStore.QualityPreset.allCases) { Text($0.pickerLabel).tag($0) }
            } label: {
                Label("画质档位", menuIcon: .display)
            }
            .pickerStyle(.menu)

            if let display = session.display, canControl {
                Picker(selection: resolutionBinding(display)) {
                    ForEach(display.resolutionOptions, id: \.self) { Text($0.label).tag(Optional($0)) }
                } label: {
                    Label("分辨率", menuIcon: .computer)
                }
                .pickerStyle(.menu)

                Picker(selection: fpsBinding(display)) {
                    ForEach(SessionControlHub.fpsOptions(display: display), id: \.self) { Text("\($0) fps").tag($0) }
                } label: {
                    Label("帧率", menuIcon: .restart)
                }
                .pickerStyle(.menu)

                if display.selectableCodecs.count > 1 {
                    Picker(selection: codecBinding(display)) {
                        ForEach(display.selectableCodecs) { Text($0.menuOptionLabel).tag($0) }
                    } label: {
                        Label("视频编码", menuIcon: .file)
                    }
                    .pickerStyle(.menu)
                }

                Toggle(isOn: Binding(
                    get: { session.stillRefinementEnabled },
                    set: {
                        bump()
                        session.setStillRefinementEnabled($0)
                    }
                )) {
                    Label("静止画面文字锐化", menuIcon: .pencil)
                }
            } else {
                Text(watchMode ? "观看模式不可调整视频流" : "连接后可调整分辨率与帧率")
            }
        }

        if canControl, let displaysState = session.displaysState, let active = displaysState.activeDisplay {
            Section("显示器") {
                if displaysState.displays.count > 1 {
                    Picker(selection: Binding(
                        get: { active.id },
                        set: { id in
                            bump()
                            guard id != active.id else { return }
                            SessionRemoteOps.run { await session.switchRemoteDisplay(id: id) }
                        }
                    )) {
                        ForEach(displaysState.displays) { Text($0.menuTitle).tag($0.id) }
                    } label: {
                        Label("切换显示器", menuIcon: .computer)
                    }
                    .pickerStyle(.menu)
                }
                Menu {
                    if let fit = RCLayout.fittedVirtualDisplaySize(viewport: sessionViewport) {
                        Button("适配本机屏幕 \(fit.width) × \(fit.height) HiDPI") {
                            bump()
                            SessionRemoteOps.run {
                                await session.createRemoteVirtualDisplay(width: fit.width, height: fit.height, hidpi: true)
                            }
                        }
                    }
                    Button("新建 1920 × 1080 HiDPI") {
                        bump()
                        SessionRemoteOps.run { await session.createRemoteVirtualDisplay(width: 1920, height: 1080, hidpi: true) }
                    }
                    Button("新建 2560 × 1440 HiDPI") {
                        bump()
                        SessionRemoteOps.run { await session.createRemoteVirtualDisplay(width: 2560, height: 1440, hidpi: true) }
                    }
                    if active.isVirtual {
                        Button("移除当前虚拟显示器", role: .destructive) {
                            bump()
                            SessionRemoteOps.run { await session.removeRemoteVirtualDisplay(id: active.id) }
                        }
                    }
                } label: {
                    Label("虚拟显示器", menuIcon: .plus)
                }
            }
        }

        Section {
            Button {
                bump()
                if session.requestIDR() { ToastCenter.shared.show("已请求刷新画面") }
            } label: {
                Label("刷新画面", menuIcon: .restart)
            }
            .disabled(!session.isConnected)
            Button {
                onOpenRoute(.quality)
            } label: {
                Label("画质与显示器设置…", menuIcon: .settings)
            }
        }
    }

    private func resolutionBinding(_ display: SessionService.DisplayConfig) -> Binding<SessionService.DisplayConfig.Preset?> {
        Binding(
            get: { display.resolutionOptions.first(where: { display.matchesPreset($0) }) },
            set: { preset in
                bump()
                guard let preset, !display.matchesPreset(preset) else { return }
                session.setStream(width: preset.width, height: preset.height)
            }
        )
    }

    private func fpsBinding(_ display: SessionService.DisplayConfig) -> Binding<Int> {
        Binding(
            get: { display.fps },
            set: { fps in
                bump()
                guard fps != display.fps else { return }
                session.setStream(fps: fps)
            }
        )
    }

    private func codecBinding(_ display: SessionService.DisplayConfig) -> Binding<VideoCodec> {
        Binding(
            get: { display.codec ?? .h264 },
            set: { codec in
                bump()
                guard codec != (display.codec ?? .h264) else { return }
                session.setCodec(codec)
            }
        )
    }

    // MARK: 横屏锁定

    private var landscapeLocked: Bool { input.orientation == .landscape }

    /// iPhone 一键锁定横屏；再点恢复自动旋转（按手机实际朝向显示）。
    private var rotateButton: some View {
        Button {
            bump()
            UISelectionFeedbackGenerator().selectionChanged()
            input.orientation = landscapeLocked ? .auto : .landscape
            ToastCenter.shared.show(landscapeLocked ? "已锁定横屏" : "已恢复自动旋转")
        } label: {
            Image(systemName: "rectangle.landscape.rotate")
                .font(.system(size: compact ? 14 : 16, weight: .medium))
                .foregroundStyle(.white.opacity(chromeAlpha))
                .frame(width: barHeight - 8, height: barHeight - 8)
                .background(landscapeLocked ? RCColor.accent.opacity(chromeAlpha) : .clear, in: Circle())
                .frame(width: barHeight, height: barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel(landscapeLocked ? "恢复自动旋转" : "锁定横屏")
        .accessibilityValue(landscapeLocked ? "已锁定横屏" : input.orientation.label)
        .accessibilityIdentifier("session.rotate")
    }

    // MARK: 连接质量、控制中心与收起

    private func signalChip(showsText: Bool) -> some View {
        let snapshot = signal
        return Button {
            bump()
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.2)) { prefs.showHUD.toggle() }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(snapshot.quality.color.opacity(chromeAlpha))
                    .frame(width: 7, height: 7)
                if showsText {
                    Text(snapshot.latencyText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white.opacity(chromeAlpha))
            .padding(.horizontal, showsText ? 9 : 8)
            .frame(minWidth: 30, minHeight: barHeight - 14)
            .background(prefs.showHUD ? SessionChrome.controlStrong.opacity(chromeAlpha) : .clear, in: Capsule())
            .frame(height: barHeight)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("连接质量\(snapshot.qualityText)，延迟 \(snapshot.latencyText)")
        .accessibilityHint(prefs.showHUD ? "轻点隐藏连接统计" : "轻点显示连接统计")
        .accessibilityIdentifier("session.signal")
    }

    private func controlCenterButton(showsLabel: Bool) -> some View {
        Button {
            bump()
            session.releasePressedInput()
            onToggleControlCenter()
        } label: {
            HStack(spacing: 5) {
                RabbitIcon(watchMode ? .eye : .settings, size: compact ? 15 : 17)
                if showsLabel {
                    Text(watchMode ? "观看" : "控制")
                        .font(compact ? .caption.bold() : .subheadline.weight(.semibold))
                }
            }
            .foregroundStyle((controlCenterActive ? Color.white : (watchMode ? SessionChrome.highlight : .white)).opacity(chromeAlpha))
            .padding(.horizontal, showsLabel ? 11 : 8)
            .frame(minWidth: barHeight - 8, minHeight: barHeight - 8)
            .background(controlCenterActive ? RCColor.accent.opacity(chromeAlpha) : .clear, in: Capsule())
            .frame(height: barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel(watchMode ? "观看设置" : "控制中心")
        .accessibilityIdentifier("session.controlCenter")
    }

    private var collapseButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.snappy(duration: 0.2)) { collapsed = true }
        } label: {
            RabbitIcon(.chevronUp, size: 12)
                .foregroundStyle(SessionChrome.secondaryText.opacity(chromeAlpha))
                .frame(width: compact ? 26 : 30, height: barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("收起会话控制栏")
        .accessibilityIdentifier("session.collapseControls")
    }

    private var collapsedHandle: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.snappy(duration: 0.2)) { collapsed = false }
        } label: {
            HStack(spacing: 6) {
                if interactive {
                    Circle()
                        .fill(signal.quality.color.opacity(chromeAlpha))
                        .frame(width: 7, height: 7)
                }
                RabbitIcon(.chevronDown, size: 12)
            }
            .foregroundStyle(.white.opacity(chromeAlpha))
            .padding(.horizontal, 12)
            .frame(height: compact ? 26 : 30)
            .sessionChrome(Capsule(), elevated: false, opacity: chromeAlpha)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("展开会话控制栏")
        .accessibilityIdentifier("session.expandControls")
    }

    private var zoomChip: some View {
        Button {
            bump()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.snappy(duration: 0.2)) { zoomPan.reset() }
        } label: {
            Text(String(format: "%.1f× 还原", zoomPan.displayScale))
                .font((compact ? Font.caption2 : Font.caption).monospacedDigit().weight(.semibold))
                .foregroundStyle(.white.opacity(chromeAlpha))
                .padding(.horizontal, compact ? 10 : 12)
                .frame(height: barHeight - 6)
                .background(RCColor.accent.opacity(chromeAlpha), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.22 * chromeAlpha), lineWidth: 1) }
                .shadow(color: .black.opacity(0.25 * chromeAlpha), radius: 8, y: 3)
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("还原画面缩放 \(String(format: "%.1f", zoomPan.displayScale)) 倍")
        .accessibilityIdentifier("session.resetZoom")
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

extension Label where Title == Text, Icon == Image {
    /// 原生菜单项图标：直接引用模板矢量资源，保证在系统菜单中正确着色。
    init(_ title: String, menuIcon: RabbitIcon.Name) {
        self.init(title, image: menuIcon.rawValue)
    }
}

/// 远端扩展控制指令（切换显示器、虚拟屏、防窥、静音、升级）的统一执行与错误呈现。
@MainActor
enum SessionRemoteOps {
    static func run(_ op: @escaping () async -> RCUiError?) {
        Task {
            if let error = await op() {
                RCErrorCenter.shared.present(error)
            }
        }
    }
}

extension SessionService {
    /// 更新画质档位偏好，并在可控会话中立即下发对应码率。
    func selectQualityPreset(_ preset: PrefsStore.QualityPreset) {
        PrefsStore.shared.qualityPreset = preset
        if isConnected && !effectiveWatchOnly {
            applyQualityPreset(preset)
        }
    }
}

extension SessionService.DisplayConfig {
    /// 分辨率选项：被控端当前显示模式不在预设中时置顶标注「当前」。
    var resolutionOptions: [Preset] {
        if let resolution = selectedResolution, !presets.contains(where: { matchesPreset($0) }) {
            let current = Preset(
                width: resolution.width,
                height: resolution.height,
                label: "\(resolutionSummary)（当前）",
                isHidpi: displayHidpi
            )
            return [current] + presets
        }
        return presets
    }

    /// 视频流摘要，例如「1920 × 1080 · 60 fps · H.265」。
    var streamSummary: String {
        "\(resolutionSummary) · \(fps) fps · \((codec ?? .h264).shortLabel)"
    }
}

extension SessionService.RemoteDisplay {
    var menuTitle: String {
        let tag = isVirtual ? " · 虚拟屏" : (isMain ? " · 主屏" : "")
        return "\(name)（\(width)×\(height)）\(tag)"
    }
}
