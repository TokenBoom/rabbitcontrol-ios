import SwiftUI

/// 远程协助连接历史:最近连接、收藏与最后连接时间,UserDefaults 持久化。
@Observable final class TargetHistory {
    static let shared = TargetHistory()

    private(set) var recent: [String] = []
    private(set) var favorites: [String] = []
    private(set) var lastConnected: [String: TimeInterval] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawRecent = defaults.stringArray(forKey: "assist.recent") ?? []
        let rawFavorites = defaults.stringArray(forKey: "assist.favorites") ?? []
        let rawLastConnected = (defaults.dictionary(forKey: "assist.lastConnected") as? [String: TimeInterval]) ?? [:]

        let normalizedRecent = Self.normalizedUniqueList(rawRecent, limit: 12)
        let normalizedFavorites = Self.normalizedUniqueList(rawFavorites)
        var normalizedLast: [String: TimeInterval] = [:]
        for (k, v) in rawLastConnected {
            let normKey = Self.normalizeValue(k)
            guard !normKey.isEmpty else { continue }
            normalizedLast[normKey] = max(normalizedLast[normKey] ?? 0, v)
        }

        recent = normalizedRecent
        favorites = normalizedFavorites
        lastConnected = normalizedLast

        if normalizedRecent != rawRecent
            || normalizedFavorites != rawFavorites
            || normalizedLast != rawLastConnected {
            persist()
        }
    }

    private static func normalizedUniqueList(_ items: [String], limit: Int? = nil) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for item in items {
            let key = normalizeValue(item)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(key)
            if let limit, result.count >= limit { break }
        }
        return result
    }

    private static func normalizeValue(_ target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        if CoreClient.isValidDeviceID(compact) {
            return compact
        }
        return trimmed.lowercased()
    }

    var ordered: [String] {
        favorites + recent.filter { !favorites.contains($0) }
    }

    /// 连接成功后记录:写入最近连接(去重置顶,最多 12 条)与最后连接时间。
    func recordConnect(_ target: String) {
        let key = normalize(target)
        guard !key.isEmpty else { return }
        var list = recent.filter { $0 != key }
        list.insert(key, at: 0)
        recent = Array(list.prefix(12))
        lastConnected[key] = Date.now.timeIntervalSince1970
        persist()
    }

    func isFavorite(_ target: String) -> Bool {
        favorites.contains(normalize(target))
    }

    func toggleFavorite(_ target: String) {
        let key = normalize(target)
        guard !key.isEmpty else { return }
        if let idx = favorites.firstIndex(of: key) { favorites.remove(at: idx) }
        else { favorites.insert(key, at: 0) }
        persist()
    }

    func removeRecent(_ target: String) {
        let key = normalize(target)
        recent.removeAll { $0 == key }
        persist()
    }

    func remove(_ target: String) {
        let key = normalize(target)
        favorites.removeAll { $0 == key }
        recent.removeAll { $0 == key }
        lastConnected[key] = nil
        persist()
    }

    func clearRecent() {
        recent.removeAll()
        lastConnected = lastConnected.filter { favorites.contains($0.key) }
        persist()
    }

    /// 去掉空格统一格式,九位码紧凑存储,直连地址小写规范化。
    func normalize(_ target: String) -> String {
        Self.normalizeValue(target)
    }

    func lastConnectedText(_ target: String) -> String? {
        guard let ts = lastConnected[normalize(target)] else { return nil }
        let interval = Date.now.timeIntervalSince1970 - ts
        switch interval {
        case ..<3600: return "\(max(1, Int(interval / 60))) 分钟前"
        case ..<86400: return "\(Int(interval / 3600)) 小时前"
        default: return "\(Int(interval / 86400)) 天前"
        }
    }

    private func persist() {
        defaults.set(recent, forKey: "assist.recent")
        defaults.set(favorites, forKey: "assist.favorites")
        defaults.set(lastConnected, forKey: "assist.lastConnected")
    }
}
