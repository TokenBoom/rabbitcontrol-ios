import CryptoKit
import Foundation
import LocalAuthentication
import SwiftUI

/// 客户端本地应用锁（对齐 macOS 基线 §2.4 `client_lock` 与 §十一 iOS 生物识别/PIN 锁）。
///
/// 安全边界：
/// - 锁口令经随机 16 字节盐值 SHA-256 摘要后仅存系统钥匙串（`SessionKeychain`），绝不落盘明文；
/// - 是否启用以钥匙串校验器为准（卸载重装会清空 UserDefaults 但保留钥匙串），读取异常时按已启用处理；
/// - 失败次数与冷却截止时间同样存入钥匙串，重启 App 不会清零，冷却时长随失败次数逐级加长；
/// - `isLocked == true` 时，`requireUnlocked()` 阻断一切出站连接与远程工具调用；
/// - 支持 Face ID / Touch ID 生物识别解锁及前后台超时自动锁定。
@Observable
final class AppLockStore {
    static let shared = AppLockStore()

    nonisolated enum AutoLockDelay: Int, CaseIterable, Identifiable, Sendable {
        case immediately = 0
        case oneMinute = 60
        case fiveMinutes = 300
        case fifteenMinutes = 900

        var id: Int { rawValue }

        var label: String {
            switch self {
            case .immediately: "切入后台立即锁定"
            case .oneMinute: "离开 1 分钟后"
            case .fiveMinutes: "离开 5 分钟后"
            case .fifteenMinutes: "离开 15 分钟后"
            }
        }
    }

    private nonisolated struct StoredVerifier: Codable, Equatable, Sendable {
        let saltHex: String
        let digestHex: String
    }

    private nonisolated struct ThrottleState: Codable, Equatable, Sendable {
        var failedAttempts: Int
        var cooldownUntil: Date?
    }

    /// 当前进程是否为单元测试宿主（XCTest 注入的配置文件路径）。
    private nonisolated static let isHostedUnitTest =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// 新设置的应用锁密码长度范围（已有的旧密码仍可正常验证）。
    nonisolated static let passwordLengthRange = 6...32
    /// 连续失败达到该次数后进入冷却。
    nonisolated static let maxAttemptsBeforeCooldown = 5
    /// 第 5、6、7… 次失败后的冷却时长（秒），超出部分按最后一档计算。
    nonisolated static let cooldownSchedule: [TimeInterval] = [5, 30, 60, 300, 900, 3600]

    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    var biometricsEnabled: Bool {
        didSet { defaults.set(biometricsEnabled, forKey: "applock.biometrics") }
    }
    var autoLockDelay: AutoLockDelay {
        didSet { defaults.set(autoLockDelay.rawValue, forKey: "applock.delaySec") }
    }

    private(set) var failedAttempts: Int = 0
    private(set) var cooldownUntil: Date?

    private let defaults: UserDefaults
    private let keychain: SessionKeychain
    private let throttleKeychain: SessionKeychain
    private var backgroundedAt: Date?

    init(
        defaults: UserDefaults = .standard,
        keychainService: String = "com.rabbitcontrol.ios.applock"
    ) {
        self.defaults = defaults
        self.keychain = SessionKeychain(service: keychainService)
        self.throttleKeychain = SessionKeychain(service: keychainService, account: "throttle")
        let enabled: Bool
        do {
            enabled = try keychain.load() != nil
        } catch {
            enabled = true
        }
        self.isEnabled = enabled
        self.biometricsEnabled = defaults.object(forKey: "applock.biometrics") == nil
            ? true
            : defaults.bool(forKey: "applock.biometrics")
        let rawDelay = defaults.object(forKey: "applock.delaySec") as? Int ?? AutoLockDelay.oneMinute.rawValue
        self.autoLockDelay = AutoLockDelay(rawValue: rawDelay) ?? .oneMinute
        // UI 测试注入与单元测试宿主进程默认不锁屏（除非测试显式调用 lockNow()），
        // 避免开发模拟器钥匙串中残留的应用锁让输入相关用例失效。
        self.isLocked = enabled && !AuthService.uiTestingMock && !Self.isHostedUnitTest
        if let data = try? throttleKeychain.load(),
           let saved = try? JSONDecoder().decode(ThrottleState.self, from: data) {
            self.failedAttempts = max(0, saved.failedAttempts)
            self.cooldownUntil = saved.cooldownUntil
        }
    }

    /// 检查设备硬件是否支持 Face ID / Touch ID。
    var biometricTypeLabel: String? {
        let context = LAContext()
        var err: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            return nil
        }
        switch context.biometryType {
        case .faceID: return "面容 ID"
        case .touchID: return "触控 ID"
        case .opticID: return "视网膜 ID"
        default: return "生物识别"
        }
    }

    /// 核心安全门禁：锁定时抛出结构化错误，阻断出站会话与敏感操作。
    func requireUnlocked() throws {
        guard !isLocked else {
            throw RCUiErrorFailure(
                uiError: CoreClient.resolveUiError(
                    code: RCErrorCodes.authUnauthorized,
                    detail: "客户端已锁定，请先验证本地锁密码或生物识别。"
                )
            )
        }
    }

    /// 首次启用本地应用锁（设置 6–32 位 PIN 或锁定密码）。
    func enable(newPassword: String) throws {
        let cleaned = newPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.passwordLengthRange.contains(cleaned.count) else {
            throw RCUiErrorFailure(
                uiError: CoreClient.resolveUiError(
                    code: RCErrorCodes.validationInvalidInput,
                    detail: "应用锁密码长度需为 \(Self.passwordLengthRange.lowerBound)–\(Self.passwordLengthRange.upperBound) 位。"
                )
            )
        }
        let verifier = Self.makeVerifier(password: cleaned)
        let encoded = try JSONEncoder().encode(verifier)
        try keychain.store(encoded)
        defaults.set(true, forKey: "applock.enabled")
        isEnabled = true
        isLocked = false
        resetThrottle()
    }

    /// 修改已启用的应用锁密码（与解锁共用失败计数与冷却）。
    func changePassword(current: String, newPassword: String, now: Date = .now) throws {
        if case .failure(let err) = checkPassword(current, now: now) {
            throw RCUiErrorFailure(uiError: err)
        }
        try enable(newPassword: newPassword)
    }

    /// 验证原密码后关闭应用锁（与解锁共用失败计数与冷却）。
    func disable(current: String, now: Date = .now) throws {
        if case .failure(let err) = checkPassword(current, now: now) {
            throw RCUiErrorFailure(uiError: err)
        }
        try removeLockConfiguration()
    }

    /// 登出账号时同步解除锁定遮罩（保留应用锁配置）。
    func resetOnLogout() {
        isLocked = false
        resetThrottle()
    }

    /// 忘记应用锁密码时随退出登录一并清除应用锁（登录会话已删除，重新登录后可再次设置）。
    func resetAfterForgottenPassword() {
        try? removeLockConfiguration()
    }

    /// 立即锁定客户端。
    func lockNow() {
        guard isEnabled else { return }
        SessionService.shared.releasePressedInput()
        RCErrorCenter.shared.dismissPresentedSheets()
        // 已经锁定，不再需要回到前台时的超时判定；否则解锁后一次迟到的 `.active` 会再次锁定。
        backgroundedAt = nil
        isLocked = true
    }

    /// 使用密码尝试解锁（连续 5 次错误后进入逐级加长的防爆破冷却）。
    func unlock(password: String, now: Date = .now) -> Result<Void, RCUiError> {
        let result = checkPassword(password, now: now)
        if case .success = result {
            isLocked = false
            backgroundedAt = nil
        }
        return result
    }

    private func checkPassword(_ candidate: String, now: Date) -> Result<Void, RCUiError> {
        if let cooldownUntil, now < cooldownUntil {
            let remaining = cooldownUntil.timeIntervalSince(now)
            return .failure(Self.cooldownError("请在 \(Self.formatDuration(remaining)) 后重试。"))
        }
        if verifyPassword(candidate) {
            resetThrottle()
            return .success(())
        }
        failedAttempts += 1
        if failedAttempts >= Self.maxAttemptsBeforeCooldown {
            let penalty = Self.cooldownSeconds(forFailures: failedAttempts)
            cooldownUntil = now.addingTimeInterval(penalty)
            persistThrottle()
            return .failure(Self.cooldownError("应用锁密码错误，已进入 \(Self.formatDuration(penalty)) 保护冷却。"))
        }
        persistThrottle()
        return .failure(RCUiError(
            code: RCErrorCodes.authInvalidCredentials,
            title: "应用锁密码错误",
            message: "已失败 \(failedAttempts)/\(Self.maxAttemptsBeforeCooldown) 次，连续输错将进入保护冷却。",
            suggestion: "",
            severity: .warning,
            presentation: .inline,
            action: .none,
            retryable: true
        ))
    }

    /// 本地应用锁的冷却提示（沿用 `network.rate_limited` 码，但文案不能误导为服务器限流）。
    private static func cooldownError(_ message: String) -> RCUiError {
        RCUiError(
            code: RCErrorCodes.networkRateLimited,
            title: "尝试次数过多",
            message: message,
            suggestion: "冷却结束后再输入应用锁密码，或使用生物识别解锁。",
            severity: .warning,
            presentation: .inline,
            action: .none,
            retryable: true
        )
    }

    nonisolated static func cooldownSeconds(forFailures failures: Int) -> TimeInterval {
        let index = max(0, failures - maxAttemptsBeforeCooldown)
        return cooldownSchedule[min(index, cooldownSchedule.count - 1)]
    }

    nonisolated static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(ceil(seconds)))
        if total < 60 { return "\(total) 秒" }
        if total < 3600 { return "\(Int(ceil(Double(total) / 60))) 分钟" }
        return "\(Int(ceil(Double(total) / 3600))) 小时"
    }

    private func removeLockConfiguration() throws {
        try keychain.remove()
        defaults.set(false, forKey: "applock.enabled")
        isEnabled = false
        isLocked = false
        resetThrottle()
    }

    private func resetThrottle() {
        failedAttempts = 0
        cooldownUntil = nil
        persistThrottle()
    }

    private func persistThrottle() {
        if failedAttempts == 0 && cooldownUntil == nil {
            try? throttleKeychain.remove()
        } else if let data = try? JSONEncoder().encode(ThrottleState(failedAttempts: failedAttempts, cooldownUntil: cooldownUntil)) {
            try? throttleKeychain.store(data)
        }
    }

    /// 调用系统 Face ID / Touch ID 解锁。
    func unlockWithBiometrics() async -> Bool {
        guard isEnabled, isLocked, biometricsEnabled else { return !isLocked }
        let context = LAContext()
        context.localizedCancelTitle = "输入密码解锁"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "解锁 RabbitControl 以继续访问设备与远程会话"
            )
            if success {
                isLocked = false
                backgroundedAt = nil
                resetThrottle()
            }
            return success
        } catch {
            return false
        }
    }

    /// 响应 App 前后台切换，按用户设定的超时策略自动上锁。
    func handleScenePhase(_ phase: ScenePhase, now: Date = .now) {
        guard isEnabled else { return }
        switch phase {
        case .background:
            backgroundedAt = now
            if autoLockDelay == .immediately {
                lockNow()
            }
        case .active:
            if let bgAt = backgroundedAt {
                let elapsed = now.timeIntervalSince(bgAt)
                backgroundedAt = nil
                if elapsed >= TimeInterval(autoLockDelay.rawValue) {
                    lockNow()
                }
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    // MARK: - 摘要与常量时间比对

    private func verifyPassword(_ candidate: String) -> Bool {
        guard let data = try? keychain.load(),
              let stored = try? JSONDecoder().decode(StoredVerifier.self, from: data) else {
            return false
        }
        let cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let computed = Self.computeDigestHex(password: cleaned, saltHex: stored.saltHex)
        return Self.constantTimeEqual(computed, stored.digestHex)
    }

    nonisolated private static func makeVerifier(password: String) -> StoredVerifier {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let saltHex = bytes.map { String(format: "%02x", $0) }.joined()
        let digestHex = computeDigestHex(password: password, saltHex: saltHex)
        return StoredVerifier(saltHex: saltHex, digestHex: digestHex)
    }

    nonisolated static func computeDigestHex(password: String, saltHex: String) -> String {
        var input = Data("rc-ios-applock-v1:\(saltHex):".utf8)
        input.append(Data(password.utf8))
        var hash = SHA256.hash(data: input)
        // 迭代 4096 轮增强轻量抗离线字典能力
        for _ in 0..<4096 {
            var roundData = Data(hash)
            roundData.append(Data(saltHex.utf8))
            hash = SHA256.hash(data: roundData)
        }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in lhs.indices {
            diff |= lhs[i] ^ rhs[i]
        }
        return diff == 0
    }
}
