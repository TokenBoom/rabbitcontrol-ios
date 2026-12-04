import Foundation
import Network
import RabbitControlCore
import Testing
@testable import RabbitControlIOS

struct BonjourDiscoveryTests {
    @Test("Bonjour TXT 校验版本、实例 ID 与可选九位设备码")
    func decodePeer() throws {
        let txt = NWTXTRecord(["V": "1", "IID": "fedcba9876543210", "n": "书房 Mac",
                               "did": "812345678", "pw": "1"])
        let peer = try #require(BonjourPeer(txt: txt, excluding: 42))
        #expect(peer.instanceID == 0xfedcba9876543210)
        #expect(peer.name == "书房 Mac")
        #expect(peer.deviceID == "812345678")
        #expect(peer.requiresPassword)
        #expect(BonjourPeer(txt: txt, excluding: peer.instanceID) == nil)
        for (key, value) in [("v", "2"), ("iid", "0000000000000000"), ("iid", "+000000000000001")] {
            var invalid = txt
            invalid.setEntry(.string(value), for: key)
            #expect(BonjourPeer(txt: invalid, excluding: 42) == nil)
        }
        var anonymous = txt
        for invalidID in ["012345678", "１２３４５６７８９"] {
            anonymous.setEntry(.string(invalidID), for: "did")
            #expect(try #require(BonjourPeer(txt: anonymous, excluding: 42)).deviceID == nil)
        }
    }

    @Test("正式内核按设备码合并双栈地址，并在更新和下线后撤回旧地址")
    @MainActor
    func externalPeerLifecycle() throws {
        let deviceID = "807059832"
        let txt = NWTXTRecord(["v": "1", "iid": "fedcba9876543210", "did": deviceID, "pw": "1"])
        var peer = try #require(BonjourPeer(txt: txt, excluding: 42))
        func candidates() throws -> [String] {
            let raw = try #require(CoreClient.withRustString(rc_lan_lookup_addrs_json("807 059 832")))
            return try JSONDecoder().decode([String].self, from: Data(raw.utf8))
        }
        peer.addrs = ["[fd00::2]:9901", "192.168.4.2:9901", "[::ffff:192.168.4.2]:9901", "127.0.0.1:9901"]
        let alreadyRunning = CoreClient.upsertLANPeer(peer)
        if !alreadyRunning {
            try #require(CoreClient.startLANDiscovery(instanceID: 42, deviceName: "iOS test"))
        }
        defer {
            CoreClient.removeLANPeer(instanceID: peer.instanceID)
            if !alreadyRunning { CoreClient.stopLANDiscovery() }
        }
        try #require(CoreClient.upsertLANPeer(peer))
        #expect(try candidates() == ["192.168.4.2:9901", "[fd00::2]:9901"])
        let row = try #require(CoreClient.lanPeers().first { $0.instanceID == peer.instanceID })
        #expect(row.deviceID == deviceID && row.requiresPassword)
        peer.addrs = ["192.168.5.2:5001"]
        #expect(CoreClient.upsertLANPeer(peer))
        #expect(try candidates() == peer.addrs)
        CoreClient.removeLANPeer(instanceID: peer.instanceID)
        #expect(try candidates().isEmpty)
    }
}
