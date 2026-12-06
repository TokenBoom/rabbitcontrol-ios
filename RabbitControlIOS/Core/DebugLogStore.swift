import Darwin
import Foundation

/// 管理 Rust 控制端日志的运行期开关和内核私有目录 `logs/` 下的日志文件。
///
/// 内核配置根目录（`RC_CONFIG_DIR`）放在 Application Support 而非对「文件」App 可见的 Documents，
/// 避免缓存与日志出现在用户文件列表中被误删；日志通过调试日志页分享导出。
@Observable
final class DebugLogStore {
    static let shared = DebugLogStore()

    /// 与 core `debug_log::CLIENT_DEBUG_LOG_FILE` 一致。
    nonisolated static let clientLogFileName = "debug-client.log"
    nonisolated static let rotatedClientLogFileName = "debug-client.log.1"
    /// 与 core `debug_log::HOST_DEBUG_LOG_FILE` 一致（开关事件等少量记录写入该文件）。
    nonisolated static let hostLogFileName = "debug-host.log"
    nonisolated static let rotatedHostLogFileName = "debug-host.log.1"
    nonisolated static let allLogFileNames = [clientLogFileName, rotatedClientLogFileName, hostLogFileName, rotatedHostLogFileName]
    /// 旧版本写入 Documents 的内核缓存文件。
    nonisolated static let legacyCoreCacheFileNames = ["hardware-caps-cache.json"]
    /// 与 core `debug_log::MAX_DEBUG_LOG_BYTES`（16 MiB）一致。
    nonisolated static let maxLogFileBytes: UInt64 = 16 * 1024 * 1024

    private let nativeSetDebugLog = RCGetNativeDebugLogSetter()
    private var legacyNativeLoggerActiveAtLaunch = false
    private var enabledByLaunchEnvironment = false

    var isEnabled: Bool { enabledByLaunchEnvironment || PrefsStore.shared.debugLogEnabled }

    private nonisolated static let writerQueue = DispatchQueue(label: "com.rabbitcontrol.ios.debuglog", qos: .utility)

    private init() {}

    /// 在 `@main` `RabbitControlIOSApp.init()` 最顶层（早于任何 FFI 或后台线程）调用一次。
    func bootstrapProcessEnvironment() {
        let configDir = Self.coreConfigDirectoryURL
        Self.prepareCoreConfigDirectory(configDir)
        Self.migrateLegacyDocumentsArtifacts(from: URL.documentsDirectory, to: configDir)
        _ = Darwin.setenv("RC_CONFIG_DIR", configDir.path, 1)

        let envAlreadyOn: Bool = {
            guard let raw = ProcessInfo.processInfo.environment["RC_DEBUG_LOG"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() else {
                return false
            }
            return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
        }()

        enabledByLaunchEnvironment = envAlreadyOn
        if let nativeSetDebugLog {
            // Rust 首次读环境变量后会缓存强制开启状态。将启动参数作为初始值交给可热切换的开关。
            if envAlreadyOn { Darwin.unsetenv("RC_DEBUG_LOG") }
            nativeSetDebugLog(isEnabled)
        } else if isEnabled {
            _ = Darwin.setenv("RC_DEBUG_LOG", "1", 1)
            legacyNativeLoggerActiveAtLaunch = true
            Self.ensureLogsDirectoryExists(at: Self.defaultLogsDirectoryURL)
        }
    }

    /// 切换控制端调试日志开关（立即持久化并同步运行期状态）。
    func setEnabled(_ enabled: Bool) {
        enabledByLaunchEnvironment = false
        if PrefsStore.shared.debugLogEnabled != enabled {
            PrefsStore.shared.debugLogEnabled = enabled
        }
        if let nativeSetDebugLog {
            nativeSetDebugLog(enabled)
            return
        }
        if enabled {
            Self.ensureLogsDirectoryExists(at: Self.defaultLogsDirectoryURL)
            if !legacyNativeLoggerActiveAtLaunch {
                recordClientEvent("debug_log_enabled=true source=ios_settings mode=runtime_fallback")
            }
        }
    }

    /// 当前运行期关闭开关后是否需要下次启动才能彻底停止底层 Rust 原生采样线程。
    var requiresRelaunchToFullyStopCoreLogger: Bool {
        !isEnabled && legacyNativeLoggerActiveAtLaunch
    }

    private var usesSwiftFallbackWriter: Bool {
        isEnabled && !legacyNativeLoggerActiveAtLaunch && nativeSetDebugLog == nil
    }

    func recordClientEvent(_ message: String) {
        guard usesSwiftFallbackWriter else { return }
        let clean = Self.sanitizeSingleLine(message)
        let logURL = Self.defaultClientLogURL
        Self.writerQueue.async {
            let line = "\(Self.utcTimestampNow()) [EVT CLIENT] \(clean)"
            Self.appendLineWithRotation(line, to: logURL, maxBytes: Self.maxLogFileBytes)
        }
    }

    func recordHudSample(hud: [String: Any], negotiatedFps: Int, codec: VideoCodec?, fallbackTransport: String?) {
        guard usesSwiftFallbackWriter else { return }
        let transport = SessionService.formatTransportBadge(
            (hud["transport"] as? String) ?? fallbackTransport,
            forSecurityShield: false
        ) ?? "unknown"
        let fps = (hud["fps"] as? NSNumber)?.doubleValue ?? 0
        let kbps = (hud["bitrate_kbps"] as? NSNumber)?.doubleValue ?? 0
        let rtt = (hud["rtt_ms"] as? NSNumber).map { String(format: "%.1f", $0.doubleValue) } ?? "-"
        let frameMs = (hud["frame_ms"] as? NSNumber).map { String(format: "%.1f", $0.doubleValue) } ?? "-"
        let lossPct = (hud["loss_pct"] as? NSNumber)?.doubleValue ?? 0
        let res = SessionHUD.resolvedResolutionLabel(from: hud)
        let codecStr = codec?.rawValue ?? "-"
        let lineBody = String(
            format: "path=%@ codec=%@ res=%@ target_fps=%d rx_fps=%.1f kbps=%.0f rtt_ms=%@ frame_ms=%@ loss_pct=%.2f",
            transport, codecStr, res, negotiatedFps, fps, kbps, rtt, frameMs, lossPct
        )
        let logURL = Self.defaultClientLogURL
        Self.writerQueue.async {
            let line = "\(Self.utcTimestampNow()) [1S CLIENT] \(Self.sanitizeSingleLine(lineBody))"
            Self.appendLineWithRotation(line, to: logURL, maxBytes: Self.maxLogFileBytes)
        }
    }

    // MARK: - 路径、读取、导出与清理

    /// 内核配置根目录（`RC_CONFIG_DIR`）：缓存、调试日志等内部文件，不进入「文件」App 与 iCloud 备份。
    nonisolated static var coreConfigDirectoryURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("rc-core", isDirectory: true)
    }

    nonisolated static var defaultLogsDirectoryURL: URL {
        coreConfigDirectoryURL.appendingPathComponent("logs", isDirectory: true)
    }

    nonisolated static func prepareCoreConfigDirectory(_ dir: URL) {
        var url = dir
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// 把旧版本写进 Documents 的调试日志与内核缓存迁移到私有目录（仅处理已知文件名，不触碰用户文件）。
    nonisolated static func migrateLegacyDocumentsArtifacts(from documents: URL, to configDir: URL) {
        let fm = FileManager.default
        let legacyLogs = documents.appendingPathComponent("logs", isDirectory: true)
        let newLogs = configDir.appendingPathComponent("logs", isDirectory: true)
        for name in allLogFileNames {
            let source = legacyLogs.appendingPathComponent(name, isDirectory: false)
            guard fm.fileExists(atPath: source.path) else { continue }
            ensureLogsDirectoryExists(at: newLogs)
            let destination = newLogs.appendingPathComponent(name, isDirectory: false)
            if fm.fileExists(atPath: destination.path) {
                try? fm.removeItem(at: source)
            } else {
                try? fm.moveItem(at: source, to: destination)
            }
        }
        if let remaining = try? fm.contentsOfDirectory(atPath: legacyLogs.path), remaining.isEmpty {
            try? fm.removeItem(at: legacyLogs)
        }
        for name in legacyCoreCacheFileNames {
            let source = documents.appendingPathComponent(name, isDirectory: false)
            guard fm.fileExists(atPath: source.path) else { continue }
            let destination = configDir.appendingPathComponent(name, isDirectory: false)
            if fm.fileExists(atPath: destination.path) {
                try? fm.removeItem(at: source)
            } else {
                try? fm.moveItem(at: source, to: destination)
            }
        }
    }

    nonisolated static var defaultClientLogURL: URL {
        defaultLogsDirectoryURL.appendingPathComponent(clientLogFileName, isDirectory: false)
    }

    nonisolated static var defaultRotatedClientLogURL: URL {
        defaultLogsDirectoryURL.appendingPathComponent(rotatedClientLogFileName, isDirectory: false)
    }

    /// 返回当前实际存在的调试日志文件列表（控制端主文件在前，其次轮转备份与内核 host 日志）。
    nonisolated static func existingLogFileURLs(in logsDir: URL = defaultLogsDirectoryURL) -> [URL] {
        let fm = FileManager.default
        return allLogFileNames
            .map { logsDir.appendingPathComponent($0, isDirectory: false) }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    /// 汇总当前调试日志文件总字节数。
    nonisolated static func totalLogBytes(in logsDir: URL = defaultLogsDirectoryURL) -> UInt64 {
        let fm = FileManager.default
        var total: UInt64 = 0
        for url in existingLogFileURLs(in: logsDir) {
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value {
                total += size
            }
        }
        return total
    }

    nonisolated static func formattedByteSize(_ bytes: UInt64) -> String {
        if bytes == 0 { return "暂无日志" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    /// 读取最新一段日志文本（按 UTF-8 行边界对齐裁剪，避免大文件阻塞 UI）。
    nonisolated static func readTailText(
        from logURL: URL = defaultClientLogURL,
        maxBytes: Int = 48 * 1024
    ) -> String {
        guard maxBytes > 0,
              let handle = try? FileHandle(forReadingFrom: logURL) else {
            return ""
        }
        defer { try? handle.close() }
        let endOffset = (try? handle.seekToEnd()) ?? 0
        guard endOffset > 0 else { return "" }
        let readLen = min(endOffset, UInt64(maxBytes))
        let startOffset = endOffset - readLen
        try? handle.seek(toOffset: startOffset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return "" }
        var text = String(decoding: data, as: UTF8.self)
        if startOffset > 0, let firstNewline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNewline)...])
        }
        return text
    }

    /// 清空全部调试日志（控制端、内核 host 日志及各自的轮转备份）。
    nonisolated static func clearLogs(in logsDir: URL = defaultLogsDirectoryURL) {
        writerQueue.sync {
            let fm = FileManager.default
            for name in allLogFileNames {
                let target = logsDir.appendingPathComponent(name, isDirectory: false)
                try? fm.removeItem(at: target)
            }
        }
    }

    // MARK: - 内部文件写入与 16 MiB 自动轮转（对齐 core `write_line_with_rotation`）

    nonisolated static func ensureLogsDirectoryExists(at logsDir: URL) {
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
    }

    nonisolated static func sanitizeSingleLine(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    nonisolated static func utcTimestampNow() -> String {
        let now = Date()
        let sec = Int64(now.timeIntervalSince1970)
        let ms = Int((now.timeIntervalSince1970 - Double(sec)) * 1000.0)
        var tmVal = tm()
        var t = time_t(sec)
        gmtime_r(&t, &tmVal)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            Int(tmVal.tm_year) + 1900,
            Int(tmVal.tm_mon) + 1,
            Int(tmVal.tm_mday),
            Int(tmVal.tm_hour),
            Int(tmVal.tm_min),
            Int(tmVal.tm_sec),
            max(0, min(999, ms))
        )
    }

    nonisolated static func appendLineWithRotation(
        _ line: String,
        to logURL: URL,
        maxBytes: UInt64 = maxLogFileBytes
    ) {
        let fm = FileManager.default
        let dirURL = logURL.deletingLastPathComponent()
        ensureLogsDirectoryExists(at: dirURL)

        let payload = Data((line + "\n").utf8)
        let existingSize = (try? fm.attributesOfItem(atPath: logURL.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if existingSize > 0 && existingSize + UInt64(payload.count) > maxBytes {
            let rotatedURL = logURL.appendingPathExtension("1")
            try? fm.removeItem(at: rotatedURL)
            try? fm.moveItem(at: logURL, to: rotatedURL)
        }

        if !fm.fileExists(atPath: logURL.path) {
            try? payload.write(to: logURL, options: .atomic)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else { return }
        defer { try? handle.close() }
        if (try? handle.seekToEnd()) != nil {
            try? handle.write(contentsOf: payload)
        }
    }
}
