import Foundation

extension SessionService {
    nonisolated struct NetworkDiagnostics: Equatable, Sendable {
        nonisolated struct Stage: Equatable, Sendable {
            let stage: String
            let outcome: String
            let elapsedMs: Int?
            let detail: String?
        }

        nonisolated struct DirectSummary: Equatable, Sendable {
            let text: String
            let detail: String?
        }

        let selfNatType: String
        let selfNatPortDelta: Int?
        let selfNatFiltering: String?
        let peerNatType: String
        let peerNatPortDelta: Int?
        let peerNatFiltering: String?
        let activeTransport: String?
        let stages: [Stage]
        let directFailReasons: [String]

        static func decode(from dict: [String: Any]) -> NetworkDiagnostics {
            func text(_ value: Any?) -> String? {
                guard let raw = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { return nil }
                return raw
            }
            let stages = (dict["stages"] as? [[String: Any]] ?? []).compactMap { entry -> Stage? in
                guard let stage = text(entry["stage"]) else { return nil }
                return Stage(
                    stage: stage,
                    outcome: text(entry["outcome"])?.lowercased() ?? "",
                    elapsedMs: (entry["elapsed_ms"] as? NSNumber)?.intValue,
                    detail: text(entry["detail"])
                )
            }
            return NetworkDiagnostics(
                selfNatType: text(dict["self_nat_type"]) ?? "",
                selfNatPortDelta: (dict["self_nat_port_delta"] as? NSNumber)?.intValue,
                selfNatFiltering: text(dict["self_nat_filtering"]),
                peerNatType: text(dict["peer_nat_type"]) ?? "",
                peerNatPortDelta: (dict["peer_nat_port_delta"] as? NSNumber)?.intValue,
                peerNatFiltering: text(dict["peer_nat_filtering"]),
                activeTransport: text(dict["active_transport"]),
                stages: stages,
                directFailReasons: (dict["direct_fail_reasons"] as? [Any] ?? []).compactMap { text($0) }
            )
        }

        var selfNatSummary: String? {
            Self.natSummary(type: selfNatType, portDelta: selfNatPortDelta, filtering: selfNatFiltering)
        }

        var peerNatSummary: String? {
            Self.natSummary(type: peerNatType, portDelta: peerNatPortDelta, filtering: peerNatFiltering)
        }

        var directSummary: DirectSummary? {
            let transport = activeTransport?.lowercased() ?? ""
            let isDirect = transport.contains("lan") || transport.contains("p2p")
            let lastCompleted = stages.last { !$0.outcome.isEmpty && $0.outcome != "in_progress" }
            if !directFailReasons.isEmpty, !isDirect || lastCompleted?.outcome == "failed" {
                return reasonsSummary
            }
            let chosen = stages.last { $0.outcome == "ok" && $0.stage.lowercased() != "signal" }
                ?? stages.last { $0.outcome == "ok" }
            guard let chosen else {
                return directFailReasons.isEmpty ? nil : reasonsSummary
            }
            let chain = stages.map { stage in
                let entry = Self.stageEntry(stage)
                switch stage.outcome {
                case "failed": return "\(entry)(失败)"
                case "skipped": return "\(entry)(跳过)"
                default: return entry
                }
            }.joined(separator: " → ")
            let text = Self.stageEntry(chosen)
            return DirectSummary(text: text, detail: chain == text ? nil : chain)
        }

        private var reasonsSummary: DirectSummary? {
            guard let first = directFailReasons.first else { return nil }
            let text = directFailReasons.count == 1
                ? Self.truncated(first, maxCharacters: 32)
                : "\(Self.truncated(first, maxCharacters: 22)) 等\(directFailReasons.count)项"
            let full = directFailReasons.joined(separator: "；")
            return DirectSummary(text: text, detail: full == text ? nil : full)
        }

        private static let natTypeLabels: [String: String] = [
            "public": "公网直连",
            "cone_verified": "已验证锥形",
            "cone_unverified": "未验证锥形",
            "cone": "未验证锥形",
            "adm_seq": "地址相关顺序对称",
            "adm_random": "地址相关随机对称",
            "apdm_seq": "顺序对称",
            "symmetric_seq": "顺序对称",
            "apdm_random": "随机对称",
            "symmetric_random": "随机对称",
            "udp_blocked": "UDP 受阻",
            "unknown": "未知",
        ]

        private static let natFilteringLabels: [String: String] = [
            "endpoint_independent": "过滤: 端点独立",
            "port_independent": "过滤: 非端口受限",
            "address_port_dependent": "过滤: 端口受限",
        ]

        private static let stageLabels: [String: String] = [
            "lan": "LAN",
            "udp_p2p": "UDP P2P",
            "tcp_p2p": "TCP P2P",
            "relay": "中继",
            "reprobe": "复探",
            "signal": "信令",
        ]

        private static let sequentialSymmetricTypes: Set<String> = ["adm_seq", "apdm_seq", "symmetric_seq"]

        static func natSummary(type: String?, portDelta: Int?, filtering: String?) -> String? {
            let typeKey = type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let filterKey = filtering?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let filterLabel = natFilteringLabels[filterKey]
            guard !typeKey.isEmpty else {
                return filterLabel.map { "未知 · \($0)" }
            }
            var base = natTypeLabels[typeKey] ?? "未知"
            if sequentialSymmetricTypes.contains(typeKey), let portDelta {
                base += portDelta >= 0 ? " Δ+\(portDelta)" : " Δ\(portDelta)"
            }
            return filterLabel.map { "\(base) · \($0)" } ?? base
        }

        private static func stageEntry(_ stage: Stage) -> String {
            let label = stageLabels[stage.stage.lowercased()] ?? stage.stage
            guard let elapsedMs = stage.elapsedMs else { return label }
            return "\(label) \(max(0, elapsedMs))ms"
        }

        private static func truncated(_ text: String, maxCharacters: Int) -> String {
            guard text.count > maxCharacters else { return text }
            return String(text.prefix(max(1, maxCharacters - 1))) + "…"
        }
    }
}
