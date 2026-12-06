import SwiftUI
import UIKit

nonisolated enum RCTint {
    static let blue = Color(hex: 0x3370FF)
    static let indigo = Color(hex: 0x5B5FEF)
    static let purple = Color(hex: 0x8B5CF6)
    static let teal = Color(hex: 0x0EA5A4)
    static let green = Color(hex: 0x1FAE4E)
    static let orange = Color(hex: 0xFF7D00)
    static let red = Color(hex: 0xF0453F)
    static let pink = Color(hex: 0xE2468C)
    static let slate = Color(hex: 0x64748B)
}

struct RCIconTile: View {
    var icon: RabbitIcon.Name
    var tint: Color
    var size: CGFloat = 30
    var filled = false

    var body: some View {
        RCIconTileContent(icon: icon, tint: tint, size: size, filled: filled)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityHidden(true)
    }
}

private struct RCIconTileContent: View {
    var icon: RabbitIcon.Name
    var tint: Color
    var size: CGFloat
    var filled: Bool
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let side = size * scale
        let shape = RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
        RabbitIcon(icon, size: size * 0.56)
            .foregroundStyle(filled ? Color.white : tint)
            .frame(width: side, height: side)
            .background {
                if filled {
                    shape.fill(LinearGradient(colors: [tint.opacity(0.82), tint], startPoint: .top, endPoint: .bottom))
                } else {
                    shape.fill(tint.opacity(colorScheme == .dark ? 0.24 : 0.12))
                }
            }
    }
}

struct RCSettingsLabel: View {
    var icon: RabbitIcon.Name?
    var tint: Color = RCColor.accent
    var title: String
    var subtitle: String?
    var value: String?
    var valueTint: Color?
    var titleTint: Color?

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                RCIconTile(icon: icon, tint: tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(titleTint ?? RCColor.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(RCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(valueTint ?? RCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, subtitle == nil ? 0 : 2)
    }
}

struct RCStatusChip: View {
    enum Tone: Equatable {
        case positive, warning, negative, neutral, accent

        var color: Color {
            switch self {
            case .positive: RCColor.online
            case .warning: RCColor.warning
            case .negative: RCColor.danger
            case .neutral: RCColor.textSecondary
            case .accent: RCColor.accent
            }
        }
    }

    var text: String
    var tone: Tone = .neutral
    var showsDot = true
    var onBrand = false
    var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dotColor: Color {
        onBrand && tone == .neutral ? .white.opacity(0.75) : tone.color
    }

    var body: some View {
        HStack(spacing: 6) {
            if showsDot {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .overlay {
                        if pulsing && !reduceMotion {
                            Circle()
                                .stroke(dotColor, lineWidth: 1.5)
                                .phaseAnimator([false, true]) { ring, expanded in
                                    ring
                                        .scaleEffect(expanded ? 2.4 : 1)
                                        .opacity(expanded ? 0 : 0.85)
                                } animation: { expanded in
                                    expanded ? .easeOut(duration: 1.2) : nil
                                }
                        }
                    }
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(onBrand ? Color.white : (tone == .neutral ? RCColor.textSecondary : tone.color))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(onBrand ? Color.white.opacity(0.18) : tone.color.opacity(0.12), in: Capsule())
        .overlay {
            if onBrand {
                Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct RCPageHeader<Accessory: View>: View {
    var icon: RabbitIcon.Name
    var tint: Color
    var message: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(spacing: 12) {
            RCIconTile(icon: icon, tint: tint, size: 56, filled: true)
                .shadow(color: tint.opacity(0.32), radius: 12, y: 6)
            Text(message)
                .font(.footnote)
                .foregroundStyle(RCColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            accessory()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .rcClearRow(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }
}

extension RCPageHeader where Accessory == EmptyView {
    init(icon: RabbitIcon.Name, tint: Color, message: String) {
        self.init(icon: icon, tint: tint, message: message) { EmptyView() }
    }
}

struct RCBrandBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [LoginPalette.heroStart, LoginPalette.heroMid, LoginPalette.heroEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let radius = max(w, h) * 0.62
                RadialGradient(
                    colors: [LoginPalette.glow.opacity(0.5), LoginPalette.glow.opacity(0)],
                    center: .center, startRadius: 0, endRadius: radius
                )
                .frame(width: radius * 2, height: radius * 2)
                .position(x: w * 0.06, y: -h * 0.05)
                RadialGradient(
                    colors: [Color.white.opacity(0.16), Color.white.opacity(0)],
                    center: .center, startRadius: 0, endRadius: radius * 0.7
                )
                .frame(width: radius * 1.4, height: radius * 1.4)
                .position(x: w * 0.98, y: h)
            }
            LoginDotGrid()
                .opacity(0.7)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct RCSecureInput<Field: Hashable>: View {
    var label: String
    @Binding var text: String
    var focus: FocusState<Field?>.Binding
    var field: Field
    var contentType: UITextContentType = .password
    var submitLabel: SubmitLabel = .next
    var tone: LoginFieldTone = .normal
    var identifier: String
    var onSubmit: () -> Void

    var body: some View {
        let focused = focus.wrappedValue == field
        LoginFieldShell(
            icon: .lock,
            label: label,
            isFocused: focused,
            isRaised: focused || !text.isEmpty,
            tone: tone,
            onTap: { focus.wrappedValue = field }
        ) {
            SecureField("", text: $text)
                .textContentType(contentType)
                .focused(focus, equals: field)
                .submitLabel(submitLabel)
                .onSubmit(onSubmit)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        } accessory: {
            if tone == .valid {
                RabbitIcon(.checkmark, size: 15)
                    .foregroundStyle(RCColor.online)
            }
        }
    }
}

struct RCFormHint: View {
    var text: String
    var tone: RCStatusChip.Tone = .neutral

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if tone == .negative || tone == .warning {
                RabbitIcon(.warning, size: 13)
                    .padding(.top, 1)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(tone == .neutral ? RCColor.textSecondary : tone.color)
        .padding(.horizontal, 4)
        .transition(.opacity)
    }
}

extension RuntimeService {
    var signalStatus: (text: String, tone: RCStatusChip.Tone) {
        if signalRunning { return ("信令在线", .positive) }
        if let err = lastError, !err.isEmpty { return ("信令异常", .negative) }
        return ("信令连接中", .warning)
    }
}

extension View {
    func rcGroupedPage() -> some View {
        scrollContentBackground(.hidden)
            .background(RCColor.bgPage)
    }

    func rcClearRow(_ insets: EdgeInsets = EdgeInsets()) -> some View {
        listRowInsets(insets)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
