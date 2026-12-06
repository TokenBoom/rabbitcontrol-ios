import Network
import SwiftUI
import UIKit

/// 手动连接只接受数字 IP:端口或本账号九位设备码。
enum AssistTarget: Identifiable, Equatable {
    case direct(String), account(String)

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = text.replacingOccurrences(of: " ", with: "")
        if CoreClient.isValidDeviceID(digits) {
            self = .account(digits)
            return
        }
        guard let separator = text.lastIndex(of: ":"),
              let port = UInt16(text[text.index(after: separator)...]), port > 0 else { return nil }
        let host = String(text[..<separator])
        guard IPv4Address(host) != nil || (host.hasPrefix("[") && host.hasSuffix("]") && IPv6Address(String(host.dropFirst().dropLast())) != nil) else { return nil }
        self = .direct(text)
    }

    var id: String {
        switch self { case .direct(let value), .account(let value): value }
    }
    var address: String? { if case .direct(let addr) = self { addr } else { nil } }

    /// 当用户已输入合法 IP 但尚未填写端口时，返回补全默认端口 9901 后的地址。
    static func portCompletion(for raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, Self(text) == nil else { return nil }
        if text.hasSuffix(":") {
            let host = String(text.dropLast())
            if IPv4Address(host) != nil
                || (host.hasPrefix("[") && host.hasSuffix("]") && IPv6Address(String(host.dropFirst().dropLast())) != nil) {
                return "\(text)9901"
            }
            return nil
        }
        if !text.contains(":"), text.filter({ $0 == "." }).count == 3, IPv4Address(text) != nil {
            return "\(text):9901"
        }
        return nil
    }

    /// 判断输入是否仍处于合法前缀输入过程中（用于避免首字符即报红）。
    static func isTypingProgress(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, Self(text) == nil else { return false }

        let compact = text.replacingOccurrences(of: " ", with: "")
        if compact.utf8.allSatisfy({ (48...57).contains($0) }) {
            return compact.count < 9
        }

        guard !text.contains(" ") else { return false }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF.:[]")
        guard text.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }

        if !text.hasPrefix("[") {
            let colons = text.filter { $0 == ":" }.count
            if colons > 1 { return false }
            if let sep = text.lastIndex(of: ":") {
                let host = String(text[..<sep])
                guard IPv4Address(host) != nil else { return false }
                let portSlice = text[text.index(after: sep)...]
                if !portSlice.isEmpty {
                    guard let port = UInt16(portSlice), port > 0 else { return false }
                }
            }
        }
        return true
    }
}

/// 协助页会话是否正在全屏显示;RootView 据此隐藏悬浮底栏。
@Observable
final class AssistFlow {
    static let shared = AssistFlow()
    var sessionActive = false
}

struct AssistView: View {
    var embeddedInTab = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?
    @Namespace private var modeNamespace

    @State private var input = ""
    @State private var password = ""
    @State private var isPasswordVisible = false
    @State private var targetTouched = false
    @State private var errorShakeTrigger = 0
    @State private var mode: DeviceDetailView.SessionMode = .control
    @State private var target: AssistTarget?
    @State private var standaloneToolTarget: StandaloneAssistTool?

    private struct StandaloneAssistTool: Identifiable, Equatable {
        let target: AssistTarget
        let tool: DeviceDetailView.QuickTool
        var id: String { "\(target.id)-\(tool.rawValue)" }
    }
    @State private var containerWidth: CGFloat = 0
    @State private var history = TargetHistory.shared

    private enum Field: Hashable {
        case target
        case passwordSecure
        case passwordPlain
    }

    private var auth: AuthService { .shared }
    private var runtime: RuntimeService { .shared }
    private var landscape: Bool { verticalSizeClass == .compact && !typeSize.isAccessibilitySize }
    private var isRegularPad: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
    private var usesTwoColumns: Bool {
        RCLayout.prefersTwoColumnAssist(
            verticalSizeClass: verticalSizeClass,
            containerWidth: containerWidth,
            isAccessibilityType: typeSize.isAccessibilitySize
        )
    }
    private var isTargetFocused: Bool { focus == .target }
    private var isPasswordFocused: Bool { focus == .passwordSecure || focus == .passwordPlain }
    private var trimmedInput: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var parsed: AssistTarget? { AssistTarget(input) }
    private var canConnect: Bool { parsed != nil && problem == nil }

    private var digitOnlyCount: Int? {
        guard !trimmedInput.isEmpty else { return nil }
        let compact = trimmedInput.replacingOccurrences(of: " ", with: "")
        guard compact.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return compact.count
    }

    private var matchedAccountDevice: AccountDevice? {
        guard case .account(let id) = parsed else { return nil }
        return auth.devices.first { $0.deviceID.replacingOccurrences(of: " ", with: "") == id }
    }

    private var matchedDeviceIsLAN: Bool {
        guard case .account(let id) = parsed else { return false }
        return LANDiscoveryService.shared.directAddr(forDeviceID: id) != nil
    }

    private var problem: String? {
        guard !trimmedInput.isEmpty else { return nil }
        guard let parsed else { return "请输入九位设备 ID，或 IP 地址和端口（1–65535）。" }
        if case .account(let id) = parsed {
            guard auth.isLoggedIn else { return "请先登录账号以经信令连接九位设备 ID，或使用 IP:端口直连。" }
            if let own = runtime.deviceID?.replacingOccurrences(of: " ", with: ""), !own.isEmpty, own == id {
                return "不能远程连接当前本机设备。"
            }
            if let device = auth.devices.first(where: { $0.deviceID.replacingOccurrences(of: " ", with: "") == id }) {
                if device.disabled { return "设备「\(device.displayName)」已被停用，暂时无法连接。" }
                if !device.online { return "设备「\(device.displayName)」当前离线，请确认远端在线后再试。" }
                if !device.allowRemoteControl && !device.allowRemoteAssist {
                    return "设备「\(device.displayName)」未开启远程控制或远程协助权限。"
                }
            }
            // 不在当前账号设备列表中的 9 位码视为跨账号伙伴协助目标，放行经信令请求连接
        }
        return nil
    }

    /// 避免用户输入首字符时立即出现红色报错：合法前缀输入中且未失焦时不标红。
    private var activeErrorMessage: String? {
        guard let problem else { return nil }
        if parsed != nil { return problem }
        if targetTouched || !isTargetFocused || !AssistTarget.isTypingProgress(trimmedInput) {
            return problem
        }
        return nil
    }

    private var portSuggestion: String? {
        AssistTarget.portCompletion(for: trimmedInput)
    }

    var body: some View {
        scrollableAssistContent
            .navigationBarHidden(embeddedInTab)
            .navigationTitle("远程协助")
            .toolbar {
                if !embeddedInTab {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                            .accessibilityHidden(target != nil)
                            .accessibilityIdentifier("assist.close")
                    }
                }
            }
            .accessibilityHidden(target != nil || standaloneToolTarget != nil)
            .fullScreenCover(item: $target, onDismiss: {
                AssistFlow.shared.sessionActive = false
                password = ""
                isPasswordVisible = false
                SessionService.shared.close()
            }) { target in
                SessionView(
                    device: resolvedSessionDevice(for: target),
                    mode: mode,
                    directAddr: target.address,
                    connectionPassword: password
                )
            }
            .fullScreenCover(item: $standaloneToolTarget, onDismiss: {
                AssistFlow.shared.sessionActive = false
                SessionService.shared.close()
            }) { item in
                StandaloneToolSessionView(
                    device: resolvedSessionDevice(for: item.target),
                    tool: item.tool,
                    directAddr: item.target.address,
                    initialPassword: password
                )
            }
            .onChange(of: target != nil || standaloneToolTarget != nil) {
                AssistFlow.shared.sessionActive = (target != nil || standaloneToolTarget != nil)
            }
    }

    private var scrollableAssistContent: some View {
        let topPad: CGFloat = isRegularPad ? 20 : (landscape ? 10 : 8)
        return ScrollView {
            adaptiveLayoutContent
                .padding(.horizontal, isRegularPad ? 24 : 16)
                .padding(.top, topPad)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if focus != nil { focus = nil }
                        }
                }
        }
        .onGeometryChange(for: CGFloat.self) { geo in
            geo.size.width
        } action: { newWidth in
            containerWidth = newWidth
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(RCColor.bgPage)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: focus) { oldValue, newValue in
            if oldValue == .target, newValue != .target, !trimmedInput.isEmpty {
                withAnimation(.easeOut(duration: 0.16)) {
                    targetTouched = true
                }
            }
        }
        .onChange(of: input) {
            if trimmedInput.isEmpty { targetTouched = false }
        }
        .animation(.snappy(duration: 0.2), value: focus != nil)
    }

    @ViewBuilder
    private var adaptiveLayoutContent: some View {
        if usesTwoColumns {
            VStack(alignment: .leading, spacing: landscape ? 14 : 20) {
                headerRow
                HStack(alignment: .top, spacing: 20) {
                    connectionConsoleCard
                        .frame(maxWidth: 460)
                    VStack(alignment: .leading, spacing: 20) {
                        historySection
                        guideSection
                    }
                    .frame(maxWidth: 420)
                }
            }
            .frame(maxWidth: 900)
        } else {
            VStack(alignment: .leading, spacing: 22) {
                headerRow
                connectionConsoleCard
                historySection
                guideSection
            }
            .frame(maxWidth: 540)
        }
    }

    // MARK: - 顶部栏

    private var headerRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text("远程协助")
                    .font(landscape ? .title.bold() : .largeTitle.bold())
                    .foregroundStyle(RCColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                RCStatusChip(
                    text: runtime.signalStatus.text,
                    tone: runtime.signalStatus.tone,
                    pulsing: runtime.signalStatus.tone == .warning
                )
            }
            Text("输入伙伴的设备 ID 或主机地址，发起远程控制或屏幕查看")
                .font(.subheadline)
                .foregroundStyle(RCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 一体化连接控制台

    private var connectionConsoleCard: some View {
        VStack(alignment: .leading, spacing: landscape ? 12 : 14) {
            VStack(alignment: .leading, spacing: 8) {
                targetField
                targetFeedbackView
                    .padding(.horizontal, 2)
            }

            modeSelector

            passwordField

            connectButton
                .padding(.top, 2)

            if canConnect, mode == .control, let parsed {
                quickTools(for: parsed)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(landscape ? 16 : 18)
        .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 16, y: 6)
        .loginShake(trigger: errorShakeTrigger)
        .animation(.snappy(duration: 0.24), value: canConnect)
        .animation(.snappy(duration: 0.24), value: mode)
        .animation(.easeOut(duration: 0.16), value: activeErrorMessage)
    }

    private var targetField: some View {
        LoginFieldShell(
            icon: targetLeadingIcon,
            label: "连接目标",
            isFocused: isTargetFocused,
            isRaised: isTargetFocused || !input.isEmpty,
            tone: activeErrorMessage != nil ? .error : (canConnect ? .valid : .normal),
            onTap: { focus = .target }
        ) {
            TextField("", text: $input, prompt: isTargetFocused ? Text(verbatim: "九位设备 ID 或 IP:端口") : nil)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .target)
                .submitLabel(.go)
                .onSubmit(handleTargetSubmit)
                .font(.body.monospacedDigit())
                .accessibilityLabel("连接目标")
                .accessibilityIdentifier("assist.partnerID")
        } accessory: {
            if input.isEmpty {
                PasteButton(payloadType: String.self) { items in
                    guard let raw = items.first else { return }
                    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    let compact = clean.replacingOccurrences(of: " ", with: "")
                    input = (compact.count == 9 && compact.allSatisfy(\.isNumber)) ? Self.display(compact) : clean
                    targetTouched = true
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(RCColor.accent)
            } else {
                LoginClearButton(label: "清除连接目标") {
                    input = ""
                    targetTouched = false
                    focus = .target
                }
            }
        }
    }

    @ViewBuilder
    private var targetFeedbackView: some View {
        if let error = activeErrorMessage {
            RCFormHint(text: error, tone: .negative)
                .padding(.horizontal, -4)
        } else if let accountDevice = matchedAccountDevice {
            HStack(spacing: 8) {
                feedbackBadge("账号设备", tint: RCColor.online)
                Circle()
                    .fill(RCColor.online)
                    .frame(width: 6, height: 6)
                Text(accountDevice.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(matchedDeviceIsLAN ? "LAN 加速" : "在线可连")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(RCColor.online)
            }
            .transition(.opacity)
        } else if case .account(let id) = parsed {
            HStack(spacing: 8) {
                feedbackBadge("伙伴设备", tint: RCColor.accent)
                Text("\(Self.display(id)) · 经信令发起协助，需对方验证码或同意")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(RCColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .transition(.opacity)
        } else if case .direct(let addr) = parsed {
            HStack(spacing: 8) {
                feedbackBadge("IP 直连", tint: RCColor.accent)
                Text("直连地址已就绪 · \(addr)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(RCColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .transition(.opacity)
        } else if let suggested = portSuggestion {
            HStack(spacing: 8) {
                Text("还需输入端口号（1–65535）")
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                Spacer(minLength: 4)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    input = suggested
                } label: {
                    Text("补全 :9901")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(RCColor.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RCColor.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .transition(.opacity)
        } else if let count = digitOnlyCount, count < 9 {
            HStack(spacing: 8) {
                feedbackBadge("\(count) / 9 位", tint: RCColor.textSecondary)
                Text("继续输入九位设备 ID")
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                Spacer(minLength: 0)
            }
        } else {
            Text("示例：604 928 235 或 192.168.1.10:9901")
                .font(.caption.monospacedDigit())
                .foregroundStyle(RCColor.textSecondary)
        }
    }

    private func feedbackBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private var targetLeadingIcon: RabbitIcon.Name {
        if let accountDevice = matchedAccountDevice {
            return Device.Kind(osString: accountDevice.os).icon
        }
        if trimmedInput.contains(":") || trimmedInput.contains(".") || trimmedInput.hasPrefix("[") {
            return .server
        }
        return .computer
    }

    // MARK: - 会话模式与连接密码

    private var modeSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                modeSegment(.control, title: "远程控制", icon: .cursor, id: "assist.mode.control")
                modeSegment(.watch, title: "仅查看", icon: .eye, id: "assist.mode.watch")
            }
            .padding(4)
            .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
            }

            Text(mode == .watch ? "只读观看远端屏幕，不会发送任何键鼠操作" : "完整键鼠操控，可同时使用文件传输、终端与端口映射")
                .font(.caption)
                .foregroundStyle(RCColor.textSecondary)
                .contentTransition(.opacity)
                .padding(.horizontal, 2)
        }
    }

    private func modeSegment(_ option: DeviceDetailView.SessionMode, title: String,
                             icon: RabbitIcon.Name, id: String) -> some View {
        let selected = mode == option
        return Button {
            guard mode != option else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.25)) {
                mode = option
            }
        } label: {
            HStack(spacing: 6) {
                RabbitIcon(icon, size: 16)
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? RCColor.accent : RCColor.textSecondary)
            .frame(maxWidth: .infinity, minHeight: landscape ? 36 : 40)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LoginPalette.fieldFocusFill)
                        .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "assist.mode", in: modeNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var passwordField: some View {
        LoginFieldShell(
            icon: .lock,
            label: "连接密码（选填）",
            isFocused: isPasswordFocused,
            isRaised: isPasswordFocused || !password.isEmpty,
            onTap: focusPassword
        ) {
            ZStack {
                SecureField("", text: $password, prompt: isPasswordFocused ? Text("对方未设置密码时留空") : nil)
                    .textContentType(.password)
                    .focused($focus, equals: .passwordSecure)
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .opacity(isPasswordVisible ? 0 : 1)
                    .allowsHitTesting(!isPasswordVisible)
                    .accessibilityHidden(isPasswordVisible)
                    .accessibilityLabel("连接密码")
                    .accessibilityIdentifier("assist.password")

                TextField("", text: $password, prompt: isPasswordFocused ? Text("对方未设置密码时留空") : nil)
                    .textContentType(.password)
                    .focused($focus, equals: .passwordPlain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .opacity(isPasswordVisible ? 1 : 0)
                    .allowsHitTesting(isPasswordVisible)
                    .accessibilityHidden(!isPasswordVisible)
                    .accessibilityLabel("连接密码")
                    .accessibilityIdentifier("assist.password")
            }
        } accessory: {
            Button {
                togglePasswordVisibility()
            } label: {
                RabbitIcon(isPasswordVisible ? .eyeOff : .eye, size: 18)
                    .foregroundStyle(isPasswordVisible ? RCColor.accent : RCColor.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPasswordVisible ? "隐藏密码" : "显示密码")
            .accessibilityIdentifier("assist.togglePassword")
        }
    }

    private var connectButton: some View {
        Button(action: connect) {
            HStack(spacing: 8) {
                RabbitIcon(mode == .watch ? .eye : .cursor, size: 17)
                Text(mode == .watch ? "查看设备屏幕" : "开始远控")
            }
        }
        .buttonStyle(LoginPrimaryButtonStyle(enabled: canConnect, height: landscape ? 48 : 52))
        .disabled(!canConnect)
        .accessibilityIdentifier("assist.connect")
    }

    private func quickTools(for parsed: AssistTarget) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                RCColor.divider.frame(height: 0.5)
                Text("或仅打开工具，无需桌面画面")
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                    .fixedSize()
                RCColor.divider.frame(height: 0.5)
            }
            HStack(spacing: 8) {
                quickAssistToolButton("文件传输", icon: .fileTransfer, id: "assist.tool.files") {
                    focus = nil
                    standaloneToolTarget = StandaloneAssistTool(target: parsed, tool: .files)
                }
                quickAssistToolButton("远程终端", icon: .terminal, id: "assist.tool.terminal") {
                    focus = nil
                    standaloneToolTarget = StandaloneAssistTool(target: parsed, tool: .terminal)
                }
                quickAssistToolButton("端口映射", icon: .portMap, id: "assist.tool.portmap") {
                    focus = nil
                    standaloneToolTarget = StandaloneAssistTool(target: parsed, tool: .portMapping)
                }
            }
        }
    }

    private func quickAssistToolButton(_ title: String, icon: RabbitIcon.Name, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                RabbitIcon(icon, size: 20)
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(RCColor.accent)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RCColor.bgToolTile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(RCColor.toolTileStroke, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: - 收藏/最近连接与连接说明

    private var historySection: some View {
        let items = history.ordered
        let limit = usesTwoColumns ? 6 : 4
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("收藏与最近连接")
                    .font(.headline)
                    .foregroundStyle(RCColor.textPrimary)
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(RCColor.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(RCColor.bgWindow, in: Capsule())
                }
                Spacer(minLength: 8)
                if !items.isEmpty {
                    NavigationLink {
                        ConnectionHistoryView(onSelect: applyHistoryTarget)
                    } label: {
                        HStack(spacing: 3) {
                            Text("全部")
                            RabbitIcon(.chevronRight, size: 11)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RCColor.accent)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("assist.history.all")
                }
            }
            .padding(.horizontal, 4)

            if items.isEmpty {
                HStack(spacing: 12) {
                    RCIconTile(icon: .history, tint: RCTint.slate, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("暂无连接记录")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(RCColor.textPrimary)
                        Text("成功建立远程会话后会自动保存在这里，点选即可一键回填。")
                            .font(.caption)
                            .foregroundStyle(RCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
                }
                .accessibilityElement(children: .combine)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.prefix(limit).enumerated()), id: \.element) { index, raw in
                        if index > 0 {
                            RCColor.divider
                                .frame(height: 0.5)
                                .padding(.leading, 62)
                        }
                        historyRow(raw)
                    }
                }
                .padding(.vertical, 4)
                .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
                }
            }
        }
    }

    private func historyRow(_ raw: String) -> some View {
        let item = AssistHistoryItem(raw: raw, devices: auth.devices)
        let isSelected = trimmedInput.replacingOccurrences(of: " ", with: "") == raw.replacingOccurrences(of: " ", with: "")
        let favorite = history.isFavorite(raw)
        return AssistHistoryRow(
            item: item,
            recency: history.lastConnectedText(raw),
            isFavorite: favorite,
            isSelected: isSelected,
            onSelect: { applyHistoryTarget(raw) },
            onToggleFavorite: {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.snappy(duration: 0.25)) { history.toggleFavorite(raw) }
            }
        )
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .contextMenu {
            Button {
                history.toggleFavorite(raw)
            } label: {
                Label(favorite ? "取消收藏" : "收藏", rabbitIcon: favorite ? .star : .starFilled)
            }
            Button(role: .destructive) {
                withAnimation(.snappy(duration: 0.25)) { history.remove(raw) }
            } label: {
                Label("删除记录", rabbitIcon: .trash)
            }
        }
    }

    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("连接方式")
                .font(.headline)
                .foregroundStyle(RCColor.textPrimary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                guideRow(
                    icon: .computer,
                    tint: RCTint.blue,
                    title: "九位设备 ID",
                    detail: "连接本账号或伙伴的在线设备，经信令建立会话，同一局域网自动启用 LAN 加速。"
                )
                RCColor.divider
                    .frame(height: 0.5)
                    .padding(.leading, 62)
                guideRow(
                    icon: .server,
                    tint: RCTint.green,
                    title: "IP:端口直连",
                    detail: "通过局域网或公网地址直接建立会话，不依赖账号信令状态，默认端口 9901。"
                )
            }
            .padding(.vertical, 4)
            .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
            }
        }
    }

    private func guideRow(icon: RabbitIcon.Name, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RCIconTile(icon: icon, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 动作与辅助

    private func focusPassword() {
        focus = isPasswordVisible ? .passwordPlain : .passwordSecure
    }

    private func togglePasswordVisibility() {
        let wasPasswordFocused = isPasswordFocused
        isPasswordVisible.toggle()
        if wasPasswordFocused {
            let nextField: Field = isPasswordVisible ? .passwordPlain : .passwordSecure
            Task { @MainActor in
                focus = nextField
            }
        }
    }

    private func applyHistoryTarget(_ raw: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        input = AssistHistoryItem(raw: raw, devices: auth.devices).formatted
        targetTouched = true
        focus = nil
    }

    private func handleTargetSubmit() {
        if canConnect {
            connect()
        } else if !trimmedInput.isEmpty {
            withAnimation(.easeOut(duration: 0.16)) {
                targetTouched = true
            }
            errorShakeTrigger += 1
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func connect() {
        guard let parsed, problem == nil else { return }
        focus = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        target = parsed
    }

    private func resolvedSessionDevice(for target: AssistTarget) -> Device {
        if case .account(let id) = target,
           let account = auth.devices.first(where: { $0.deviceID.replacingOccurrences(of: " ", with: "") == id }) {
            let isLAN = LANDiscoveryService.shared.directAddr(forDeviceID: id) != nil
            return Device(
                id: account.deviceID,
                name: account.displayName,
                kind: Device.Kind(osString: account.os),
                online: account.online,
                isLocal: isLAN,
                wallpaper: Device.Wallpaper(hashSeed: account.deviceID)
            )
        }
        return Device(
            id: target.id,
            name: target.id,
            kind: .mac,
            online: true,
            isLocal: false,
            wallpaper: .coast
        )
    }

    /// 九位码按 3-3-3 分组显示,直连地址原样。
    static func display(_ item: String) -> String {
        guard item.count == 9, item.allSatisfy(\.isNumber) else { return item }
        let chars = Array(item)
        return "\(String(chars[0..<3])) \(String(chars[3..<6])) \(String(chars[6..<9]))"
    }
}
