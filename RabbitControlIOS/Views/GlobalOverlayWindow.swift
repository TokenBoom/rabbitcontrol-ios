import SwiftUI
import UIKit

/// 全局浮层窗口：承载应用锁、结构化错误 Banner / Modal 与 Toast。
///
/// 远控会话与工具页均以 `fullScreenCover` / `sheet` 呈现，挂在主窗口根视图上的浮层会被遮挡；
/// 独立窗口位于主窗口之上，保证锁屏与错误提示在任何呈现层级下都可见。
/// 窗口默认完全穿透触摸，仅在锁定、模态弹窗、自身呈现 sheet 或 Banner 区域内拦截。
@MainActor
final class GlobalOverlayCenter {
    static let shared = GlobalOverlayCenter()

    struct State: Equatable {
        var locked = false
        var modal = false
        var sheet = false
        var banner = false
        var toast = false

        var blocksAll: Bool { locked || modal }
        var wantsKeyWindow: Bool { locked || sheet }
        var hasVisibleContent: Bool { locked || modal || sheet || banner || toast }
    }

    private var window: GlobalOverlayWindow?
    private var state = State()
    private var observing = false
    private weak var previousKeyWindow: UIWindow?
    private var keyWindowObservers: [NSObjectProtocol] = []
    private var hideTask: Task<Void, Never>?

    private init() {}

    /// 应用锁或模态错误覆盖整屏时，状态栏与方向等外观交由浮层自身决定。
    var isBlockingUI: Bool { state.blocksAll }

    /// Banner 卡片在窗口坐标系中的可交互区域（由 SwiftUI 浮层上报）。
    var bannerFrame: CGRect? {
        didSet { window?.bannerFrame = bannerFrame }
    }

    func install(on scene: UIWindowScene) {
        if let window, window.windowScene === scene { return }
        hideTask?.cancel()
        hideTask = nil
        window?.isHidden = true
        let overlay = GlobalOverlayWindow(windowScene: scene)
        overlay.windowLevel = .alert + 1
        overlay.backgroundColor = .clear
        let host = GlobalOverlayHostingController(rootView: GlobalOverlayRoot())
        host.view.backgroundColor = .clear
        overlay.rootViewController = host
        overlay.bannerFrame = bannerFrame
        overlay.isHidden = true
        window = overlay
        state = State()
        installKeyWindowObservers()
        if !observing {
            observing = true
            observe()
        } else {
            apply(currentState())
        }
    }

    /// 锁定（常在后台发生）后回到前台时，系统会把主窗口恢复为 key window，键盘输入会落到会话的触控视图上；
    /// 需要输入期间若其他窗口成为 key，立即把浮层窗口重新设为 key。
    private func installKeyWindowObservers() {
        guard keyWindowObservers.isEmpty else { return }
        let center = NotificationCenter.default
        keyWindowObservers.append(center.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let becameKey = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let window = self.window, becameKey != ObjectIdentifier(window) else { return }
                self.reclaimKeyWindowIfNeeded()
            }
        })
        keyWindowObservers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reclaimKeyWindowIfNeeded() }
        })
    }

    private func reclaimKeyWindowIfNeeded() {
        guard state.wantsKeyWindow, let window, !window.isKeyWindow else { return }
        Task { @MainActor [weak self] in
            guard let self, self.state.wantsKeyWindow, let window = self.window, !window.isKeyWindow else { return }
            if let current = window.windowScene?.windows.first(where: { $0 !== window && $0.isKeyWindow }) {
                self.previousKeyWindow = current
            }
            window.makeKey()
        }
    }

    private func observe() {
        withObservationTracking {
            apply(currentState())
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func currentState() -> State {
        let errors = RCErrorCenter.shared
        return State(
            locked: AppLockStore.shared.isLocked,
            modal: errors.modal != nil,
            sheet: errors.showChangePasswordSheet || errors.showServerSettingsSheet,
            banner: errors.banner != nil,
            toast: ToastCenter.shared.message != nil
        )
    }

    private func apply(_ next: State) {
        guard let window else {
            state = next
            return
        }
        let previous = state
        state = next
        window.blocksAll = next.blocksAll
        window.allowsKeyWindow = next.wantsKeyWindow
        if next.hasVisibleContent {
            hideTask?.cancel()
            hideTask = nil
            if window.isHidden {
                window.isHidden = false
            }
        } else if !window.isHidden {
            hideTask?.cancel()
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled, let self, let window = self.window else { return }
                guard !self.state.hasVisibleContent else { return }
                if window.rootViewController?.presentedViewController != nil {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, !self.state.hasVisibleContent,
                          window.rootViewController?.presentedViewController == nil else { return }
                }
                window.isHidden = true
            }
        }
        if next.locked && !previous.locked {
            // 锁定前收起主窗口键盘，避免系统键盘浮在锁屏之上继续向会话输入。
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        if next.wantsKeyWindow {
            if !window.isKeyWindow {
                previousKeyWindow = window.windowScene?.windows.first { $0 !== window && $0.isKeyWindow }
                window.makeKey()
            }
        } else if window.isKeyWindow {
            let fallback = window.windowScene?.windows.first {
                $0 !== window && !$0.isHidden && $0.windowLevel == .normal
            }
            (previousKeyWindow ?? fallback)?.makeKey()
            previousKeyWindow = nil
        }
        if let host = window.rootViewController {
            host.view.accessibilityViewIsModal = next.blocksAll
            if next.blocksAll != previous.blocksAll {
                host.setNeedsStatusBarAppearanceUpdate()
                host.setNeedsUpdateOfHomeIndicatorAutoHidden()
                if next.blocksAll {
                    UIAccessibility.post(notification: .screenChanged, argument: nil)
                }
            }
        }
    }
}

/// 浮层窗口：按当前浮层状态决定是否拦截触摸，其余区域全部穿透到主窗口。
final class GlobalOverlayWindow: UIWindow {
    var blocksAll = false
    var bannerFrame: CGRect?
    /// 仅在锁屏或浮层自身面板需要键盘输入时允许成为 key window，平时绝不抢占主窗口的键盘焦点。
    var allowsKeyWindow = false

    override var canBecomeKey: Bool { allowsKeyWindow }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let presenting = rootViewController?.presentedViewController != nil
        if presenting || blocksAll || bannerFrame?.contains(point) == true {
            return super.hitTest(point, with: event)
        }
        return nil
    }
}

/// 浮层根控制器：未覆盖整屏时把状态栏、Home 指示条与方向偏好转交主窗口最上层的控制器。
final class GlobalOverlayHostingController: UIHostingController<GlobalOverlayRoot> {
    private var forwardTarget: UIViewController? {
        guard !GlobalOverlayCenter.shared.isBlockingUI,
              let overlay = view.window,
              let scene = overlay.windowScene,
              let main = scene.windows.first(where: { $0 !== overlay && !$0.isHidden && $0.windowLevel == .normal }) else {
            return nil
        }
        var top = main.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    override var prefersStatusBarHidden: Bool {
        forwardTarget?.prefersStatusBarHidden ?? super.prefersStatusBarHidden
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        forwardTarget?.preferredStatusBarStyle ?? super.preferredStatusBarStyle
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        forwardTarget?.prefersHomeIndicatorAutoHidden ?? false
    }

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        forwardTarget?.preferredScreenEdgesDeferringSystemGestures ?? []
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        SessionOrientationLock.currentMask
    }
}

/// 浮层内容：错误 Banner/Modal 在下，Toast 居中，应用锁始终位于最上层。
struct GlobalOverlayRoot: View {
    @State private var lockStore = AppLockStore.shared
    @State private var inputPrefs = InteractionPrefs.shared

    var body: some View {
        ZStack {
            RCErrorRootOverlay(center: .shared) { frame in
                GlobalOverlayCenter.shared.bannerFrame = frame
            }
            ToastOverlay(center: .shared)
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.2), value: ToastCenter.shared.message)
            if lockStore.isLocked {
                AppLockOverlayView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: lockStore.isLocked)
        .preferredColorScheme(inputPrefs.themeMode.colorScheme)
    }
}

/// 挂在主窗口根视图背景上，拿到所在的 `UIWindowScene` 后安装全局浮层窗口。
struct GlobalOverlayInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> InstallerView {
        InstallerView()
    }

    func updateUIView(_ uiView: InstallerView, context: Context) {}

    final class InstallerView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene {
                GlobalOverlayCenter.shared.install(on: scene)
            }
        }
    }
}
