import SwiftUI

/// 修改密码弹层（`embedded` 为 true 时作为 iPad 设置右栏内嵌表单渲染）。
struct ChangePasswordSheet: View {
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    private enum Field { case current, new, confirm }
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var isWorking = false
    @State private var uiError: RCUiError?
    @State private var shakeTrigger = 0

    private var auth: AuthService { .shared }
    private var strength: LoginValidation.PasswordStrength { LoginValidation.evaluatePassword(new) }
    private var reusesCurrent: Bool { !new.isEmpty && new == current }
    private var mismatch: Bool { !confirm.isEmpty && new != confirm }
    private var confirmed: Bool { !confirm.isEmpty && new == confirm && new.count >= 8 }

    var body: some View {
        if embedded {
            formBody
        } else {
            NavigationStack {
                formBody
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { dismiss() }.disabled(isWorking)
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(isWorking ? "提交中…" : "确定") { submit() }
                                .disabled(!canSubmit)
                        }
                    }
            }
        }
    }

    private var formBody: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    RCIconTile(icon: .security, tint: RCTint.indigo, size: 56, filled: true)
                        .shadow(color: RCTint.indigo.opacity(0.3), radius: 12, y: 6)
                    Text("为「\(auth.session?.email ?? "当前账号")」设置新的登录密码。新密码至少 8 位，且不能与当前密码相同。")
                        .font(.footnote)
                        .foregroundStyle(RCColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    RCSecureInput(
                        label: "当前密码",
                        text: $current,
                        focus: $focus,
                        field: .current,
                        identifier: "changePassword.current"
                    ) { focus = .new }

                    VStack(alignment: .leading, spacing: 8) {
                        RCSecureInput(
                            label: "新密码（至少 8 位）",
                            text: $new,
                            focus: $focus,
                            field: .new,
                            contentType: .newPassword,
                            tone: reusesCurrent ? .error : .normal,
                            identifier: "changePassword.new"
                        ) { focus = .confirm }
                        if reusesCurrent {
                            RCFormHint(text: "新密码不能与当前密码相同", tone: .negative)
                        } else if !new.isEmpty {
                            LoginPasswordStrengthMeter(strength: strength)
                                .transition(.opacity)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        RCSecureInput(
                            label: "确认新密码",
                            text: $confirm,
                            focus: $focus,
                            field: .confirm,
                            contentType: .newPassword,
                            submitLabel: .done,
                            tone: mismatch ? .error : (confirmed ? .valid : .normal),
                            identifier: "changePassword.confirm",
                            onSubmit: submit
                        )
                        if mismatch {
                            RCFormHint(text: "两次输入的新密码不一致", tone: .negative)
                        }
                    }
                }

                if let uiError {
                    RCInlineErrorView(error: uiError, onDismiss: {
                        self.uiError = nil
                    })
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if embedded {
                    Button(action: submit) {
                        HStack(spacing: 8) {
                            if isWorking {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isWorking ? "提交中…" : "保存新密码")
                        }
                    }
                    .buttonStyle(LoginPrimaryButtonStyle(enabled: canSubmit || isWorking))
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("changePassword.submit")
                }
            }
            .loginShake(trigger: shakeTrigger)
            .padding(embedded ? 24 : 0)
            .background {
                if embedded {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(RCColor.bgWindow)
                }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
            .animation(.snappy(duration: 0.22), value: uiError)
            .animation(.snappy(duration: 0.22), value: reusesCurrent)
            .animation(.snappy(duration: 0.22), value: mismatch)
        }
        .background((embedded ? RCColor.bgPage : RCColor.bgWindow).ignoresSafeArea())
        .navigationTitle("修改密码")
        .disabled(isWorking).interactiveDismissDisabled(isWorking)
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var canSubmit: Bool {
        !isWorking && !current.isEmpty && new.count >= 8 && new == confirm && !reusesCurrent
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        isWorking = true
        uiError = nil
        Task {
            do {
                try await auth.changePassword(current: current, new: new)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if embedded {
                    current = ""
                    new = ""
                    confirm = ""
                    ToastCenter.shared.show("密码已更新")
                } else {
                    ToastCenter.shared.show("密码已更新")
                    dismiss()
                }
            } catch {
                uiError = (error as? AuthService.AuthError)?.uiError
                    ?? RCUiErrorCodec.fromError(error)
                shakeTrigger += 1
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            isWorking = false
        }
    }
}

/// 多服务器管理弹层:支持查看当前服务器、添加/编辑/删除多台服务器、连通性测试及一键切换。
struct ServerConfigSheet: View {
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var editingServer: EditingItem?
    @State private var pendingSwitch: AuthService.SavedServer?
    @State private var probe: ProbeState = .idle
    @State private var probeRequest = 0
    private var auth: AuthService { .shared }

    private struct EditingItem: Identifiable {
        let id = UUID()
        var existing: AuthService.SavedServer?
    }

    private enum ProbeState: Equatable {
        case idle
        case checking
        case reachable(latency: Int)
        case failed(String)
    }

    /// 保证当前正在使用的服务器也出现在列表顶部,便于管理与编辑,并去重避免重复项。
    private var allServers: [AuthService.SavedServer] {
        var list = AuthService.deduplicatedServers(auth.savedServers)
        if let idx = list.firstIndex(where: { auth.isCurrentServer($0) }) {
            list[idx].target = auth.serverTarget
            if list[idx].email == nil {
                list[idx].email = auth.session?.email
            }
        } else {
            list.insert(
                AuthService.SavedServer(name: nil, target: auth.serverTarget, email: auth.session?.email),
                at: 0
            )
        }
        return list
    }

    var body: some View {
        if embedded {
            serverListContent
        } else {
            NavigationStack {
                serverListContent
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { dismiss() }
                        }
                    }
            }
        }
    }

    private var serverListContent: some View {
        List {
            currentServerSection
            serverListSection
            Section {
                NavigationLink {
                    ProxySettingsView()
                } label: {
                    RCSettingsLabel(
                        icon: .portMap,
                        tint: RCTint.orange,
                        title: "出站网络代理",
                        value: ProxyConfigStore.shared.config.summaryText
                    )
                }
                .accessibilityIdentifier("server.proxySettings")
            } header: {
                Text("网络环境")
            }
        }
        .rcGroupedPage()
        .navigationTitle("服务器管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editingServer = EditingItem(existing: nil)
                } label: {
                    HStack(spacing: 4) {
                        RabbitIcon(.plus, size: 16)
                        Text("添加")
                    }
                }
                .accessibilityIdentifier("server.add")
            }
        }
        .sheet(item: $editingServer) { item in
            ServerEditorSheet(existing: item.existing)
        }
        .confirmationDialog(
            "切换服务器？",
            isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
            titleVisibility: .visible
        ) {
            if let target = pendingSwitch {
                Button("退出并切换到 \(target.displayName)", role: .destructive) {
                    auth.switchToServer(target)
                    pendingSwitch = nil
                    ToastCenter.shared.show("已切换至 \(target.displayName)")
                    if !embedded { dismiss() }
                }
            }
            Button("取消", role: .cancel) { pendingSwitch = nil }
        } message: {
            Text("切换到其他服务器将退出当前账号，需要重新登录。")
        }
        .task(id: auth.serverTarget) {
            guard !AuthService.uiTestingMock else { return }
            probeCurrent()
        }
    }

    private var currentServerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    RCIconTile(icon: .server, tint: RCTint.green, size: 46, filled: true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(auth.currentServerName)
                                .font(.headline)
                                .foregroundStyle(RCColor.textPrimary)
                                .lineLimit(1)
                            RCStatusChip(
                                text: auth.serverTarget.useHTTPS ? "HTTPS" : "HTTP",
                                tone: auth.serverTarget.useHTTPS ? .positive : .warning,
                                showsDot: false
                            )
                        }
                        Text(verbatim: auth.serverTarget.displayAddress)
                            .font(.caption.monospaced())
                            .foregroundStyle(RCColor.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    probeChip
                    Spacer(minLength: 4)
                    Text(verbatim: "信令 :\(auth.serverTarget.effectiveSignalPort) · 中继 :\(auth.serverTarget.effectiveRelayPort)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(RCColor.textSecondary)
                        .lineLimit(1)
                }

                if case .failed(let message) = probe {
                    RCFormHint(text: message, tone: .negative)
                        .padding(.horizontal, -4)
                }

                HStack(spacing: 10) {
                    Button {
                        probeCurrent()
                    } label: {
                        HStack(spacing: 6) {
                            if probe == .checking {
                                ProgressView().controlSize(.small)
                            } else {
                                RabbitIcon(.restart, size: 14)
                            }
                            Text(probe == .checking ? "检测中…" : "测试连接")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(RCColor.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(RCColor.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(probe == .checking)
                    .accessibilityIdentifier("server.testCurrent")

                    Button {
                        editingServer = EditingItem(existing: currentEntry)
                    } label: {
                        HStack(spacing: 6) {
                            RabbitIcon(.pencil, size: 14)
                            Text("编辑")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(RCColor.textPrimary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("server.editCurrent")
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("当前服务器")
        }
    }

    @ViewBuilder
    private var probeChip: some View {
        switch probe {
        case .idle:
            RCStatusChip(text: "尚未检测连接", tone: .neutral)
        case .checking:
            RCStatusChip(text: "正在检测连接…", tone: .accent, pulsing: true)
        case .reachable(let latency):
            RCStatusChip(text: "连接正常 · \(latency) ms", tone: .positive)
        case .failed:
            RCStatusChip(text: "暂时无法连接", tone: .negative)
        }
    }

    private var serverListSection: some View {
        Section {
            ForEach(allServers, id: \.id) { server in
                serverRow(server)
            }
        } header: {
            Text("全部服务器（\(allServers.count)）")
        } footer: {
            Text("点选服务器即可切换，每台服务器会独立记住最近登录的邮箱。左滑可删除未使用的服务器。")
        }
    }

    private func serverRow(_ server: AuthService.SavedServer) -> some View {
        let isCurrent = auth.isCurrentServer(server)
        return HStack(spacing: 10) {
            Button {
                selectServer(server)
            } label: {
                HStack(spacing: 12) {
                    RCIconTile(icon: isCurrent ? .checkmark : .server, tint: isCurrent ? RCTint.green : RCTint.slate)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(server.displayName)
                                .font(.body.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(RCColor.textPrimary)
                                .lineLimit(1)
                            if isCurrent {
                                Text("当前")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(RCColor.online)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(RCColor.online.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(verbatim: "\(server.target.displayAddress) · \(server.target.useHTTPS ? "HTTPS" : "HTTP")")
                            .font(.caption.monospaced())
                            .foregroundStyle(RCColor.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let email = server.email, !email.isEmpty {
                            Text("最近账号：\(email)")
                                .font(.caption2)
                                .foregroundStyle(RCColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editingServer = EditingItem(existing: server)
            } label: {
                RabbitIcon(.pencil, size: 15)
                    .foregroundStyle(RCColor.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(LoginPalette.fieldFill, in: Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("编辑 \(server.displayName)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !isCurrent {
                Button(role: .destructive) {
                    auth.removeSavedServer(server)
                } label: {
                    Label("删除", rabbitIcon: .trash)
                }
            }
        }
    }

    private var currentEntry: AuthService.SavedServer {
        let match = auth.savedServers.first(where: { auth.isCurrentServer($0) })
        return AuthService.SavedServer(
            name: match?.name,
            target: auth.serverTarget,
            email: match?.email ?? auth.session?.email
        )
    }

    private func selectServer(_ server: AuthService.SavedServer) {
        guard !auth.isCurrentServer(server) else { return }
        if auth.isLoggedIn {
            pendingSwitch = server
        } else {
            auth.switchToServer(server)
            probe = .idle
            ToastCenter.shared.show("已切换至 \(server.displayName)")
            dismiss()
        }
    }

    private func probeCurrent() {
        probeRequest += 1
        let request = probeRequest
        probe = .checking
        let target = auth.serverTarget
        Task {
            let result = await auth.probeServer(target)
            guard request == probeRequest else { return }
            switch result {
            case .success(let probed):
                probe = .reachable(latency: probed.latency)
            case .failure(let error):
                probe = .failed(error.localizedDescription)
            }
        }
    }
}

/// 新增或编辑单台服务器配置。
private struct ServerEditorSheet: View {
    var existing: AuthService.SavedServer?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var draft: AuthService.ServerTarget
    @State private var port: String
    @State private var signalPort: String
    @State private var relayPort: String
    @State private var switchImmediately: Bool
    @State private var probeStatus: ProbeOutcome?
    @State private var isProbing = false
    @State private var pendingReloginTarget: AuthService.ServerTarget?
    private var auth: AuthService { .shared }

    private struct ProbeOutcome: Equatable {
        var success: Bool
        var message: String
        var signature: String
    }

    init(existing: AuthService.SavedServer?) {
        self.existing = existing
        var target = (existing?.target ?? AuthService.ServerTarget(host: "", useHTTPS: true)).normalized()
        if existing == nil {
            target.apiPort = 21118
            target.signalPort = 21116
            target.relayPort = 21117
        }
        _name = State(initialValue: existing?.name ?? "")
        _draft = State(initialValue: target)
        _port = State(initialValue: String(target.effectiveAPIPort))
        _signalPort = State(initialValue: String(target.effectiveSignalPort))
        _relayPort = State(initialValue: String(target.effectiveRelayPort))
        _switchImmediately = State(initialValue: existing == nil && !AuthService.shared.isLoggedIn)
    }

    private var normalizedHost: String {
        NetworkAddress.normalizedHost(draft.host)
    }

    private var parsedAPIPort: UInt16? {
        LoginValidation.parsePort(port.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var parsedSignalPort: UInt16? {
        LoginValidation.parsePort(signalPort.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var parsedRelayPort: UInt16? {
        LoginValidation.parsePort(relayPort.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var currentProbeSignature: String {
        "\(normalizedHost.lowercased())|\(draft.useHTTPS)|\(parsedAPIPort.map(String.init) ?? "")"
    }

    private var activeProbeStatus: ProbeOutcome? {
        probeStatus?.signature == currentProbeSignature ? probeStatus : nil
    }

    private var validation: String? {
        if normalizedHost.isEmpty { return "请输入主机名或 IP。" }
        if !LoginValidation.isValidHost(normalizedHost) {
            return "只填域名或 IP 地址，不含协议、端口或路径。"
        }
        guard parsedAPIPort != nil else { return "API 端口必须是 1–65535 的整数。" }
        guard parsedSignalPort != nil else { return "信令端口必须是 1–65535 的整数。" }
        guard parsedRelayPort != nil else { return "中继端口必须是 1–65535 的整数。" }
        return nil
    }
    private var valid: Bool { validation == nil }
    private var showsValidation: Bool {
        !normalizedHost.isEmpty || port.isEmpty || signalPort.isEmpty || relayPort.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("服务器主机名或 IP", text: $draft.host)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("备注名称（选填，如 公司 / 家里）", text: $name)
                } header: {
                    Text("服务器信息")
                } footer: {
                    if showsValidation, let validation {
                        RCFormHint(text: validation, tone: .negative)
                            .padding(.horizontal, -4)
                    } else {
                        Text(existing == nil
                            ? "填写自托管 RabbitControl 服务器的地址，可先测试连接再保存。"
                            : "修改地址或 API 端口后，已固定的证书指纹会被清除并在下次连接时重新信任。")
                    }
                }

                Section {
                    Button {
                        probe()
                    } label: {
                        HStack(spacing: 12) {
                            RCIconTile(icon: .restart, tint: RCColor.accent)
                            Text(isProbing ? "正在测试连接…" : "测试连接")
                                .foregroundStyle(valid ? RCColor.accent : RCColor.textDisabled)
                            Spacer()
                            if isProbing { ProgressView() }
                        }
                    }
                    .disabled(!valid || isProbing)
                    .accessibilityIdentifier("server.editor.testConnection")
                    if let probeStatus = activeProbeStatus {
                        HStack(alignment: .top, spacing: 8) {
                            RabbitIcon(probeStatus.success ? .checkmark : .warning, size: 14)
                                .padding(.top, 1)
                            Text(probeStatus.message)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.footnote)
                        .foregroundStyle(probeStatus.success ? RCColor.online : RCColor.danger)
                    }
                }

                Section {
                    Toggle(isOn: $draft.useHTTPS) {
                        RCSettingsLabel(
                            title: "使用 HTTPS",
                            subtitle: draft.useHTTPS ? "首次连接将固定服务器证书指纹" : "明文传输，仅建议在可信局域网使用"
                        )
                    }
                    portRow("API 端口", text: $port, prompt: "21118", id: "server.editor.apiPort")
                    portRow("信令端口", text: $signalPort, prompt: "21116", id: "server.editor.signalPort")
                    portRow("中继端口", text: $relayPort, prompt: "21117", id: "server.editor.relayPort")
                } header: {
                    Text("传输与端口")
                } footer: {
                    if auth.isLoggedIn && auth.isCurrentServer(existing) {
                        Text("修改信令或中继端口保存后立即重连生效；修改 HTTPS 或 API 端口后需要重新登录。")
                    } else {
                        Text("默认端口适用于标准部署；主机与端口分开填写，测试连接不会保存修改。")
                    }
                }

                if draft.caCertPem != nil || draft.caFingerprintSha256 != nil {
                    Section("TLS 证书信任固定（TOFU）") {
                        if let fp = draft.caFingerprintSha256, !fp.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("已固定 SHA-256 指纹")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(fp)
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)
                            }
                        } else {
                            Text("已锚定服务端自签 CA 证书")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Button("清除已固定证书并重新信任", role: .destructive) {
                            draft.caCertPem = nil
                            draft.caFingerprintSha256 = nil
                            probeStatus = nil
                        }
                    }
                }

                if !auth.isLoggedIn {
                    Section {
                        Toggle("保存后设为当前服务器", isOn: $switchImmediately)
                    }
                }
            }
            .rcGroupedPage()
            .navigationTitle(existing == nil ? "添加服务器" : "编辑服务器")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .animation(.snappy(duration: 0.22), value: activeProbeStatus)
            .onChange(of: draft.host) { oldHost, newHost in
                let oldNorm = NetworkAddress.normalizedHost(oldHost).lowercased()
                let newNorm = NetworkAddress.normalizedHost(newHost).lowercased()
                if oldNorm != newNorm {
                    draft.caCertPem = nil
                    draft.caFingerprintSha256 = nil
                }
            }
            .onChange(of: port) { oldPort, newPort in
                let oldParsed = LoginValidation.parsePort(oldPort.trimmingCharacters(in: .whitespacesAndNewlines))
                let newParsed = LoginValidation.parsePort(newPort.trimmingCharacters(in: .whitespacesAndNewlines))
                draft.apiPort = newParsed
                if oldParsed != newParsed {
                    draft.caCertPem = nil
                    draft.caFingerprintSha256 = nil
                }
            }
            .onChange(of: signalPort) { _, newValue in
                draft.signalPort = LoginValidation.parsePort(newValue.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            .onChange(of: relayPort) { _, newValue in
                draft.relayPort = LoginValidation.parsePort(newValue.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            .confirmationDialog(
                "应用新的传输与端口配置？",
                isPresented: Binding(get: { pendingReloginTarget != nil }, set: { if !$0 { pendingReloginTarget = nil } }),
                titleVisibility: .visible
            ) {
                if let target = pendingReloginTarget {
                    Button("保存并退出重新登录", role: .destructive) {
                        auth.saveServer(
                            name: name,
                            target: target,
                            replacing: existing,
                            applyAsCurrent: true,
                            logoutOnEndpointChange: true
                        )
                        pendingReloginTarget = nil
                        ToastCenter.shared.show("已更新服务器配置，请重新登录")
                        dismiss()
                    }
                    .accessibilityIdentifier("server.editor.confirmRelogin")
                }
                Button("取消", role: .cancel) { pendingReloginTarget = nil }
            } message: {
                Text("修改服务器地址、HTTPS 协议、API 端口或清除 HTTPS 固定证书后，需要退出当前账号并重新登录。")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("server.editor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let finalTarget = buildFinalTarget()
                        if auth.editingCurrentServerRequiresRelogin(replacing: existing, newTarget: finalTarget) {
                            pendingReloginTarget = finalTarget
                            return
                        }
                        let outcome = auth.saveServer(
                            name: name,
                            target: finalTarget,
                            replacing: existing,
                            applyAsCurrent: switchImmediately && !auth.isLoggedIn
                        )
                        switch outcome {
                        case .appliedAndReconnected:
                            ToastCenter.shared.show("已更新传输与端口，正在重连信令")
                        default:
                            ToastCenter.shared.show("服务器配置已保存")
                        }
                        dismiss()
                    }
                    .disabled(!valid || isProbing)
                    .accessibilityIdentifier("server.editor.save")
                }
            }
        }
    }

    private func buildFinalTarget() -> AuthService.ServerTarget {
        var target = draft
        target.host = normalizedHost
        target.apiPort = parsedAPIPort
        target.signalPort = parsedSignalPort
        target.relayPort = parsedRelayPort
        return target.normalized()
    }

    private func portRow(_ title: String, text: Binding<String>, prompt: String, id: String) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityIdentifier(id)
        }
    }

    private func probe() {
        isProbing = true
        probeStatus = nil
        let target = buildFinalTarget()
        Task {
            switch await auth.probeServer(target) {
            case .success(let result):
                var updated = result.target
                updated.signalPort = target.signalPort
                updated.relayPort = target.relayPort
                draft = updated
                let upgradedTag = (!target.useHTTPS && updated.useHTTPS) ? "（已自动升级 HTTPS）" : ""
                let regTag = auth.isRegistrationAllowed(for: updated) ? "" : " · 已关闭注册"
                let sig = "\(updated.normalizedHost)|\(updated.useHTTPS)|\(updated.effectiveAPIPort)"
                probeStatus = ProbeOutcome(
                    success: true,
                    message: "连接成功 · \(result.latency) ms\(upgradedTag)\(regTag)",
                    signature: sig
                )
            case .failure(let error):
                probeStatus = ProbeOutcome(
                    success: false,
                    message: error.localizedDescription,
                    signature: currentProbeSignature
                )
            }
            isProbing = false
        }
    }
}
