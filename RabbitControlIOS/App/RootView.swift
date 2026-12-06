import SwiftUI

struct RootView: View {
    enum Tab: Hashable { case devices, assist, profile }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var assistFlow = AssistFlow.shared
    @State private var inputPrefs = InteractionPrefs.shared
    @State private var lockStore = AppLockStore.shared
    @State private var selection: Tab = .devices
    @State private var latchedWorkspaceSplit: Bool?
    @State private var keyboardVisible = false
    private var auth: AuthService { .shared }

    private var computedWorkspaceSplit: Bool {
        SessionOrientationLock.isPad && RCLayout.usesWorkspaceSplit(
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass
        )
    }

    private var effectiveWorkspaceSplit: Bool {
        if assistFlow.sessionActive, let latchedWorkspaceSplit {
            return latchedWorkspaceSplit
        }
        return computedWorkspaceSplit
    }

    var body: some View {
        Group {
            if !auth.isLoggedIn {
                LoginView()
            } else if auth.requiresPasswordChange {
                ForceChangePasswordView()
            } else {
                home
            }
        }
        .preferredColorScheme(inputPrefs.themeMode.colorScheme)
        .allowsHitTesting(!lockStore.isLocked)
        .accessibilityHidden(lockStore.isLocked)
        // 锁屏、错误弹窗与 Toast 由独立浮层窗口承载（见 GlobalOverlayWindow），
        // 这里仅在锁定时用不透明底色遮住主窗口内容，避免浮层窗口出现前闪现画面。
        .overlay {
            if lockStore.isLocked {
                RCColor.bgPage.ignoresSafeArea()
            }
        }
        .background(GlobalOverlayInstaller())
        .onAppear {
            if SessionOrientationLock.isPad {
                SessionOrientationLock.restore()
            }
        }
        .onChange(of: auth.isLoggedIn) {
            if !auth.isLoggedIn { selection = .devices }
        }
        .onChange(of: scenePhase) { _, newPhase in
            lockStore.handleScenePhase(newPhase)
        }
        .onChange(of: assistFlow.sessionActive) { _, active in
            latchedWorkspaceSplit = active ? computedWorkspaceSplit : nil
        }
    }

    /// 登录后的主页：手机（含 Pro Max 横屏）与 iPad 窄分屏保持单栏 + 底部标签栏，iPad 宽屏切换至侧边栏工作台；会话在途期间锁存分支防旋转销毁。
    @ViewBuilder
    private var home: some View {
        if effectiveWorkspaceSplit {
            IPadWorkspaceView(selection: $selection)
        } else {
            phoneHome
        }
    }

    private var phoneHome: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Group {
                    switch selection {
                    case .devices: DeviceListView()
                    case .assist: AssistView(embeddedInTab: true)
                    case .profile: ProfileView(onShowDevices: { selection = .devices })
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                if auth.isLoggedIn, !AssistFlow.shared.sessionActive, !keyboardVisible {
                    VStack(spacing: 0) {
                        RCColor.divider.frame(height: 0.5)
                        HStack(spacing: 0) {
                            homeAction("我的设备", id: "我的设备", icon: .devices, selected: selection == .devices) { selection = .devices }
                            homeAction("远程协助", id: "远程协助", icon: .remoteAssist, selected: selection == .assist) { selection = .assist }
                            homeAction("我的", id: "我的", icon: .person, selected: selection == .profile) { selection = .profile }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 49)
                    }
                    .frame(maxWidth: .infinity)
                    .background {
                        Rectangle()
                            .fill(.regularMaterial)
                            .ignoresSafeArea(edges: .bottom)
                    }
                }
            }
            .background(RCColor.bgPage.ignoresSafeArea())
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            if frame.height > 120 { keyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
    }

    private func homeAction(_ title: String, id: String, icon: RabbitIcon.Name, selected: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                RabbitIcon(icon, size: 22)
                    .frame(width: 42, height: 26)
                    .background(selected ? RCColor.accent.opacity(0.12) : .clear, in: Capsule())
                Text(title).font(.system(size: 11, weight: selected ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(selected ? RCColor.accent : RCColor.textSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tab.\(id)")
    }
}
