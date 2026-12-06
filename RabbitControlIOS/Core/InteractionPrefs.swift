import SwiftUI

enum TouchInputMode: String, CaseIterable {
    case trackpad
    case directTouch

    var label: String {
        switch self {
        case .trackpad: return "精密触控板"
        case .directTouch: return "直点触控"
        }
    }
}

enum SessionOrientation: String, CaseIterable {
    case auto
    case landscape
    case portrait

    var label: String {
        switch self {
        case .auto: return "自动旋转"
        case .landscape: return "锁定横屏"
        case .portrait: return "锁定竖屏"
        }
    }
}

enum PortraitLayout: String, CaseIterable {
    case auto
    case fullscreen
    case splitTrackpad

    var label: String {
        switch self {
        case .auto: return "智能"
        case .fullscreen: return "竖屏全屏"
        case .splitTrackpad: return "触控板分屏"
        }
    }
}

/// 会话顶部悬浮工具条的停靠位置（横滑工具条按手势方向逐格移动）。
enum SessionToolbarDock: String, CaseIterable {
    case leading
    case center
    case trailing

    var label: String {
        switch self {
        case .leading: return "左侧"
        case .center: return "居中"
        case .trailing: return "右侧"
        }
    }

    var alignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    /// 向左（负值）或向右（正值）横滑后的停靠位，到达边缘后保持不变。
    func shifted(by direction: Int) -> SessionToolbarDock {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self), direction != 0 else { return self }
        let next = min(max(index + (direction > 0 ? 1 : -1), 0), all.count - 1)
        return all[next]
    }
}

/// 键盘扩展条的按键分页。
enum SessionKeyPage: String, CaseIterable, Identifiable {
    case basic
    case navigation
    case function
    case shortcuts

    var id: String { rawValue }

    var label: String {
        switch self {
        case .basic: return "常用"
        case .navigation: return "方向"
        case .function: return "F 键"
        case .shortcuts: return "组合键"
        }
    }
}

enum AppThemeMode: String, CaseIterable {
    case system
    case light
    case dark

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 会话交互偏好:触控模式、指针灵敏度、滚动方向、外观与布局,UserDefaults 持久化。
@Observable final class InteractionPrefs {
    static let shared = InteractionPrefs()

    var touchMode: TouchInputMode {
        didSet { defaults.set(touchMode.rawValue, forKey: "rc.touchMode") }
    }
    var pointerSensitivity: Double {
        didSet { defaults.set(pointerSensitivity, forKey: "rc.pointerSensitivity") }
    }
    var naturalScroll: Bool {
        didSet { defaults.set(naturalScroll, forKey: "rc.naturalScroll") }
    }
    /// 直点触控下单指滑动直接滚动页面（内容跟随手指）；关闭时单指滑动为悬停移动指针。
    var directSwipeScroll: Bool {
        didSet { defaults.set(directSwipeScroll, forKey: "rc.directSwipeScroll") }
    }
    var orientation: SessionOrientation {
        didSet { defaults.set(orientation.rawValue, forKey: "rc.orientation") }
    }
    var portraitLayout: PortraitLayout {
        didSet { defaults.set(portraitLayout.rawValue, forKey: "rc.portraitLayout") }
    }
    var keyboardBarVisible: Bool {
        didSet { defaults.set(keyboardBarVisible, forKey: "rc.keyboardBarVisible") }
    }
    var hasSeenGestureGuide: Bool {
        didSet { defaults.set(hasSeenGestureGuide, forKey: "rc.hasSeenGestureGuide") }
    }
    var hudAlpha: Double {
        didSet { defaults.set(hudAlpha, forKey: "rc.hudAlpha") }
    }
    var toolbarDock: SessionToolbarDock {
        didSet { defaults.set(toolbarDock.rawValue, forKey: "rc.toolbarDock") }
    }
    /// 工具条闲置数秒后自动淡出，减少对远端画面的遮挡。
    var toolbarAutoFade: Bool {
        didSet { defaults.set(toolbarAutoFade, forKey: "rc.toolbarAutoFade") }
    }
    /// 工具条收起后不保留展开把手；四指轻点画面（或外接键盘 ⌃⌥⌘C）重新显示。
    var toolbarHideWhenCollapsed: Bool {
        didSet { defaults.set(toolbarHideWhenCollapsed, forKey: "rc.toolbarHideWhenCollapsed") }
    }
    var mousePaletteVisible: Bool {
        didSet { defaults.set(mousePaletteVisible, forKey: "rc.mousePaletteVisible") }
    }
    var mousePaletteLeading: Bool {
        didSet { defaults.set(mousePaletteLeading, forKey: "rc.mousePaletteLeading") }
    }
    /// 悬浮鼠标条相对舞台垂直中线的偏移（pt），渲染时按可用高度钳制。
    var mousePaletteOffsetY: Double {
        didSet { defaults.set(mousePaletteOffsetY, forKey: "rc.mousePaletteOffsetY") }
    }
    var keyboardPage: SessionKeyPage {
        didSet { defaults.set(keyboardPage.rawValue, forKey: "rc.keyboardPage") }
    }
    var themeMode: AppThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: "rc.themeMode") }
    }
    var audioEnabledDefault: Bool {
        didSet { defaults.set(audioEnabledDefault, forKey: "rc.audioEnabledDefault") }
    }
    var clipboardEnabledDefault: Bool {
        didSet { defaults.set(clipboardEnabledDefault, forKey: "rc.clipboardEnabledDefault") }
    }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        touchMode = TouchInputMode(rawValue: d.string(forKey: "rc.touchMode") ?? "") ?? .directTouch
        pointerSensitivity = d.object(forKey: "rc.pointerSensitivity") == nil ? 1.15 : d.double(forKey: "rc.pointerSensitivity")
        naturalScroll = d.object(forKey: "rc.naturalScroll") == nil ? true : d.bool(forKey: "rc.naturalScroll")
        directSwipeScroll = d.bool(forKey: "rc.directSwipeScroll")
        orientation = SessionOrientation(rawValue: d.string(forKey: "rc.orientation") ?? "") ?? .auto
        portraitLayout = PortraitLayout(rawValue: d.string(forKey: "rc.portraitLayout") ?? "") ?? .auto
        keyboardBarVisible = d.object(forKey: "rc.keyboardBarVisible") == nil ? false : d.bool(forKey: "rc.keyboardBarVisible")
        hasSeenGestureGuide = d.bool(forKey: "rc.hasSeenGestureGuide")
        hudAlpha = d.object(forKey: "rc.hudAlpha") == nil ? 1.0 : d.double(forKey: "rc.hudAlpha")
        toolbarDock = Self.resolvedToolbarDock(
            stored: d.string(forKey: "rc.toolbarDock"),
            legacyLeading: d.object(forKey: "rc.controlsLeading") as? Bool
        )
        toolbarAutoFade = d.object(forKey: "rc.toolbarAutoFade") == nil ? true : d.bool(forKey: "rc.toolbarAutoFade")
        toolbarHideWhenCollapsed = d.bool(forKey: "rc.toolbarHideWhenCollapsed")
        mousePaletteVisible = d.bool(forKey: "rc.mousePaletteVisible")
        mousePaletteLeading = d.bool(forKey: "rc.mousePaletteLeading")
        mousePaletteOffsetY = d.double(forKey: "rc.mousePaletteOffsetY")
        keyboardPage = SessionKeyPage(rawValue: d.string(forKey: "rc.keyboardPage") ?? "") ?? .basic
        themeMode = AppThemeMode(rawValue: d.string(forKey: "rc.themeMode") ?? "") ?? .system
        audioEnabledDefault = d.object(forKey: "rc.audioEnabledDefault") == nil ? true : d.bool(forKey: "rc.audioEnabledDefault")
        clipboardEnabledDefault = d.bool(forKey: "rc.clipboardEnabledDefault")
    }

    /// 读取工具条停靠位；旧版仅有「停靠在左侧」开关时沿用用户的显式选择，否则默认居中。
    static func resolvedToolbarDock(stored: String?, legacyLeading: Bool?) -> SessionToolbarDock {
        if let stored, let dock = SessionToolbarDock(rawValue: stored) { return dock }
        switch legacyLeading {
        case true?: return .leading
        case false?: return .trailing
        case nil: return .center
        }
    }
}
