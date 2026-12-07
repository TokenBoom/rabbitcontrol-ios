import SwiftUI

/// 出站网络代理配置页（支持直连、系统代理、手动 HTTP CONNECT / SOCKS5 代理）。
struct ProxySettingsView: View {
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var mode: ProxyConfigStore.Mode
    @State private var proxyProtocol: ProxyConfigStore.ProxyProtocol
    @State private var host: String
    @State private var portText: String
    @State private var username: String
    @State private var password: String
    @State private var isSaving = false
    @State private var uiError: RCUiError?

    private var store: ProxyConfigStore { .shared }

    init(embedded: Bool = false) {
        self.embedded = embedded
        let current = ProxyConfigStore.shared.config
        _mode = State(initialValue: current.mode)
        _proxyProtocol = State(initialValue: current.proxyProtocol)
        _host = State(initialValue: current.host)
        _portText = State(initialValue: String(current.port))
        _username = State(initialValue: current.username)
        _password = State(initialValue: current.password)
    }

    private var normalizedHost: String {
        NetworkAddress.normalizedHost(host)
    }

    private var parsedPort: UInt16? {
        LoginValidation.parsePort(portText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var manualValidationMessage: String? {
        guard mode == .manual else { return nil }
        if normalizedHost.isEmpty {
            return "请输入代理服务器主机名或 IP。"
        }
        if !LoginValidation.isValidHost(normalizedHost) {
            return "代理主机只填域名或 IP，不含协议前缀、端口或路径。"
        }
        guard parsedPort != nil else {
            return "代理端口须为 1–65535 的整数。"
        }
        if !password.isEmpty && username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "填写代理密码时需同时提供用户名。"
        }
        return nil
    }

    private var canSave: Bool {
        !isSaving && manualValidationMessage == nil
    }

    private var currentTone: RCStatusChip.Tone {
        store.config.mode == .none ? .neutral : .accent
    }

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: .portMap,
                    tint: RCTint.orange,
                    message: "为信令、中继与账号请求配置出站代理。更改代理后，活跃信令连接会自动重连并切换至新网络路径。"
                ) {
                    RCStatusChip(text: "当前：\(store.config.summaryText)", tone: currentTone)
                }
            }

            Section {
                Picker("代理模式", selection: $mode) {
                    ForEach(ProxyConfigStore.Mode.allCases) { item in
                        RCSettingsLabel(title: item.label, subtitle: modeDetail(item))
                            .tag(item)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("proxy.mode")
            } header: {
                Text("代理模式")
            }

            if mode == .manual {
                Section {
                    LabeledContent("协议") {
                        Picker("代理协议", selection: $proxyProtocol) {
                            ForEach(ProxyConfigStore.ProxyProtocol.allCases) { proto in
                                Text(proto.label).tag(proto)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 260)
                        .accessibilityIdentifier("proxy.protocol")
                    }

                    TextField("服务器主机名或 IP", text: $host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("proxy.host")

                    LabeledContent("端口") {
                        TextField("7890", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .accessibilityIdentifier("proxy.port")
                    }
                } header: {
                    Text("代理服务器")
                }

                Section {
                    TextField("用户名（选填）", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("proxy.username")
                    SecureField("密码（选填）", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("proxy.password")
                } header: {
                    Text("代理认证")
                } footer: {
                    if let manualValidationMessage {
                        RCFormHint(text: manualValidationMessage, tone: .negative)
                            .padding(.horizontal, -4)
                    } else {
                        Text("代理密码仅加密保存在本机系统钥匙串中，不会明文落盘。")
                    }
                }
            }

            if let uiError {
                Section {
                    RCInlineErrorView(error: uiError, onDismiss: {
                        self.uiError = nil
                    })
                    .rcClearRow()
                }
            }

            Section {
                Button(action: save) {
                    HStack(spacing: 8) {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(isSaving ? "正在应用…" : "保存并应用")
                    }
                }
                .buttonStyle(LoginPrimaryButtonStyle(enabled: canSave || isSaving))
                .disabled(!canSave)
                .accessibilityIdentifier("proxy.save")
                .rcClearRow()
            }
        }
        .rcGroupedPage()
        .scrollDismissesKeyboard(.interactively)
        .animation(.snappy(duration: 0.25), value: mode)
        .navigationTitle("网络代理")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { uiError = nil }
        .onChange(of: proxyProtocol) { uiError = nil }
        .onChange(of: host) { uiError = nil }
        .onChange(of: portText) { uiError = nil }
        .onChange(of: username) { uiError = nil }
        .onChange(of: password) { uiError = nil }
    }

    private func modeDetail(_ mode: ProxyConfigStore.Mode) -> String {
        switch mode {
        case .none: "信令、中继与账号请求直接访问网络"
        case .system: "使用 iOS 当前网络设置中的 HTTP 代理"
        case .manual: "通过指定的 HTTP CONNECT 或 SOCKS5 服务器转发"
        }
    }

    private func save() {
        guard canSave else { return }
        let resolvedPort = parsedPort ?? 7890
        let draft = ProxyConfigStore.Config(
            mode: mode,
            proxyProtocol: proxyProtocol,
            host: normalizedHost,
            port: resolvedPort,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        isSaving = true
        uiError = nil
        Task {
            do {
                try await ProxyConfigStore.shared.apply(draft)
                ToastCenter.shared.show("网络代理设置已生效")
                if !embedded { dismiss() }
            } catch {
                uiError = RCUiErrorCodec.fromError(error, fallbackCode: RCErrorCodes.validationInvalidConfig)
            }
            isSaving = false
        }
    }
}
