import SwiftUI
import UIKit

/// 会话舞台中央的状态卡容器：统一的图标徽标、标题、正文与操作区（连接中 / 自动重连 / 连接结束）。
struct SessionStageCard<Content: View>: View {
    var icon: RabbitIcon.Name
    var tint: Color
    var title: String
    var subtitle: String? = nil
    var showsSpinner = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(tint.opacity(0.18))
                    if showsSpinner {
                        ProgressView().tint(tint)
                    } else {
                        RabbitIcon(icon, size: 22).foregroundStyle(tint)
                    }
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(SessionChrome.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(20)
        .frame(maxWidth: 400)
        .sessionChrome(RoundedRectangle(cornerRadius: 22, style: .continuous), fill: SessionChrome.cardFill)
        .padding(.horizontal, 20)
    }
}

/// 深色舞台上的主 / 次操作按钮。
struct SessionStageButton: View {
    enum Kind {
        case primary
        case secondary
    }

    var title: String
    var kind: Kind
    var identifier: String? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    kind == .primary ? RCColor.accent : SessionChrome.controlStrong,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(SessionPressStyle(scale: 0.97))
        .accessibilityIdentifier(identifier ?? title)
    }
}

/// 连接模式三档分段（自动 / 仅 P2P / TCP 中继），失败或重连时可直接切换并重建连接。
struct SessionConnectionModeStrip: View {
    var selection: ConnectionMode
    var onSelect: (ConnectionMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("连接模式")
                .font(.caption2.weight(.medium))
                .foregroundStyle(SessionChrome.tertiaryText)
            SessionDarkSegmented(
                options: ConnectionMode.allCases,
                selection: selection,
                title: \.shortLabel,
                isEnabled: \.isSupportedByCore,
                identifier: { "session.connMode.\($0.rawValue)" },
                onSelect: onSelect
            )
        }
    }
}

// MARK: - 连接中

struct SessionConnectingCard: View {
    var deviceName: String
    var subtitle: String
    var isDirectAddress: Bool
    var state: SessionState
    var onCancel: () -> Void

    static let stepTitles = ["准备通道", "建立连接", "安全验证", "接收画面"]

    var body: some View {
        let step = SessionView.connectionProgressStep(for: state)
        SessionStageCard(
            icon: isDirectAddress ? .server : .computer,
            tint: RCColor.accent,
            title: deviceName,
            subtitle: subtitle
        ) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(Self.stepTitles.enumerated()), id: \.offset) { index, title in
                    let reached = index + 1 <= step
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule()
                            .fill(reached ? RCColor.accent : Color.white.opacity(0.14))
                            .frame(height: 4)
                        Text(title)
                            .font(.caption2.weight(index + 1 == step ? .semibold : .regular))
                            .foregroundStyle(reached ? Color.white : SessionChrome.tertiaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .animation(.easeOut(duration: 0.22), value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("连接进度")
            .accessibilityValue("第 \(max(step, 1)) 步，共 4 步")

            HStack(spacing: 10) {
                ProgressView().tint(.white).controlSize(.small)
                Text(state == .idle ? "正在准备连接通道…" : state.displayText)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button("取消", action: onCancel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 32)
                    .background(SessionChrome.controlStrong, in: Capsule())
                    .buttonStyle(SessionPressStyle())
                    .accessibilityIdentifier("session.cancelConnect")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.connectingCard")
    }
}

// MARK: - 自动重连

struct SessionReconnectingCard: View {
    var attempt: Int
    var maxAttempts: Int
    var detail: String
    var nextRetryAt: Date?
    var connectionMode: ConnectionMode?
    var onSelectMode: (ConnectionMode) -> Void
    var onStop: () -> Void
    var onRetryNow: () -> Void

    var body: some View {
        let total = max(attempt, maxAttempts)
        SessionStageCard(
            icon: .restart,
            tint: RCColor.accent,
            title: "正在自动重连",
            subtitle: "第 \(attempt) 次 · 共 \(total) 次",
            showsSpinner: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { index in
                        Capsule()
                            .fill(index < attempt ? RCColor.accent : Color.white.opacity(0.14))
                            .frame(height: 3)
                    }
                }
                .accessibilityHidden(true)
                if let nextRetryAt {
                    TimelineView(.periodic(from: .now, by: 0.5)) { clock in
                        let remaining = Int(ceil(nextRetryAt.timeIntervalSince(clock.date)))
                        Text(remaining > 0 ? "\(remaining) 秒后重试" : "正在重试…")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(SessionChrome.tertiaryText)
                    }
                }
            }

            if let connectionMode {
                SessionConnectionModeStrip(selection: connectionMode, onSelect: onSelectMode)
            }

            HStack(spacing: 10) {
                SessionStageButton(title: "停止重连", kind: .secondary, identifier: "session.stopReconnect", action: onStop)
                SessionStageButton(title: "立即重试", kind: .primary, identifier: "session.reconnectNow", action: onRetryNow)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.reconnectingCard")
    }
}

// MARK: - 连接结束

struct SessionDisconnectedCard: View {
    var title: String
    var deviceName: String
    var reason: String
    var uiError: RCUiError?
    var connectionMode: ConnectionMode?
    @Binding var password: String
    var onSelectMode: (ConnectionMode) -> Void
    var onBack: () -> Void
    var onReconnect: () -> Void

    @State private var revealsPassword = false
    @Environment(\.verticalSizeClass) private var verticalClass

    var body: some View {
        let compact = verticalClass == .compact
        ScrollView {
            SessionStageCard(icon: .sessionEnded, tint: RCColor.warning, title: title, subtitle: deviceName) {
                if let uiError {
                    RCInlineErrorView(error: uiError, onDarkStage: true)
                } else {
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .textSelection(.enabled)
                }

                if let connectionMode {
                    SessionConnectionModeStrip(selection: connectionMode, onSelect: onSelectMode)
                }

                passwordField

                HStack(spacing: 10) {
                    SessionStageButton(title: "返回", kind: .secondary, identifier: "session.back", action: onBack)
                    SessionStageButton(title: "重新连接", kind: .primary, identifier: "session.reconnect", action: onReconnect)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 12 : 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaPadding(.top, compact ? 42 : 64)
        .accessibilityIdentifier("session.disconnectedCard")
    }

    private var passwordField: some View {
        HStack(spacing: 10) {
            RabbitIcon(.lock, size: 16)
                .foregroundStyle(SessionChrome.tertiaryText)
            Group {
                if revealsPassword {
                    TextField("远端连接密码（如需）", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("远端连接密码（如需）", text: $password)
                }
            }
            .textContentType(.password)
            .submitLabel(.go)
            .onSubmit(onReconnect)
            .foregroundStyle(.white)
            .accessibilityIdentifier("session.retryPassword")

            if !password.isEmpty {
                Button {
                    revealsPassword.toggle()
                } label: {
                    RabbitIcon(revealsPassword ? .eyeOff : .eye, size: 16)
                        .foregroundStyle(SessionChrome.secondaryText)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealsPassword ? "隐藏密码" : "显示密码")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SessionChrome.stroke, lineWidth: 1)
        }
    }
}

// MARK: - UI 测试预览

struct SessionMockPreviewStage: View {
    var deviceName: String
    var watchMode: Bool
    var touchModeLabel: String

    var body: some View {
        VStack(spacing: 8) {
            RabbitIcon(watchMode ? .eye : .computer, size: 28)
                .foregroundStyle(.white.opacity(0.65))
            Text("会话预览")
                .font(.headline)
                .foregroundStyle(.white)
            Text("\(deviceName) · \(watchMode ? "仅查看" : touchModeLabel)")
                .font(.caption)
                .foregroundStyle(SessionChrome.tertiaryText)
        }
    }
}
