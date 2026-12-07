import SwiftUI
import UIKit

/// 登录页中可获得键盘焦点的输入框。
enum LoginField: Hashable {
    case email
    case passwordSecure
    case passwordPlain
    case serverAddress
    case serverName
    case apiPort
    case signalPort
    case relayPort
}

/// 表单末尾（主按钮所在区域）的滚动锚点：出现错误或检测结果时滚动到此处，保证提示与主按钮同时可见。
enum LoginScrollAnchor: Hashable {
    case formEnd
}

/// 登录 / 注册页：品牌主视觉 + 表单，对接本地 / 远程 rabbitcontrol-server。
///
/// - iPhone 竖屏：上方品牌区（远控连接动效）+ 底部上浮表单面板，开始输入时品牌区收起为紧凑标题。
/// - iPhone 横屏与 iPad：左侧全高品牌栏 + 右侧表单栏。
/// - 未配置服务器时先进入服务器引导，检测连接通过后再登录；品牌区顶部的服务器胶囊可随时切换、添加或管理服务器。
struct LoginView: View {
    private enum Stage: Equatable {
        case server(canGoBack: Bool)
        case account
    }

    @State private var stage: Stage
    @State private var mode: LoginMode = .login
    @State private var email: String
    @State private var password = ""
    @State private var isPasswordVisible = false
    @State private var emailTouched = false
    @State private var prefersManualEmail = false
    @State private var isWorking = false
    @State private var loginUiError: RCUiError?
    @State private var credentialsRejected = false
    @State private var errorShakeTrigger = 0
    @State private var showServerManager = false
    @State private var showForgotPassword = false
    @State private var reachability: LoginServerReachability = .unknown
    @State private var reachabilityRequest = 0
    @State private var revealRequest = 0
    @State private var lastServerHostPortKey: String

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: LoginField?

    private var auth: AuthService { .shared }
    private let panelOverlap: CGFloat = 28

    init() {
        let auth = AuthService.shared
        let needsSetup = LoginValidation.needsServerSetup(current: auth.serverTarget, savedServers: auth.savedServers)
        _stage = State(initialValue: needsSetup ? .server(canGoBack: false) : .account)
        _email = State(initialValue: auth.rememberedEmail ?? "")
        _lastServerHostPortKey = State(initialValue: auth.serverTarget.hostPortKey)
    }

    // MARK: - 派生状态

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailIsValid: Bool { LoginValidation.isValidEmail(trimmedEmail) }
    private var isPasswordFocused: Bool { focus == .passwordSecure || focus == .passwordPlain }
    private var passwordStrength: LoginValidation.PasswordStrength { LoginValidation.evaluatePassword(password) }
    private var registrationAllowed: Bool { auth.isRegistrationAllowed() }
    private var compactHeight: Bool { verticalSizeClass == .compact }

    private var showEmailWarning: Bool {
        emailTouched && !trimmedEmail.isEmpty && !emailIsValid
    }

    private var canSubmit: Bool {
        !isWorking && emailIsValid && (mode == .register ? password.count >= 8 : !password.isEmpty)
    }

    private var submitTitle: String { mode == .register ? "注册并登录" : "登录" }

    private var workingTitle: String {
        switch auth.authPhase {
        case .connecting: "正在连接服务器…"
        case .authenticating: mode == .register ? "正在创建账号…" : "正在验证账号…"
        case .idle: mode == .register ? "正在注册…" : "正在登录…"
        }
    }

    private var modeSubtitle: String {
        if !registrationAllowed { return "当前服务器未开放自助注册，如需账号请联系管理员" }
        return mode == .register ? "创建账号后，即可在多台设备间安全地远程协助" : "登录以查看和控制账号下的设备"
    }

    private var rememberedEmail: String? {
        guard let remembered = auth.rememberedEmail, !remembered.isEmpty else { return nil }
        return remembered
    }

    private var showsAccountCard: Bool {
        guard mode == .login, !prefersManualEmail, focus != .email, let rememberedEmail else { return false }
        return trimmedEmail.caseInsensitiveCompare(rememberedEmail) == .orderedSame
    }

    private var currentServerTitle: String {
        if let name = auth.savedServers.first(where: { auth.isCurrentServer($0) })?.name?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return auth.serverTarget.matchesHostPort(.local) ? "本机调试服务" : auth.serverTarget.host
    }

    private var currentServerAddress: String {
        auth.serverTarget.displayAddress
    }

    /// 服务器菜单列表，保证当前服务器一定在列且不重复。
    private var menuServers: [AuthService.SavedServer] {
        var list = AuthService.deduplicatedServers(auth.savedServers)
        if let idx = list.firstIndex(where: { auth.isCurrentServer($0) }) {
            list[idx].target = auth.serverTarget
        } else {
            let name = auth.serverTarget.matchesHostPort(.local) ? "本机调试服务" : nil
            list.insert(AuthService.SavedServer(name: name, target: auth.serverTarget, email: nil), at: 0)
        }
        return list
    }

    private var shouldSuggestServerConfig: Bool {
        guard let err = loginUiError else { return false }
        if auth.serverTarget == .local { return true }
        return err.action == .openSettings
            || err.code.hasPrefix("network.")
            || err.code.hasPrefix("pki.")
            || err.code.hasPrefix("proxy.")
            || err.code.hasPrefix("server.")
    }

    private var heroTagline: String {
        if case .server = stage { return "连接自托管服务器，开启跨设备远程控制" }
        return "随时随地，安全掌控你的每一台电脑"
    }

    private static let versionLine: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return "RabbitControl \(version) · Core \(CoreClient.coreVersion)"
    }()

    // MARK: - 布局

    var body: some View {
        GeometryReader { proxy in
            if RCLayout.prefersTwoColumnLogin(
                horizontalSizeClass: horizontalSizeClass,
                verticalSizeClass: verticalSizeClass,
                viewportSize: proxy.size,
                isAccessibilityType: typeSize.isAccessibilitySize
            ) {
                splitLayout(proxy.size)
            } else {
                stackedLayout(proxy.size)
            }
        }
        .sheet(isPresented: $showServerManager) { ServerConfigSheet() }
        .alert("忘记密码？", isPresented: $showForgotPassword) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("RabbitControl 账号由自托管服务器统一管理。请联系「\(currentServerTitle)」的管理员重置密码，重置后首次登录需设置新密码。")
        }
        .onAppear(perform: refreshReachability)
        .onChange(of: auth.serverTarget) { handleServerChange() }
        .onChange(of: registrationAllowed) { _, allowed in
            if !allowed, mode == .register { mode = .login }
        }
        .onChange(of: focus) { oldValue, newValue in
            if oldValue == .email, newValue != .email, !trimmedEmail.isEmpty {
                withAnimation(.easeOut(duration: 0.16)) { emailTouched = true }
            }
        }
        .onChange(of: email) {
            if trimmedEmail.isEmpty { emailTouched = false }
            clearError()
        }
        .onChange(of: password) {
            credentialsRejected = false
            clearError()
        }
        .sensoryFeedback(.selection, trigger: mode)
    }

    /// iPhone 竖屏 / iPad 窄分屏：品牌区在上，表单面板自底部上浮；输入时品牌区收起，给键盘让出空间。
    private func stackedLayout(_ size: CGSize) -> some View {
        let compactHero = focus != nil || typeSize.isAccessibilitySize || size.height < 560
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: -panelOverlap) {
                    stackedHero(compact: compactHero, viewport: size)
                    stackedPanel
                        .frame(maxHeight: compactHero ? .infinity : nil, alignment: .top)
                }
                .frame(minHeight: size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background { LoginBrandBackground().ignoresSafeArea() }
            .animation(.snappy(duration: 0.32), value: compactHero)
            .onChange(of: revealRequest) { reveal(with: proxy) }
        }
    }

    private func stackedHero(compact: Bool, viewport: CGSize) -> some View {
        VStack(spacing: 0) {
            // 点按空白处收起键盘的手势只垫在内容之下，不能包住服务器胶囊与输入框：
            // 祖先视图上的轻点手势会让 Menu 无法弹出，也会吞掉输入框定位光标的触摸
            heroTopBar
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .background { keyboardDismissArea }

            stackedHeroBody(compact: compact, viewport: viewport)
                .contentShape(Rectangle())
                .onTapGesture { focus = nil }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, panelOverlap)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stackedHeroBody(compact: Bool, viewport: CGSize) -> some View {
        let roomy = viewport.height >= 700
        let illustrationScale = min(roomy ? 1 : 0.86, (viewport.width - 48) / 300)
        VStack(spacing: 0) {
            if compact {
                HStack(spacing: 10) {
                    LoginBrandMark(size: 30)
                        .overlay {
                            RoundedRectangle(cornerRadius: 30 * 0.235, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
                        }
                    Text("RabbitControl")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.top, 14)
                .padding(.bottom, 20)
                .transition(.opacity)
            } else {
                Spacer(minLength: 18)
                LoginConnectionIllustration(scale: illustrationScale)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                heroTitles(large: roomy)
                    .padding(.top, roomy ? 22 : 14)
                Spacer(minLength: 24)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var keyboardDismissArea: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { focus = nil }
    }

    private var stackedPanel: some View {
        VStack(spacing: 16) {
            stageContent
                .frame(maxWidth: 460)
            Text(Self.versionLine)
                .font(.caption2)
                .foregroundStyle(RCColor.textDisabled)
        }
        .padding(.horizontal, 24)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background { keyboardDismissArea }
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                .fill(RCColor.bgWindow)
                .padding(.bottom, -800)
                .shadow(color: .black.opacity(0.14), radius: 24, y: -4)
        }
    }

    /// iPhone 横屏与 iPad：左侧全高品牌栏，右侧表单栏垂直居中。
    private func splitLayout(_ size: CGSize) -> some View {
        let short = size.height < 520
        let brandWidth = min(max(size.width * 0.42, 280), 560)
        return HStack(spacing: 0) {
            brandPane(width: brandWidth, height: size.height, short: short)
                .frame(width: brandWidth)
                .frame(maxHeight: .infinity)
                .background { LoginBrandBackground().ignoresSafeArea() }

            ScrollViewReader { proxy in
                ScrollView {
                    stageContent
                        .frame(maxWidth: 400)
                        .padding(.horizontal, short ? 28 : 44)
                        .padding(.vertical, short ? 16 : 36)
                        .frame(maxWidth: .infinity, minHeight: size.height)
                        .background { keyboardDismissArea }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .background(RCColor.bgWindow.ignoresSafeArea())
                .onChange(of: revealRequest) { reveal(with: proxy) }
            }
        }
    }

    private func brandPane(width: CGFloat, height: CGFloat, short: Bool) -> some View {
        let illustrationScale = min(short ? 0.74 : 1.15, (width - 48) / 300)
        return VStack(spacing: 0) {
            HStack {
                heroTopBar
                Spacer(minLength: 0)
            }
            .background { keyboardDismissArea }
            brandPaneBody(height: height, short: short, illustrationScale: illustrationScale)
                .contentShape(Rectangle())
                .onTapGesture { focus = nil }
        }
        .padding(.horizontal, short ? 20 : 32)
        .padding(.vertical, short ? 12 : 28)
    }

    private func brandPaneBody(height: CGFloat, short: Bool, illustrationScale: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            LoginConnectionIllustration(scale: illustrationScale)
            heroTitles(large: !short)
                .padding(.top, short ? 10 : 24)
            if !short && height >= 640 {
                VStack(alignment: .leading, spacing: 16) {
                    LoginFeatureRow(icon: .display, title: "高清低延迟远程桌面", detail: "硬件解码，触控与键鼠精准映射")
                    LoginFeatureRow(icon: .fileTransfer, title: "文件传输 · 终端 · 端口映射", detail: "常用运维工具随时可用")
                    LoginFeatureRow(icon: .security, title: "自托管服务器", detail: "账号与设备数据由你掌控")
                }
                .frame(maxWidth: 340, alignment: .leading)
                .padding(.top, 36)
            }
            Spacer(minLength: 12)
            if !short {
                HStack {
                    Text(Self.versionLine)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder
    private var heroTopBar: some View {
        switch stage {
        case .account:
            LoginServerPill(
                title: currentServerTitle,
                reachability: reachability,
                servers: menuServers,
                current: auth.serverTarget,
                onSelect: selectServer,
                onRecheck: refreshReachability,
                onAdd: { setStage(.server(canGoBack: true)) },
                onManage: openServerManager
            )
            .disabled(isWorking)
        case .server(let canGoBack):
            if canGoBack {
                Color.clear.frame(height: 34)
            } else {
                LoginStepIndicator(current: 0)
            }
        }
    }

    private func heroTitles(large: Bool) -> some View {
        VStack(spacing: 8) {
            Text("RabbitControl")
                .font(large ? .largeTitle.weight(.bold) : .title.weight(.bold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(heroTagline)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.82))
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
        }
    }

    // MARK: - 阶段内容

    private var stageContent: some View {
        ZStack(alignment: .top) {
            switch stage {
            case .server(let canGoBack):
                LoginServerSetupView(
                    canGoBack: canGoBack,
                    compact: compactHeight,
                    focus: $focus,
                    onBack: { setStage(.account) },
                    onConnected: { setStage(.account) },
                    onReveal: { revealRequest += 1 }
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            case .account:
                accountForm
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
    }

    private var accountForm: some View {
        VStack(alignment: .leading, spacing: compactHeight ? 12 : 18) {
            VStack(alignment: .leading, spacing: 4) {
                LoginModeTabs(mode: modeBinding, registrationAllowed: registrationAllowed, isDisabled: isWorking)
                Text(modeSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(RCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier(registrationAllowed ? "login.modeSubtitle" : "login.registrationDisabledHint")
            }

            VStack(alignment: .leading, spacing: 12) {
                identitySection
                passwordSection
            }

            if let loginUiError {
                RCInlineErrorView(
                    error: loginUiError,
                    actionLabelOverride: shouldSuggestServerConfig ? "检查服务器" : nil,
                    onAction: shouldSuggestServerConfig ? { _ in openServerManager() } : nil,
                    onDismiss: {
                        withAnimation(.snappy(duration: 0.2)) { self.loginUiError = nil }
                    }
                )
                .accessibilityIdentifier("login.errorBanner")
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            VStack(spacing: 12) {
                submitButton
                LoginSecurityNote(
                    secure: reachability.probedSecure ?? auth.serverTarget.useHTTPS,
                    address: currentServerAddress
                )
            }
            .id(LoginScrollAnchor.formEnd)
        }
        .loginShake(trigger: errorShakeTrigger)
        .animation(.snappy(duration: 0.25), value: loginUiError)
        .animation(.snappy(duration: 0.25), value: mode)
        .animation(.snappy(duration: 0.25), value: showsAccountCard)
    }

    private var modeBinding: Binding<LoginMode> {
        Binding(
            get: { mode },
            set: { newValue in
                mode = newValue
                loginUiError = nil
                credentialsRejected = false
            }
        )
    }

    @ViewBuilder
    private var identitySection: some View {
        if showsAccountCard, let rememberedEmail {
            LoginAccountCard(
                email: rememberedEmail,
                serverName: currentServerTitle,
                onSwitch: useAnotherAccount,
                onTap: focusPassword
            )
            .background { hiddenUsernameField }
            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        } else {
            emailField
                .transition(.opacity)
        }
    }

    /// 身份卡模式下保留不可见的用户名输入框，便于系统密码自动填充关联账号。
    private var hiddenUsernameField: some View {
        TextField("", text: $email)
            .textContentType(.username)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var emailField: some View {
        let focused = focus == .email
        return VStack(alignment: .leading, spacing: 6) {
            LoginFieldShell(
                icon: .mail,
                label: "邮箱",
                isFocused: focused,
                isRaised: focused || !email.isEmpty,
                tone: showEmailWarning ? .error : .normal,
                onTap: { focus = .email }
            ) {
                TextField("", text: $email, prompt: focused ? Text(verbatim: "name@example.com") : nil)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit(focusPassword)
                    .focused($focus, equals: .email)
                    .disabled(isWorking)
                    .accessibilityLabel("邮箱")
                    .accessibilityIdentifier("login.email")
            } accessory: {
                if !email.isEmpty, !isWorking, focused || !emailIsValid {
                    LoginClearButton(label: "清除邮箱") {
                        email = ""
                        emailTouched = false
                        focus = .email
                    }
                    .accessibilityIdentifier("login.clearEmail")
                } else if emailIsValid {
                    RabbitIcon(.checkmark, size: 15)
                        .foregroundStyle(RCColor.online)
                        .accessibilityHidden(true)
                }
            }

            if showEmailWarning {
                Text("请输入有效的邮箱地址，如 name@example.com")
                    .font(.caption)
                    .foregroundStyle(RCColor.danger)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
    }

    private var passwordSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LoginFieldShell(
                icon: .lock,
                label: mode == .register ? "设置密码（至少 8 位）" : "密码",
                isFocused: isPasswordFocused,
                isRaised: isPasswordFocused || !password.isEmpty,
                tone: credentialsRejected ? .error : .normal,
                onTap: focusPassword
            ) {
                // 同时保留 SecureField 与明文 TextField 在视图树中，避免切换显隐时 SecureField 卸载误触系统「保存密码？」弹窗
                ZStack {
                    SecureField("", text: $password)
                        .textContentType(mode == .register ? .newPassword : .password)
                        .focused($focus, equals: .passwordSecure)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .opacity(isPasswordVisible ? 0 : 1)
                        .allowsHitTesting(!isPasswordVisible)
                        .accessibilityHidden(isPasswordVisible)
                        .accessibilityLabel("密码")
                        .accessibilityIdentifier("login.password")

                    TextField("", text: $password)
                        .textContentType(mode == .register ? .newPassword : .password)
                        .focused($focus, equals: .passwordPlain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .opacity(isPasswordVisible ? 1 : 0)
                        .allowsHitTesting(isPasswordVisible)
                        .accessibilityHidden(!isPasswordVisible)
                        .accessibilityLabel("密码")
                        .accessibilityIdentifier("login.password")
                }
                .disabled(isWorking)
            } accessory: {
                Button(action: togglePasswordVisibility) {
                    RabbitIcon(isPasswordVisible ? .eyeOff : .eye, size: 18)
                        .foregroundStyle(isPasswordVisible ? RCColor.accent : RCColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
                .accessibilityLabel(isPasswordVisible ? "隐藏密码" : "显示密码")
                .accessibilityIdentifier("login.togglePassword")
            }

            if mode == .register {
                if !password.isEmpty {
                    LoginPasswordStrengthMeter(strength: passwordStrength)
                        .transition(.opacity)
                }
            } else {
                HStack {
                    Spacer(minLength: 0)
                    Button("忘记密码？") {
                        focus = nil
                        showForgotPassword = true
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(RCColor.accent)
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                    .accessibilityIdentifier("login.forgotPassword")
                }
            }
        }
    }

    private var submitButton: some View {
        Button(action: submit) {
            HStack(spacing: 8) {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(workingTitle)
                        .contentTransition(.opacity)
                } else {
                    Text(submitTitle)
                    RabbitIcon(.arrowRight, size: 16)
                }
            }
            .animation(.easeOut(duration: 0.2), value: workingTitle)
        }
        .buttonStyle(LoginPrimaryButtonStyle(enabled: canSubmit || isWorking, height: compactHeight ? 48 : 52))
        .disabled(!canSubmit)
        .accessibilityLabel(isWorking ? workingTitle : submitTitle)
        .accessibilityIdentifier("login.submit")
    }

    // MARK: - 动作

    /// 等新出现的提示完成布局后，再把表单末尾滚入可视区域。
    private func reveal(with proxy: ScrollViewProxy) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.snappy(duration: 0.35)) {
                proxy.scrollTo(LoginScrollAnchor.formEnd, anchor: .bottom)
            }
        }
    }

    private func setStage(_ next: Stage) {
        focus = nil
        withAnimation(.snappy(duration: 0.38)) { stage = next }
        if next == .account { refreshReachability() }
    }

    private func openServerManager() {
        focus = nil
        showServerManager = true
    }

    private func selectServer(_ server: AuthService.SavedServer) {
        guard !auth.isCurrentServer(server) else { return }
        focus = nil
        auth.switchToServer(server)
        ToastCenter.shared.show("已切换至 \(server.displayName)")
    }

    private func useAnotherAccount() {
        withAnimation(.snappy(duration: 0.25)) {
            prefersManualEmail = true
            email = ""
            password = ""
        }
        Task { @MainActor in focus = .email }
    }

    private func focusPassword() {
        focus = isPasswordVisible ? .passwordPlain : .passwordSecure
    }

    private func togglePasswordVisibility() {
        let wasPasswordFocused = isPasswordFocused
        isPasswordVisible.toggle()
        if wasPasswordFocused {
            let nextField: LoginField = isPasswordVisible ? .passwordPlain : .passwordSecure
            Task { @MainActor in
                focus = nextField
            }
        }
    }

    private func clearError() {
        if loginUiError != nil { loginUiError = nil }
    }

    private func handleServerChange() {
        // 登录过程中探测可能把目标升级为 HTTPS，此时不打断表单
        guard !isWorking else { return }
        let currentKey = auth.serverTarget.hostPortKey
        if currentKey != lastServerHostPortKey {
            lastServerHostPortKey = currentKey
            email = rememberedEmail ?? ""
            password = ""
            emailTouched = false
        } else if let rememberedEmail {
            email = rememberedEmail
        }
        loginUiError = nil
        credentialsRejected = false
        prefersManualEmail = false
        if !registrationAllowed, mode == .register { mode = .login }
        refreshReachability()
    }

    private func refreshReachability() {
        guard stage == .account, !AuthService.uiTestingMock else { return }
        let target = auth.serverTarget
        reachabilityRequest += 1
        let request = reachabilityRequest
        reachability = .checking
        Task {
            let result = await auth.probeServer(target)
            guard request == reachabilityRequest, target == auth.serverTarget else { return }
            switch result {
            case .success(let probed):
                reachability = .reachable(latency: probed.latency, secure: probed.target.useHTTPS)
            case .failure:
                reachability = .unreachable
            }
            if !auth.isRegistrationAllowed(for: target), mode == .register {
                mode = .login
            }
        }
    }

    private func submit() {
        emailTouched = true
        guard canSubmit else { return }
        focus = nil
        let cleanEmail = trimmedEmail
        let secret = password
        let registering = mode == .register
        email = cleanEmail
        isWorking = true
        loginUiError = nil
        credentialsRejected = false
        Task {
            do {
                if registering {
                    try await auth.register(email: cleanEmail, password: secret)
                } else {
                    try await auth.login(email: cleanEmail, password: secret)
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                let resolved = (error as? AuthService.AuthError)?.uiError
                    ?? RCUiErrorCodec.fromError(error)
                withAnimation(.snappy(duration: 0.25)) {
                    loginUiError = resolved
                    credentialsRejected = resolved.code == RCErrorCodes.authInvalidCredentials
                }
                if resolved.code.hasPrefix("network.") {
                    reachability = .unreachable
                }
                if resolved.presentation == .modal {
                    RCErrorCenter.shared.present(resolved)
                }
                errorShakeTrigger += 1
                revealRequest += 1
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            isWorking = false
        }
    }
}

#Preview {
    LoginView()
}
