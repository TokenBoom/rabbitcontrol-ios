import Foundation
import Network

nonisolated enum NetworkAddress {
    static func normalizedHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
            let inner = String(trimmed.dropFirst().dropLast())
            if IPv6Address(inner) != nil {
                return inner
            }
        }
        return trimmed
    }

    static func hostPort(_ host: String, port: UInt16) -> String {
        let normalized = normalizedHost(host)
        return normalized.contains(":") ? "[\(normalized)]:\(port)" : "\(normalized):\(port)"
    }

    static func ipv6Prefix64(_ address: String) -> String? {
        guard address.contains(":"), let ip = IPv6Address(address) else { return nil }
        let bytes = [UInt8](ip.rawValue.prefix(8))
        guard bytes.count == 8 else { return nil }
        let groups = stride(from: 0, to: 8, by: 2).map { String(UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]), radix: 16) }
        return groups.joined(separator: ":") + "::/64"
    }
}
