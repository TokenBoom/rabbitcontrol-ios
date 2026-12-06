import SwiftUI

/// 登录 / 注册模式。
enum LoginMode: String, CaseIterable, Identifiable {
    case login
    case register

    var id: String { rawValue }

    var title: String {
        switch self {
        case .login: "登录"
        case .register: "注册"
        }
    }
}

enum LoginFieldTone: Equatable {
    case normal
    case error
    case valid
}

// MARK: - 浮动标签输入框

/// 浮动标签输入框外壳：空且未聚焦时标签充当占位符，聚焦或有内容后标签缩小上浮。
struct LoginFieldShell<Content: View, Accessory: View>: View {
    var icon: RabbitIcon.Name
    var label: String
    var isFocused: Bool
    var isRaised: Bool
    var tone: LoginFieldTone = .normal
    var onTap: (() -> Void)?
    @ViewBuilder var content: () -> Content
    @ViewBuilder var accessory: () -> Accessory

    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 58
    @ScaledMetric(relativeTo: .body) private var labelLift: CGFloat = 11
    @ScaledMetric(relativeTo: .body) private var contentDrop: CGFloat = 8

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        HStack(spacing: 12) {
            RabbitIcon(icon, size: 18)
                .foregroundStyle(iconColor)
                .allowsHitTesting(false)

            ZStack(alignment: .leading) {
                Text(label)
                    .font(.body)
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .scaleEffect(isRaised ? 0.76 : 1, anchor: .leading)
                    .offset(y: isRaised ? -labelLift : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                content()
                    .font(.body)
                    .offset(y: isRaised ? contentDrop : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            accessory()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: height)
        // 点按区域垫在内容之下：输入框自身的触摸（定位光标、长按选词）不受影响，空白处点按再聚焦
        .background {
            Color.clear
                .contentShape(shape)
                .onTapGesture { onTap?() }
        }
        .background(isFocused ? LoginPalette.fieldFocusFill : LoginPalette.fieldFill, in: shape)
        .overlay {
            shape.strokeBorder(strokeColor, lineWidth: isFocused || tone == .error ? 1.5 : 1)
        }
        .background {
            if isFocused {
                shape
                    .stroke(focusRingColor, lineWidth: 4)
                    .padding(-1)
            }
        }
        .animation(.snappy(duration: 0.22), value: isRaised)
        .animation(.easeOut(duration: 0.18), value: isFocused)
        .animation(.easeOut(duration: 0.18), value: tone)
    }

    private var iconColor: Color {
        switch tone {
        case .error: RCColor.danger
        case .valid where !isFocused: RCColor.online
        default: isFocused ? RCColor.accent : RCColor.textSecondary
        }
    }

    private var labelColor: Color {
        if tone == .error { return RCColor.danger }
        return isFocused ? RCColor.accent : RCColor.textSecondary
    }

    private var strokeColor: Color {
        switch tone {
        case .error: RCColor.danger.opacity(0.85)
        case .valid where !isFocused: RCColor.online.opacity(0.6)
        default: isFocused ? RCColor.accent : LoginPalette.fieldStroke
        }
    }

    private var focusRingColor: Color {
        (tone == .error ? RCColor.danger : RCColor.accent).opacity(0.14)
    }
}

/// 输入框右侧的圆形清除按钮。
struct LoginClearButton: View {
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            RabbitIcon(.close, size: 11)
                .foregroundStyle(RCColor.textSecondary)
                .frame(width: 22, height: 22)
                .background(Color.secondary.opacity(0.16), in: Circle())
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 模式切换

/// 标题式模式切换：「登录 / 注册」本身即页面标题，选中项下方的品牌色指示条随切换滑动。
struct LoginModeTabs: View {
    @Binding var mode: LoginMode
    var registrationAllowed: Bool
    var isDisabled: Bool

    @Namespace private var indicator

    private var modes: [LoginMode] { registrationAllowed ? LoginMode.allCases : [.login] }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            ForEach(modes) { item in
                tab(item)
            }
            Spacer(minLength: 0)
        }
    }

    private func tab(_ item: LoginMode) -> some View {
        let selected = mode == item
        return Button {
            guard !selected else { return }
            withAnimation(.snappy(duration: 0.3)) { mode = item }
        } label: {
            VStack(spacing: 6) {
                Text(item.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(selected ? RCColor.textPrimary : RCColor.textSecondary.opacity(0.55))
                ZStack {
                    if selected && registrationAllowed {
                        Capsule()
                            .fill(RCColor.accent)
                            .frame(width: 20, height: 4)
                            .matchedGeometryEffect(id: "indicator", in: indicator)
                    }
                }
                .frame(height: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("login.tab.\(item.rawValue)")
    }
}

// MARK: - 主按钮

struct LoginPrimaryButtonStyle: ButtonStyle {
    var enabled: Bool
    var height: CGFloat = 52

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: height)
            .background {
                shape
                    .fill(LinearGradient(
                        colors: [Color(hex: 0x4A86FF), RCColor.accent],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .opacity(enabled ? 1 : 0.4)
            }
            .overlay {
                if configuration.isPressed && enabled {
                    shape.fill(Color.black.opacity(0.1))
                }
            }
            .shadow(color: RCColor.accent.opacity(enabled ? 0.28 : 0), radius: 12, y: 6)
            .scaleEffect(configuration.isPressed && enabled ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: enabled)
    }
}

// MARK: - 回访账号身份卡

/// 回访用户的身份卡：直接展示最近登录的账号，只需输入密码；可一键切换为其他账号。
struct LoginAccountCard: View {
    var email: String
    var serverName: String
    var onSwitch: () -> Void
    var onTap: () -> Void

    private var initial: String {
        email.first.map { String($0).uppercased() } ?? "R"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(initial)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(
                    LinearGradient(
                        colors: [Color(hex: 0x5B9BFF), RCColor.accent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Circle()
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(email)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("最近在「\(serverName)」登录")
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("当前账号 \(email)")
            .accessibilityAddTraits(.isStaticText)

            Button(action: onSwitch) {
                Text("切换")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(RCColor.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RCColor.accent.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("使用其他账号")
            .accessibilityIdentifier("login.switchAccount")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(minHeight: 64)
        .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("login.accountCard")
    }
}

// MARK: - 密码强度与安全提示

struct LoginPasswordStrengthMeter: View {
    var strength: LoginValidation.PasswordStrength

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(1...3, id: \.self) { index in
                    Capsule()
                        .fill(index <= strength.filledSegments ? strength.tint : Color.secondary.opacity(0.2))
                        .frame(height: 4)
                }
            }
            .frame(width: 84)
            Text(strength.hint)
                .font(.caption)
                .foregroundStyle(isTooShort ? RCColor.warning : RCColor.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .animation(.easeOut(duration: 0.18), value: strength)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("login.passwordStrength")
    }

    private var isTooShort: Bool {
        if case .tooShort = strength { return true }
        return false
    }
}

/// 表单底部的传输安全提示：HTTPS 显示加密连接，明文 HTTP 以警示色提醒。
struct LoginSecurityNote: View {
    var secure: Bool
    var address: String

    var body: some View {
        HStack(spacing: 5) {
            RabbitIcon(secure ? .security : .warning, size: 13)
            Text(secure ? "HTTPS 加密连接 · \(address)" : "HTTP 未加密 · \(address)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.caption)
        .foregroundStyle(secure ? RCColor.textSecondary : RCColor.warning)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("login.securityNote")
    }
}

// MARK: - 错误抖动

private struct LoginShakeModifier: ViewModifier {
    var trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, offset in
            view.offset(x: offset)
        } keyframes: { _ in
            CubicKeyframe(-8, duration: 0.055)
            CubicKeyframe(7, duration: 0.055)
            CubicKeyframe(-5, duration: 0.055)
            CubicKeyframe(4, duration: 0.055)
            CubicKeyframe(0, duration: 0.07)
        }
    }
}

extension View {
    /// 校验失败时横向轻抖。
    func loginShake(trigger: Int) -> some View {
        modifier(LoginShakeModifier(trigger: trigger))
    }
}
