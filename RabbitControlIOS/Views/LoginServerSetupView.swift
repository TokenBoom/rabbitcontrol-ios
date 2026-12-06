import SwiftUI
import UIKit

/// 登录前的服务器引导：填写自托管服务器地址 → 检测连接（延迟、协议、证书指纹与注册策略）→ 确认使用。
///
/// 支持直接粘贴 `https://host:port` 形式的完整地址，检测前自动拆分出协议与 API 端口。
struct LoginServerSetupView: View {
    var canGoBack: Bool
    var compact: Bool
    var focus: FocusState<LoginField?>.Binding
    var onBack: () -> Void
    var onConnected: () -> Void
    /// 检测结果、错误或高级设置展开后，请求外层把表单末尾滚入可视区域。
    var onReveal: () -> Void

    @State private var address = ""
    @State private var useHTTPS = true
    @State private var showsAdvanced = false
    @State private var name = ""
    @State private var apiPort = "21118"
    @State private var signalPort = "21116"
    @State private var relayPort = "21117"
    @State private var addressTouched = false
    @State private var isProbing = false
    @State private var verified: Verification?
    @State private var probeError: RCUiError?
    @State private var shakeTrigger = 0

    private var auth: AuthService { .shared }

    private struct Verification: Equatable {
        var target: AuthService.ServerTarget
        var latency: Int
        var upgradedToHTTPS: Bool
        var signature: String
    }

    /// 输入签名：任何影响连接目标的输入变化都会使已完成的检测失效。
    private var signature: String {
        [address.trimmingCharacters(in: .whitespacesAndNewlines), "\(useHTTPS)", apiPort, signalPort, relayPort]
            .joined(separator: "|")
    }

    private var activeVerification: Verification? {
        verified?.signature == signature ? verified : nil
    }

    private var parsedAddress: Result<LoginValidation.ServerAddress, LoginValidation.ServerAddressIssue> {
        LoginValidation.parseServerAddress(address)
    }

    private var addressIssue: LoginValidation.ServerAddressIssue? {
        if case .failure(let issue) = parsedAddress { return issue }
        return nil
    }

    private var showsAddressIssue: Bool {
        guard let addressIssue else { return false }
        return addressTouched && (addressIssue != .empty || focus.wrappedValue != .serverAddress)
    }

    private var portIssue: String? {
        let ports = [("API", apiPort), ("信令", signalPort), ("中继", relayPort)]
        for (label, value) in ports where LoginValidation.parsePort(value.trimmingCharacters(in: .whitespaces)) == nil {
            return "\(label)端口必须是 1–65535 的整数"
        }
        return nil
    }

    /// 粘贴完整地址时提示将要采用的协议与端口。
    private var recognizedHint: String? {
        guard case .success(let parsed) = parsedAddress, parsed.port != nil || parsed.prefersHTTPS != nil else {
            return nil
        }
        var parts: [String] = []
        if let https = parsed.prefersHTTPS { parts.append(https ? "HTTPS" : "HTTP") }
        if let port = parsed.port { parts.append("API 端口 \(port)") }
        return "已识别 \(parsed.host) · \(parts.joined(separator: " · "))"
    }

    private var usesDefaultAdvanced: Bool {
        name.trimmingCharacters(in: .whitespaces).isEmpty
            && apiPort == "21118" && signalPort == "21116" && relayPort == "21117"
    }

    private var canProbe: Bool { !isProbing && addressIssue == nil && portIssue == nil }
    private var primaryEnabled: Bool { activeVerification != nil ? !isProbing : canProbe }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            header

            VStack(alignment: .leading, spacing: 12) {
                addressField
                optionsGroup
            }

            if let verification = activeVerification {
                resultCard(verification)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if let probeError {
                RCInlineErrorView(error: probeError, onDismiss: { self.probeError = nil })
                    .accessibilityIdentifier("login.server.error")
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            primaryButton

            #if targetEnvironment(simulator)
            Button(action: useLocalDebugServer) {
                Text("使用本机调试服务（127.0.0.1）")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(RCColor.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isProbing)
            .accessibilityIdentifier("login.server.useLocal")
            #endif
        }
        .loginShake(trigger: shakeTrigger)
        .animation(.snappy(duration: 0.25), value: activeVerification)
        .animation(.snappy(duration: 0.25), value: probeError)
        .animation(.snappy(duration: 0.25), value: showsAdvanced)
        .animation(.easeOut(duration: 0.16), value: showsAddressIssue)
        .onChange(of: focus.wrappedValue) { oldValue, _ in
            if oldValue == .serverAddress, !address.isEmpty { addressTouched = true }
        }
        .onChange(of: signature) {
            if probeError != nil { probeError = nil }
        }
    }

    // MARK: - 组成部分

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if canGoBack {
                Button(action: onBack) {
                    HStack(spacing: 3) {
                        RabbitIcon(.chevronRight, size: 13)
                            .rotationEffect(.degrees(180))
                        Text("返回登录")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(RCColor.accent)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isProbing)
                .accessibilityIdentifier("login.server.back")
            }
            Text(canGoBack ? "添加服务器" : "连接服务器")
                .font(.title2.weight(.bold))
                .foregroundStyle(RCColor.textPrimary)
            Text("填写自托管服务器地址，检测连接后即可登录")
                .font(.subheadline)
                .foregroundStyle(RCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var addressField: some View {
        let focused = focus.wrappedValue == .serverAddress
        return VStack(alignment: .leading, spacing: 6) {
            LoginFieldShell(
                icon: .server,
                label: "服务器地址",
                isFocused: focused,
                isRaised: focused || !address.isEmpty,
                tone: showsAddressIssue ? .error : (activeVerification != nil ? .valid : .normal),
                onTap: { focus.wrappedValue = .serverAddress }
            ) {
                TextField("", text: $address, prompt: focused ? Text(verbatim: "rc.example.com 或 192.168.1.10") : nil)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(primaryAction)
                    .focused(focus, equals: .serverAddress)
                    .disabled(isProbing)
                    .accessibilityLabel("服务器地址")
                    .accessibilityIdentifier("login.server.address")
            } accessory: {
                if !address.isEmpty && !isProbing && (focused || showsAddressIssue) {
                    LoginClearButton(label: "清除服务器地址") {
                        address = ""
                        addressTouched = false
                        focus.wrappedValue = .serverAddress
                    }
                    .accessibilityIdentifier("login.server.clearAddress")
                } else if activeVerification != nil {
                    RabbitIcon(.checkmark, size: 15)
                        .foregroundStyle(RCColor.online)
                        .accessibilityHidden(true)
                }
            }

            if showsAddressIssue, let addressIssue {
                Text(addressIssue.message)
                    .font(.caption)
                    .foregroundStyle(RCColor.danger)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
                    .accessibilityIdentifier("login.server.addressIssue")
            } else if let recognizedHint {
                Text(recognizedHint)
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var optionsGroup: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RabbitIcon(.security, size: 18)
                    .foregroundStyle(useHTTPS ? RCColor.online : RCColor.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("HTTPS 加密连接")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RCColor.textPrimary)
                    Text(useHTTPS ? "首次连接将固定服务器证书指纹" : "明文传输，仅建议在可信局域网使用")
                        .font(.caption)
                        .foregroundStyle(useHTTPS ? RCColor.textSecondary : RCColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("HTTPS 加密连接", isOn: $useHTTPS)
                    .labelsHidden()
                    .tint(RCColor.accent)
                    .disabled(isProbing)
                    .accessibilityIdentifier("login.server.https")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            RCColor.divider
                .frame(height: 0.5)
                .padding(.leading, 44)

            Button {
                focus.wrappedValue = nil
                showsAdvanced.toggle()
                if showsAdvanced { onReveal() }
            } label: {
                HStack(spacing: 12) {
                    RabbitIcon(.settings, size: 18)
                        .foregroundStyle(RCColor.textSecondary)
                    Text("高级设置")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RCColor.textPrimary)
                    Spacer(minLength: 8)
                    Text(usesDefaultAdvanced ? "默认端口" : "已自定义")
                        .font(.caption)
                        .foregroundStyle(usesDefaultAdvanced ? RCColor.textSecondary : RCColor.accent)
                    RabbitIcon(.chevronDown, size: 13)
                        .foregroundStyle(RCColor.textSecondary)
                        .rotationEffect(.degrees(showsAdvanced ? 180 : 0))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isProbing)
            .accessibilityValue(showsAdvanced ? "已展开" : "已收起")
            .accessibilityIdentifier("login.server.advanced")

            if showsAdvanced {
                advancedFields
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var advancedFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            smallField(title: "备注名称（选填）", text: $name, prompt: "如 公司 / 家里", field: .serverName, id: "login.server.name")
                .textInputAutocapitalization(.never)
            HStack(spacing: 8) {
                smallField(title: "API 端口", text: $apiPort, prompt: "21118", field: .apiPort, id: "login.server.apiPort", numeric: true)
                smallField(title: "信令端口", text: $signalPort, prompt: "21116", field: .signalPort, id: "login.server.signalPort", numeric: true)
                smallField(title: "中继端口", text: $relayPort, prompt: "21117", field: .relayPort, id: "login.server.relayPort", numeric: true)
            }
            if let portIssue {
                Text(portIssue)
                    .font(.caption)
                    .foregroundStyle(RCColor.danger)
            }
        }
    }

    private func smallField(
        title: String,
        text: Binding<String>,
        prompt: String,
        field: LoginField,
        id: String,
        numeric: Bool = false
    ) -> some View {
        let focused = focus.wrappedValue == field
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(RCColor.textSecondary)
                .lineLimit(1)
            TextField("", text: text, prompt: Text(verbatim: prompt))
                .font(numeric ? .subheadline.monospacedDigit() : .subheadline)
                .keyboardType(numeric ? .numberPad : .default)
                .autocorrectionDisabled()
                .focused(focus, equals: field)
                .disabled(isProbing)
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(focused ? RCColor.accent : LoginPalette.fieldStroke, lineWidth: focused ? 1.5 : 1)
                }
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resultCard(_ verification: Verification) -> some View {
        let target = verification.target
        let registrationOpen = auth.isRegistrationAllowed(for: target)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RabbitIcon(.checkmark, size: 12)
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RCColor.online, in: Circle())
                Text("连接成功")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                Text(verbatim: "\(verification.latency) ms")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(RCColor.online)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RCColor.online.opacity(0.14), in: Capsule())
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 6) {
                resultRow("地址", value: "\(target.host):\(target.effectiveAPIPort)", monospaced: true)
                resultRow(
                    "协议",
                    value: target.useHTTPS
                        ? (verification.upgradedToHTTPS ? "HTTPS（已自动升级）" : "HTTPS 加密")
                        : "HTTP 未加密",
                    tint: target.useHTTPS ? nil : RCColor.warning
                )
                resultRow("注册", value: registrationOpen ? "开放自助注册" : "未开放，需管理员开通账号")
            }

            if let fingerprint = target.caFingerprintSha256, !fingerprint.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("证书指纹 SHA-256 · 可与管理员核对")
                        .font(.caption)
                        .foregroundStyle(RCColor.textSecondary)
                    Text(LoginValidation.formattedFingerprint(fingerprint))
                        .font(.caption2.monospaced())
                        .foregroundStyle(RCColor.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RCColor.online.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(RCColor.online.opacity(0.3), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("login.server.result")
    }

    private func resultRow(_ title: String, value: String, monospaced: Bool = false, tint: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundStyle(RCColor.textSecondary)
                .frame(width: 30, alignment: .leading)
            Text(value)
                .font(monospaced ? .caption.monospaced() : .caption)
                .foregroundStyle(tint ?? RCColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }

    private var primaryButton: some View {
        Button(action: primaryAction) {
            HStack(spacing: 8) {
                if isProbing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text("正在检测连接…")
                } else if activeVerification != nil {
                    Text("使用此服务器")
                    RabbitIcon(.arrowRight, size: 16)
                } else {
                    Text("检测连接")
                }
            }
        }
        .buttonStyle(LoginPrimaryButtonStyle(enabled: primaryEnabled || isProbing, height: compact ? 48 : 52))
        .disabled(!primaryEnabled)
        .id(LoginScrollAnchor.formEnd)
        .accessibilityIdentifier("login.server.probe")
    }

    // MARK: - 动作

    private func primaryAction() {
        if let verification = activeVerification {
            useServer(verification)
        } else {
            probe()
        }
    }

    private func probe() {
        addressTouched = true
        guard !isProbing, case .success(let parsed) = parsedAddress else { return }
        let https = parsed.prefersHTTPS ?? useHTTPS
        guard let api = parsed.port ?? LoginValidation.parsePort(apiPort.trimmingCharacters(in: .whitespaces)),
              let signal = LoginValidation.parsePort(signalPort.trimmingCharacters(in: .whitespaces)),
              let relay = LoginValidation.parsePort(relayPort.trimmingCharacters(in: .whitespaces)) else {
            showsAdvanced = true
            onReveal()
            return
        }
        // 粘贴的完整地址规整为主机名，并把识别出的协议与端口同步到对应控件
        address = parsed.host
        useHTTPS = https
        apiPort = String(api)

        let candidate = AuthService.ServerTarget(
            host: parsed.host,
            useHTTPS: https,
            apiPort: api,
            signalPort: signal,
            relayPort: relay
        )
        focus.wrappedValue = nil
        isProbing = true
        probeError = nil
        verified = nil
        Task {
            let result = await auth.probeServer(candidate)
            isProbing = false
            switch result {
            case .success(let probed):
                var target = probed.target
                target.signalPort = signal
                target.relayPort = relay
                useHTTPS = target.useHTTPS
                verified = Verification(
                    target: target,
                    latency: probed.latency,
                    upgradedToHTTPS: !https && target.useHTTPS,
                    signature: signature
                )
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .failure(let error):
                probeError = error.uiError
                shakeTrigger += 1
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            onReveal()
        }
    }

    private func useServer(_ verification: Verification) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        auth.saveServer(name: cleanName.isEmpty ? nil : cleanName, target: verification.target)
        auth.serverTarget = verification.target
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onConnected()
    }

    #if targetEnvironment(simulator)
    /// 模拟器可直连宿主 Mac 上的本机服务，便于开发调试与 UI 回归测试。
    private func useLocalDebugServer() {
        auth.rememberServer(.local, name: "本机调试服务")
        auth.serverTarget = .local
        onConnected()
    }
    #endif
}
