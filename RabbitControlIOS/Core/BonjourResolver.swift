import Darwin
import dnssd
import Foundation
import Network

nonisolated struct BonjourPeer: Encodable, Equatable {
    let instanceID: UInt64
    let name: String
    let deviceID: String?
    let requiresPassword: Bool
    var addrs: [String] = []

    enum CodingKeys: String, CodingKey {
        case instanceID = "instance_id"
        case name, addrs
        case deviceID = "device_id"
        case requiresPassword = "requires_password"
    }

    init?(txt: NWTXTRecord, excluding ownID: UInt64) {
        func value(_ key: String) -> String? {
            switch txt.getEntry(for: key) {
            case .string(let string): return string
            case .data(let data): return String(data: data, encoding: .utf8)
            default: return nil
            }
        }
        guard value("v") == "1", let hex = value("iid"), hex.utf8.count == 16,
              hex.allSatisfy(\.isHexDigit), let id = UInt64(hex, radix: 16),
              id != 0, id != ownID else { return nil }
        instanceID = id
        name = value("n") ?? ""
        if let did = value("did"), CoreClient.isValidDeviceID(did) {
            deviceID = did
        } else {
            deviceID = nil
        }
        requiresPassword = value("pw") == "1"
    }
}

/// 同一服务可能从多个接口出现，每条 SRV/地址查询沿用发现它的接口。
nonisolated struct BonjourServiceKey: Hashable {
    let name: String
    let type: String
    let domain: String
    let interfaceIndex: UInt32
}

/// DNS-SD 在主队列交付回调并在同一队列取消。发现服务持有 resolver，直到两个查询都已取消。
@MainActor
final class BonjourResolver {
    let key: BonjourServiceKey
    var peer: BonjourPeer
    private(set) var addresses: Set<String> = []
    private let changed: (BonjourResolver) -> Void
    private var resolveRef: DNSServiceRef?
    private var addressRef: DNSServiceRef?
    private var hostname: String?
    private var port: UInt16 = 0
    private var retry: Task<Void, Never>?

    init(key: BonjourServiceKey, peer: BonjourPeer, changed: @escaping (BonjourResolver) -> Void) {
        self.key = key
        self.peer = peer
        self.changed = changed
    }

    func start() {
        let error = DNSServiceResolve(
            &resolveRef, 0, key.interfaceIndex, key.name, key.type, key.domain,
            { _, _, index, error, _, host, port, _, _, context in
                guard let context else { return }
                let resolver = Unmanaged<BonjourResolver>.fromOpaque(context).takeUnretainedValue()
                let name = error == 0 ? host.map { String(cString: $0) } : nil
                MainActor.assumeIsolated {
                    resolver.resolveAddresses(host: name, port: UInt16(bigEndian: port), index: index)
                }
            }, Unmanaged.passUnretained(self).toOpaque()
        )
        if error != 0 || !schedule(resolveRef) { retryResolution() }
    }

    private func resolveAddresses(host: String?, port: UInt16, index: UInt32) {
        guard let host, port != 0 else { retryResolution(); return }
        guard host != hostname || port != self.port || addressRef == nil else { return }
        cancelAddresses()
        hostname = host
        self.port = port
        let families = DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6)
        let error = DNSServiceGetAddrInfo(
            &addressRef, 0, index, families, host,
            { _, flags, _, error, _, address, _, context in
                guard let context else { return }
                let resolver = Unmanaged<BonjourResolver>.fromOpaque(context).takeUnretainedValue()
                let ip = error == 0 ? address.flatMap(BonjourResolver.numericHost) : nil
                MainActor.assumeIsolated {
                    // 双栈查询可能只缺少其中一族的记录，另一族仍可用。
                    if error == kDNSServiceErr_NoSuchRecord { return }
                    guard error == 0 else { resolver.retryResolution(); return }
                    if let ip { resolver.update(ip: ip, added: flags & UInt32(kDNSServiceFlagsAdd) != 0) }
                }
            }, Unmanaged.passUnretained(self).toOpaque()
        )
        if error != 0 || !schedule(addressRef) { retryResolution() }
    }

    private func schedule(_ ref: DNSServiceRef?) -> Bool {
        guard let ref else { return false }
        return DNSServiceSetDispatchQueue(ref, .main) == 0
    }

    private nonisolated static func numericHost(_ address: UnsafePointer<sockaddr>) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        let host = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return address.pointee.sa_family == AF_INET6 ? "[\(host)]" : host
    }

    private func update(ip: String, added: Bool) {
        let address = "\(ip):\(port)"
        let didChange = added ? addresses.insert(address).inserted : addresses.remove(address) != nil
        if didChange { changed(self) }
    }

    private func cancelAddresses() {
        if let addressRef { DNSServiceRefDeallocate(addressRef) }
        addressRef = nil
        hostname = nil
        if !addresses.isEmpty {
            addresses.removeAll()
            changed(self)
        }
    }

    func cancel() {
        retry?.cancel()
        retry = nil
        if let resolveRef { DNSServiceRefDeallocate(resolveRef) }
        resolveRef = nil
        cancelAddresses()
    }

    private func retryResolution() {
        cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }
}
