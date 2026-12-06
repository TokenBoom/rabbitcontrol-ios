import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import RabbitControlIOS

/// 直触单指滑动滚动、四指轻点显隐工具条、外接键盘按键直通、适配本机屏幕的虚拟显示器与目录排序。
@MainActor
struct InputAndDisplayOptimizationTests {
    enum Event: Hashable {
        case move(Double, Double)
        case button(String, Bool)
        case click(String)
        case wheel(Int, Bool)
        case key(UInt16, Bool)
        case toggleControls
    }

    private func makeView(
        mode: TouchInputMode = .directTouch,
        scale: CGFloat = 1.0,
        trackpadOnly: Bool = false
    ) -> (TouchInputUIView, ZoomPanState, () -> [Event]) {
        let zoom = ZoomPanState()
        zoom.videoSize = CGSize(width: 2000, height: 1000)
        zoom.scale = scale
        let view = TouchInputUIView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        view.layoutIfNeeded()
        view.zoomPan = zoom
        view.inputMode = mode
        view.trackpadOnly = trackpadOnly
        let log = EventLog()
        view.onMove = { log.events.append(.move($0, $1)) }
        view.onButton = { log.events.append(.button($0, $1)) }
        view.onClick = { log.events.append(.click($0)) }
        view.onWheel = { log.events.append(.wheel($0, $1)) }
        view.onHardwareKey = { log.events.append(.key($0, $1)) }
        view.onToggleControls = { log.events.append(.toggleControls) }
        return (view, zoom, { log.events })
    }

    private final class EventLog {
        var events: [Event] = []
    }

    private func fingers(_ ids: [Int], y: CGFloat = 100, dx: CGFloat = 0, at time: TimeInterval) -> [TouchInputUIView.TouchSample] {
        ids.map { .init(id: $0, location: CGPoint(x: 60 + CGFloat($0) * 60 + dx, y: y), timestamp: time) }
    }

    // MARK: - 直触单指滑动滚动

    @Test("直触开启单指滑动滚动：先定位到按下位置，内容始终跟随手指，且不产生点击或按键")
    func directSwipeScrollsContentUnderFinger() {
        for natural in [true, false] {
            let (view, _, events) = makeView()
            view.directSwipeScroll = true
            view.naturalScroll = natural

            // 手指向上推 80pt：页面向下浏览，滚轮为负值；与「自然滚动」开关无关
            view.handleTouchesBegan([.init(id: 1, location: CGPoint(x: 100, y: 150), timestamp: 1.00)])
            view.handleTouchesMoved([.init(id: 1, location: CGPoint(x: 100, y: 120), timestamp: 1.03)])
            view.handleTouchesMoved([.init(id: 1, location: CGPoint(x: 100, y: 70), timestamp: 1.06)])
            view.handleTouchesEnded([.init(id: 1, location: CGPoint(x: 100, y: 70), timestamp: 1.09)])
            view.cancelAll()

            let recorded = events()
            #expect(recorded.first == .move(0.25, 0.75), "滚动前指针应定位到按下位置")
            let wheels = recorded.compactMap { event -> Int? in
                if case .wheel(let delta, false) = event { return delta }
                return nil
            }
            #expect(wheels.count >= 2 && wheels.allSatisfy { $0 < 0 })
            #expect(!recorded.contains { event in
                switch event {
                case .button, .click, .key, .toggleControls: true
                default: false
                }
            })
        }
    }

    @Test("单指滑动滚动只在 1x 快速滑动时生效：停顿后滑动仍为拖拽，放大后仍为平移画布，关闭时仍为悬停移鼠")
    func directSwipeScrollKeepsDragPanAndHover() {
        // 停顿后滑动 → 左键拖拽
        let (dragView, _, dragEvents) = makeView()
        dragView.directSwipeScroll = true
        dragView.handleTouchesBegan([.init(id: 1, location: CGPoint(x: 120, y: 100), timestamp: 2.00)])
        dragView.handleTouchesMoved([.init(id: 1, location: CGPoint(x: 170, y: 120), timestamp: 2.30)])
        dragView.handleTouchesEnded([.init(id: 1, location: CGPoint(x: 170, y: 120), timestamp: 2.36)])
        #expect(dragEvents().contains(.button("left", true)) && dragEvents().contains(.button("left", false)))
        #expect(!dragEvents().contains { if case .wheel = $0 { true } else { false } })

        // 放大态 → 平移画布，不发滚轮
        let (zoomView, zoom, zoomEvents) = makeView(scale: 2.0)
        zoomView.directSwipeScroll = true
        zoomView.handleTouchesBegan([.init(id: 2, location: CGPoint(x: 200, y: 100), timestamp: 3.00)])
        zoomView.handleTouchesMoved([.init(id: 2, location: CGPoint(x: 240, y: 130), timestamp: 3.04)])
        zoomView.handleTouchesEnded([.init(id: 2, location: CGPoint(x: 240, y: 130), timestamp: 3.08)])
        #expect(zoomEvents().isEmpty && zoom.pan.x > 0 && zoom.pan.y > 0)

        // 关闭选项 → 悬停移动指针
        let (hoverView, _, hoverEvents) = makeView()
        hoverView.handleTouchesBegan([.init(id: 3, location: CGPoint(x: 100, y: 100), timestamp: 4.00)])
        hoverView.handleTouchesMoved([.init(id: 3, location: CGPoint(x: 160, y: 100), timestamp: 4.04)])
        hoverView.handleTouchesEnded([.init(id: 3, location: CGPoint(x: 160, y: 100), timestamp: 4.08)])
        #expect(hoverEvents() == [.move(0.4, 0.5)])
    }

    // MARK: - 四指轻点与三指拖拽

    @Test("四指轻点只切换工具条显隐，手指陆续落下 / 抬起也不向远端发送任何输入")
    func fourFingerTapTogglesControlsWithoutRemoteInput() {
        for mode in [TouchInputMode.directTouch, TouchInputMode.trackpad] {
            let (view, _, events) = makeView(mode: mode)
            view.handleTouchesBegan(fingers([1], at: 1.000))
            view.handleTouchesBegan(fingers([2], at: 1.015))
            view.handleTouchesBegan(fingers([3], at: 1.030))
            view.handleTouchesBegan(fingers([4], at: 1.045))
            view.handleTouchesEnded(fingers([1, 2], at: 1.120))
            view.handleTouchesEnded(fingers([3], at: 1.135))
            #expect(events().isEmpty)
            view.handleTouchesEnded(fingers([4], at: 1.150))
            #expect(events() == [.toggleControls])
        }
    }

    @Test("观看模式同样支持四指轻点；四指滑动或按住过久不触发")
    func fourFingerTapWorksInWatchModeAndIgnoresSwipes() {
        let (watchView, _, watchEvents) = makeView()
        watchView.watchOnly = true
        watchView.handleTouchesBegan(fingers([1, 2, 3, 4], at: 1.00))
        watchView.handleTouchesEnded(fingers([1, 2, 3, 4], at: 1.10))
        #expect(watchEvents() == [.toggleControls])

        let (swipeView, _, swipeEvents) = makeView()
        swipeView.handleTouchesBegan(fingers([1, 2, 3, 4], at: 2.00))
        swipeView.handleTouchesMoved(fingers([1, 2, 3, 4], dx: 60, at: 2.05))
        swipeView.handleTouchesEnded(fingers([1, 2, 3, 4], dx: 60, at: 2.10))
        #expect(swipeEvents().isEmpty)

        let (holdView, _, holdEvents) = makeView()
        holdView.handleTouchesBegan(fingers([1, 2, 3, 4], at: 3.00))
        holdView.handleTouchesEnded(fingers([1, 2, 3, 4], at: 3.90))
        #expect(holdEvents().isEmpty)
    }

    @Test("三指原地轻点不产生点击；三指滑动才按下左键并在抬起时释放")
    func threeFingerPressIsDeferredUntilMovement() {
        let (tapView, _, tapEvents) = makeView(mode: .trackpad)
        tapView.handleTouchesBegan(fingers([1, 2, 3], at: 1.00))
        tapView.handleTouchesEnded(fingers([1, 2, 3], at: 1.08))
        #expect(tapEvents().isEmpty)

        let (dragView, _, dragEvents) = makeView(mode: .directTouch)
        dragView.handleTouchesBegan(fingers([1, 2, 3], at: 2.00))
        dragView.handleTouchesMoved(fingers([1, 2, 3], dx: 30, at: 2.03))
        dragView.handleTouchesMoved(fingers([1, 2, 3], dx: 60, at: 2.06))
        dragView.handleTouchesEnded(fingers([1, 2, 3], dx: 60, at: 2.10))
        let recorded = dragEvents()
        let downIndex = recorded.firstIndex(of: .button("left", true))
        #expect(downIndex != nil && recorded.last == .button("left", false))
        if let downIndex {
            // 直触：按下前先定位到三指最初的质心 (180, 100)
            #expect(downIndex >= 1 && recorded[downIndex - 1] == .move(0.45, 0.5))
        }
    }

    // MARK: - 外接键盘

    @Test("HID 键位到 Set-1 扫描码的映射与屏幕按键使用的编码一致，左右修饰键归并")
    func hardwareKeyMapMatchesSoftKeyScancodes() throws {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for (offset, letter) in letters.enumerated() {
            let usage = try #require(UIKeyboardHIDUsage(rawValue: UIKeyboardHIDUsage.keyboardA.rawValue + offset))
            #expect(RemoteHardwareKeyMap.scancode(for: usage) == RemoteKeys.strokes(for: String(letter))?.first?.key)
        }
        let digits = Array("123456789")
        for (offset, digit) in digits.enumerated() {
            let usage = try #require(UIKeyboardHIDUsage(rawValue: UIKeyboardHIDUsage.keyboard1.rawValue + offset))
            #expect(RemoteHardwareKeyMap.scancode(for: usage) == RemoteKeys.strokes(for: String(digit))?.first?.key)
        }
        let symbols: [(UIKeyboardHIDUsage, String)] = [
            (.keyboard0, "0"), (.keyboardHyphen, "-"), (.keyboardEqualSign, "="), (.keyboardOpenBracket, "["),
            (.keyboardCloseBracket, "]"), (.keyboardBackslash, "\\"), (.keyboardSemicolon, ";"), (.keyboardQuote, "'"),
            (.keyboardGraveAccentAndTilde, "`"), (.keyboardComma, ","), (.keyboardPeriod, "."), (.keyboardSlash, "/"),
            (.keyboardSpacebar, " "), (.keyboardTab, "\t"),
        ]
        for (usage, text) in symbols {
            #expect(RemoteHardwareKeyMap.scancode(for: usage) == RemoteKeys.strokes(for: text)?.first?.key, "\(text)")
        }
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardLeftArrow) == RemoteScancode.left)
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardF11) == RemoteScancode.function(11))
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardLeftGUI) == RemoteScancode.meta)
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardRightGUI) == RemoteScancode.meta)
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardRightShift) == RemoteScancode.shift)
        #expect(RemoteHardwareKeyMap.isModifier(.keyboardRightAlt) && !RemoteHardwareKeyMap.isModifier(.keyboardA))
        #expect(RemoteHardwareKeyMap.scancode(for: .keyboardLANG1) == nil)
    }

    @Test("物理按键按下 / 抬起原样直通：重复按下去重，左右同名修饰键都抬起才释放，观看模式立即全部抬起")
    func hardwareKeysPassThroughPressAndRelease() {
        let (view, _, events) = makeView()

        #expect(view.hardwareKeyDown(usage: .keyboardA))
        #expect(view.hardwareKeyDown(usage: .keyboardA))
        #expect(view.hardwareKeyUp(usage: .keyboardA))
        #expect(!view.hardwareKeyUp(usage: .keyboardA))
        #expect(events() == [.key(0x1e, true), .key(0x1e, false)])

        #expect(view.hardwareKeyDown(usage: .keyboardLeftShift))
        #expect(view.hardwareKeyDown(usage: .keyboardRightShift))
        #expect(view.hardwareKeyUp(usage: .keyboardLeftShift))
        #expect(Array(events().suffix(2)) == [.key(0x2a, true), .key(0x2a, true)])
        #expect(view.hardwareKeyUp(usage: .keyboardRightShift))
        #expect(events().last == .key(0x2a, false))

        // 映射表之外的键位交回系统处理
        #expect(!view.hardwareKeyDown(usage: .keyboardLANG1))

        // 切入观看模式：仍按住的键全部抬起
        #expect(view.hardwareKeyDown(usage: .keyboardLeftGUI))
        #expect(view.hardwareKeyDown(usage: .keyboardTab))
        view.watchOnly = true
        let released = Set(events().suffix(2))
        #expect(released == [.key(RemoteScancode.meta, false), .key(RemoteScancode.tab, false)])
    }

    @Test("⌃⌥⌘C 留给本机切换工具条显隐，不把 C 转发给远端")
    func controlOptionCommandCTogglesControlsLocally() {
        let (view, _, events) = makeView()
        #expect(view.hardwareKeyDown(usage: .keyboardC, modifiers: [.control, .alternate, .command]))
        #expect(events() == [.toggleControls])
        #expect(!view.hardwareKeyUp(usage: .keyboardC))
        // 仅 ⌘C 仍正常转发
        #expect(view.hardwareKeyDown(usage: .keyboardC, modifiers: [.command]))
        #expect(events().last == .key(0x2e, true))
        view.releaseHardwareKeys()
    }

    // MARK: - 适配本机屏幕的虚拟显示器

    @Test("适配本机屏幕的虚拟显示器与会话画面同比例，短边不小于 640，宽高为偶数")
    func fittedVirtualDisplayMatchesViewportAspect() throws {
        let viewports: [CGSize] = [
            CGSize(width: 750, height: 381),    // iPhone 横屏安全区
            CGSize(width: 402, height: 778),    // iPhone 竖屏安全区
            CGSize(width: 1210, height: 814),   // iPad 11 英寸横屏
            CGSize(width: 1376, height: 1012),  // iPad 13 英寸横屏
        ]
        for viewport in viewports {
            let fit = try #require(RCLayout.fittedVirtualDisplaySize(viewport: viewport))
            #expect(fit.width % 2 == 0 && fit.height % 2 == 0)
            #expect(min(fit.width, fit.height) >= 640)
            #expect(max(fit.width, fit.height) <= 2560)
            let aspectError = abs(Double(fit.width) / Double(fit.height) - viewport.width / viewport.height)
            #expect(aspectError < 0.01, "\(viewport) → \(fit)")
        }
        // iPad 已足够大：直接采用画面点数，被控端按 HiDPI 2x 输出即为屏幕原生像素
        let pad = try #require(RCLayout.fittedVirtualDisplaySize(viewport: CGSize(width: 1210, height: 814)))
        #expect(pad.width == 1210 && pad.height == 814)
        // 超宽视口：长边收回到上限
        let wide = try #require(RCLayout.fittedVirtualDisplaySize(viewport: CGSize(width: 3000, height: 400)))
        #expect(wide.width == 2560)
        // 尚未完成布局
        #expect(RCLayout.fittedVirtualDisplaySize(viewport: .zero) == nil)
    }

    // MARK: - 远端目录排序

    @Test("远端目录条目：文件夹在前，同类按自然数字顺序排列")
    func remoteEntriesUseBrowsingOrder() {
        let entries = [
            ToolService.RemoteFileEntry(name: "file10.txt", isDir: false, size: 1),
            ToolService.RemoteFileEntry(name: "Zeta", isDir: true, size: 0),
            ToolService.RemoteFileEntry(name: "file2.txt", isDir: false, size: 1),
            ToolService.RemoteFileEntry(name: "alpha", isDir: true, size: 0),
        ]
        let sorted = entries.sorted(by: ToolService.RemoteFileEntry.browsingOrder).map(\.name)
        #expect(sorted == ["alpha", "Zeta", "file2.txt", "file10.txt"])
    }
}
