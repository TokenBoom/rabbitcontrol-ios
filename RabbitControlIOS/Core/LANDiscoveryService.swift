import dnssd
import Foundation
import Network
import UIKit

@MainActor
@Observable
final class LANDiscoveryService {
    static let shared = LANDiscoveryService()
    static let serviceType = "_rabbitcontrol._udp"

    private(set) var peers: [LANPeer] = []
    private(set) var localNetworkPermissionDenied = false
    private var browser: NWBrowser?
    private var resolvers: [BonjourServiceKey: BonjourResolver] = [:]
    private var retry: Task<Void, Never>?
    private var hasLAN = false
    private var isForeground = false
    private let instanceID: UInt64

    private init() {
        let key = "lan.instanceID"
        if let saved = UserDefaults.standard.object(forKey: key) as? UInt64, saved != 0 {
            instanceID = saved
        } else {
            instanceID = UInt64.random(in: 1...UInt64.max)
            UserDefaults.standard.set(instanceID, forKey: key)
        }
    }

    func directAddr(forDeviceID deviceID: String) -> String? {
        let compact = deviceID.replacingOccurrences(of: " ", with: "")
        return peers.first { $0.deviceID?.replacingOccurrences(of: " ", with: "") == compact }?.addr
    }

    func setForeground(_ active: Bool) {
        guard active != isForeground else { return }
        isForeground = active
        if active { start() } else { stop() }
    }

    func restartForNetworkChange(hasLAN: Bool) {
        self.hasLAN = hasLAN
        stop()
        start()
    }

    private func start() {
        guard hasLAN, isForeground, browser == nil,
              CoreClient.startLANDiscovery(instanceID: instanceID, deviceName: LocalDeviceName.current) else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: "local."), using: .udp)
        self.browser = browser
        // 浏览、解析、清表都在同一队列，旧浏览实例已排队的回调不能写入新子网。
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser, browser.state == .ready else { return }
                self.updateServices(results)
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready:
                    self.localNetworkPermissionDenied = false
                    self.updateServices(browser.browseResults)
                case .waiting(let error):
                    self.clearServices()
                    self.localNetworkPermissionDenied = error == .dns(Int32(kDNSServiceErr_PolicyDenied))
                case .failed(let error):
                    self.stop()
                    self.localNetworkPermissionDenied = error == .dns(Int32(kDNSServiceErr_PolicyDenied))
                    if !self.localNetworkPermissionDenied {
                        self.retry = Task { [weak self] in
                            try? await Task.sleep(for: .seconds(3))
                            if !Task.isCancelled { self?.start() }
                        }
                    }
                default: break
                }
            }
        }
        browser.start(queue: .main)
    }

    private func stop() {
        retry?.cancel()
        retry = nil
        browser?.cancel()
        browser = nil
        clearServices()
        CoreClient.stopLANDiscovery()
        localNetworkPermissionDenied = false
    }

    private func clearServices() {
        let old = resolvers
        resolvers.removeAll()
        for resolver in old.values { resolver.cancel() }
        CoreClient.clearLANPeers()
        peers = []
    }

    private func updateServices(_ results: Set<NWBrowser.Result>) {
        var found: [BonjourServiceKey: BonjourPeer] = [:]
        for result in results {
            guard case let .service(name, type, domain, interface) = result.endpoint,
                  case let .bonjour(txt) = result.metadata,
                  let peer = BonjourPeer(txt: txt, excluding: instanceID) else { continue }
            let indices = result.interfaces.isEmpty ? [interface?.index ?? 0] : result.interfaces.map(\.index)
            for index in indices {
                let key = BonjourServiceKey(name: name, type: type, domain: domain,
                                            interfaceIndex: UInt32(truncatingIfNeeded: index))
                found[key] = peer
            }
        }

        var changed = Set<UInt64>()
        for (key, resolver) in resolvers where found[key]?.instanceID != resolver.peer.instanceID {
            resolvers.removeValue(forKey: key)
            resolver.cancel()
            changed.insert(resolver.peer.instanceID)
        }
        for (key, peer) in found {
            if let existing = resolvers[key] {
                if existing.peer != peer {
                    existing.peer = peer
                    changed.insert(peer.instanceID)
                }
            } else if resolvers.count < 256 {
                let resolver = BonjourResolver(key: key, peer: peer) { [weak self] sender in
                    guard let self, self.resolvers[key] === sender else { return }
                    self.publish([sender.peer.instanceID])
                }
                resolvers[key] = resolver
                resolver.start()
            }
        }
        publish(changed)
    }

    private func publish(_ changed: Set<UInt64>) {
        guard !changed.isEmpty else { return }
        for id in changed {
            // 同一台 Mac 可从多个接口被发现。只有最后一个可用地址消失时才摘除节点。
            let active = resolvers.values.filter { $0.peer.instanceID == id && !$0.addresses.isEmpty }
            if var peer = active.first?.peer {
                peer.addrs = Set(active.flatMap(\.addresses)).sorted()
                if CoreClient.upsertLANPeer(peer) { continue }
            }
            CoreClient.removeLANPeer(instanceID: id)
        }
        peers = CoreClient.lanPeers()
    }
}
