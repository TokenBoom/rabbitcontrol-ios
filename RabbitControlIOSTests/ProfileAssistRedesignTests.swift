import Foundation
import Testing
@testable import RabbitControlIOS

struct ProfileAssistRedesignTests {
    private func isolatedHistory() -> (history: TargetHistory, defaults: UserDefaults, suite: String) {
        let suite = "rc.tests.history.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (TargetHistory(defaults: defaults), defaults, suite)
    }

    @Test("收藏置顶且与最近连接去重，删除与清空最近连接保留收藏")
    func historyOrderingRemovalAndClear() {
        let (history, defaults, suite) = isolatedHistory()
        defer { defaults.removePersistentDomain(forName: suite) }
        history.recordConnect("604928235")
        history.recordConnect(" 10.0.0.2:9901 ")
        history.recordConnect("192.168.1.10:9901")
        history.toggleFavorite("10.0.0.2:9901")
        #expect(history.ordered == ["10.0.0.2:9901", "192.168.1.10:9901", "604928235"])

        history.remove("192.168.1.10:9901")
        #expect(!history.ordered.contains("192.168.1.10:9901"))
        #expect(history.lastConnectedText("192.168.1.10:9901") == nil)

        history.clearRecent()
        #expect(history.recent.isEmpty)
        #expect(history.ordered == ["10.0.0.2:9901"])
        #expect(history.lastConnectedText("10.0.0.2:9901") != nil)
        #expect(history.lastConnectedText("604928235") == nil)

        let reloaded = TargetHistory(defaults: defaults)
        #expect(reloaded.ordered == ["10.0.0.2:9901"])
        #expect(reloaded.isFavorite("10.0.0.2:9901"))
    }

    @Test("连接记录条目识别账号设备、伙伴九位码与直连地址")
    func historyItemPresentation() {
        let device = AccountDevice(
            deviceID: "604928235",
            formattedID: "604 928 235",
            hostname: "studio",
            os: "Windows 11",
            alias: "工作站",
            allowRemoteAssist: true,
            disabled: false,
            online: true,
            inSession: false
        )
        let matched = AssistHistoryItem(raw: "604928235", devices: [device])
        #expect(matched.title == "工作站")
        #expect(matched.kindLabel == "604 928 235")
        #expect(matched.deviceOnline == true)
        #expect(matched.icon == .desktopPC)

        let partner = AssistHistoryItem(raw: "123456789", devices: [device])
        #expect(partner.title == "123 456 789")
        #expect(partner.kindLabel == "设备 ID")
        #expect(partner.deviceOnline == nil)
        #expect(partner.icon == .computer)

        let direct = AssistHistoryItem(raw: "192.168.1.10:9901", devices: [device])
        #expect(direct.formatted == "192.168.1.10:9901")
        #expect(direct.kindLabel == "IP 直连")
        #expect(direct.icon == .server)
    }

    @Test("「我的」各入口标题与无障碍标识唯一，并保留既有回归测试标识")
    func profileRoutesAreUnique() {
        let routes = ProfileRoute.allCases
        #expect(Set(routes.map(\.accessibilityID)).count == routes.count)
        #expect(Set(routes.map(\.title)).count == routes.count)
        #expect(ProfileRoute.display.accessibilityID == "profile.设置")
        #expect(ProfileRoute.servers.accessibilityID == "profile.服务器设置")
        #expect(ProfileRoute.password.accessibilityID == "profile.修改密码")
    }

    @Test("TargetHistory 归一化带空格九位码与大小写 IPv6，并清理历史脏数据重复项")
    func historyNormalizesAndDeduplicatesSpacedDigitsAndIPv6() {
        let suite = "rc.tests.history.norm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set([" 604 928 235 ", "604928235", "[2001:DB8::1]:9901", "   "], forKey: "assist.recent")
        defaults.set(["604 928 235", "604928235"], forKey: "assist.favorites")
        defaults.set(["604 928 235": 100.0, "604928235": 200.0], forKey: "assist.lastConnected")

        let history = TargetHistory(defaults: defaults)
        #expect(history.recent == ["604928235", "[2001:db8::1]:9901"])
        #expect(history.favorites == ["604928235"])
        #expect(history.lastConnectedText("604 928 235") != nil)

        history.toggleFavorite("[2001:DB8::1]:9901")
        #expect(history.isFavorite("[2001:db8::1]:9901"))
        history.removeRecent("604 928 235")
        #expect(!history.recent.contains("604928235"))
    }

    @Test("AssistTarget 拒绝带正号端口并接受合法 IPv4/IPv6")
    func assistTargetRejectsSignedPorts() {
        #expect(AssistTarget("127.0.0.1:+9901") == nil)
        #expect(!AssistTarget.isTypingProgress("127.0.0.1:+9901"))
        #expect(AssistTarget("127.0.0.1:9901") == .direct("127.0.0.1:9901"))
        #expect(AssistTarget("[::1]:9901") == .direct("[::1]:9901"))
    }
}
