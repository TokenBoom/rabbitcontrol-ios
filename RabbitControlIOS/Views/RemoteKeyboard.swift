import SwiftUI

/// 远程键盘：按美式键位发送文本、常用组合键与全部功能键（自动适配被控端 macOS / Windows 键位）。
struct RemoteKeyboard: View {
    var session: SessionService
    var deviceKind: Device.Kind? = nil
    @State private var text = ""
    @State private var modifier: UInt16 = 0
    @State private var feedback: String?

    private var prefersPC: Bool {
        session.prefersPCShortcuts(deviceKind: deviceKind)
    }

    private var strokes: [RemoteKeys.Stroke]? {
        guard text.count <= 80 else { return nil }
        return RemoteKeys.strokes(for: text)
    }

    private var modifierOptions: [(String, UInt16)] {
        [("无", 0)] + RemoteModifierKey.ordered(prefersPC: prefersPC).map { ($0.symbol, $0.scancode) }
    }

    var body: some View {
        Form {
            Section {
                TextField("按美式键位输入英文、数字与符号", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(send)
                    .accessibilityIdentifier("remoteKeyboard.text")
                VStack(alignment: .leading, spacing: 8) {
                    Text("同时按住")
                        .font(.subheadline)
                        .foregroundStyle(RCColor.textSecondary)
                    Picker("同时按住", selection: $modifier) {
                        ForEach(modifierOptions, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.vertical, 2)
                HStack {
                    Text("\(text.count) / 80")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(text.count > 80 ? RCColor.danger : RCColor.textSecondary)
                    Spacer()
                    Button("发送到远端", action: send)
                        .buttonStyle(.borderedProminent)
                        .disabled(text.isEmpty || strokes == nil)
                        .accessibilityIdentifier("remoteKeyboard.send")
                }
                if strokes == nil {
                    RCFormHint(text: "仅支持美式键位字符，单次最多 80 个；中文等文本请通过「剪贴板」同步后粘贴。", tone: .warning)
                } else if let feedback {
                    RCFormHint(text: feedback)
                }
            } header: {
                Text("发送文本")
            }

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                    ForEach(RemoteShortcut.all(prefersPC: prefersPC)) { shortcut in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            session.tapKey(shortcut.key, modifiers: shortcut.modifiers)
                            feedback = "已发送「\(shortcut.title)」\(shortcut.keys)。"
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(shortcut.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(RCColor.textPrimary)
                                Text(shortcut.keys)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(RCColor.accent)
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(shortcut.title)，\(shortcut.keys)")
                        .accessibilityIdentifier("remoteKeyboard.combo.\(shortcut.title)")
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("常用组合键")
            } footer: {
                Text("已按被控端系统（\(prefersPC ? "Windows / Linux" : "macOS")）自动适配，点击直接发送。")
            }

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 8)], spacing: 8) {
                    ForEach(RemoteKeyCap.basic + RemoteKeyCap.navigation + RemoteKeyCap.function) { key in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            session.tapKey(key.scancode, modifiers: modifiers(shift: false))
                        } label: {
                            Text(key.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(RCColor.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key.spokenName)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("功能键")
            } footer: {
                Text("配合上方「同时按住」可发送带修饰键的功能键，例如 ⌥ + F4。")
            }
        }
        .rcGroupedPage()
        .navigationTitle("远程键盘")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    private func send() {
        guard !text.isEmpty, let strokes else { return }
        for stroke in strokes {
            session.tapKey(stroke.key, modifiers: modifiers(shift: stroke.shift))
        }
        feedback = "已将 \(text.count) 个字符发送到远端。"
        text = ""
    }

    private func modifiers(shift: Bool) -> [UInt16] {
        (modifier == 0 ? [] : [modifier]) + (shift && modifier != RemoteScancode.shift ? [RemoteScancode.shift] : [])
    }
}
