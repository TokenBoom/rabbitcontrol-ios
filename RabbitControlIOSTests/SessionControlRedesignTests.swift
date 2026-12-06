import CoreGraphics
import SwiftUI
import Testing
import UIKit
@testable import RabbitControlIOS

struct SessionControlRedesignTests {
    @Test("控制中心呈现形态：iPad 宽屏并排检查器、iPhone 横屏右侧抽屉、竖屏与窄分屏底部面板")
    func controlPresentationBreakpoints() {
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .regular, verticalSizeClass: .regular,
            viewportSize: CGSize(width: 1194, height: 834)
        ) == .inspector)
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .regular, verticalSizeClass: .compact,
            viewportSize: CGSize(width: 956, height: 440)
        ) == .drawer)
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .compact, verticalSizeClass: .compact,
            viewportSize: CGSize(width: 667, height: 375)
        ) == .drawer)
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .compact, verticalSizeClass: .regular,
            viewportSize: CGSize(width: 393, height: 852)
        ) == .sheet)
        // iPad 1/3 窄分屏回退底部面板
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .compact, verticalSizeClass: .regular,
            viewportSize: CGSize(width: 375, height: 1024)
        ) == .sheet)
        // 视口尚未测得或过窄时不使用抽屉
        #expect(RCLayout.sessionControlPresentation(
            horizontalSizeClass: .compact, verticalSizeClass: .compact,
            viewportSize: .zero
        ) == .sheet)
    }

    @Test("横屏抽屉宽度约占 44% 并限定在 320–420pt")
    func drawerWidthClamps() {
        #expect(RCLayout.sessionDrawerWidth(viewportWidth: 852) == 375)
        #expect(RCLayout.sessionDrawerWidth(viewportWidth: 667) == 320)
        #expect(RCLayout.sessionDrawerWidth(viewportWidth: 1366) == 420)
    }

    @Test("工具条横滑逐格切换停靠位，到达边缘保持不变")
    func toolbarDockShifts() {
        #expect(SessionToolbarDock.trailing.shifted(by: -1) == .center)
        #expect(SessionToolbarDock.center.shifted(by: -1) == .leading)
        #expect(SessionToolbarDock.leading.shifted(by: -1) == .leading)
        #expect(SessionToolbarDock.leading.shifted(by: 1) == .center)
        #expect(SessionToolbarDock.trailing.shifted(by: 1) == .trailing)
        #expect(SessionToolbarDock.center.shifted(by: 0) == .center)
    }

    @Test("工具条停靠位迁移：沿用旧版显式的左侧停靠开关，新用户默认居中")
    func toolbarDockMigratesLegacyPreference() {
        #expect(InteractionPrefs.resolvedToolbarDock(stored: "leading", legacyLeading: false) == .leading)
        #expect(InteractionPrefs.resolvedToolbarDock(stored: nil, legacyLeading: true) == .leading)
        #expect(InteractionPrefs.resolvedToolbarDock(stored: nil, legacyLeading: false) == .trailing)
        #expect(InteractionPrefs.resolvedToolbarDock(stored: nil, legacyLeading: nil) == .center)
        #expect(InteractionPrefs.resolvedToolbarDock(stored: "bogus", legacyLeading: true) == .leading)
    }

    @Test("F1–F12 扫描码与键盘扩展条分页按键")
    func functionKeysAndPages() {
        #expect(RemoteScancode.function(1) == 0x3b)
        #expect(RemoteScancode.function(5) == 0x3f)
        #expect(RemoteScancode.function(10) == 0x44)
        #expect(RemoteScancode.function(11) == 0x57)
        #expect(RemoteScancode.function(12) == 0x58)
        #expect(RemoteScancode.function(0) == nil)
        #expect(RemoteScancode.function(13) == nil)

        #expect(RemoteKeyCap.function.map(\.title) == (1...12).map { "F\($0)" })
        #expect(RemoteKeyCap.keys(for: .shortcuts).isEmpty)
        #expect(RemoteKeyCap.keys(for: .basic).first(where: { $0.scancode == RemoteScancode.backspace })?.repeats == true)
        #expect(RemoteKeyCap.keys(for: .navigation).filter(\.repeats).count == 6)
        #expect(Set(RemoteKeyCap.basic.map(\.scancode)).count == RemoteKeyCap.basic.count)
    }

    @Test("修饰键与组合键按被控端键位体系适配")
    func modifiersAndShortcutsFollowHostPlatform() {
        #expect(RemoteModifierKey.ordered(prefersPC: false).first?.scancode == RemoteScancode.meta)
        #expect(RemoteModifierKey.ordered(prefersPC: true).first?.scancode == RemoteScancode.control)

        let mac = RemoteShortcut.all(prefersPC: false)
        let pc = RemoteShortcut.all(prefersPC: true)
        #expect(RemoteShortcut.quick(prefersPC: false).count == RemoteShortcut.quickCount)
        #expect(RemoteShortcut.quick(prefersPC: true).count == RemoteShortcut.quickCount)
        #expect(Set(mac.map(\.id)).count == mac.count)
        #expect(Set(pc.map(\.id)).count == pc.count)

        let copy = mac.first
        #expect(copy?.keys == "⌘C")
        #expect(copy?.modifiers == [RemoteScancode.meta])
        let sas = pc.first { $0.keys == "Ctrl+Alt+Del" }
        #expect(sas?.key == RemoteScancode.delete)
        #expect(sas?.modifiers == [RemoteScancode.control, RemoteScancode.alt])
        #expect(pc.allSatisfy { !$0.keys.contains("⌘") })
    }

    @Test("分屏滚动条按自然滚动方向换算滚轮刻度并保留余量")
    func scrollStripWheelSteps() {
        let natural = SessionScrollStrip.wheelSteps(accumulated: 40, naturalScroll: true)
        #expect(natural.steps == 2)
        #expect(natural.remainder == 4)
        let upward = SessionScrollStrip.wheelSteps(accumulated: -40, naturalScroll: true)
        #expect(upward.steps == -2)
        #expect(upward.remainder == -4)
        #expect(SessionScrollStrip.wheelSteps(accumulated: 40, naturalScroll: false).steps == -2)
        let idle = SessionScrollStrip.wheelSteps(accumulated: 10, naturalScroll: true)
        #expect(idle.steps == 0)
        #expect(idle.remainder == 10)
    }

    @Test("悬浮鼠标条上下偏移按舞台高度钳制，避让工具条与键盘条")
    func mousePaletteOffsetClamps() {
        #expect(FloatingMousePalette.clampedOffset(500, availableHeight: 900) == 268)
        #expect(FloatingMousePalette.clampedOffset(-500, availableHeight: 900) == -268)
        #expect(FloatingMousePalette.clampedOffset(40, availableHeight: 900) == 40)
        #expect(FloatingMousePalette.clampedOffset(80, availableHeight: 300) == 0)
    }

    @Test("控制中心路由与检查器标签映射")
    func controlRoutesMapToInspectorTabs() {
        #expect(SessionControlRoute(quickTool: .files) == .files)
        #expect(SessionControlRoute(quickTool: .terminal) == .terminal)
        #expect(SessionControlRoute(quickTool: .portMapping) == .portMapping)
        #expect(SessionControlRoute(quickTool: .hub) == nil)
        #expect(SessionControlRoute(quickTool: nil) == nil)
        #expect(SessionControlRoute.keyboard.isTool)
        #expect(!SessionControlRoute.quality.isTool)

        #expect(SessionInspectorPanel.InspectorTab(route: .terminal) == .terminal)
        #expect(SessionInspectorPanel.InspectorTab(route: .keyboard) == .keyboard)
        #expect(SessionInspectorPanel.InspectorTab(route: .quality) == .hub)
        #expect(SessionInspectorPanel.InspectorTab(route: nil) == .hub)
    }

    @Test("连接质量摘要与会话时长格式")
    func signalSnapshotAndElapsedText() {
        let good = SessionSignalSnapshot(hud: ["rtt_ms": NSNumber(value: 23.4), "loss_pct": NSNumber(value: 0)])
        #expect(good.latencyText == "23 ms")
        #expect(good.quality == .good)
        #expect(SessionSignalSnapshot(hud: ["rtt_ms": NSNumber(value: 150)]).quality == .poor)
        let unknown = SessionSignalSnapshot(hud: nil)
        #expect(unknown.latencyText == "—")
        #expect(unknown.quality == .unknown)

        let start = Date(timeIntervalSince1970: 0)
        #expect(SessionControlHub.elapsedText(from: start, to: start.addingTimeInterval(3725)) == "01:02:05")
        #expect(SessionControlHub.elapsedText(from: start, to: start.addingTimeInterval(-5)) == "00:00:00")
    }

    @Test("分辨率选项在当前模式不在预设中时置顶标注，视频流摘要包含分辨率帧率与编码")
    func resolutionOptionsAndStreamSummary() {
        let presets = [
            SessionService.DisplayConfig.Preset(width: 1920, height: 1080, label: "1920 × 1080"),
            SessionService.DisplayConfig.Preset(width: 1280, height: 720, label: "1280 × 720"),
        ]
        let matching = SessionService.DisplayConfig(width: 1920, height: 1080, fps: 60, maxFps: 120, presets: presets, codec: .hevc)
        #expect(matching.resolutionOptions == presets)
        #expect(matching.streamSummary == "1920 × 1080 · 60 fps · H.265")

        let custom = SessionService.DisplayConfig(width: 2560, height: 1600, fps: 30, maxFps: 60, presets: presets)
        #expect(custom.resolutionOptions.count == 3)
        #expect(custom.resolutionOptions.first?.label.contains("（当前）") == true)
        #expect(custom.matchesPreset(custom.resolutionOptions[0]))
        #expect(custom.streamSummary == "2560 × 1600 · 30 fps · H.264")
    }
}
