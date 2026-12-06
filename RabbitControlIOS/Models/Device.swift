import Foundation

/// 设备列表和会话共用的展示模型。
struct Device: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case mac
        case windows
        case linux
        case phone
        case tablet
    }

    enum Wallpaper: String, Hashable {
        case sunset
        case coast
        case lake
    }

    var displayID: String {
        let digits = id.filter { !$0.isWhitespace }
        guard digits.count == 9, digits.allSatisfy(\.isNumber) else { return id }
        return "\(digits.prefix(3)) \(digits.dropFirst(3).prefix(3)) \(digits.suffix(3))"
    }

    func matches(search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || name.localizedCaseInsensitiveContains(query) ||
            id.filter { !$0.isWhitespace }.localizedCaseInsensitiveContains(query.filter { !$0.isWhitespace })
    }

    let id: String
    let name: String
    let kind: Kind
    let online: Bool
    let isLocal: Bool
    let wallpaper: Wallpaper
    var allowRemoteControl: Bool = true
    var allowRemoteAssist: Bool = true
    var inSession: Bool = false
    var isSelfDevice: Bool = false
    var appVersion: String = ""
}

extension Device.Kind {
    var icon: RabbitIcon.Name {
        switch self {
        case .mac: .computer
        case .windows, .linux: .desktopPC
        case .phone: .phone
        case .tablet: .tablet
        }
    }

    private static let linuxFamilies = [
        "linux", "ubuntu", "debian", "fedora", "centos", "rhel", "arch", "manjaro", "suse", "mint", "deepin", "uos", "kylin",
    ]

    /// 由服务端 os 字段推断设备类型（兼容 `macOS 15.1`、`Windows 11`、`Ubuntu 24.04` 等带版本号的写法）。
    init(osString: String) {
        let os = osString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch os {
        case "ipados", "tablet": self = .tablet
        case "ios", "android", "phone": self = .phone
        default:
            if os.contains("mac") || os.contains("darwin") || os == "osx" {
                self = .mac
            } else if os.hasPrefix("win") {
                self = .windows
            } else if Self.linuxFamilies.contains(where: { os.contains($0) }) {
                self = .linux
            } else if os.hasPrefix("ipados") {
                self = .tablet
            } else if os.hasPrefix("ios") || os.hasPrefix("android") {
                self = .phone
            } else {
                self = .mac
            }
        }
    }

    /// 是否为 Windows / Linux 键位体系（Ctrl 组合键，而非 ⌘）。
    var usesPCShortcuts: Bool { self == .windows || self == .linux }
}

extension Device.Wallpaper {
    /// 设备列表占位壁纸。
    init(hashSeed: String) {
        let all: [Device.Wallpaper] = [.sunset, .coast, .lake]
        self = all[Int(hashSeed.hashValue.magnitude % UInt(all.count))]
    }
}

extension AccountDevice {
    func card(nearbyIDs: Set<String>, ownDeviceID: String? = nil) -> Device {
        let compactSelf = deviceID.replacingOccurrences(of: " ", with: "")
        let compactOwn = ownDeviceID?.replacingOccurrences(of: " ", with: "")
        let selfFlag = os.lowercased() == "ios" || (compactOwn != nil && !compactOwn!.isEmpty && compactSelf == compactOwn)
        return Device(
            id: deviceID,
            name: displayName,
            kind: Device.Kind(osString: os),
            online: online,
            isLocal: nearbyIDs.contains(compactSelf) || nearbyIDs.contains(formattedID.replacingOccurrences(of: " ", with: "")),
            wallpaper: Device.Wallpaper(hashSeed: deviceID),
            allowRemoteControl: allowRemoteControl && !selfFlag,
            allowRemoteAssist: allowRemoteAssist,
            inSession: effectiveInSession,
            isSelfDevice: selfFlag,
            appVersion: appVersion
        )
    }
}
