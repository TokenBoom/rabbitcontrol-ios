import Foundation
import RabbitControlCore
import XCTest
@testable import RabbitControlIOS

nonisolated final class MobileBridgeContractTests: XCTestCase {
    // With an unregistered handle a recognized request must reach session lookup.
    // This catches mismatched release binaries even when the UI builds against older headers.
    func testSessionAndToolRequestsReachHandleLookup() throws {
        let noSession: UInt64 = .max
        let controls: [[String: Any]] = [
            ["type": "switch_display", "display_id": 1],
            ["type": "create_virtual_display", "width": 1280, "height": 720, "hidpi": true],
            ["type": "remove_virtual_display", "display_id": 2],
            ["type": "set_privacy_mode", "mode": "black"],
            ["type": "set_host_mute", "muted": false],
            ["type": "set_watch_only", "enabled": true],
            ["type": "trigger_remote_update", "release_json": "{}", "sha256sums": ""],
            ["type": "cancel_remote_update"],
        ]
        func result(_ payload: [String: Any], call: (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?) throws -> String? {
            let data = try JSONSerialization.data(withJSONObject: payload)
            let raw = try XCTUnwrap(String(decoding: data, as: UTF8.self).withCString(call))
            defer { rc_string_free(raw) }
            let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8)) as? [String: Any])
            return (envelope["ui_error"] as? [String: Any])?["code"] as? String
        }
        for command in controls {
            XCTAssertEqual(try result(["session_id": NSNumber(value: noSession), "command": command]) { rc_session_command($0) }, "session.not_found", String(describing: command["type"]))
        }
        let tools: [[String: Any]] = [
            ["op": "file_rename_remote", "path": "/fixture", "new_name": "renamed"],
            ["op": "file_delete_remote", "path": "/fixture"],
            ["op": "file_remove_transfer", "id": 1],
            ["op": "terminal_rename", "term_id": 1, "name": "fixture"],
            ["op": "terminal_unlock", "password": "fixture"],
        ]
        for request in tools {
            XCTAssertEqual(try result(request) { rc_tools_call(noSession, $0) }, "session.not_found", String(describing: request["op"]))
        }
    }
}
