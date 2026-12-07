import SwiftUI
import UIKit

/// 登录页品牌配色。动态色闭包须保持 nonisolated（原因见 `RCColor`）。
nonisolated enum LoginPalette {
    static let heroStart = Color(uiColor: RCColor.adaptiveUIColor(0x4D8EFF, 0x1F3F8E))
    static let heroMid = Color(uiColor: RCColor.adaptiveUIColor(0x3370FF, 0x172F6C))
    static let heroEnd = Color(uiColor: RCColor.adaptiveUIColor(0x214FD6, 0x0E1B43))
    static let glow = Color(uiColor: RCColor.adaptiveUIColor(0x8BD9FF, 0x3C8CFF))
    static let fieldFill = Color(uiColor: RCColor.adaptiveUIColor(0xF4F6FA, 0x2A2B31))
    static let fieldStroke = Color(uiColor: RCColor.adaptiveUIColor(0xE3E7EE, 0x3B3D44))
    static let fieldFocusFill = Color(uiColor: RCColor.adaptiveUIColor(0xFFFFFF, 0x303138))
}

// MARK: - 品牌背景

/// 品牌主视觉背景：斜向品牌蓝渐变 + 缓慢漂移的柔光 + 渐隐点阵。
struct LoginBrandBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [LoginPalette.heroStart, LoginPalette.heroMid, LoginPalette.heroEnd],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduceMotion)) { context in
                glows(time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
            }
            LoginDotGrid()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glows(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let primary = max(w, h) * 0.55
            let secondary = max(w, h) * 0.42
            ZStack {
                RadialGradient(
                    colors: [LoginPalette.glow.opacity(0.55), LoginPalette.glow.opacity(0)],
                    center: .center, startRadius: 0, endRadius: primary
                )
                .frame(width: primary * 2, height: primary * 2)
                .position(x: w * (0.14 + 0.05 * sin(t / 6.0)), y: h * (0.08 + 0.04 * cos(t / 7.0)))

                RadialGradient(
                    colors: [Color.white.opacity(0.20), Color.white.opacity(0)],
                    center: .center, startRadius: 0, endRadius: secondary
                )
                .frame(width: secondary * 2, height: secondary * 2)
                .position(x: w * (0.92 + 0.04 * cos(t / 5.0)), y: h * (0.58 + 0.05 * sin(t / 8.0)))
            }
        }
    }
}

struct LoginDotGrid: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 22
            var dots = Path()
            var y = spacing / 2
            while y < size.height {
                var x = spacing / 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    x += spacing
                }
                y += spacing
            }
            context.fill(dots, with: .color(.white.opacity(0.11)))
        }
        .mask(
            LinearGradient(
                colors: [.white, .white.opacity(0.1)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

// MARK: - 远控连接插画

/// 远控连接动效：手机 → RabbitControl → 电脑，信号沿点线流动并点亮远端屏幕，中枢持续发出脉冲环。
/// 「减弱动态效果」开启时停在静态帧。
struct LoginConnectionIllustration: View {
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let canvas = CGSize(width: 300, height: 124)
    private static let period: TimeInterval = 2.8
    private static let tile: CGFloat = 56
    private static let hubSize: CGFloat = 70

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            scene(at: reduceMotion ? Self.period * 0.44 : context.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        .dynamicTypeSize(.large)
        .scaleEffect(scale)
        .frame(width: Self.canvas.width * scale, height: Self.canvas.height * scale)
        .accessibilityHidden(true)
    }

    private func scene(at time: TimeInterval) -> some View {
        let progress = (time / Self.period).truncatingRemainder(dividingBy: 1)
        let midY = Self.canvas.height / 2
        let phone = CGPoint(x: Self.tile / 2 + 2, y: midY)
        let hub = CGPoint(x: Self.canvas.width / 2, y: midY)
        let desktop = CGPoint(x: Self.canvas.width - Self.tile / 2 - 2, y: midY)
        let gap: CGFloat = 9
        let leftSpan = (phone.x + Self.tile / 2 + gap)...(hub.x - Self.hubSize / 2 - gap)
        let rightSpan = (hub.x + Self.hubSize / 2 + gap)...(desktop.x - Self.tile / 2 - gap)

        let signalX: CGFloat? = switch progress {
        case ..<0.36: Self.lerp(leftSpan, Self.ease(progress / 0.36))
        case 0.48..<0.84: Self.lerp(rightSpan, Self.ease((progress - 0.48) / 0.36))
        default: nil
        }
        let hubGlow = Self.bump(progress, center: 0.42, width: 0.12)
        let desktopGlow = Self.bump(progress, center: 0.9, width: 0.12)
        let phoneGlow = max(Self.bump(progress, center: 0, width: 0.1), Self.bump(progress, center: 1, width: 0.1))
        let dashPhase = -(time * 16).truncatingRemainder(dividingBy: 8)

        return ZStack {
            Canvas { context, _ in
                var path = Path()
                path.move(to: CGPoint(x: leftSpan.lowerBound, y: midY))
                path.addLine(to: CGPoint(x: leftSpan.upperBound, y: midY))
                path.move(to: CGPoint(x: rightSpan.lowerBound, y: midY))
                path.addLine(to: CGPoint(x: rightSpan.upperBound, y: midY))
                context.stroke(
                    path,
                    with: .color(.white.opacity(0.5)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.5, 7.5], dashPhase: dashPhase)
                )
            }

            ForEach(0..<2, id: \.self) { ring in
                let phase = (progress + Double(ring) * 0.5).truncatingRemainder(dividingBy: 1)
                RoundedRectangle(cornerRadius: Self.hubSize * 0.26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45 * (1 - phase)), lineWidth: 1.5)
                    .frame(width: Self.hubSize, height: Self.hubSize)
                    .scaleEffect(1 + 0.62 * phase)
                    .position(hub)
            }

            deviceTile(.phone, glow: phoneGlow)
                .position(phone)
            deviceTile(
                .computer,
                glow: desktopGlow,
                cursor: CGSize(width: 1.5 + 3.5 * sin(time * 1.1), height: -2.5 + 1.5 * cos(time * 1.7))
            )
            .position(desktop)

            LoginBrandMark(size: Self.hubSize)
                .overlay {
                    RoundedRectangle(cornerRadius: Self.hubSize * 0.235, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                }
                .shadow(color: .white.opacity(0.18 + 0.4 * hubGlow), radius: 10 + 10 * hubGlow)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .scaleEffect(1 + 0.04 * hubGlow)
                .position(hub)

            if let signalX {
                Circle()
                    .fill(.white)
                    .frame(width: 8, height: 8)
                    .shadow(color: .white.opacity(0.9), radius: 6)
                    .position(x: signalX, y: midY)
            }
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height)
    }

    private func deviceTile(_ icon: RabbitIcon.Name, glow: Double, cursor: CGSize? = nil) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.14 + 0.14 * glow))
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28 + 0.4 * glow), lineWidth: 1)
            RabbitIcon(icon, size: 26)
                .foregroundStyle(.white)
            if let cursor {
                RabbitIcon(.cursor, size: 9)
                    .foregroundStyle(.white)
                    .offset(cursor)
            }
        }
        .frame(width: Self.tile, height: Self.tile)
        .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
    }

    private static func lerp(_ span: ClosedRange<CGFloat>, _ fraction: Double) -> CGFloat {
        span.lowerBound + (span.upperBound - span.lowerBound) * fraction
    }

    private static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func bump(_ x: Double, center: Double, width: Double) -> Double {
        max(0, 1 - abs(x - center) / width)
    }
}

// MARK: - 品牌标识

/// 应用图标（读取打包进 bundle 的 AppIcon，缺失时回退为渐变底 + 设备图标）。
struct LoginBrandMark: View {
    var size: CGFloat

    var body: some View {
        Group {
            if let icon = Self.appIcon {
                Image(uiImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .scaleEffect(1.06)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: 0x3C8CE7), RCColor.accent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RabbitIcon(.devices, size: size * 0.52)
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.235, style: .continuous))
        .accessibilityHidden(true)
    }

    private static let appIcon: UIImage? = {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let name = files.last,
           let image = UIImage(named: name) {
            return image
        }
        return UIImage(named: "AppIcon")
    }()
}

/// iPad 品牌栏的能力要点。
struct LoginFeatureRow: View {
    var icon: RabbitIcon.Name
    var title: String
    var detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RabbitIcon(icon, size: 18)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 服务器胶囊

/// 当前服务器的连通状态（登录页进入或切换服务器时探测）。
enum LoginServerReachability: Equatable {
    case unknown
    case checking
    case reachable(latency: Int, secure: Bool)
    case unreachable

    var dotColor: Color {
        switch self {
        case .unknown, .checking: .white.opacity(0.7)
        case .reachable: RCColor.online
        case .unreachable: RCColor.warning
        }
    }

    var accessibilityText: String {
        switch self {
        case .unknown: "未检测"
        case .checking: "正在检测连接"
        case .reachable(let latency, _): "连接正常，延迟 \(latency) 毫秒"
        case .unreachable: "暂时无法连接"
        }
    }

    var menuSummary: String {
        switch self {
        case .unknown: "尚未检测"
        case .checking: "正在检测…"
        case .reachable(let latency, let secure): "延迟 \(latency) ms · \(secure ? "HTTPS" : "HTTP")"
        case .unreachable: "暂时无法连接"
        }
    }

    /// 探测得出的协议（探测会在明文失败时自动升级 HTTPS）。
    var probedSecure: Bool? {
        if case .reachable(_, let secure) = self { return secure }
        return nil
    }
}

/// 品牌区顶部的服务器胶囊：展示当前服务器与连通状态，点按弹出切换 / 添加 / 管理菜单。
struct LoginServerPill: View {
    var title: String
    var reachability: LoginServerReachability
    var servers: [AuthService.SavedServer]
    var current: AuthService.ServerTarget
    var onSelect: (AuthService.SavedServer) -> Void
    var onRecheck: () -> Void
    var onAdd: () -> Void
    var onManage: () -> Void

    var body: some View {
        Menu {
            Section {
                ForEach(servers) { server in
                    Toggle(isOn: Binding(
                        get: { server.target == current || server.target.matchesHostPort(current) },
                        set: { if $0 { onSelect(server) } }
                    )) {
                        Text(server.displayName)
                        Text(verbatim: server.target.displayAddress)
                    }
                }
            } header: {
                Text("切换服务器")
            }
            // 菜单项使用系统符号：自绘图标视图会让系统菜单项丢失无障碍标签
            Section {
                Button(action: onRecheck) {
                    Image(systemName: "arrow.clockwise")
                    Text("重新检测连接")
                    Text(reachability.menuSummary)
                }
                .disabled(reachability == .checking)
                Button(action: onAdd) {
                    Label("添加服务器", systemImage: "plus")
                }
                Button(action: onManage) {
                    Label("管理服务器", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            HStack(spacing: 8) {
                statusDot
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                RabbitIcon(.chevronDown, size: 12)
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(.leading, 12)
            .padding(.trailing, 11)
            .frame(minHeight: 34)
            .background(Color.white.opacity(0.16), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .accessibilityLabel("服务器：\(title)")
        .accessibilityValue(reachability.accessibilityText)
        .accessibilityHint("切换、添加或管理服务器")
        .accessibilityIdentifier("login.serverMenu")
    }

    private var statusDot: some View {
        Circle()
            .fill(reachability.dotColor)
            .frame(width: 8, height: 8)
            .overlay {
                if reachability == .checking {
                    Circle()
                        .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                        .phaseAnimator([false, true]) { ring, expanded in
                            ring
                                .scaleEffect(expanded ? 2.4 : 1)
                                .opacity(expanded ? 0 : 0.9)
                        } animation: { expanded in
                            expanded ? .easeOut(duration: 1.1) : nil
                        }
                }
            }
            .animation(.easeOut(duration: 0.2), value: reachability)
    }
}

/// 首次使用时的两步引导指示：连接服务器 → 登录账号。
struct LoginStepIndicator: View {
    var current: Int

    var body: some View {
        HStack(spacing: 8) {
            step(0, title: "连接服务器")
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 18, height: 2)
            step(1, title: "登录账号")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(Color.white.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current + 1) 步，共 2 步：\(current == 0 ? "连接服务器" : "登录账号")")
    }

    private func step(_ index: Int, title: String) -> some View {
        let active = index == current
        let done = index < current
        return HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(active || done ? Color.white : Color.white.opacity(0.22))
                if done {
                    RabbitIcon(.checkmark, size: 10)
                        .foregroundStyle(RCColor.accent)
                } else {
                    Text(verbatim: "\(index + 1)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(active ? RCColor.accent : .white)
                }
            }
            .frame(width: 18, height: 18)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(active ? 1 : 0.7))
        }
    }
}
