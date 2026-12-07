import SwiftUI
import UIKit

/// 修饰键三态机:空闲 → 单击单次生效(sticky) → 双击常驻自锁(locked)。
struct ModifierLatch: Equatable {
    enum Mode: Equatable {
        case sticky
        case locked
    }

    private(set) var states: [UInt16: Mode] = [:]
    private var lastStickyAt: [UInt16: TimeInterval] = [:]
    var doubleTapWindow: TimeInterval = 0.38

    func mode(for code: UInt16) -> Mode? {
        states[code]
    }

    var activeCodes: [UInt16] {
        let order: [UInt16] = [0xe05b, 0x1d, 0x38, 0x2a]
        return order.filter { states[$0] != nil } + states.keys.filter { !order.contains($0) }.sorted()
    }

    var isEmpty: Bool { states.isEmpty }

    mutating func toggle(_ code: UInt16, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        switch states[code] {
        case nil:
            states[code] = .sticky
            lastStickyAt[code] = now
        case .sticky:
            if let at = lastStickyAt[code], now - at <= doubleTapWindow {
                states[code] = .locked
            } else {
                states.removeValue(forKey: code)
            }
            lastStickyAt.removeValue(forKey: code)
        case .locked:
            states.removeValue(forKey: code)
            lastStickyAt.removeValue(forKey: code)
        }
    }

    /// 取出当前生效的修饰键,并自动释放单次(sticky)修饰键,保留自锁(locked)修饰键。
    mutating func consumeForKeyPress() -> [UInt16] {
        let active = activeCodes
        states = states.filter { $0.value == .locked }
        lastStickyAt.removeAll()
        return active
    }

    mutating func clearAll() {
        states.removeAll()
        lastStickyAt.removeAll()
    }
}

/// 原生输入法安全的隐藏键盘捕获视图:
/// - 重写 `deleteBackward()` 原生可靠捕获软键盘退格(无需依赖易被光标移动破坏的零宽字符);
/// - 严格检查 `markedTextRange == nil`,不打断中文拼音/日文假名等候选词预输入合成;
/// - 禁用 iOS 默认智能引号与智能破折号,并支持外接物理键盘功能键/组合键直通。
struct IMECapableKeyCaptureField: UIViewRepresentable {
    @Binding var isFocused: Bool
    var onCommitText: (String) -> Void
    var onBackspace: () -> Void
    var onReturn: () -> Void
    var onDesktopHardwareKey: ((UInt16, [UInt16]) -> Void)? = nil
    var onTerminalControlSequence: ((String) -> Void)? = nil

    func makeUIView(context: Context) -> KeyCaptureUITextField {
        let tf = KeyCaptureUITextField()
        tf.onCommitText = onCommitText
        tf.onBackspace = onBackspace
        tf.onReturn = onReturn
        tf.onDesktopHardwareKey = onDesktopHardwareKey
        tf.onTerminalControlSequence = onTerminalControlSequence
        tf.onFocusChanged = { focused in
            if isFocused != focused {
                isFocused = focused
            }
        }
        return tf
    }

    func updateUIView(_ uiView: KeyCaptureUITextField, context: Context) {
        uiView.onCommitText = onCommitText
        uiView.onBackspace = onBackspace
        uiView.onReturn = onReturn
        uiView.onDesktopHardwareKey = onDesktopHardwareKey
        uiView.onTerminalControlSequence = onTerminalControlSequence
        uiView.onFocusChanged = { focused in
            if isFocused != focused {
                isFocused = focused
            }
        }
        uiView.allowsFocus = isFocused
        if isFocused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                if uiView.allowsFocus && uiView.window != nil && !uiView.isHidden && !uiView.isFirstResponder {
                    _ = uiView.becomeFirstResponder()
                }
            }
        } else if !isFocused && uiView.isFirstResponder {
            _ = uiView.resignFirstResponder()
        }
    }

    static func dismantleUIView(_ uiView: KeyCaptureUITextField, coordinator: ()) {
        uiView.allowsFocus = false
        uiView.onFocusChanged = nil
        if uiView.isFirstResponder {
            _ = uiView.resignFirstResponder()
        }
    }

    final class KeyCaptureUITextField: UITextField, UITextFieldDelegate {
        var onCommitText: ((String) -> Void)?
        var onBackspace: (() -> Void)?
        var onReturn: (() -> Void)?
        var onDesktopHardwareKey: ((UInt16, [UInt16]) -> Void)?
        var onTerminalControlSequence: ((String) -> Void)?
        var onFocusChanged: ((Bool) -> Void)?
        var allowsFocus = false
        private let keyRepeater = HardwareKeyRepeater()

        override init(frame: CGRect) {
            super.init(frame: frame)
            autocorrectionType = .no
            autocapitalizationType = .none
            spellCheckingType = .no
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            returnKeyType = .default
            tintColor = .clear
            textColor = .clear
            backgroundColor = .clear
            delegate = self
            addTarget(self, action: #selector(handleEditingChanged), for: .editingChanged)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { onFocusChanged?(true) }
            return ok
        }

        override func resignFirstResponder() -> Bool {
            keyRepeater.cancel()
            let ok = super.resignFirstResponder()
            if ok { onFocusChanged?(false) }
            return ok
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            if newWindow == nil {
                allowsFocus = false
                keyRepeater.cancel()
                if isFirstResponder {
                    _ = resignFirstResponder()
                }
            }
            super.willMove(toWindow: newWindow)
        }

        override func deleteBackward() {
            // 正在拼音预输入时交给系统输入法回删拼音字母;无预输入时直接发送远端退格
            if markedTextRange != nil {
                super.deleteBackward()
                return
            }
            if let current = text, !current.isEmpty {
                super.deleteBackward()
                text = ""
            }
            onBackspace?()
        }

        @objc private func handleEditingChanged() {
            // 预输入合成未上屏时绝不清空文本,保证中文拼音候选栏正常工作
            guard markedTextRange == nil else { return }
            guard let committed = text, !committed.isEmpty else { return }
            text = ""
            onCommitText?(committed)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if markedTextRange != nil {
                return true
            }
            if let current = text, !current.isEmpty {
                text = ""
                onCommitText?(current)
            }
            onReturn?()
            return false
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if markedTextRange != nil {
                super.pressesBegan(presses, with: event)
                return
            }
            var unhandled: Set<UIPress> = []
            for press in presses {
                guard let key = press.key else {
                    unhandled.insert(press)
                    continue
                }
                let repeats = RemoteHardwareKeyMap.repeatsWhileTyping(key.keyCode)
                if let onTerminalControlSequence, let seq = Self.terminalSequence(for: key) {
                    onTerminalControlSequence(seq)
                    if repeats {
                        keyRepeater.begin(key.keyCode) { [weak self] in self?.onTerminalControlSequence?(seq) }
                    }
                    continue
                }
                if let onDesktopHardwareKey {
                    let hasCommandOrCtrlOrAlt = !key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty
                    let isSpecial = RemoteHardwareKeyMap.specialScancode(for: key.keyCode) != nil
                    if (hasCommandOrCtrlOrAlt || isSpecial),
                       RemoteHardwareKeyMap.forward(key: key, sendTap: onDesktopHardwareKey) {
                        if repeats {
                            // 方向键、向前删除与翻页键按住连发（外接键盘的按键事件本身不会重复）
                            keyRepeater.begin(key.keyCode) { [weak self] in
                                guard let handler = self?.onDesktopHardwareKey else { return }
                                _ = RemoteHardwareKeyMap.forward(key: key, sendTap: handler)
                            }
                        }
                        continue
                    }
                }
                unhandled.insert(press)
            }
            if !unhandled.isEmpty {
                super.pressesBegan(unhandled, with: event)
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            for press in presses {
                if let key = press.key { keyRepeater.end(key.keyCode) }
            }
            super.pressesEnded(presses, with: event)
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            keyRepeater.cancel()
            super.pressesCancelled(presses, with: event)
        }

        private static func terminalSequence(for key: UIKey) -> String? {
            if key.modifierFlags.contains(.control) {
                let chars = key.charactersIgnoringModifiers.lowercased()
                if let scalar = chars.unicodeScalars.first, scalar.value >= 0x61 && scalar.value <= 0x7a {
                    let ctrlByte = UInt8(scalar.value - 0x60)
                    return String(UnicodeScalar(ctrlByte))
                }
            }
            switch key.keyCode {
            case .keyboardEscape: return "\u{1b}"
            case .keyboardTab: return key.modifierFlags.contains(.shift) ? "\u{1b}[Z" : "\t"
            case .keyboardUpArrow: return "\u{1b}[A"
            case .keyboardDownArrow: return "\u{1b}[B"
            case .keyboardRightArrow: return "\u{1b}[C"
            case .keyboardLeftArrow: return "\u{1b}[D"
            case .keyboardHome: return "\u{1b}[H"
            case .keyboardEnd: return "\u{1b}[F"
            case .keyboardPageUp: return "\u{1b}[5~"
            case .keyboardPageDown: return "\u{1b}[6~"
            case .keyboardDeleteForward: return "\u{1b}[3~"
            default: return nil
            }
        }
    }
}

/// 会话内键盘扩展条：修饰键单击单次 / 双击锁定（同步作用于键鼠点击与拖拽），常用键、方向键、F 键与组合键分页切换，
/// 退格与方向键长按连发；软键盘支持中文预输入与原生退格。
struct SessionKeyboardBar: View {
    var session: SessionService
    @Binding var typing: Bool
    var stageWidth: CGFloat = 0
    var deviceKind: Device.Kind? = nil
    var onClose: () -> Void = {}

    @State private var input = InteractionPrefs.shared
    @Environment(\.verticalSizeClass) private var verticalClass

    static let sentinel = "\u{200B}"

    enum SoftKeyEvent: Equatable {
        case none
        case backspace
        case text(String)
    }

    /// 解析隐藏输入框的文本变化，利用零宽哨兵准确识别软键盘退格。
    static func parseSoftInput(_ newValue: String) -> SoftKeyEvent {
        if newValue == sentinel { return .none }
        if newValue.isEmpty { return .backspace }
        if newValue.hasPrefix(sentinel) {
            let suffix = String(newValue.dropFirst(sentinel.count))
            return suffix.isEmpty ? .none : .text(suffix)
        }
        let cleaned = newValue.replacingOccurrences(of: sentinel, with: "")
        return cleaned.isEmpty ? .backspace : .text(cleaned)
    }

    private var singleRow: Bool {
        RCLayout.prefersSingleRowKeyboardBar(verticalSizeClass: verticalClass, availableWidth: stageWidth)
    }

    private var keyHeight: CGFloat { singleRow ? 32 : 36 }

    private var prefersPC: Bool {
        session.prefersPCShortcuts(deviceKind: deviceKind)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if singleRow {
                    HStack(spacing: 6) {
                        typingButton
                        divider
                        modifierKeys
                        divider
                        pageButton
                        pageKeys
                        divider
                        closeButton
                    }
                } else {
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            typingButton
                            divider
                            modifierKeys
                            Spacer(minLength: 4)
                            pageButton
                            closeButton
                        }
                        pageKeys
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, singleRow ? 7 : 9)

            IMECapableKeyCaptureField(
                isFocused: $typing,
                onCommitText: handleTypedChunk,
                onBackspace: { session.tapKey(RemoteScancode.backspace) },
                onReturn: { session.tapKey(RemoteScancode.enter) },
                onDesktopHardwareKey: { scancode, extraMods in
                    session.tapKey(scancode, modifiers: extraMods)
                }
            )
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
        .sessionChrome(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .frame(maxWidth: 920)
        .padding(.horizontal, 10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sessionbar")
    }

    private var divider: some View {
        Rectangle()
            .fill(SessionChrome.hairline)
            .frame(width: 1, height: keyHeight - 14)
    }

    // MARK: 软键盘与关闭

    private var typingButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            typing.toggle()
        } label: {
            HStack(spacing: 5) {
                RabbitIcon(.keyboard, size: 15)
                Text(typing ? "收起" : "打字")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .frame(height: keyHeight)
            .background(typing ? RCColor.accent : SessionChrome.controlStrong, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel(typing ? "收起系统键盘" : "打开系统键盘输入文字")
        .accessibilityIdentifier("sessionbar.typing")
    }

    private var closeButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onClose()
        } label: {
            RabbitIcon(.close, size: 12)
                .foregroundStyle(SessionChrome.secondaryText)
                .frame(width: 30, height: keyHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("关闭键盘扩展条")
        .accessibilityIdentifier("sessionbar.close")
    }

    // MARK: 修饰键

    private var modifierKeys: some View {
        HStack(spacing: 5) {
            ForEach(RemoteModifierKey.ordered(prefersPC: prefersPC)) { modifier in
                modifierButton(modifier)
            }
        }
    }

    private func modifierButton(_ modifier: RemoteModifierKey) -> some View {
        let mode = session.modifierLatch.mode(for: modifier.scancode)
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            session.toggleModifier(modifier.scancode)
        } label: {
            Text(modifier.symbol)
                .font(.system(size: singleRow ? 15 : 17, weight: .semibold))
                .frame(width: singleRow ? 34 : 38, height: keyHeight)
                .background(
                    mode == .locked ? RCColor.accent : (mode == .sticky ? RCColor.accent.opacity(0.32) : SessionChrome.control),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(mode == .sticky ? RCColor.accent : Color.clear, lineWidth: 1)
                }
                .overlay(alignment: .bottom) {
                    if let mode {
                        Capsule()
                            .fill(mode == .locked ? Color.white : RCColor.accent)
                            .frame(width: mode == .locked ? 14 : 5, height: 2.5)
                            .padding(.bottom, 3)
                    }
                }
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel(modifier.name)
        .accessibilityValue(mode == .locked ? "已锁定" : (mode == .sticky ? "单次生效" : "未按下"))
        .accessibilityHint("轻点单次生效，连按两次锁定")
        .accessibilityIdentifier("sessionbar.mod.\(modifier.name)")
    }

    // MARK: 分页按键

    private var pageButton: some View {
        Menu {
            Picker("按键分页", selection: $input.keyboardPage) {
                ForEach(SessionKeyPage.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(input.keyboardPage.label)
                    .font(.caption.weight(.semibold))
                RabbitIcon(.chevronDown, size: 9)
            }
            .padding(.horizontal, 9)
            .frame(minWidth: 58, minHeight: keyHeight)
            .background(SessionChrome.controlStrong, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        } primaryAction: {
            UISelectionFeedbackGenerator().selectionChanged()
            let pages = SessionKeyPage.allCases
            let index = pages.firstIndex(of: input.keyboardPage) ?? 0
            withAnimation(.snappy(duration: 0.18)) {
                input.keyboardPage = pages[(index + 1) % pages.count]
            }
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel("按键分页，当前为\(input.keyboardPage.label)")
        .accessibilityHint("轻点切换到下一页，长按选择分页")
        .accessibilityIdentifier("sessionbar.page")
    }

    private var pageKeys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if input.keyboardPage == .shortcuts {
                    ForEach(RemoteShortcut.all(prefersPC: prefersPC)) { shortcut in
                        shortcutButton(shortcut)
                    }
                } else {
                    ForEach(RemoteKeyCap.keys(for: input.keyboardPage)) { key in
                        keyButton(key)
                    }
                }
            }
            .padding(.horizontal, singleRow ? 2 : 0)
        }
        .scrollClipDisabled(false)
        .frame(height: keyHeight)
        .id(input.keyboardPage)
        .transition(.opacity)
    }

    private func keyCap(_ title: String, pressed: Bool) -> some View {
        Text(title)
            .font(singleRow ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minWidth: singleRow ? 38 : 42, minHeight: keyHeight)
            .background(pressed ? SessionChrome.controlStrong : SessionChrome.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder private func keyButton(_ key: RemoteKeyCap) -> some View {
        if key.repeats {
            SessionRepeatButton(action: { send(key.scancode) }) { pressed in
                keyCap(key.title, pressed: pressed)
            }
            .accessibilityLabel(key.spokenName)
            .accessibilityHint("按住连续发送")
            .accessibilityIdentifier("sessionbar.key.\(key.title)")
        } else {
            Button {
                send(key.scancode)
            } label: {
                keyCap(key.title, pressed: false)
            }
            .buttonStyle(SessionPressStyle())
            .accessibilityLabel(key.spokenName)
            .accessibilityIdentifier("sessionbar.key.\(key.title)")
        }
    }

    private func shortcutButton(_ shortcut: RemoteShortcut) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.tapKey(shortcut.key, modifiers: shortcut.modifiers)
        } label: {
            HStack(spacing: 5) {
                Text(shortcut.title)
                    .font(.caption.weight(.semibold))
                Text(shortcut.keys)
                    .font(.caption2.monospaced().weight(.medium))
                    .foregroundStyle(SessionChrome.highlight)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minHeight: keyHeight)
            .background(RCColor.accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(RCColor.accent.opacity(0.35), lineWidth: 1)
            }
        }
        .buttonStyle(SessionPressStyle())
        .accessibilityLabel("\(shortcut.title)，\(shortcut.keys)")
        .accessibilityIdentifier("sessionbar.combo.\(shortcut.title)")
    }

    private func send(_ scancode: UInt16) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        session.tapKey(scancode)
    }

    private func handleTypedChunk(_ chunk: String) {
        // 英文按键与中文等剪贴板粘贴片段按原始顺序依次发送
        if session.typeText(chunk, prefersPC: prefersPC) == .clipboardDisabled {
            ToastCenter.shared.show("中文与特殊字符需先在「控制中心 → 剪贴板」开启同步后才能输入")
        }
    }
}
