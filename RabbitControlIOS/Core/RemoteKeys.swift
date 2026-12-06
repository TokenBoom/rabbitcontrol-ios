/// Physical Windows Set-1 keys, as required by rc-input.
enum RemoteKeys {
    struct Stroke: Equatable {
        var key: UInt16
        var shift: Bool
    }

    /// 将 iOS 软键盘默认开启的智能引号/破折号/省略号归一化为标准美式 ASCII 字符。
    static func normalizeSmartPunctuation(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "\u{2018}", "\u{2019}", "\u{201B}", "\u{FF07}":
                out.append("'")
            case "\u{201C}", "\u{201D}", "\u{201F}", "\u{FF02}":
                out.append("\"")
            case "\u{2013}", "\u{2014}", "\u{2212}":
                out.append("-")
            case "\u{2026}":
                out.append("...")
            case "\u{00A0}":
                out.append(" ")
            default:
                out.append(ch)
            }
        }
        return out
    }

    static func strokes(for text: String) -> [Stroke]? {
        let normalized = normalizeSmartPunctuation(text)
        let rows: [(String, String, UInt16)] = [
            ("1234567890-=", "!@#$%^&*()_+", 0x02),
            ("qwertyuiop[]", "QWERTYUIOP{}", 0x10),
            ("asdfghjkl;'`", "ASDFGHJKL:\"~", 0x1e),
            ("zxcvbnm,./", "ZXCVBNM<>?", 0x2c),
            ("\\", "|", 0x2b)
        ]
        var result: [Stroke] = []
        for c in normalized {
            if let special = ([" ": 0x39, "\n": 0x1c, "\r": 0x1c, "\t": 0x0f] as [Character: UInt16])[c] {
                result.append(Stroke(key: special, shift: false))
            } else {
                guard let row = rows.first(where: { $0.0.contains(c) || $0.1.contains(c) }) else { return nil }
                let shift = row.1.contains(c)
                guard let index = Array(shift ? row.1 : row.0).firstIndex(of: c) else { return nil }
                result.append(Stroke(key: row.2 + UInt16(index), shift: shift))
            }
        }
        return result
    }
}

/// Set-1 扫描码常量（修饰键与常用功能键）。
enum RemoteScancode {
    static let escape: UInt16 = 0x01
    static let backspace: UInt16 = 0x0e
    static let tab: UInt16 = 0x0f
    static let enter: UInt16 = 0x1c
    static let space: UInt16 = 0x39
    static let control: UInt16 = 0x1d
    static let shift: UInt16 = 0x2a
    static let alt: UInt16 = 0x38
    /// 左 Win 键；被控端为 macOS 时映射为 ⌘ Command。
    static let meta: UInt16 = 0xe05b
    static let delete: UInt16 = 0xe053
    static let home: UInt16 = 0xe047
    static let end: UInt16 = 0xe04f
    static let pageUp: UInt16 = 0xe049
    static let pageDown: UInt16 = 0xe051
    static let left: UInt16 = 0xe04b
    static let up: UInt16 = 0xe048
    static let down: UInt16 = 0xe050
    static let right: UInt16 = 0xe04d

    /// F1–F12：F1…F10 连续编码，F11 / F12 位于 0x57 / 0x58。
    static func function(_ number: Int) -> UInt16? {
        switch number {
        case 1...10: return 0x3a + UInt16(number)
        case 11: return 0x57
        case 12: return 0x58
        default: return nil
        }
    }
}

/// 键盘扩展条上的单个按键。
struct RemoteKeyCap: Identifiable, Hashable {
    let title: String
    let spokenName: String
    let scancode: UInt16
    /// 长按时连续发送（退格、删除与方向键）。
    var repeats = false

    var id: UInt16 { scancode }

    static let basic: [RemoteKeyCap] = [
        RemoteKeyCap(title: "Esc", spokenName: "Escape", scancode: RemoteScancode.escape),
        RemoteKeyCap(title: "Tab", spokenName: "Tab", scancode: RemoteScancode.tab),
        RemoteKeyCap(title: "⌫", spokenName: "退格", scancode: RemoteScancode.backspace, repeats: true),
        RemoteKeyCap(title: "⏎", spokenName: "回车", scancode: RemoteScancode.enter),
        RemoteKeyCap(title: "空格", spokenName: "空格", scancode: RemoteScancode.space),
        RemoteKeyCap(title: "Del", spokenName: "向前删除", scancode: RemoteScancode.delete, repeats: true),
    ]

    static let navigation: [RemoteKeyCap] = [
        RemoteKeyCap(title: "←", spokenName: "左方向键", scancode: RemoteScancode.left, repeats: true),
        RemoteKeyCap(title: "↑", spokenName: "上方向键", scancode: RemoteScancode.up, repeats: true),
        RemoteKeyCap(title: "↓", spokenName: "下方向键", scancode: RemoteScancode.down, repeats: true),
        RemoteKeyCap(title: "→", spokenName: "右方向键", scancode: RemoteScancode.right, repeats: true),
        RemoteKeyCap(title: "Home", spokenName: "Home", scancode: RemoteScancode.home),
        RemoteKeyCap(title: "End", spokenName: "End", scancode: RemoteScancode.end),
        RemoteKeyCap(title: "PgUp", spokenName: "Page Up", scancode: RemoteScancode.pageUp, repeats: true),
        RemoteKeyCap(title: "PgDn", spokenName: "Page Down", scancode: RemoteScancode.pageDown, repeats: true),
    ]

    static let function: [RemoteKeyCap] = (1...12).compactMap { number in
        RemoteScancode.function(number).map { RemoteKeyCap(title: "F\(number)", spokenName: "F\(number)", scancode: $0) }
    }

    static func keys(for page: SessionKeyPage) -> [RemoteKeyCap] {
        switch page {
        case .basic: basic
        case .navigation: navigation
        case .function: function
        case .shortcuts: []
        }
    }
}

/// 修饰键：被控端为 macOS 时按 ⌘ ⌃ ⌥ ⇧ 排列，Windows / Linux 按 Ctrl Win Alt Shift 排列。
struct RemoteModifierKey: Identifiable, Hashable {
    let symbol: String
    let name: String
    let scancode: UInt16

    var id: UInt16 { scancode }

    static func ordered(prefersPC: Bool) -> [RemoteModifierKey] {
        prefersPC
            ? [
                RemoteModifierKey(symbol: "⌃", name: "Ctrl", scancode: RemoteScancode.control),
                RemoteModifierKey(symbol: "⊞", name: "Win", scancode: RemoteScancode.meta),
                RemoteModifierKey(symbol: "⌥", name: "Alt", scancode: RemoteScancode.alt),
                RemoteModifierKey(symbol: "⇧", name: "Shift", scancode: RemoteScancode.shift),
            ]
            : [
                RemoteModifierKey(symbol: "⌘", name: "Command", scancode: RemoteScancode.meta),
                RemoteModifierKey(symbol: "⌃", name: "Control", scancode: RemoteScancode.control),
                RemoteModifierKey(symbol: "⌥", name: "Option", scancode: RemoteScancode.alt),
                RemoteModifierKey(symbol: "⇧", name: "Shift", scancode: RemoteScancode.shift),
            ]
    }
}

/// 远端系统常用组合键，按被控端键位体系（macOS 或 Windows / Linux）自动适配。
struct RemoteShortcut: Identifiable, Hashable {
    let title: String
    let keys: String
    let key: UInt16
    let modifiers: [UInt16]

    var id: String { "\(title)|\(keys)" }

    /// 快捷菜单展示的高频组合键数量。
    static let quickCount = 8

    static func all(prefersPC: Bool) -> [RemoteShortcut] {
        let ctrl = RemoteScancode.control, shift = RemoteScancode.shift
        let alt = RemoteScancode.alt, meta = RemoteScancode.meta
        if prefersPC {
            return [
                RemoteShortcut(title: "复制", keys: "Ctrl+C", key: 0x2e, modifiers: [ctrl]),
                RemoteShortcut(title: "粘贴", keys: "Ctrl+V", key: 0x2f, modifiers: [ctrl]),
                RemoteShortcut(title: "撤销", keys: "Ctrl+Z", key: 0x2c, modifiers: [ctrl]),
                RemoteShortcut(title: "全选", keys: "Ctrl+A", key: 0x1e, modifiers: [ctrl]),
                RemoteShortcut(title: "切换窗口", keys: "Alt+Tab", key: RemoteScancode.tab, modifiers: [alt]),
                RemoteShortcut(title: "显示桌面", keys: "Win+D", key: 0x20, modifiers: [meta]),
                RemoteShortcut(title: "任务管理器", keys: "Ctrl+Shift+Esc", key: RemoteScancode.escape, modifiers: [ctrl, shift]),
                RemoteShortcut(title: "锁定屏幕", keys: "Win+L", key: 0x26, modifiers: [meta]),
                RemoteShortcut(title: "剪切", keys: "Ctrl+X", key: 0x2d, modifiers: [ctrl]),
                RemoteShortcut(title: "保存", keys: "Ctrl+S", key: 0x1f, modifiers: [ctrl]),
                RemoteShortcut(title: "查找", keys: "Ctrl+F", key: 0x21, modifiers: [ctrl]),
                RemoteShortcut(title: "开始菜单", keys: "Win", key: meta, modifiers: []),
                RemoteShortcut(title: "资源管理器", keys: "Win+E", key: 0x12, modifiers: [meta]),
                RemoteShortcut(title: "截图", keys: "Win+Shift+S", key: 0x1f, modifiers: [meta, shift]),
                RemoteShortcut(title: "关闭窗口", keys: "Alt+F4", key: 0x3e, modifiers: [alt]),
                RemoteShortcut(title: "安全选项", keys: "Ctrl+Alt+Del", key: RemoteScancode.delete, modifiers: [ctrl, alt]),
            ]
        }
        return [
            RemoteShortcut(title: "拷贝", keys: "⌘C", key: 0x2e, modifiers: [meta]),
            RemoteShortcut(title: "粘贴", keys: "⌘V", key: 0x2f, modifiers: [meta]),
            RemoteShortcut(title: "撤销", keys: "⌘Z", key: 0x2c, modifiers: [meta]),
            RemoteShortcut(title: "全选", keys: "⌘A", key: 0x1e, modifiers: [meta]),
            RemoteShortcut(title: "切换应用", keys: "⌘Tab", key: RemoteScancode.tab, modifiers: [meta]),
            RemoteShortcut(title: "聚焦搜索", keys: "⌘Space", key: RemoteScancode.space, modifiers: [meta]),
            RemoteShortcut(title: "强制退出", keys: "⌥⌘Esc", key: RemoteScancode.escape, modifiers: [alt, meta]),
            RemoteShortcut(title: "锁定屏幕", keys: "⌃⌘Q", key: 0x10, modifiers: [ctrl, meta]),
            RemoteShortcut(title: "剪切", keys: "⌘X", key: 0x2d, modifiers: [meta]),
            RemoteShortcut(title: "存储", keys: "⌘S", key: 0x1f, modifiers: [meta]),
            RemoteShortcut(title: "查找", keys: "⌘F", key: 0x21, modifiers: [meta]),
            RemoteShortcut(title: "关闭窗口", keys: "⌘W", key: 0x11, modifiers: [meta]),
            RemoteShortcut(title: "退出应用", keys: "⌘Q", key: 0x10, modifiers: [meta]),
            RemoteShortcut(title: "调度中心", keys: "⌃↑", key: RemoteScancode.up, modifiers: [ctrl]),
            RemoteShortcut(title: "全屏截屏", keys: "⇧⌘3", key: 0x04, modifiers: [shift, meta]),
            RemoteShortcut(title: "区域截屏", keys: "⇧⌘4", key: 0x05, modifiers: [shift, meta]),
        ]
    }

    static func quick(prefersPC: Bool) -> [RemoteShortcut] {
        Array(all(prefersPC: prefersPC).prefix(quickCount))
    }
}
