import SwiftUI
import UIKit

/// 会话画面上悬浮控件（工具条、键盘扩展条、鼠标工具条、状态卡）的统一视觉语言：
/// 深色半透明底 + 细描边 + 柔和投影，叠加在任意远端桌面内容上都清晰可辨。
/// 不使用实时模糊材质，避免与高帧率视频合成争抢 GPU。
nonisolated enum SessionChrome {
    static let fill = Color(hex: 0x1C1C1E, opacity: 0.86)
    static let cardFill = Color(hex: 0x1C1C1E, opacity: 0.94)
    static let control = Color.white.opacity(0.10)
    static let controlStrong = Color.white.opacity(0.16)
    static let stroke = Color.white.opacity(0.14)
    static let hairline = Color.white.opacity(0.2)
    static let secondaryText = Color.white.opacity(0.66)
    static let tertiaryText = Color.white.opacity(0.44)
    static let highlight = Color(hex: 0x8AB4FF)
    static let deck = Color(hex: 0x161618)
}

extension View {
    /// 深色悬浮底板。`opacity` 只作用于底板颜色，不对整组视图施加透明度（见 `SessionToolbar` 的淡出说明）。
    func sessionChrome<S: InsettableShape>(
        _ shape: S,
        fill: Color = SessionChrome.fill,
        elevated: Bool = true,
        opacity: Double = 1
    ) -> some View {
        background(fill.opacity(opacity), in: shape)
            .overlay { shape.strokeBorder(SessionChrome.stroke.opacity(opacity), lineWidth: 1) }
            .shadow(
                color: .black.opacity((elevated ? 0.32 : 0.2) * opacity),
                radius: elevated ? 14 : 8,
                y: elevated ? 5 : 2
            )
    }
}

/// 深色舞台按钮的按压反馈：轻微缩放与压暗。
struct SessionPressStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 深色舞台上的分段选择器，选中项使用品牌蓝填充（连接模式等）。
struct SessionDarkSegmented<Option: Hashable>: View {
    var options: [Option]
    var selection: Option
    var title: (Option) -> String
    var isEnabled: (Option) -> Bool = { _ in true }
    var identifier: (Option) -> String
    var onSelect: (Option) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    guard !selected else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(.caption.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : SessionChrome.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(
                            selected ? RCColor.accent : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled(option))
                .opacity(isEnabled(option) ? 1 : 0.4)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(option))
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 连接质量指示（依据往返延迟与丢包评估）。
struct SessionSignalSnapshot: Equatable {
    var quality: SessionHUD.SignalQuality
    var rttMs: Double?
    var lossPct: Double?

    init(hud: [String: Any]?) {
        rttMs = (hud?["rtt_ms"] as? NSNumber)?.doubleValue
        lossPct = (hud?["loss_pct"] as? NSNumber)?.doubleValue
        quality = SessionHUD.evaluateSignal(rttMs: rttMs, lossPct: lossPct)
    }

    var latencyText: String {
        guard let rttMs else { return "—" }
        return "\(Int(rttMs.rounded())) ms"
    }

    var qualityText: String {
        switch quality {
        case .good: "良好"
        case .fair: "一般"
        case .poor: "较差"
        case .unknown: "测量中"
        }
    }
}
