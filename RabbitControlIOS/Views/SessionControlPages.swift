import SwiftUI
import UIKit

// MARK: - 通用行

/// 单选列表行：标题、说明与选中对勾。
struct SessionCheckRow: View {
    var title: String
    var subtitle: String? = nil
    var selected: Bool
    var identifier: String? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(RCColor.textPrimary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(RCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if selected {
                    RabbitIcon(.checkmark, size: 16)
                        .foregroundStyle(RCColor.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier ?? title)
    }
}

/// 远端扩展指令执行中的禁用状态与错误呈现。
@MainActor
@Observable
final class SessionRemoteOpState {
    private(set) var busy = false

    func run(_ op: @escaping () async -> RCUiError?) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            if let error = await op() {
                RCErrorCenter.shared.present(error)
            }
        }
    }
}

private extension VideoCodec {
    var detail: String {
        switch self {
        case .av1: "压缩效率最高、最省流量，需两端均支持 AV1 硬件编解码"
        case .hevc: "同画质码率更低，解锁更高清的 HiDPI 分辨率"
        case .h264: "兼容性最好，适合较旧的被控端"
        }
    }
}

// MARK: - 画质与分辨率

struct SessionQualityPage: View {
    var session: SessionService
    @State private var prefs = PrefsStore.shared

    private var canControl: Bool { session.isConnected && !session.effectiveWatchOnly }

    var body: some View {
        Form {
            if let display = session.display {
                Section {
                    streamMetrics(display)
                        .listRowInsets(EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8))
                }
            }

            Section {
                QualityPresetGrid(selection: prefs.qualityPreset) { preset in
                    session.selectQualityPreset(preset)
                }
                .disabled(!canControl)
                .opacity(canControl ? 1 : 0.55)
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))

                if canControl && prefs.qualityPreset == .custom {
                    Stepper(
                        "自定义码率：\(Double(prefs.customBitrateBps) / 1_000_000, specifier: "%.0f") Mbps",
                        value: $prefs.customBitrateBps,
                        in: 1_000_000...150_000_000,
                        step: 1_000_000
                    )
                    .monospacedDigit()
                    .onChange(of: prefs.customBitrateBps) { _, newValue in
                        if canControl && prefs.qualityPreset == .custom {
                            session.setBitrate(newValue)
                        }
                    }
                }
            } header: {
                Text("画质档位")
            } footer: {
                Text(prefs.qualityPreset == .auto
                    ? "「自动」按当前分辨率与帧率在 10–36 Mbps 之间自适应调节码率。"
                    : "码率越高画面越清晰，同时占用更多带宽；网络波动时可降低档位提升流畅度。")
            }

            if let display = session.display, canControl {
                Section("分辨率") {
                    ForEach(display.resolutionOptions, id: \.self) { preset in
                        SessionCheckRow(
                            title: preset.label,
                            selected: display.matchesPreset(preset),
                            identifier: "quality.resolution.\(preset.width)x\(preset.height)"
                        ) {
                            session.setStream(width: preset.width, height: preset.height)
                        }
                    }
                }

                Section {
                    Picker("帧率", selection: Binding(
                        get: { display.fps },
                        set: { session.setStream(fps: $0) }
                    )) {
                        ForEach(SessionControlHub.fpsOptions(display: display), id: \.self) { fps in
                            Text("\(fps)").tag(fps)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("quality.fps")
                } header: {
                    Text("帧率（fps）")
                } footer: {
                    Text("被控端当前最高支持 \(display.maxFps) fps。")
                }

                codecSection(display)

                Section {
                    Toggle(isOn: Binding(
                        get: { session.stillRefinementEnabled },
                        set: { session.setStillRefinementEnabled($0) }
                    )) {
                        RCSettingsLabel(title: "静止画面无损文字锐化", subtitle: "画面静止时补发无损图块，让文字与线条更锐利")
                    }
                    .accessibilityIdentifier("quality.stillRefinement")
                } footer: {
                    if let hint = streamHint(display) {
                        Text(hint)
                    }
                }

                advisorySection(display)
            } else {
                Section {
                    Text(session.effectiveWatchOnly ? "观看模式下不能调整视频流参数。" : "连接成功后可调整分辨率、帧率与视频编码。")
                        .font(.footnote)
                        .foregroundStyle(RCColor.textSecondary)
                }
            }

            Section {
                Button {
                    if session.requestIDR() {
                        ToastCenter.shared.show("已请求刷新画面")
                    }
                } label: {
                    Label("刷新画面", rabbitIcon: .restart)
                }
                .disabled(!session.isConnected)
                .accessibilityIdentifier("quality.refresh")
            } footer: {
                Text("画面出现花屏或长时间不更新时，可请求被控端立即重新发送完整画面。")
            }
        }
        .rcGroupedPage()
        .navigationTitle("画质与分辨率")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func streamMetrics(_ display: SessionService.DisplayConfig) -> some View {
        HStack(spacing: 0) {
            metric(value: "\(display.width)×\(display.height)", label: "视频流")
            Divider().frame(height: 30)
            metric(value: "\(display.fps)", label: "帧率 fps")
            Divider().frame(height: 30)
            metric(value: (display.codec ?? .h264).shortLabel, label: "编码")
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(RCColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(RCColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func codecSection(_ display: SessionService.DisplayConfig) -> some View {
        let current = display.codec ?? .h264
        Section("视频编码") {
            if display.selectableCodecs.count > 1 {
                ForEach(display.selectableCodecs) { codec in
                    SessionCheckRow(
                        title: codec.label,
                        subtitle: codec.detail,
                        selected: codec == current,
                        identifier: "quality.codec.\(codec.rawValue)"
                    ) {
                        session.setCodec(codec)
                    }
                }
            } else {
                LabeledContent("当前编码", value: "\(current.shortLabel)（远端仅支持 \(current.shortLabel)）")
            }
        }
    }

    @ViewBuilder private func advisorySection(_ display: SessionService.DisplayConfig) -> some View {
        if let advisory = display.advisory, advisory.level != "optimal" {
            let suggestHevc = advisory.canEnableHevc && display.canUseHevc && (display.codec ?? .h264) != .hevc
            let recommended: (width: Int, height: Int)? = {
                guard let rw = advisory.recommendedWidth, let rh = advisory.recommendedHeight,
                      rw != display.width || rh != display.height,
                      display.presets.contains(where: { $0.width == rw && $0.height == rh }) else { return nil }
                return (rw, rh)
            }()
            if suggestHevc || recommended != nil {
                Section("优化建议") {
                    if suggestHevc {
                        Button {
                            session.setCodec(.hevc)
                        } label: {
                            Label("启用 H.265 优化高刷画质", rabbitIcon: .checkmark)
                        }
                    }
                    if let recommended {
                        Button {
                            session.setStream(width: recommended.width, height: recommended.height)
                        } label: {
                            Label("采用推荐分辨率（\(recommended.width) × \(recommended.height)）", rabbitIcon: .display)
                        }
                    }
                }
            }
        }
    }

    private func streamHint(_ display: SessionService.DisplayConfig) -> String? {
        if let hint = display.adaptiveHint ?? display.advisory?.localizedHint { return hint }
        if display.canUseAv1, (display.codec ?? .h264) != .av1 {
            return "两端均支持 AV1 硬件编解码，切换后可在更低带宽下获得更清晰的文字表现。"
        }
        if display.canUseHevc, (display.codec ?? .h264) == .h264 {
            return "两端均支持 H.265，切换后可降低同画质码率并解锁更高清的 HiDPI 分辨率。"
        }
        return nil
    }
}

/// 画质档位磁贴网格。
struct QualityPresetGrid: View {
    var selection: PrefsStore.QualityPreset
    var onSelect: (PrefsStore.QualityPreset) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(PrefsStore.QualityPreset.allCases) { preset in
                tile(preset)
            }
        }
    }

    private func tile(_ preset: PrefsStore.QualityPreset) -> some View {
        let selected = selection == preset
        let spec: String = switch preset {
        case .auto: "自适应"
        case .custom: "手动设置"
        default: "\(preset.bitrateBps / 1_000_000)M · \(preset.fps)fps"
        }
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.2)) { onSelect(preset) }
        } label: {
            VStack(spacing: 3) {
                Text(preset.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? RCColor.accent : RCColor.textPrimary)
                Text(spec)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? RCColor.accent.opacity(0.85) : RCColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? RCColor.accent.opacity(0.1) : LoginPalette.fieldFill, in: shape)
            .overlay {
                shape.strokeBorder(selected ? RCColor.accent : LoginPalette.fieldStroke, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.rawValue)，\(spec)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("hub.quality.\(preset.rawValue)")
    }
}

// MARK: - 显示器

struct SessionDisplaysPage: View {
    var session: SessionService
    @State private var op = SessionRemoteOpState()
    @Environment(\.sessionViewportSize) private var sessionViewport

    private var canControl: Bool { session.isConnected && !session.effectiveWatchOnly }

    var body: some View {
        Form {
            if let state = session.displaysState, let active = state.activeDisplay {
                Section {
                    ForEach(state.displays) { display in
                        Button {
                            guard display.id != active.id else { return }
                            op.run { await session.switchRemoteDisplay(id: display.id) }
                        } label: {
                            HStack(spacing: 12) {
                                RCIconTile(icon: display.isVirtual ? .plus : .computer, tint: display.id == active.id ? RCColor.accent : RCTint.slate)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(display.name)
                                        .foregroundStyle(RCColor.textPrimary)
                                        .lineLimit(1)
                                    Text(displayDetail(display))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(RCColor.textSecondary)
                                }
                                Spacer(minLength: 8)
                                if display.id == active.id {
                                    RabbitIcon(.checkmark, size: 16)
                                        .foregroundStyle(RCColor.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(display.id == active.id ? .isSelected : [])
                        .accessibilityIdentifier("displays.item.\(display.id)")
                    }
                } header: {
                    Text("远端显示器")
                } footer: {
                    Text(state.displays.count > 1 ? "轻点切换正在查看与操控的显示器。" : "被控端当前只有一块显示器。")
                }

                Section {
                    if let fit = RCLayout.fittedVirtualDisplaySize(viewport: sessionViewport) {
                        Button {
                            op.run { await session.createRemoteVirtualDisplay(width: fit.width, height: fit.height, hidpi: true) }
                        } label: {
                            Label("新建适配本机屏幕的虚拟屏（\(fit.width) × \(fit.height)）", rabbitIcon: .display)
                        }
                        .accessibilityIdentifier("displays.createFitted")
                    }
                    Button {
                        op.run { await session.createRemoteVirtualDisplay(width: 1920, height: 1080, hidpi: true) }
                    } label: {
                        Label("新建 1920 × 1080 HiDPI 虚拟屏", rabbitIcon: .plus)
                    }
                    Button {
                        op.run { await session.createRemoteVirtualDisplay(width: 2560, height: 1440, hidpi: true) }
                    } label: {
                        Label("新建 2560 × 1440 HiDPI 虚拟屏", rabbitIcon: .plus)
                    }
                    if active.isVirtual {
                        Button(role: .destructive) {
                            op.run { await session.removeRemoteVirtualDisplay(id: active.id) }
                        } label: {
                            Label("移除当前虚拟显示器", rabbitIcon: .trash)
                        }
                    }
                } header: {
                    Text("虚拟显示器")
                } footer: {
                    if let error = session.virtualDisplayError, !error.isEmpty {
                        Text("虚拟显示器异常：\(error)")
                            .foregroundStyle(RCColor.warning)
                    } else {
                        Text("被控端没有接显示器或需要额外工作区时，可创建虚拟显示器并切换过去操作。「适配本机屏幕」按当前画面比例创建，远端桌面可铺满屏幕不留黑边；旋转设备后可重新创建。")
                    }
                }
            } else {
                Section {
                    Text("连接后显示被控端的显示器列表。")
                        .font(.footnote)
                        .foregroundStyle(RCColor.textSecondary)
                }
            }
        }
        .disabled(!canControl || op.busy)
        .rcGroupedPage()
        .navigationTitle("显示器")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func displayDetail(_ display: SessionService.RemoteDisplay) -> String {
        var parts = ["\(display.width) × \(display.height)"]
        if display.isMain { parts.append("主屏") }
        if display.isVirtual { parts.append("虚拟屏") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 操控与输入

struct SessionInputPage: View {
    var session: SessionService
    @Binding var keyboardVisible: Bool
    var onReplayGuide: (() -> Void)?
    @State private var input = InteractionPrefs.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    TouchModeCard(mode: .trackpad, icon: .mouse, detail: "像笔记本触控板一样移动指针，适合精细操作", selection: $input.touchMode)
                    TouchModeCard(mode: .directTouch, icon: .cursor, detail: "手指点到哪里就点击哪里，上手更直接", selection: $input.touchMode)
                }
                .fixedSize(horizontal: false, vertical: true)
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("触控方式")
            }

            if input.touchMode == .trackpad {
                Section("指针") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("指针灵敏度")
                            Spacer()
                            Text(String(format: "%.2fx", input.pointerSensitivity))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(RCColor.textSecondary)
                        }
                        Slider(value: $input.pointerSensitivity, in: 0.5...2.5, step: 0.05) {
                            Text("指针灵敏度")
                        } minimumValueLabel: {
                            Text("慢").font(.caption).foregroundStyle(RCColor.textSecondary)
                        } maximumValueLabel: {
                            Text("快").font(.caption).foregroundStyle(RCColor.textSecondary)
                        }
                        .accessibilityIdentifier("input.pointerSensitivity")
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Toggle(isOn: $input.naturalScroll) {
                    RCSettingsLabel(title: "自然滚动方向", subtitle: "双指滑动时内容跟随手指移动")
                }
                if input.touchMode == .directTouch {
                    Toggle(isOn: $input.directSwipeScroll) {
                        RCSettingsLabel(title: "单指滑动滚动", subtitle: "单指滑动直接滚动页面；按住稍作停顿再滑动为拖拽")
                    }
                    .accessibilityIdentifier("input.directSwipeScroll")
                }
                Toggle(isOn: Binding(
                    get: { input.mousePaletteVisible },
                    set: { visible in withAnimation(.snappy(duration: 0.2)) { input.mousePaletteVisible = visible } }
                )) {
                    RCSettingsLabel(title: "悬浮鼠标工具条", subtitle: "左 / 中 / 右键、拖拽锁定与滚轮按钮")
                }
                .accessibilityIdentifier("input.mousePalette")
                Toggle(isOn: $keyboardVisible) {
                    RCSettingsLabel(title: "键盘扩展条", subtitle: "修饰键、方向键、F 键与常用组合键")
                }
                .accessibilityIdentifier("input.keyboardBar")
            } header: {
                Text("鼠标与键盘")
            }

            Section {
                ForEach(gestureTips, id: \.0) { tip in
                    HStack(spacing: 12) {
                        Text(tip.0)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(RCColor.textPrimary)
                        Spacer(minLength: 8)
                        Text(tip.1)
                            .font(.subheadline)
                            .foregroundStyle(RCColor.textSecondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let onReplayGuide {
                    Button(action: onReplayGuide) {
                        Label("查看完整手势指南", rabbitIcon: .watchScreen)
                    }
                    .accessibilityIdentifier("input.replayGuide")
                }
            } header: {
                Text("手势速查 · \(input.touchMode.label)")
            }
        }
        .rcGroupedPage()
        .navigationTitle("操控与输入")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var gestureTips: [(String, String)] {
        input.touchMode == .trackpad
            ? [
                ("单指滑动", "移动指针"),
                ("轻点", "左键单击"),
                ("长按后滑动", "按住左键拖拽"),
                ("双指轻点", "右键单击"),
                ("双指滑动", "滚轮"),
                ("双指捏合", "缩放画面"),
                ("四指轻点", "显示 / 收起工具条"),
            ]
            : [
                ("轻点", "在该位置左键单击"),
                ("单指滑动", input.directSwipeScroll ? "滚动页面" : "移动指针"),
                ("长按后滑动", "按住左键拖拽"),
                ("长按松手 / 双指轻点", "右键单击"),
                ("双指滑动", "滚轮"),
                ("双指捏合", "缩放画面，放大后单指平移"),
                ("四指轻点", "显示 / 收起工具条"),
            ]
    }
}

/// 触控方式选择卡片。
struct TouchModeCard: View {
    var mode: TouchInputMode
    var icon: RabbitIcon.Name
    var detail: String
    @Binding var selection: TouchInputMode

    var body: some View {
        let selected = selection == mode
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.2)) { selection = mode }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    RCIconTile(icon: icon, tint: selected ? RCColor.accent : RCTint.slate, size: 34)
                    Spacer(minLength: 4)
                    ZStack {
                        Circle().strokeBorder(selected ? RCColor.accent : RCColor.textDisabled, lineWidth: 1.5)
                        if selected {
                            Circle().fill(RCColor.accent).padding(4)
                        }
                    }
                    .frame(width: 20, height: 20)
                }
                Text(mode.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? RCColor.accent.opacity(0.08) : LoginPalette.fieldFill, in: shape)
            .overlay {
                shape.strokeBorder(selected ? RCColor.accent : LoginPalette.fieldStroke, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("input.touchMode.\(mode.rawValue)")
    }
}

// MARK: - 剪贴板

struct SessionClipboardPage: View {
    var session: SessionService
    @State private var message: String?

    private var canControl: Bool { session.isConnected && !session.effectiveWatchOnly }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { session.clipboardEnabled },
                    set: {
                        session.setClipboardEnabled($0)
                        message = nil
                    }
                )) {
                    RCSettingsLabel(icon: .clipboard, tint: RCTint.teal, title: "本次会话同步文本", subtitle: "在本机与被控端之间交换复制的文字")
                }
                .accessibilityIdentifier("clipboard.toggle")
            } footer: {
                Text("仅在你主动粘贴时发送；收到的文本不会自动覆盖本机剪贴板。输入中文时也会经由剪贴板同步到远端。")
            }

            if session.clipboardEnabled {
                Section {
                    PasteButton(payloadType: String.self) { items in
                        guard let text = items.first else { return }
                        message = session.sendClipboard(text)
                            ? "已发送到远端剪贴板，可在远端按粘贴快捷键使用。"
                            : "未发送：请稍后重试，文本不能超过 65535 字节。"
                    }
                    .accessibilityLabel("粘贴并发送到远端")
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(RCColor.textSecondary)
                    }
                } header: {
                    Text("发送到远端")
                }

                Section {
                    if let text = session.receivedText {
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(RCColor.textPrimary)
                            .lineLimit(6)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
                            message = nil
                            ToastCenter.shared.show("已复制到本机剪贴板")
                        } label: {
                            Label("复制到本机", rabbitIcon: .clipboard)
                        }
                        .accessibilityIdentifier("clipboard.copyReceived")
                    } else {
                        Text("远端复制的文本会显示在这里。")
                            .font(.footnote)
                            .foregroundStyle(RCColor.textSecondary)
                    }
                } header: {
                    Text("来自远端")
                }
            }
        }
        .disabled(!canControl)
        .rcGroupedPage()
        .navigationTitle("剪贴板")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 声音

struct SessionAudioPage: View {
    var session: SessionService
    var watchOnly: Bool
    @State private var op = SessionRemoteOpState()

    private var canControl: Bool { session.isConnected && !watchOnly }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { !session.audioMuted },
                    set: { session.setAudioMuted(!$0) }
                )) {
                    RCSettingsLabel(icon: .speaker, tint: RCTint.pink, title: "在本机播放远端声音", subtitle: "通过本机扬声器或耳机播放被控端的系统声音")
                }
                .disabled(!session.isConnected)
                .accessibilityIdentifier("audio.localPlayback")
            }

            if let hostMute = session.hostMuteState, hostMute.supported {
                Section {
                    if canControl {
                        Toggle(isOn: Binding(
                            get: { hostMute.muted },
                            set: { muted in op.run { await session.setRemoteHostMute(muted) } }
                        )) {
                            RCSettingsLabel(title: "被控端静音运行", subtitle: "远端扬声器保持静音，声音只在本机播放")
                        }
                        .disabled(op.busy)
                        .accessibilityIdentifier("audio.hostMute")
                    } else {
                        LabeledContent("远端扬声器", value: hostMute.muted ? "已静音" : "正常外放")
                    }
                } header: {
                    Text("被控端")
                } footer: {
                    Text("适合在办公室或深夜远程时避免被控电脑发出声音。")
                }
            }
        }
        .rcGroupedPage()
        .navigationTitle("声音")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 安全与隐私

struct SessionSecurityPage: View {
    var session: SessionService
    /// 以观看模式发起的会话不提供切换回控制的入口。
    var watchSession: Bool
    @State private var prefs = PrefsStore.shared
    @State private var op = SessionRemoteOpState()
    @State private var confirmLock = false

    private var canControl: Bool { session.isConnected && !session.effectiveWatchOnly && !watchSession }

    var body: some View {
        Form {
            Section {
                shieldHeader
                if let ip = session.localIP { LabeledContent("本机出口 IP", value: ip) }
                if let ip = session.remoteIP { LabeledContent("连接对端 IP", value: ip) }
                if let backend = session.display?.captureBackend { LabeledContent("屏幕采集", value: backend) }
                if let hardware = session.display?.encoderHardware {
                    LabeledContent("视频编码", value: hardware ? "硬件编码" : "软件编码")
                }
                if let fingerprint = session.peerCertFingerprint, !fingerprint.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("对端证书指纹（SHA-256）")
                                .font(.subheadline)
                            Spacer()
                            Button("复制") {
                                UIPasteboard.general.string = fingerprint
                                ToastCenter.shared.show("已复制对端证书指纹")
                            }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                        }
                        Text(fingerprint)
                            .font(.caption2.monospaced())
                            .foregroundStyle(RCColor.textSecondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("连接安全")
            }

            if let privacy = session.privacyState, privacy.supported {
                Section {
                    if canControl {
                        Picker("防窥模式", selection: Binding(
                            get: { privacy.enabled ? (privacy.mode ?? "black") : "off" },
                            set: { mode in op.run { await session.setRemotePrivacyMode(mode) } }
                        )) {
                            RCSettingsLabel(title: "不启用", subtitle: "被控端屏幕正常显示").tag("off")
                            RCSettingsLabel(title: "隐私屏保", subtitle: "被控端显示屏保画面，遮挡你的操作内容").tag("privacy")
                            RCSettingsLabel(title: "黑屏防窥", subtitle: "被控端屏幕保持黑屏").tag("black")
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .disabled(op.busy)
                        .accessibilityIdentifier("security.privacyMode")
                    } else {
                        LabeledContent("远端防窥屏", value: privacy.enabled ? "已开启" : "未开启")
                    }
                } header: {
                    Text("防窥屏")
                } footer: {
                    Text("开启后被控端旁人看不到你的操作，你在本机仍能看到正常画面。")
                }
            }

            if canControl {
                Section {
                    Button(role: .destructive) {
                        confirmLock = true
                    } label: {
                        Label("立即锁定远端屏幕", rabbitIcon: .lock)
                    }
                    .accessibilityIdentifier("security.lockNow")
                    Toggle(isOn: $prefs.lockRemoteOnDisconnect) {
                        RCSettingsLabel(title: "结束会话时自动锁定", subtitle: "主动结束远程控制前锁定被控端屏幕")
                    }
                    .accessibilityIdentifier("security.lockOnDisconnect")
                } header: {
                    Text("锁屏")
                }
            }

            if !watchSession && !session.peerWatchOnly {
                Section {
                    Toggle(isOn: Binding(
                        get: { session.localWatchOnly },
                        set: { session.setWatchOnly($0) }
                    )) {
                        RCSettingsLabel(title: "观看模式", subtitle: "只查看画面，不发送任何键鼠与工具操作")
                    }
                    .disabled(!session.isConnected)
                    .accessibilityIdentifier("hub.watchOnlyToggle")
                }
            }
        }
        .rcGroupedPage()
        .navigationTitle("安全与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("锁定远端屏幕？", isPresented: $confirmLock, titleVisibility: .visible) {
            Button("锁屏", role: .destructive) { session.lockRemoteScreen() }
        } message: {
            Text("锁定后需在被控端输入系统密码解锁，远程画面会显示锁屏界面。")
        }
    }

    private var shieldHeader: some View {
        let verified = session.mutuallyAuthenticated == true
        let tint = verified ? RCColor.online : RCColor.warning
        return HStack(spacing: 12) {
            RCIconTile(icon: .security, tint: tint, size: 40, filled: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verified ? "端到端加密已验证" : (session.isConnected ? "加密通道已建立" : "未连接"))
                    .font(.headline)
                    .foregroundStyle(RCColor.textPrimary)
                Text(verified ? "QUIC 传输 · mTLS 双向证书校验" : "连接成功后显示链路安全信息")
                    .font(.caption)
                    .foregroundStyle(RCColor.textSecondary)
            }
            Spacer(minLength: 8)
            if let badge = SessionService.formatTransportBadge(session.activeTransport, forSecurityShield: true) {
                let direct = SessionService.isDirectTransport(session.activeTransport)
                Text(badge)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(direct ? RCColor.online : RCColor.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((direct ? RCColor.online : RCColor.accent).opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 连接与网络

struct SessionConnectionPage: View {
    var session: SessionService
    var onSwitchConnectionMode: ((ConnectionMode) -> Void)?
    @State private var prefs = PrefsStore.shared

    var body: some View {
        let signal = SessionSignalSnapshot(hud: session.hud)
        Form {
            Section {
                LabeledContent("传输路径", value: SessionHUD.resolvedTransportLabel(from: session.hud, fallbackTransport: session.activeTransport))
                LabeledContent("连接质量") {
                    HStack(spacing: 6) {
                        Circle().fill(signal.quality.color).frame(width: 8, height: 8)
                        Text(signal.qualityText)
                    }
                }
                LabeledContent("往返延迟", value: signal.latencyText)
                if let loss = signal.lossPct {
                    LabeledContent("丢包率", value: String(format: "%.1f%%", loss))
                }
                if let bitrate = (session.hud?["bitrate_kbps"] as? NSNumber)?.doubleValue {
                    LabeledContent("视频码率", value: SessionHUD.formatBitrate(bitrate))
                }
                if let ip = session.remoteIP {
                    LabeledContent("对端地址", value: ip)
                }
                if let diagnostics = session.networkDiagnostics {
                    if let nat = diagnostics.selfNatSummary { LabeledContent("本端 NAT", value: nat) }
                    if let nat = diagnostics.peerNatSummary { LabeledContent("对端 NAT", value: nat) }
                    if let direct = diagnostics.directSummary {
                        LabeledContent("直连诊断", value: direct.text)
                        if let detail = direct.detail {
                            Text(detail)
                                .font(.caption2)
                                .foregroundStyle(RCColor.textSecondary)
                        }
                    }
                }
            } header: {
                Text("当前链路")
            }

            if let onSwitchConnectionMode {
                Section {
                    Picker("连接路由模式", selection: Binding(
                        get: { prefs.connectionMode },
                        set: { mode in
                            guard mode != prefs.connectionMode else { return }
                            onSwitchConnectionMode(mode)
                        }
                    )) {
                        ForEach(ConnectionMode.allCases) { mode in
                            RCSettingsLabel(title: mode.label, subtitle: Self.detail(mode))
                                .tag(mode)
                                .disabled(!mode.isSupportedByCore)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("hub.connectionMode")
                } header: {
                    Text("连接路由模式")
                } footer: {
                    Text("切换后将平滑重建连接并应用新的路由策略，同时保存为默认设置。")
                }
            }
        }
        .rcGroupedPage()
        .navigationTitle("连接与网络")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func detail(_ mode: ConnectionMode) -> String {
        switch mode {
        case .auto: "按网络状况自动选择局域网、P2P 或中继链路"
        case .p2pOnly: "仅尝试局域网与 P2P 直连，不经服务器中继"
        case .tcpRelay: "始终经服务器 TCP 中继，适合限制 UDP 的网络"
        }
    }
}

// MARK: - 界面与布局

struct SessionLayoutPage: View {
    var watchOnly: Bool
    @State private var input = InteractionPrefs.shared
    @State private var prefs = PrefsStore.shared

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        Form {
            if !isPad {
                Section("屏幕方向") {
                    Picker("屏幕方向", selection: $input.orientation) {
                        ForEach(SessionOrientation.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("layout.orientation")
                }
                if !watchOnly {
                    Section {
                        Picker("竖屏布局", selection: $input.portraitLayout) {
                            ForEach(PortraitLayout.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityIdentifier("layout.portraitLayout")
                    } header: {
                        Text("竖屏布局")
                    } footer: {
                        Text("「智能」在精密触控板模式下自动切换为上下分屏触控板，直点触控保持全屏。")
                    }
                }
            }

            Section {
                Picker("停靠位置", selection: $input.toolbarDock) {
                    ForEach(SessionToolbarDock.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("layout.toolbarDock")
                Toggle(isOn: $input.toolbarAutoFade) {
                    RCSettingsLabel(title: "闲置时自动淡出", subtitle: "数秒无操作后降低透明度，减少遮挡")
                }
                .accessibilityIdentifier("layout.autoFade")
                Toggle(isOn: $input.toolbarHideWhenCollapsed) {
                    RCSettingsLabel(title: "收起后完全隐藏", subtitle: "不保留展开把手，画面完整无遮挡")
                }
                .accessibilityIdentifier("layout.hideWhenCollapsed")
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("不透明度")
                        Spacer()
                        Text("\(Int(input.hudAlpha * 100))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(RCColor.textSecondary)
                    }
                    Slider(value: $input.hudAlpha, in: 0.35...1)
                        .accessibilityLabel("工具条不透明度")
                }
                .padding(.vertical, 2)
            } header: {
                Text("顶部工具条")
            } footer: {
                Text("在会话画面上横滑工具条可切换停靠位置；四指轻点画面（外接键盘按 ⌃⌥⌘C）可随时显示或收起工具条。")
            }

            Section {
                Toggle(isOn: $prefs.showHUD) {
                    RCSettingsLabel(title: "显示连接统计", subtitle: "在工具条下方显示延迟、帧率与码率")
                }
                .accessibilityIdentifier("layout.showHUD")
            }
        }
        .rcGroupedPage()
        .navigationTitle("界面与布局")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 诊断与维护

struct SessionDiagnosticsPage: View {
    var session: SessionService
    var device: Device
    var watchOnly: Bool
    @State private var op = SessionRemoteOpState()
    @State private var confirmUpdate = false

    private var canControl: Bool { session.isConnected && !watchOnly }

    var body: some View {
        Form {
            Section("被控端") {
                LabeledContent("设备名称", value: device.name)
                LabeledContent("设备 ID", value: device.displayID)
                if let host = session.hostInfo {
                    LabeledContent("远端核心版本", value: host.os.isEmpty ? "v\(host.version)" : "v\(host.version) · \(host.os)")
                }
            }

            if let host = session.hostInfo, host.isOwnerSession, host.updateCapable, canControl {
                Section {
                    if let progress = session.remoteUpdateStatus, progress.isInProgress {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("正在升级：\(progress.message ?? progress.stage)")
                                    .font(.subheadline)
                                Spacer()
                                if let pct = progress.progressPct {
                                    Text("\(pct)%").font(.subheadline.monospacedDigit())
                                }
                            }
                            if let pct = progress.progressPct {
                                ProgressView(value: Double(pct), total: 100)
                            } else {
                                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 4)
                        Button("取消远程升级", role: .destructive) {
                            op.run { await session.cancelRemoteHostUpdate() }
                        }
                    } else {
                        if let progress = session.remoteUpdateStatus, let message = progress.error ?? progress.message {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(progress.error == nil ? RCColor.textSecondary : RCColor.warning)
                        }
                        Button {
                            confirmUpdate = true
                        } label: {
                            Label("检查被控端更新", rabbitIcon: .download)
                        }
                        .accessibilityIdentifier("diagnostics.remoteUpdate")
                    }
                } header: {
                    Text("远程升级")
                } footer: {
                    Text("安装更新后被控端会重新启动远控服务，当前会话将自动重连。")
                }
                .disabled(op.busy)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { DebugLogStore.shared.isEnabled },
                    set: { DebugLogStore.shared.setEnabled($0) }
                )) {
                    RCSettingsLabel(title: "调试日志输出", subtitle: "每秒记录帧级对账与 P2P 路由诊断")
                }
                .accessibilityIdentifier("hub.debugLog")
                NavigationLink(value: SessionControlRoute.debugLog) {
                    Label("查看与导出调试日志", rabbitIcon: .file)
                }
                .accessibilityIdentifier("hub.debugLogViewer")
            } header: {
                Text("调试日志")
            } footer: {
                Text("排查卡顿、花屏或连接问题时开启，导出后可发送给技术支持；排查结束后建议关闭。")
            }
        }
        .rcGroupedPage()
        .navigationTitle("诊断与维护")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("升级这台被控设备？", isPresented: $confirmUpdate, titleVisibility: .visible) {
            Button("检查并升级") { op.run { await session.triggerRemoteHostUpdate() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将检查适用于「\(device.name)」的官方版本。设备安装更新后会重新启动远控服务。")
        }
    }
}
