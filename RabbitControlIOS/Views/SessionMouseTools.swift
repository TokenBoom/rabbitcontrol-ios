import SwiftUI
import UIKit

/// 按下即触发、按住约 0.4 秒后连续触发的按钮（退格、方向键与滚轮）。
/// 轻点只触发一次；无障碍激活等无按压过程的点按同样触发一次。
struct SessionRepeatButton<Label: View>: View {
    var initialDelay: Double = 0.4
    var interval: Double = 0.07
    var action: () -> Void
    @ViewBuilder var label: (Bool) -> Label

    @State private var pressed = false
    @State private var firedByPress = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Button {
            if firedByPress {
                firedByPress = false
                return
            }
            action()
        } label: {
            label(pressed)
        }
        .buttonStyle(PressReportingStyle { isPressed in
            if isPressed {
                pressed = true
                firedByPress = true
                action()
                repeatTask?.cancel()
                repeatTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(initialDelay))
                    while !Task.isCancelled {
                        action()
                        try? await Task.sleep(for: .seconds(interval))
                    }
                }
            } else {
                pressed = false
                repeatTask?.cancel()
                repeatTask = nil
                DispatchQueue.main.async { firedByPress = false }
            }
        })
        .onDisappear {
            repeatTask?.cancel()
            repeatTask = nil
        }
    }
}

/// 把按钮按压状态回调给外部，同时提供轻微的按压缩放反馈。
struct PressReportingStyle: ButtonStyle {
    var onPressChanged: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .onChange(of: configuration.isPressed) { _, isPressed in
                onPressChanged(isPressed)
            }
    }
}

/// 支持按住即实时按下鼠标左键、松手自动抬起（兼顾快速单击、无障碍触发与双拇指协同按住拖拽）的左键按钮。
struct HoldableLeftMouseButton<Label: View>: View {
    var session: SessionService
    @ViewBuilder var label: (Bool) -> Label

    @State private var didEngagePress = false
    @State private var pressStartedAt: TimeInterval = 0

    private var isHeldVisually: Bool {
        session.isSustainedLeftHold && !session.isDragLocked
    }

    var body: some View {
        Button {
            if didEngagePress {
                didEngagePress = false
                return
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.clickMouse("left")
        } label: {
            label(isHeldVisually)
        }
        .buttonStyle(PressReportingStyle { pressed in
            if pressed {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                didEngagePress = true
                pressStartedAt = ProcessInfo.processInfo.systemUptime
                if session.isDragLocked {
                    session.toggleLeftMouseHold()
                } else {
                    session.sendMouseButton(button: "left", pressed: true)
                }
            } else if didEngagePress {
                let elapsed = ProcessInfo.processInfo.systemUptime - pressStartedAt
                if session.isLeftMouseHeld && !session.isDragLocked {
                    let remaining = max(0, 0.035 - elapsed)
                    if remaining > 0.002 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
                            if !session.isDragLocked {
                                session.sendMouseButton(button: "left", pressed: false)
                            }
                        }
                    } else {
                        session.sendMouseButton(button: "left", pressed: false)
                    }
                }
                DispatchQueue.main.async {
                    didEngagePress = false
                }
            }
        })
    }
}

// MARK: - 悬浮鼠标工具条

/// 悬浮鼠标工具条：仿鼠标外形的左右键、滚轮与中键、左键拖拽锁定。
/// 拖动顶部把手可上下移动，横向甩动切换左右停靠；位置与停靠边自动记住。
struct FloatingMousePalette: View {
    var session: SessionService
    /// 舞台可用高度，用于钳制上下偏移，避免与顶部工具条和底部键盘条重叠。
    var availableHeight: CGFloat

    @State private var input = InteractionPrefs.shared
    @State private var liveOffset: CGFloat = 0

    static let width: CGFloat = 64
    static let approximateHeight: CGFloat = 236

    /// 偏移量钳制：上下各预留 64pt 给顶部工具条与底部扩展条。
    static func clampedOffset(_ offset: CGFloat, availableHeight: CGFloat) -> CGFloat {
        let limit = max(0, (availableHeight - approximateHeight) / 2 - 64)
        return min(max(offset, -limit), limit)
    }

    var body: some View {
        let offset = Self.clampedOffset(CGFloat(input.mousePaletteOffsetY) + liveOffset, availableHeight: availableHeight)
        VStack(spacing: 6) {
            grip
            mouseButtons
            wheel
            dragLockButton
            Rectangle()
                .fill(SessionChrome.hairline)
                .frame(width: 28, height: 1)
            closeButton
        }
        .padding(6)
        .frame(width: Self.width)
        .foregroundStyle(.white)
        .sessionChrome(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .offset(y: offset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.mousePalette")
    }

    private var grip: some View {
        Capsule()
            .fill(Color.white.opacity(0.4))
            .frame(width: 24, height: 4)
            .frame(maxWidth: .infinity, minHeight: 18)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { value in
                        liveOffset = value.translation.height
                    }
                    .onEnded { value in
                        let committed = Self.clampedOffset(
                            CGFloat(input.mousePaletteOffsetY) + value.translation.height,
                            availableHeight: availableHeight
                        )
                        input.mousePaletteOffsetY = Double(committed)
                        liveOffset = 0
                        let dx = value.translation.width
                        if abs(dx) > 80, (dx > 0) == input.mousePaletteLeading {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(duration: 0.3)) { input.mousePaletteLeading.toggle() }
                        }
                    }
            )
            .accessibilityLabel("拖动以移动鼠标工具条")
    }

    private var mouseButtons: some View {
        HStack(spacing: 2) {
            HoldableLeftMouseButton(session: session) { active in
                Text("左")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        active ? RCColor.accent : SessionChrome.controlStrong,
                        in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 5, bottomTrailingRadius: 3, topTrailingRadius: 3, style: .continuous)
                    )
            }
            .accessibilityLabel("鼠标左键，轻点单击，按住拖拽")
            .accessibilityIdentifier("mouse.left")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                session.clickMouse("right")
            } label: {
                Text("右")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        SessionChrome.controlStrong,
                        in: UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous)
                    )
            }
            .buttonStyle(SessionPressStyle())
            .accessibilityLabel("鼠标右键单击")
            .accessibilityIdentifier("mouse.right")
        }
        .frame(height: 48)
    }

    private var wheel: some View {
        VStack(spacing: 2) {
            SessionRepeatButton(interval: 0.08, action: { scroll(2) }) { pressed in
                RabbitIcon(.chevronUp, size: 14)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(pressed ? SessionChrome.controlStrong : SessionChrome.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .accessibilityLabel("向上滚动，按住连续滚动")
            .accessibilityIdentifier("mouse.scrollUp")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                session.clickMouse("middle")
            } label: {
                Text("中键")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(SessionChrome.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(SessionPressStyle())
            .accessibilityLabel("鼠标中键单击")
            .accessibilityIdentifier("mouse.middle")

            SessionRepeatButton(interval: 0.08, action: { scroll(-2) }) { pressed in
                RabbitIcon(.chevronDown, size: 14)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(pressed ? SessionChrome.controlStrong : SessionChrome.control, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .accessibilityLabel("向下滚动，按住连续滚动")
            .accessibilityIdentifier("mouse.scrollDown")
        }
    }

    private func scroll(_ delta: Int) {
        UISelectionFeedbackGenerator().selectionChanged()
        session.sendWheel(delta: delta)
    }

    private var dragLockButton: some View {
        let locked = session.isDragLocked
        return Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            session.toggleLeftMouseHold()
        } label: {
            VStack(spacing: 2) {
                RabbitIcon(.cursor, size: 14)
                Text(locked ? "拖拽中" : "拖拽")
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(locked ? RCColor.accent : SessionChrome.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel(locked ? "释放左键拖拽锁定" : "锁定左键以拖动")
        .accessibilityAddTraits(locked ? .isSelected : [])
        .accessibilityIdentifier("mouse.drag")
    }

    private var closeButton: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { input.mousePaletteVisible = false }
        } label: {
            RabbitIcon(.close, size: 12)
                .foregroundStyle(SessionChrome.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("隐藏鼠标工具条")
        .accessibilityIdentifier("mouse.close")
    }
}

// MARK: - 竖屏分屏触控板

/// 竖屏上下分屏时下方的专属触控板：触控板面 + 右侧滚动条 + 仿笔记本的左右键与拖拽锁定。
struct SessionSplitTrackpadDeck: View {
    var session: SessionService
    var zoomPan: ZoomPanState
    var watchOnly: Bool
    /// 四指轻点或 ⌃⌥⌘C：显示 / 收起会话工具条。
    var onToggleControls: () -> Void = {}

    @State private var input = InteractionPrefs.shared
    @Environment(\.horizontalSizeClass) private var horizontalClass

    static let height: CGFloat = 236

    var body: some View {
        let holding = session.isSustainedLeftHold
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                surface(holding: holding)
                SessionScrollStrip(naturalScroll: input.naturalScroll) { delta in
                    session.sendWheel(delta: delta)
                }
                .frame(width: 34)
            }
            buttons
        }
        .frame(maxWidth: horizontalClass == .regular ? 640 : .infinity)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(SessionChrome.deck)
    }

    private func surface(holding: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.07), Color.white.opacity(0.03)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            TouchInputView(
                session: session,
                zoomPan: zoomPan,
                watchOnly: watchOnly,
                trackpadOnly: true,
                onToggleControls: onToggleControls
            )
                .clipShape(shape)
            HStack(spacing: 6) {
                RabbitIcon(holding ? .cursor : .mouse, size: 12)
                Text(holding ? "左键已按住 · 滑动以拖拽窗口或选区" : "单指移动 · 轻点左键 · 长按拖拽 · 双指滚动")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.caption2)
            .foregroundStyle(holding ? SessionChrome.highlight : SessionChrome.tertiaryText)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .allowsHitTesting(false)
        }
        .overlay {
            shape.strokeBorder(holding ? RCColor.accent.opacity(0.75) : Color.white.opacity(0.1), lineWidth: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var buttons: some View {
        let locked = session.isDragLocked
        return HStack(spacing: 1) {
            HoldableLeftMouseButton(session: session) { active in
                Text("左键")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(active ? RCColor.accent : SessionChrome.control)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("鼠标左键，轻点单击，按住拖拽")
            .accessibilityIdentifier("splitpad.left")

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                session.toggleLeftMouseHold()
            } label: {
                VStack(spacing: 1) {
                    RabbitIcon(.cursor, size: 13)
                    Text(locked ? "拖拽中" : "拖拽")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 64)
                .frame(maxHeight: .infinity)
                .background(locked ? RCColor.accent : SessionChrome.controlStrong)
                .contentShape(Rectangle())
            }
            .buttonStyle(SessionPressStyle(scale: 0.97))
            .accessibilityLabel(locked ? "释放左键拖拽锁定" : "锁定左键以拖动")
            .accessibilityAddTraits(locked ? .isSelected : [])
            .accessibilityIdentifier("splitpad.drag")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                session.clickMouse("right")
            } label: {
                Text("右键")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SessionChrome.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SessionPressStyle(scale: 0.97))
            .accessibilityLabel("鼠标右键单击")
            .accessibilityIdentifier("splitpad.right")
        }
        .frame(height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
    }
}

/// 触控板右侧的单指滚动条：上下滑动即发送滚轮，方向遵循「自然滚动」设置。
struct SessionScrollStrip: View {
    var naturalScroll: Bool
    var onWheel: (Int) -> Void

    @State private var accumulated: CGFloat = 0
    @State private var lastTranslation: CGFloat = 0
    @State private var active = false

    static let notch: CGFloat = 18

    /// 把累计的手指位移换算为滚轮刻度：自然滚动下手指下移为向上滚轮（正值），与双指滚动一致。
    static func wheelSteps(accumulated: CGFloat, naturalScroll: Bool) -> (steps: Int, remainder: CGFloat) {
        let count = Int(accumulated / notch)
        let remainder = accumulated - CGFloat(count) * notch
        return ((naturalScroll ? 1 : -1) * count, remainder)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            RabbitIcon(.chevronUp, size: 11)
            Spacer(minLength: 6)
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().frame(width: 12, height: 2)
                }
            }
            Spacer(minLength: 6)
            RabbitIcon(.chevronDown, size: 11)
        }
        .foregroundStyle(active ? Color.white : SessionChrome.tertiaryText)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(active ? RCColor.accent.opacity(0.35) : Color.white.opacity(0.05), in: shape)
        .overlay { shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1) }
        .contentShape(shape)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !active { active = true }
                    accumulated += value.translation.height - lastTranslation
                    lastTranslation = value.translation.height
                    let result = Self.wheelSteps(accumulated: accumulated, naturalScroll: naturalScroll)
                    guard result.steps != 0 else { return }
                    accumulated = result.remainder
                    let unit = result.steps > 0 ? 1 : -1
                    for _ in 0..<abs(result.steps) { onWheel(unit) }
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                .onEnded { _ in
                    active = false
                    accumulated = 0
                    lastTranslation = 0
                }
        )
        .accessibilityElement()
        .accessibilityLabel("滚动条")
        .accessibilityHint("上下滑动以滚动远端内容")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onWheel(2)
            case .decrement: onWheel(-2)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("splitpad.scroll")
    }
}
