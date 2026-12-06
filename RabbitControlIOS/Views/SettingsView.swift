import SwiftUI
import UIKit

struct DisplaySettingsView: View {
    @State private var prefs = PrefsStore.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var presetColumns: Int { horizontalSizeClass == .regular ? 5 : 3 }

    private var presetRows: [[PrefsStore.QualityPreset]] {
        let all = PrefsStore.QualityPreset.allCases
        return stride(from: 0, to: all.count, by: presetColumns).map {
            Array(all[$0..<min($0 + presetColumns, all.count)])
        }
    }

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: .display,
                    tint: RCTint.blue,
                    message: "新会话默认采用的画质档位与视频编码，连接后可在会话控制面板中随时调整。"
                ) {
                    HStack(spacing: 6) {
                        RCStatusChip(text: prefs.qualityPreset.rawValue, tone: .accent, showsDot: false)
                        RCStatusChip(text: prefs.preferredCodec.shortLabel, tone: .accent, showsDot: false)
                        RCStatusChip(text: "\(prefs.effectiveFps) fps", tone: .accent, showsDot: false)
                    }
                }
            }

            Section {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(presetRows, id: \.self) { row in
                        GridRow {
                            ForEach(row) { preset in
                                presetTile(preset)
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))

                if prefs.qualityPreset == .custom {
                    Stepper("码率：\(Double(prefs.customBitrateBps) / 1_000_000, specifier: "%.1f") Mbps",
                            value: $prefs.customBitrateBps, in: 1_000_000...150_000_000, step: 1_000_000)
                        .monospacedDigit()
                    Stepper("帧率：\(prefs.customFps) fps", value: $prefs.customFps, in: 15...120, step: 15)
                        .monospacedDigit()
                } else if prefs.qualityPreset == .auto {
                    LabeledContent("码率", value: "10–36 Mbps 自适应")
                    LabeledContent("帧率", value: "\(prefs.effectiveFps) fps")
                }
            } header: {
                Text("画质档位")
            } footer: {
                Text("码率越高画面越清晰，同时占用更多带宽；「自动」会按被控端分辨率与帧率自适应调节。")
            }

            Section {
                Picker("视频编码", selection: $prefs.preferredCodec) {
                    ForEach(VideoCodec.selectablePreferenceCases) { codec in
                        RCSettingsLabel(title: codecTitle(codec), subtitle: codecDetail(codec))
                            .tag(codec)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("settings.preferredCodec")
            } header: {
                Text("视频编码")
            } footer: {
                Text(
                    VideoCodec.isHardwareAV1DecodeSupported
                        ? "支持 AV1 硬件解码与 H.265 高效编码；被控端不支持所选编码时自动安全降级，分辨率默认跟随被控端。"
                        : "默认优先使用 H.265（更省带宽、画质更清晰，被控端不支持时自动回退 H.264）；分辨率默认跟随被控端，下次连接时生效。"
                )
            }

            Section {
                Toggle(isOn: $prefs.stillRefinementEnabled) {
                    RCSettingsLabel(title: "静止画面无损文字锐化", subtitle: "画面静止时补发无损图块，让文字与线条更锐利")
                }
                .accessibilityIdentifier("settings.stillRefinement")
                Toggle(isOn: $prefs.showHUD) {
                    RCSettingsLabel(title: "显示连接统计", subtitle: "在会话画面上叠加延迟、帧率与码率等实时数据")
                }
                .accessibilityIdentifier("settings.showHUD")
            } header: {
                Text("画面显示")
            }
        }
        .rcGroupedPage()
        .navigationTitle("画质与显示")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func presetTile(_ preset: PrefsStore.QualityPreset) -> some View {
        let selected = prefs.qualityPreset == preset
        let spec: String = switch preset {
        case .auto: "自适应"
        case .custom: "手动设置"
        default: "\(preset.bitrateBps / 1_000_000)M · \(preset.fps)fps"
        }
        return Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.2)) { prefs.qualityPreset = preset }
        } label: {
            VStack(spacing: 3) {
                Text(preset.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? RCColor.accent : RCColor.textPrimary)
                Text(spec)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? RCColor.accent.opacity(0.85) : RCColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                selected ? RCColor.accent.opacity(0.1) : LoginPalette.fieldFill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? RCColor.accent : LoginPalette.fieldStroke, lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.rawValue)，\(spec)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings.quality.\(preset.rawValue)")
    }

    private func codecTitle(_ codec: VideoCodec) -> String {
        codec == .hevc ? "\(codec.label) · 推荐" : codec.label
    }

    private func codecDetail(_ codec: VideoCodec) -> String {
        switch codec {
        case .av1: "压缩效率最高、最省流量，需 A17 Pro / M3 及以上机型"
        case .hevc: "画质更清晰、带宽更省，适合大多数场景"
        case .h264: "兼容性最好，适合较旧的被控端"
        }
    }
}

struct ControlSettingsView: View {
    @State private var input = InteractionPrefs.shared

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: .mouse,
                    tint: RCTint.purple,
                    message: "触控映射方式、指针手感与会话屏幕方向的默认值，会话中也可通过控制面板随时切换。"
                )
            }

            Section {
                HStack(spacing: 10) {
                    touchModeCard(.trackpad, icon: .mouse, detail: "像笔记本触控板一样移动指针，适合精细操作")
                    touchModeCard(.directTouch, icon: .cursor, detail: "手指点到哪里就点击哪里，上手更直接")
                }
                .fixedSize(horizontal: false, vertical: true)
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("默认交互模式")
            }

            Section {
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
                    .accessibilityIdentifier("settings.pointerSensitivity")
                }
                .padding(.vertical, 4)

                Toggle(isOn: $input.naturalScroll) {
                    RCSettingsLabel(title: "自然滚动方向", subtitle: "双指滑动时内容跟随手指移动，与 iOS 触屏一致")
                }
                .accessibilityIdentifier("settings.naturalScroll")

                Toggle(isOn: $input.directSwipeScroll) {
                    RCSettingsLabel(title: "直点触控单指滑动滚动", subtitle: "单指滑动直接滚动页面；按住稍作停顿再滑动为拖拽。关闭时单指滑动仅移动指针")
                }
                .accessibilityIdentifier("settings.directSwipeScroll")
            } header: {
                Text("指针与滚动")
            }

            Section {
                if isPad {
                    LabeledContent("屏幕方向", value: "横屏固定")
                } else {
                    segmentedRow("屏幕方向", selection: $input.orientation, options: SessionOrientation.allCases) { $0.label }
                    segmentedRow("竖屏布局", selection: $input.portraitLayout, options: PortraitLayout.allCases) { $0.label }
                }
            } header: {
                Text("会话屏幕")
            } footer: {
                Text(isPad
                    ? "iPad 远控会话固定横屏显示。"
                    : "「智能」布局在精密触控板模式下自动切换为上下分屏触控板，直点触控保持全屏。")
            }
        }
        .rcGroupedPage()
        .navigationTitle("操控方式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func touchModeCard(_ mode: TouchInputMode, icon: RabbitIcon.Name, detail: String) -> some View {
        let selected = input.touchMode == mode
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            guard !selected else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.snappy(duration: 0.2)) { input.touchMode = mode }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    RCIconTile(icon: icon, tint: selected ? RCColor.accent : RCTint.slate, size: 36)
                    Spacer(minLength: 4)
                    ZStack {
                        Circle()
                            .strokeBorder(selected ? RCColor.accent : RCColor.textDisabled, lineWidth: 1.5)
                        if selected {
                            Circle()
                                .fill(RCColor.accent)
                                .padding(4)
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
        .accessibilityIdentifier("settings.touchMode.\(mode.rawValue)")
    }

    private func segmentedRow<Option: Hashable>(
        _ title: String,
        selection: Binding<Option>,
        options: [Option],
        label: @escaping (Option) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.vertical, 4)
    }
}

struct SessionSettingsView: View {
    @State private var prefs = PrefsStore.shared
    @State private var input = InteractionPrefs.shared

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: .remoteAssist,
                    tint: RCTint.teal,
                    message: "连接路由策略、传输加密与会话内的默认同步行为。"
                )
            }

            Section {
                Picker("默认连接模式", selection: $prefs.connectionMode) {
                    ForEach(ConnectionMode.allCases) { item in
                        RCSettingsLabel(title: item.label, subtitle: routeDetail(item))
                            .tag(item)
                            .disabled(!item.isSupportedByCore)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("settings.connectionMode")
            } header: {
                Text("连接路由")
            } footer: {
                if ConnectionMode.tcpRelay.isSupportedByCore {
                    Text("「自动路由」按局域网 → UDP P2P → TCP P2P → mTLS 中继四阶智能连接；启用代理时需使用「自动路由」或「强制 TCP 中继」。")
                } else {
                    Text("当前内核支持自动路由，会按网络状况选择局域网直连、P2P 或中继。")
                }
            }

            Section {
                Toggle(isOn: $input.audioEnabledDefault) {
                    RCSettingsLabel(title: "同步远端声音", subtitle: "在本机播放被控端的系统声音")
                }
                .accessibilityIdentifier("settings.audioDefault")
                Toggle(isOn: $input.clipboardEnabledDefault) {
                    RCSettingsLabel(title: "同步剪贴板", subtitle: "在本机与被控端之间同步复制的文本")
                }
                .accessibilityIdentifier("settings.clipboardDefault")
            } header: {
                Text("会话默认行为")
            } footer: {
                Text("可在会话控制面板中随时切换。")
            }

            Section {
                Toggle(isOn: $prefs.encryptConnection) {
                    RCSettingsLabel(title: "加密连接 (mTLS)", subtitle: "会话流量使用双向 TLS 证书校验加密传输")
                }
                .accessibilityIdentifier("settings.encryptConnection")
                Toggle(isOn: $prefs.lockRemoteOnDisconnect) {
                    RCSettingsLabel(title: "结束后锁定被控端屏幕", subtitle: "主动结束远程会话前自动锁定远端电脑")
                }
                .accessibilityIdentifier("settings.lockOnDisconnect")
            } header: {
                Text("安全")
            }
        }
        .rcGroupedPage()
        .navigationTitle("会话与连接")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func routeDetail(_ mode: ConnectionMode) -> String {
        switch mode {
        case .auto: "按网络状况自动选择局域网、P2P 或中继链路"
        case .p2pOnly: "仅尝试局域网与 P2P 直连，不经服务器中继"
        case .tcpRelay: "始终经服务器 TCP 中继，适合限制 UDP 的网络"
        }
    }
}

struct LocalDeviceSettingsView: View {
    @State private var localDeviceName = LocalDeviceName.customName
    private var runtime: RuntimeService { .shared }
    private var lanService: LANDiscoveryService { .shared }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var ownCode: String? {
        guard let id = runtime.deviceID?.replacingOccurrences(of: " ", with: ""), !id.isEmpty else { return nil }
        return id
    }

    private var signal: (text: String, tone: RCStatusChip.Tone) { runtime.signalStatus }

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: isPad ? .tablet : .phone,
                    tint: RCTint.blue,
                    message: "这台 \(UIDevice.current.model) 登录账号后注册的名称与身份信息。iOS 设备仅作为控制端，不能被远程控制。"
                ) {
                    RCStatusChip(text: signal.text, tone: signal.tone, pulsing: signal.tone == .warning)
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField(LocalDeviceName.defaultName, text: $localDeviceName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onChange(of: localDeviceName) { _, newValue in
                            if newValue.count > LocalDeviceName.maxLength {
                                localDeviceName = String(newValue.prefix(LocalDeviceName.maxLength))
                            }
                            LocalDeviceName.customName = localDeviceName
                        }
                        .accessibilityIdentifier("settings.localDeviceName")
                    Text("\(localDeviceName.count)/\(LocalDeviceName.maxLength)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RCColor.textDisabled)
                }
            } header: {
                Text("本机设备名称")
            } footer: {
                Text("显示在账号设备列表与局域网发现中，留空使用「\(LocalDeviceName.defaultName)」。修改后在下次登录或信令重新连接时生效。")
            }

            Section {
                LabeledContent("本机设备码") {
                    if let ownCode {
                        Button {
                            UIPasteboard.general.string = ownCode
                            ToastCenter.shared.show("已复制本机码")
                        } label: {
                            HStack(spacing: 6) {
                                Text(AssistView.display(ownCode))
                                    .font(.body.monospacedDigit())
                                RabbitIcon(.clipboard, size: 14)
                            }
                            .foregroundStyle(RCColor.accent)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("复制本机设备码 \(AssistView.display(ownCode))")
                        .accessibilityIdentifier("localDevice.copyCode")
                    } else {
                        Text("等待信令分配")
                            .foregroundStyle(RCColor.textSecondary)
                    }
                }
                LabeledContent("设备型号", value: "\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)")
                LabeledContent("局域网发现") {
                    if lanService.localNetworkPermissionDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("未授权，前往设置", destination: url)
                            .foregroundStyle(RCColor.warning)
                    } else {
                        Text("已允许")
                            .foregroundStyle(RCColor.textSecondary)
                    }
                }
            } header: {
                Text("身份与网络")
            } footer: {
                Text("同一局域网内的账号设备会通过 Bonjour 自动发现，并优先使用低延迟的 LAN 直连。")
            }
        }
        .rcGroupedPage()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("本机设备")
        .navigationBarTitleDisplayMode(.inline)
    }
}
