import SwiftUI

/// O1「更多工具」移动端弹层:支持用户自定义工具顺序持久化（对齐桌面端浅蓝工具卡 + 白底电源项结构）。
enum DeviceMoreToolAction: String, CaseIterable, Codable, Hashable {
    case files, watch, terminal, portMapping

    var title: String {
        switch self {
        case .files: "文件传输"
        case .watch: "观看模式"
        case .terminal: "终端"
        case .portMapping: "端口映射"
        }
    }

    var icon: RabbitIcon.Name {
        switch self {
        case .files: .fileTransfer
        case .watch: .watchScreen
        case .terminal: .terminal
        case .portMapping: .portMap
        }
    }

    var subtitle: String {
        switch self {
        case .files: "浏览目录、上传下载"
        case .watch: "只看画面，不操作"
        case .terminal: "命令行远程交互"
        case .portMapping: "转发远端服务端口"
        }
    }

    var tint: Color {
        switch self {
        case .files: RCTint.blue
        case .watch: RCTint.purple
        case .terminal: RCTint.indigo
        case .portMapping: RCTint.teal
        }
    }

    var accessibilityID: String {
        switch self {
        case .files: "moreTools.files"
        case .watch: "moreTools.watch"
        case .terminal: "moreTools.terminal"
        case .portMapping: "moreTools.portMapping"
        }
    }

    private static let orderKey = "moreTools.customOrder"

    static func loadOrdered() -> [DeviceMoreToolAction] {
        guard let saved = UserDefaults.standard.stringArray(forKey: orderKey) else {
            return allCases
        }
        var result = saved.compactMap { DeviceMoreToolAction(rawValue: $0) }
        for item in allCases where !result.contains(item) {
            result.append(item)
        }
        return result
    }

    static func saveOrdered(_ list: [DeviceMoreToolAction]) {
        UserDefaults.standard.set(list.map(\.rawValue), forKey: orderKey)
    }
}

enum DevicePowerAction: String, Identifiable {
    case reboot
    case shutdown

    var id: String { rawValue }
    var verb: String { self == .reboot ? "重启" : "关机" }
    var title: String { "\(verb)设备" }

    /// 按被控端系统生成终端预填命令：Windows 使用 `shutdown /r|/s`，macOS / Linux 使用 `sudo shutdown`。
    func command(for kind: Device.Kind) -> String {
        switch kind {
        case .windows:
            self == .reboot ? "shutdown /r /t 0" : "shutdown /s /t 0"
        case .mac, .linux, .phone, .tablet:
            self == .reboot ? "sudo shutdown -r now" : "sudo shutdown -h now"
        }
    }
    var icon: RabbitIcon.Name { self == .reboot ? .restart : .power }

    var accessibilityID: String {
        self == .reboot ? "moreTools.reboot" : "moreTools.shutdown"
    }
}

struct MoreToolsMenuView: View {
    var deviceName: String? = nil
    var onTool: (DeviceMoreToolAction) -> Void
    var onPower: (DevicePowerAction) -> Void
    var onClose: () -> Void
    var isCovered = false

    @State private var orderedActions: [DeviceMoreToolAction] = DeviceMoreToolAction.loadOrdered()
    @State private var isReordering = false
    @Environment(\.horizontalSizeClass) private var horizontalClass
    @Environment(\.verticalSizeClass) private var verticalClass

    /// 竖屏手机上贴底弹出，便于单手点按；其余尺寸居中显示。
    private var anchorsToBottom: Bool {
        horizontalClass == .compact && verticalClass == .regular
    }

    var body: some View {
        ZStack(alignment: anchorsToBottom ? .bottom : .center) {
            RCColor.modalMask
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if !isCovered { onClose() }
                }
                .accessibilityHidden(true)

            ViewThatFits(in: .vertical) {
                paddedCard
                ScrollView {
                    paddedCard
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .allowsHitTesting(!isCovered)
        .transition(anchorsToBottom ? .move(edge: .bottom).combined(with: .opacity) : .scale(scale: 0.96).combined(with: .opacity))
    }

    private var paddedCard: some View {
        card
            .frame(maxWidth: .infinity)
            .padding(.horizontal, anchorsToBottom ? 10 : 24)
            .padding(.bottom, anchorsToBottom ? 6 : 0)
            .padding(.vertical, anchorsToBottom ? 0 : 16)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isReordering ? "调整工具顺序" : "更多工具")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(RCColor.textPrimary)
                    Text(isReordering ? "排序会同步到设备详情的工具入口" : (deviceName ?? "远程工具与电源"))
                        .font(.subheadline)
                        .foregroundStyle(RCColor.textSecondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHidden(isCovered)
                Spacer(minLength: 8)
                Button(action: onClose) {
                    RabbitIcon(.close, size: 13)
                        .foregroundStyle(RCColor.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(RCColor.bgHover, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -8)
                .padding(.trailing, -8)
                .accessibilityLabel("关闭")
                .accessibilityIdentifier("moreTools.close")
                .disabled(isCovered)
                .accessibilityHidden(isCovered)
            }

            if isReordering {
                VStack(spacing: 8) {
                    ForEach(Array(orderedActions.enumerated()), id: \.element) { index, action in
                        reorderRow(action, index: index)
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(orderedActions, id: \.self) { action in
                        toolTile(action)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("电源")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RCColor.textSecondary)
                        .accessibilityHidden(true)
                    HStack(spacing: 10) {
                        powerButton(.reboot)
                        powerButton(.shutdown)
                    }
                }
            }

            HStack {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isReordering.toggle() }
                } label: {
                    Label(isReordering ? "完成排序" : "调整顺序", rabbitIcon: isReordering ? .checkmark : .ellipsis)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RCColor.accent)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 36)
                .accessibilityIdentifier("moreTools.reorder")
                .disabled(isCovered)
                .accessibilityHidden(isCovered)

                Spacer()

                if isReordering {
                    Button("恢复默认") {
                        withAnimation(.snappy(duration: 0.2)) {
                            orderedActions = DeviceMoreToolAction.allCases
                            DeviceMoreToolAction.saveOrdered(orderedActions)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(RCColor.textSecondary)
                    .buttonStyle(.plain)
                    .frame(minHeight: 36)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 440)
        .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 32, y: 12)
        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
    }

    private func toolTile(_ action: DeviceMoreToolAction) -> some View {
        Button {
            onTool(action)
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    RCIconTile(icon: action.icon, tint: action.tint, size: 38, filled: true)
                    Spacer(minLength: 4)
                    RabbitIcon(.chevronRight, size: 13)
                        .foregroundStyle(RCColor.textDisabled)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(action.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RCColor.textPrimary)
                    Text(action.subtitle)
                        .font(.caption)
                        .foregroundStyle(RCColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(MoreToolTileButtonStyle(tint: action.tint))
        .accessibilityLabel(action.title)
        .accessibilityHint(action.subtitle)
        .accessibilityIdentifier(action.accessibilityID)
        .disabled(isCovered)
        .accessibilityHidden(isCovered)
    }

    private func reorderRow(_ action: DeviceMoreToolAction, index: Int) -> some View {
        HStack(spacing: 12) {
            RCIconTile(icon: action.icon, tint: action.tint, size: 32)
            Text(action.title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(RCColor.textPrimary)
            Spacer()
            reorderArrow(.arrowUp, enabled: index > 0, label: "上移\(action.title)") {
                orderedActions.swapAt(index, index - 1)
            }
            reorderArrow(.arrowDown, enabled: index < orderedActions.count - 1, label: "下移\(action.title)") {
                orderedActions.swapAt(index, index + 1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .background(LoginPalette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LoginPalette.fieldStroke, lineWidth: 1)
        }
    }

    private func reorderArrow(_ icon: RabbitIcon.Name, enabled: Bool, label: String, move: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) {
                move()
                DeviceMoreToolAction.saveOrdered(orderedActions)
            }
        } label: {
            RabbitIcon(icon, size: 15)
                .foregroundStyle(enabled ? RCColor.accent : RCColor.textDisabled)
                .frame(width: 36, height: 36)
                .background(enabled ? RCColor.accent.opacity(0.1) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func powerButton(_ action: DevicePowerAction) -> some View {
        let destructive = action == .shutdown
        return Button {
            onPower(action)
        } label: {
            HStack(spacing: 8) {
                RabbitIcon(action.icon, size: 17)
                Text(action.verb)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(destructive ? RCColor.danger : RCColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(MoreToolTileButtonStyle(tint: destructive ? RCColor.danger : RCTint.slate, neutral: true))
        .accessibilityLabel("\(action.verb)设备")
        .accessibilityIdentifier(action.accessibilityID)
        .disabled(isCovered)
        .accessibilityHidden(isCovered)
    }
}

struct DevicePowerConfirmView: View {
    var action: DevicePowerAction
    var deviceName: String
    var deviceKind: Device.Kind = .mac
    var onCancel: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        let destructive = action == .shutdown
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                RCIconTile(icon: action.icon, tint: destructive ? RCColor.danger : RCColor.warning, size: 52, filled: true)
                    .shadow(color: (destructive ? RCColor.danger : RCColor.warning).opacity(0.3), radius: 10, y: 5)
                Text(action.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RCColor.textPrimary)
                    .padding(.top, 14)
                Text("确认要\(action.verb)「\(deviceName)」吗？")
                    .font(.subheadline)
                    .foregroundStyle(RCColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)

                VStack(alignment: .leading, spacing: 6) {
                    Text("将打开远程终端并预填以下命令：")
                        .font(.caption)
                        .foregroundStyle(RCColor.textSecondary)
                    Text(action.command(for: deviceKind))
                        .font(.callout.monospaced())
                        .foregroundStyle(RCColor.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RCColor.bgPage, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .textSelection(.enabled)
                    Text(deviceKind == .windows ? "需在远端以管理员权限执行。" : "执行时需要验证远端系统密码。")
                        .font(.caption)
                        .foregroundStyle(RCColor.textSecondary)
                }
                .padding(.top, 16)

                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        Text("取消")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(RCColor.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RCColor.bgHover, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("powerConfirm.cancel")

                    Button(action: onConfirm) {
                        Text("确认\(action.verb)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RCColor.danger, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("powerConfirm.confirm")
                }
                .padding(.top, 20)
            }
            .padding(22)
            .frame(maxWidth: 340)
            .background(RCColor.bgWindow, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(RCColor.popoverStroke, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.18), radius: 32, y: 12)
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .transition(.scale(scale: 0.94).combined(with: .opacity))
    }
}

/// 更多工具磁贴的按压态：浅色底在按下时轻微加深并缩放。
private struct MoreToolTileButtonStyle: ButtonStyle {
    var tint: Color
    var neutral = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        configuration.label
            .background(
                configuration.isPressed
                    ? (neutral ? RCColor.bgHover : tint.opacity(0.16))
                    : (neutral ? LoginPalette.fieldFill : tint.opacity(0.08)),
                in: shape
            )
            .overlay {
                shape.strokeBorder(neutral ? LoginPalette.fieldStroke : tint.opacity(0.18), lineWidth: 1)
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
