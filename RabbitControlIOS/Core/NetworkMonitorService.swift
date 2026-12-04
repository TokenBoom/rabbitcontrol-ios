import Foundation
import Network
import RabbitControlCore

/// 系统网络路由/网卡/VPN 变更监听器（对齐 core v0.2.28+ / macOS `network_monitor`）。
///
/// 当前台发生 Wi-Fi ↔ 蜂窝切网、热点切换、VPN/Fake-IP TUN 启停或断网恢复时：
/// 1. 刷新系统网卡快照和 Bonjour 发现表，并向在途会话发送 `probe_now` 加速死链或切网感知；
/// 2. `online -> offline` 绝不触发信令重连或自动重连唤醒（防止对着无网路由空耗重试次数）；
/// 3. `offline -> online` 绕过冷却窗立即触发信令重连与自动重连唤醒；
/// 4. `online -> online`（网卡/IP/VPN 切换）按 3 秒冷却窗口合并防抖，抑制路由抖动风暴。
@Observable
final class NetworkMonitorService {
    static let shared = NetworkMonitorService()

    /// 切网路由抖动时的信令快重连 / 自动重连唤醒合并冷却窗口（3 秒，对齐核心端 `NETWORK_RECONNECT_COOLDOWN`）。
    nonisolated static let reconnectCooldownSec: TimeInterval = 3.0

    /// 纯决策函数：判断本次路由变更是否应触发信令重连与自动重连退避唤醒（便于确定性单测）。
    nonisolated static func shouldTriggerNetworkReconnect(
        hadConnectivity: Bool,
        hasConnectivity: Bool,
        lastTrigger: inout TimeInterval?,
        now: TimeInterval,
        cooldown: TimeInterval = reconnectCooldownSec
    ) -> Bool {
        guard hasConnectivity else { return false }
        if hadConnectivity, let prev = lastTrigger, (now - prev) < cooldown {
            return false
        }
        lastTrigger = now
        return true
    }

    private(set) var isConnected = true
    private(set) var interfaceKind = "unknown"
    /// 每次确认有效联网路径切换/恢复后递增，供 `SessionView` 唤醒重连退避。
    private(set) var networkEpoch: Int = 0

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.rabbitcontrol.network.monitor", qos: .utility)
    private var started = false
    private var lastSignature: String?
    private var lastSettledConnected: Bool?
    private var lastReconnectTriggerUptime: TimeInterval?
    private var debounceTask: Task<Void, Never>?

    private init() {}

    /// Apple 媒体桥接层按接口名称与索引补齐实时地址，并识别 VPN 和 Fake-IP TUN。
    private nonisolated static func updateInterfaceSnapshot(_ path: NWPath) {
        let interfaces = path.availableInterfaces.filter { $0.type != .loopback }
        if path.status == .satisfied && interfaces.isEmpty {
            rc_net_iface_clear_snapshot()
            return
        }
        let snapshot: [[String: Any]] = path.status == .satisfied ? interfaces.map { interface in
            var entry: [String: Any] = ["name": interface.name, "index": interface.index]
            switch interface.type {
            case .wifi, .wiredEthernet, .cellular: entry["kindHint"] = "physical"
            default: break
            }
            return entry
        } : []
        guard let data = try? JSONSerialization.data(withJSONObject: snapshot),
              String(decoding: data, as: UTF8.self).withCString({ rc_net_iface_set_snapshot_json($0) }) == 1 else {
            rc_net_iface_clear_snapshot()
            return
        }
    }

    func start() {
        guard !started, !AuthService.uiTestingMock else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            Self.updateInterfaceSnapshot(path)
            let satisfied = path.status == .satisfied
            let usesOther = path.usesInterfaceType(.other)
            let kind: String
            if path.usesInterfaceType(.wifi) {
                kind = "wifi"
            } else if path.usesInterfaceType(.wiredEthernet) {
                kind = "wired"
            } else if path.usesInterfaceType(.cellular) {
                kind = "cellular"
            } else if satisfied {
                kind = "other"
            } else {
                kind = "none"
            }
            let routeAddrs = RuntimeService.activeRouteInterfaceFingerprint().joined(separator: ",")
            let hasLANInterface = path.availableInterfaces.contains { $0.type == .wifi || $0.type == .wiredEthernet }
            let hasLAN = satisfied && (kind == "wifi" || kind == "wired" || hasLANInterface)
            let sig = "\(satisfied)|\(kind)|vpn=\(usesOther)|lan=\(hasLAN)|\(routeAddrs)"
            Task { @MainActor [weak self] in
                self?.handlePathUpdate(satisfied: satisfied, kind: kind, hasLAN: hasLAN, signature: sig)
            }
        }
        monitor.start(queue: monitorQueue)
    }

    private func handlePathUpdate(satisfied: Bool, kind: String, hasLAN: Bool, signature: String) {
        isConnected = satisfied
        interfaceKind = kind
        let previous = lastSignature
        guard previous != signature else { return }
        lastSignature = signature
        LANDiscoveryService.shared.restartForNetworkChange(hasLAN: hasLAN)
        if previous == nil {
            lastSettledConnected = satisfied
            return
        }

        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            // 留出 600ms 等待 DHCP / VPN TUN 路由表稳定后再重绑信令与探测链路
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            let hadConnectivity = self.lastSettledConnected ?? true
            self.lastSettledConnected = satisfied

            // 无论有网/断网均立即向活动会话发送快检探针，加速断网死链感知或切网探活
            SessionService.shared.probeNow()
            DebugLogStore.shared.recordClientEvent(
                "network_changed had_conn=\(hadConnectivity) has_conn=\(satisfied) kind=\(kind)"
            )

            let now = ProcessInfo.processInfo.systemUptime
            let shouldReconnect = Self.shouldTriggerNetworkReconnect(
                hadConnectivity: hadConnectivity,
                hasConnectivity: satisfied,
                lastTrigger: &self.lastReconnectTriggerUptime,
                now: now
            )
            guard shouldReconnect else { return }

            self.networkEpoch += 1
            RuntimeService.shared.handleNetworkChange()
            await AuthService.shared.refreshDevices()
        }
    }
}
