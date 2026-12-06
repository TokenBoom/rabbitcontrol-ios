import Foundation
import UIKit

/// 本机在账号设备列表、信令注册与局域网发现中使用的名称。
///
/// iOS 16 起未获得 `user-assigned-device-name` 授权时 `UIDevice.name` 只返回「iPhone」「iPad」，
/// 账号下的多台 iOS 设备会同名；默认名称追加基于 `identifierForVendor` 的稳定后缀，用户也可在设置中自定义。
enum LocalDeviceName {
    static let maxLength = 40
    static let defaultsKey = "prefs.localDeviceName"

    /// 实际上报的名称：优先用户自定义，否则使用默认名称。
    static var current: String {
        customName.isEmpty ? defaultName : customName
    }

    /// 用户自定义名称（空字符串表示使用默认名称）。
    static var customName: String {
        get { sanitize(UserDefaults.standard.string(forKey: defaultsKey) ?? "") }
        set {
            let clean = sanitize(newValue)
            if clean.isEmpty {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            } else {
                UserDefaults.standard.set(clean, forKey: defaultsKey)
            }
        }
    }

    static var defaultName: String {
        let device = UIDevice.current
        let systemName = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !systemName.isEmpty, systemName != device.model {
            return sanitize(systemName)
        }
        let suffix = device.identifierForVendor.map { String($0.uuidString.prefix(4)) } ?? "0000"
        return "\(device.model)-\(suffix)"
    }

    static func sanitize(_ raw: String) -> String {
        let singleLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxLength))
    }
}
