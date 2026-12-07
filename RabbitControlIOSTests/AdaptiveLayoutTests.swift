import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import RabbitControlIOS

struct AdaptiveLayoutTests {
    @Test("iPad 全局强制锁定横屏方向掩码，iPhone 保留会话方向偏好")
    func iPadForcesLandscapeOrientationMask() {
        #expect(SessionOrientationLock.resolvedMask(for: .auto, isPad: true) == .landscape)
        #expect(SessionOrientationLock.resolvedMask(for: .landscape, isPad: true) == .landscape)
        #expect(SessionOrientationLock.resolvedMask(for: .portrait, isPad: true) == .landscape)

        #expect(SessionOrientationLock.resolvedMask(for: .auto, isPad: false) == .allButUpsideDown)
        #expect(SessionOrientationLock.resolvedMask(for: .landscape, isPad: false) == .landscape)
        #expect(SessionOrientationLock.resolvedMask(for: .portrait, isPad: false) == .portrait)
    }

    @Test("仅横竖同为 regular 尺寸类启用 iPad 工作台分栏框架，iPhone Pro Max 横屏与窄分屏保持手机布局")
    func workspaceSplitRequiresBothRegularSizeClasses() {
        // iPad 全屏 / 2/3 Split View
        #expect(RCLayout.usesWorkspaceSplit(horizontalSizeClass: .regular, verticalSizeClass: .regular) == true)
        // iPhone Plus / Pro Max 横屏（956×440，regular × compact）：绝不能切换至 IPadWorkspaceView 导致全屏远控会话被连根销毁
        #expect(RCLayout.usesWorkspaceSplit(horizontalSizeClass: .regular, verticalSizeClass: .compact) == false)
        // 标准 iPhone 竖屏 / iPad 1/3 窄分屏（compact × regular）
        #expect(RCLayout.usesWorkspaceSplit(horizontalSizeClass: .compact, verticalSizeClass: .regular) == false)
        // 标准 iPhone 横屏（compact × compact）
        #expect(RCLayout.usesWorkspaceSplit(horizontalSizeClass: .compact, verticalSizeClass: .compact) == false)
        #expect(RCLayout.usesWorkspaceSplit(horizontalSizeClass: nil, verticalSizeClass: nil) == false)
    }

    @Test("登录页在 iPad 横竖屏与 iPhone 横屏启用双栏，无障碍超大字号回退单栏")
    func loginTwoColumnBreakpoints() {
        // iPad 11 寸竖屏
        #expect(
            RCLayout.prefersTwoColumnLogin(
                horizontalSizeClass: .regular,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 834, height: 1194),
                isAccessibilityType: false
            ) == true
        )
        // iPad 1/3 Split View 窄窗
        #expect(
            RCLayout.prefersTwoColumnLogin(
                horizontalSizeClass: .compact,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 375, height: 834),
                isAccessibilityType: false
            ) == false
        )
        // iPhone 横屏
        #expect(
            RCLayout.prefersTwoColumnLogin(
                horizontalSizeClass: .compact,
                verticalSizeClass: .compact,
                viewportSize: CGSize(width: 852, height: 393),
                isAccessibilityType: false
            ) == true
        )
        // 无障碍字号强制单列防截断
        #expect(
            RCLayout.prefersTwoColumnLogin(
                horizontalSizeClass: .regular,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 1194, height: 834),
                isAccessibilityType: true
            ) == false
        )
    }

    @Test("远程协助页根据内容区实际宽度切换双栏与堆叠")
    func assistTwoColumnFollowsContainerWidth() {
        #expect(
            RCLayout.prefersTwoColumnAssist(
                verticalSizeClass: .regular,
                containerWidth: 960,
                isAccessibilityType: false
            ) == true
        )
        #expect(
            RCLayout.prefersTwoColumnAssist(
                verticalSizeClass: .regular,
                containerWidth: 608,
                isAccessibilityType: false
            ) == false
        )
    }

    @Test("远控会话分屏触控板仅在竖屏视口生效，iPad 横屏绝不误触发")
    func sessionSplitTrackpadDoesNotFireInIPadLandscape() {
        // iPad 横屏：verticalSizeClass 仍为 .regular，但 width > height，不应弹出竖屏触控板分屏栏
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .auto,
                touchMode: .trackpad,
                watchOnly: false,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 1194, height: 834)
            ) == false
        )
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .splitTrackpad,
                touchMode: .directTouch,
                watchOnly: false,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 1194, height: 834)
            ) == false
        )
        // iPhone / iPad 竖屏视口：触控板模式下自动启用上下分屏
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .auto,
                touchMode: .trackpad,
                watchOnly: false,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 393, height: 852)
            ) == true
        )
        // 仅查看模式始终全屏
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .splitTrackpad,
                touchMode: .trackpad,
                watchOnly: true,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 834, height: 1194)
            ) == false
        )
    }

    @Test("会话右侧工具抽屉与单行键盘扩展条按实时舞台宽度与垂直尺寸类自适应")
    func sessionSideInspectorAndKeyboardBarBreakpoints() {
        // iPad 横屏 / 竖屏宽视口（regular × regular）
        #expect(
            RCLayout.prefersSessionSideInspector(
                horizontalSizeClass: .regular,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 1194, height: 834)
            ) == true
        )
        #expect(
            RCLayout.prefersSessionSideInspector(
                horizontalSizeClass: .regular,
                verticalSizeClass: .regular,
                viewportSize: CGSize(width: 580, height: 834)
            ) == false
        )
        // iPhone 16 Pro Max 横屏（956×440，regular × compact）：使用底部半屏 Sheet 而非 iPad 右侧常驻抽屉
        #expect(
            RCLayout.prefersSessionSideInspector(
                horizontalSizeClass: .regular,
                verticalSizeClass: .compact,
                viewportSize: CGSize(width: 956, height: 440)
            ) == false
        )
        // iPad 横屏展开右侧抽屉后左侧舞台仍有 ~818pt，保持单行胶囊键盘条
        #expect(
            RCLayout.prefersSingleRowKeyboardBar(
                verticalSizeClass: .regular,
                availableWidth: 818
            ) == true
        )
        // iPad 竖屏展开右侧抽屉后左侧舞台缩窄至 ~500pt，自动切换双行面板避免截断按键
        #expect(
            RCLayout.prefersSingleRowKeyboardBar(
                verticalSizeClass: .regular,
                availableWidth: 500
            ) == false
        )
    }

    @Test("iPhone 16 Pro Max 竖屏进入会话自动锁横屏全流程尺寸类不触发根布局切换或分屏触控板")
    func iPhoneProMaxPortraitToLandscapeSessionRotationStability() {
        let portrait = CGSize(width: 440, height: 956)
        let landscape = CGSize(width: 956, height: 440)

        // 竖屏（compact × regular）与锁横屏落地后（regular × compact）均保持 phoneHome，不销毁 fullScreenCover
        let portraitSplit = RCLayout.usesWorkspaceSplit(horizontalSizeClass: .compact, verticalSizeClass: .regular)
        let landscapeSplit = RCLayout.usesWorkspaceSplit(horizontalSizeClass: .regular, verticalSizeClass: .compact)
        #expect(portraitSplit == false)
        #expect(landscapeSplit == false)
        #expect(portraitSplit == landscapeSplit)

        // 竖屏触控板分屏仅在竖屏生效，横屏落地后自动收起全屏舞台
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .auto,
                touchMode: .trackpad,
                watchOnly: false,
                verticalSizeClass: .regular,
                viewportSize: portrait
            ) == true
        )
        #expect(
            RCLayout.shouldUseSessionSplitTrackpad(
                portraitLayout: .auto,
                touchMode: .trackpad,
                watchOnly: false,
                verticalSizeClass: .compact,
                viewportSize: landscape
            ) == false
        )
    }

    @MainActor
    @Test("设备缩略图在 16:9、21:9 超宽与 9:16 竖屏截图下均严格锁死 16:10 容器尺寸，绝不撑破详情布局")
    func devicePreviewNeverExpandsParentContainerWithThumbnails() {
        let sampleDevice = MockData.devices[0]
        let sampleSizes = [
            CGSize(width: 1920, height: 1080), // 16:9 标准桌面
            CGSize(width: 3440, height: 1440), // 21:9 带鱼屏
            CGSize(width: 1080, height: 1920), // 9:16 竖屏副屏
        ]

        for imgSize in sampleSizes {
            let renderer = UIGraphicsImageRenderer(size: imgSize)
            let image = renderer.image { ctx in
                UIColor.systemBlue.setFill()
                ctx.fill(CGRect(origin: .zero, size: imgSize))
            }

            for fullDesktop in [false, true] {
                let probe = VStack(spacing: 0) {
                    DevicePreview(
                        device: sampleDevice,
                        showsCaption: true,
                        fitsFullDesktop: fullDesktop,
                        overrideImage: image
                    )
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                }
                let host = UIHostingController(rootView: probe)
                let measured = host.sizeThatFits(in: CGSize(width: 578, height: 1000))
                #expect(abs(measured.width - 578) < 1.0)
                #expect(abs(measured.height - 361.25) < 1.0)
            }
        }
    }

    @Test("全局浮层窗口状态仅在存在可见内容时取消隐藏，避免常驻覆盖系统键盘窗口")
    func globalOverlayStateVisibilityAndKeyWindowRules() {
        let idle = GlobalOverlayCenter.State()
        #expect(idle.hasVisibleContent == false)
        #expect(idle.blocksAll == false)
        #expect(idle.wantsKeyWindow == false)

        let toastOnly = GlobalOverlayCenter.State(toast: true)
        #expect(toastOnly.hasVisibleContent == true)
        #expect(toastOnly.blocksAll == false)
        #expect(toastOnly.wantsKeyWindow == false)

        let bannerOnly = GlobalOverlayCenter.State(banner: true)
        #expect(bannerOnly.hasVisibleContent == true)
        #expect(bannerOnly.blocksAll == false)
        #expect(bannerOnly.wantsKeyWindow == false)

        let modalOnly = GlobalOverlayCenter.State(modal: true)
        #expect(modalOnly.hasVisibleContent == true)
        #expect(modalOnly.blocksAll == true)
        #expect(modalOnly.wantsKeyWindow == false)

        let sheetOnly = GlobalOverlayCenter.State(sheet: true)
        #expect(sheetOnly.hasVisibleContent == true)
        #expect(sheetOnly.blocksAll == false)
        #expect(sheetOnly.wantsKeyWindow == true)

        let locked = GlobalOverlayCenter.State(locked: true)
        #expect(locked.hasVisibleContent == true)
        #expect(locked.blocksAll == true)
        #expect(locked.wantsKeyWindow == true)
    }

    @MainActor
    @Test("方向锁定仅刷新可见应用窗口，跳过隐藏窗口与非普通层级的系统窗口")
    func orientationUpdateSkipsHiddenAndNonNormalSystemWindows() {
        let normalVisible = UIWindow(frame: .zero)
        normalVisible.windowLevel = .normal
        normalVisible.isHidden = false
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: normalVisible) == true)

        let normalHidden = UIWindow(frame: .zero)
        normalHidden.windowLevel = .normal
        normalHidden.isHidden = true
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: normalHidden) == false)

        let overlayVisible = GlobalOverlayWindow(frame: .zero)
        overlayVisible.windowLevel = .alert + 1
        overlayVisible.isHidden = false
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: overlayVisible) == true)

        let overlayHidden = GlobalOverlayWindow(frame: .zero)
        overlayHidden.windowLevel = .alert + 1
        overlayHidden.isHidden = true
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: overlayHidden) == false)

        let keyboardLevelWindow = UIWindow(frame: .zero)
        keyboardLevelWindow.windowLevel = .normal + 10
        keyboardLevelWindow.isHidden = false
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: keyboardLevelWindow) == false)

        let alertLevelWindow = UIWindow(frame: .zero)
        alertLevelWindow.windowLevel = .alert
        alertLevelWindow.isHidden = false
        #expect(SessionOrientationLock.shouldUpdateSupportedOrientations(for: alertLevelWindow) == false)
    }

    @MainActor
    @Test("键盘捕获输入框销毁或移出窗口时立即撤回焦点许可并清理回调")
    func keyCaptureFieldClearsFocusAllowanceOnTeardown() {
        let field = IMECapableKeyCaptureField.KeyCaptureUITextField(frame: .zero)
        field.allowsFocus = true
        field.onFocusChanged = { _ in }
        field.willMove(toWindow: nil)
        #expect(field.allowsFocus == false)

        field.allowsFocus = true
        field.onFocusChanged = { _ in }
        IMECapableKeyCaptureField.dismantleUIView(field, coordinator: ())
        #expect(field.allowsFocus == false)
        #expect(field.onFocusChanged == nil)
    }
}
