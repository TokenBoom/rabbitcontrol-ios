import Foundation
import Testing
@testable import RabbitControlIOS

struct NetworkDiagnosticsTests {
    private var directPayload: [String: Any] {
        [
            "self_nat_type": "apdm_seq",
            "self_nat_port_delta": 2,
            "self_nat_filtering": "address_port_dependent",
            "peer_nat_type": "cone_verified",
            "peer_nat_filtering": "endpoint_independent",
            "active_transport": "UDP P2P",
            "stages": [
                ["stage": "signal", "outcome": "ok", "elapsed_ms": 120],
                ["stage": "lan", "outcome": "skipped", "elapsed_ms": 0],
                ["stage": "udp_p2p", "outcome": "ok", "elapsed_ms": 180, "detail": "punch"],
            ],
        ]
    }

    @Test("core v0.2.58 NetworkDiagnostics 解析本端/对端 NAT 步长与过滤，直连成功展示最近阶段耗时链")
    func directPathSummary() throws {
        let diag = SessionService.NetworkDiagnostics.decode(from: directPayload)
        #expect(diag.selfNatPortDelta == 2)
        #expect(diag.stages.count == 3)
        #expect(diag.stages[2].detail == "punch")
        #expect(diag.selfNatSummary == "顺序对称 Δ+2 · 过滤: 端口受限")
        #expect(diag.peerNatSummary == "已验证锥形 · 过滤: 端点独立")
        let direct = try #require(diag.directSummary)
        #expect(direct.text == "UDP P2P 180ms")
        #expect(direct.detail == "信令 120ms → LAN 0ms(跳过) → UDP P2P 180ms")
    }

    @Test("中继回退时优先展示脱敏直连失败原因，多条原因合并计数并保留完整明细")
    func relayFallbackShowsFailReasons() throws {
        let diag = SessionService.NetworkDiagnostics.decode(from: [
            "self_nat_type": "apdm_random",
            "peer_nat_type": "apdm_random",
            "active_transport": "TCP Relay",
            "stages": [
                ["stage": "signal", "outcome": "ok", "elapsed_ms": 90],
                ["stage": "udp_p2p", "outcome": "failed", "elapsed_ms": 350],
                ["stage": "relay", "outcome": "ok", "elapsed_ms": 410],
            ],
            "direct_fail_reasons": ["双端随机对称 NAT，受限直探未命中", " ", "UDP 打洞超时"],
        ])
        #expect(diag.directFailReasons.count == 2)
        #expect(diag.selfNatSummary == "随机对称")
        let direct = try #require(diag.directSummary)
        #expect(direct.text == "双端随机对称 NAT，受限直探未命中 等2项")
        #expect(direct.detail == "双端随机对称 NAT，受限直探未命中；UDP 打洞超时")
    }

    @Test("直连通道最近一次复探失败时展示失败原因，超长原因按字符截断")
    func failedReprobeOnDirectPathShowsReason() throws {
        let longReason = String(repeating: "长", count: 40)
        let diag = SessionService.NetworkDiagnostics.decode(from: [
            "self_nat_type": "cone_unverified",
            "peer_nat_type": "unknown",
            "active_transport": "UDP P2P",
            "stages": [
                ["stage": "udp_p2p", "outcome": "ok", "elapsed_ms": 200],
                ["stage": "reprobe", "outcome": "failed", "elapsed_ms": 700],
            ],
            "direct_fail_reasons": [longReason],
        ])
        #expect(diag.peerNatSummary == "未知")
        let direct = try #require(diag.directSummary)
        #expect(direct.text == String(repeating: "长", count: 31) + "…")
        #expect(direct.detail == longReason)
    }

    @Test("NAT 摘要兼容旧端别名、负步长与未知取值，空诊断不展示任何行")
    func natSummaryEdgeCases() {
        typealias Diag = SessionService.NetworkDiagnostics
        #expect(Diag.natSummary(type: "symmetric_seq", portDelta: -1, filtering: nil) == "顺序对称 Δ-1")
        #expect(Diag.natSummary(type: "cone_verified", portDelta: 0, filtering: "unknown") == "已验证锥形")
        #expect(Diag.natSummary(type: "future_type", portDelta: nil, filtering: "port_independent") == "未知 · 过滤: 非端口受限")
        #expect(Diag.natSummary(type: "", portDelta: nil, filtering: "endpoint_independent") == "未知 · 过滤: 端点独立")
        #expect(Diag.natSummary(type: nil, portDelta: nil, filtering: nil) == nil)

        let empty = Diag.decode(from: [:])
        #expect(empty.selfNatSummary == nil)
        #expect(empty.peerNatSummary == nil)
        #expect(empty.directSummary == nil)
    }

    @Test("network_diagnostics 独立缓存不覆盖生命周期状态，重连与关闭会话时清空")
    @MainActor
    func sessionCachesAndClearsDiagnostics() {
        let session = SessionService.shared
        defer { session.close() }

        session.applyUpdate(["kind": "connecting", "data": ["phase": "connecting"]])
        session.applyUpdate(["kind": "network_diagnostics", "data": directPayload])
        #expect(session.state == .connecting(phase: "connecting"))
        #expect(session.networkDiagnostics?.peerNatType == "cone_verified")

        session.applyUpdate([
            "kind": "reconnecting",
            "data": ["attempt": 1, "max_attempts": 8, "reason": "网络切换"],
        ])
        #expect(session.networkDiagnostics == nil)

        session.applyUpdate(["kind": "network_diagnostics", "data": directPayload])
        #expect(session.networkDiagnostics != nil)
        session.close()
        #expect(session.networkDiagnostics == nil)
    }
}
