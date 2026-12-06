import SwiftUI

/// 会话控制中心的呈现形态。
nonisolated enum SessionControlPresentation: Equatable {
    /// iPhone 竖屏：底部半屏面板，可上拉至全屏。
    case sheet
    /// iPhone 横屏：右侧悬浮抽屉，左侧继续显示远端画面。
    case drawer
    /// iPad 宽屏：右侧并排检查器，远端画面同步收窄不被遮挡。
    case inspector
}

/// 跨设备响应式布局计算规则（纯函数、无全局状态，便于单元测试覆盖所有尺寸断点）。
///
/// 布局结构一律由 Size Class 与实时容器视口几何尺寸共同决定，不硬编码 `UIDevice` 型号，
/// 确保 iPad 全屏、2/3 分屏、台前调度以及 1/3 侧拉窄窗均可平滑切换。
nonisolated enum RCLayout {
    /// 是否启用 iPad 工作台侧边栏框架（仅在水平与垂直尺寸类同为 `regular` 时启用；
    /// 既保证 iPhone Plus / Pro Max 横屏 `regular × compact` 绝不误切分栏而销毁手机导航与全屏会话，
    /// 也保证 iPad 1/3 窄分屏 `compact × regular` 自动回退手机单栏布局）。
    static func usesWorkspaceSplit(
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular
    }

    /// 登录页是否采用左右双栏排布。
    static func prefersTwoColumnLogin(
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?,
        viewportSize: CGSize,
        isAccessibilityType: Bool
    ) -> Bool {
        guard !isAccessibilityType else { return false }
        if verticalSizeClass == .compact { return true }
        return horizontalSizeClass == .regular && viewportSize.width >= 680
    }

    /// 远程协助页是否采用左右双栏工作台排布（基于当前内容区自身可用宽度）。
    static func prefersTwoColumnAssist(
        verticalSizeClass: UserInterfaceSizeClass?,
        containerWidth: CGFloat,
        isAccessibilityType: Bool
    ) -> Bool {
        guard !isAccessibilityType else { return false }
        if verticalSizeClass == .compact { return true }
        return containerWidth >= 720
    }

    /// 远控会话是否启用上下分屏专属触控板（修复 iPad 横屏 `verticalSizeClass == .regular` 误触发问题）。
    static func shouldUseSessionSplitTrackpad(
        portraitLayout: PortraitLayout,
        touchMode: TouchInputMode,
        watchOnly: Bool,
        verticalSizeClass: UserInterfaceSizeClass?,
        viewportSize: CGSize
    ) -> Bool {
        guard verticalSizeClass == .regular, !watchOnly else { return false }
        if viewportSize.width > 0, viewportSize.height > 0, viewportSize.width >= viewportSize.height {
            return false
        }
        switch portraitLayout {
        case .fullscreen: return false
        case .splitTrackpad: return true
        case .auto: return touchMode == .trackpad
        }
    }

    /// 远控会话是否使用右侧并排侧边工具抽屉替代模态半屏 Sheet（仅限横竖均为 `regular` 的 iPad 宽屏视口，
    /// 防止 iPhone Plus / Pro Max 横屏 `regular × compact` 误弹侧栏挤压高度）。
    static func prefersSessionSideInspector(
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?,
        viewportSize: CGSize
    ) -> Bool {
        horizontalSizeClass == .regular
            && verticalSizeClass == .regular
            && viewportSize.width >= 720
    }

    /// 会话内悬浮键盘扩展条是否使用紧凑单行胶囊排布。
    static func prefersSingleRowKeyboardBar(
        verticalSizeClass: UserInterfaceSizeClass?,
        availableWidth: CGFloat
    ) -> Bool {
        verticalSizeClass == .compact || availableWidth >= 660
    }

    /// 会话控制中心的呈现形态：iPad 宽屏并排检查器；横向且高度紧凑（iPhone 横屏）时改用右侧抽屉，
    /// 避免全屏面板完全遮住远端画面；其余（含 iPad 窄分屏）使用底部面板。
    static func sessionControlPresentation(
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?,
        viewportSize: CGSize
    ) -> SessionControlPresentation {
        if prefersSessionSideInspector(
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            viewportSize: viewportSize
        ) {
            return .inspector
        }
        if verticalSizeClass == .compact, viewportSize.width >= 560, viewportSize.width > viewportSize.height {
            return .drawer
        }
        return .sheet
    }

    /// 横屏抽屉宽度：约占视口 44%，限定在 320–420pt 之间。
    static func sessionDrawerWidth(viewportWidth: CGFloat) -> CGFloat {
        min(420, max(320, (viewportWidth * 0.44).rounded()))
    }

    /// 「适配本机屏幕」虚拟显示器的逻辑分辨率：与会话画面可用区域同比例，远端桌面可铺满屏幕不留黑边。
    /// 短边不足 `minShortSide` 时等比放大，保证手机上的桌面仍有足够的可用空间；长边超过 `maxLongSide` 时等比收回；
    /// 宽高取偶数（HiDPI 2x 与视频编码都要求偶数边长）。视口过小（尚未完成布局）返回 `nil`。
    static func fittedVirtualDisplaySize(
        viewport: CGSize,
        minShortSide: CGFloat = 640,
        maxLongSide: CGFloat = 2560
    ) -> (width: Int, height: Int)? {
        guard viewport.width >= 200, viewport.height >= 200 else { return nil }
        var scale = max(1, minShortSide / min(viewport.width, viewport.height))
        let longSide = max(viewport.width, viewport.height) * scale
        if longSide > maxLongSide { scale *= maxLongSide / longSide }
        func even(_ value: CGFloat) -> Int { max(2, Int((value * scale / 2).rounded()) * 2) }
        return (even(viewport.width), even(viewport.height))
    }
}

extension EnvironmentValues {
    /// 会话画面的可用区域（安全区内），用于生成与本机屏幕同比例的虚拟显示器。
    @Entry var sessionViewportSize: CGSize = .zero
}
