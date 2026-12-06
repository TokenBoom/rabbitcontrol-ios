import SwiftUI
import UIKit

/// 会话控制中心的侧边面板：iPad 宽屏与远端画面并排显示，iPhone 横屏作为右侧抽屉浮于画面之上。
/// 同屏切换「控制 / 终端 / 文件 / 端口 / 键盘」，控制标签内可进入各分类二级页。
struct SessionInspectorPanel: View {
    enum InspectorTab: String, CaseIterable, Identifiable {
        case hub
        case terminal
        case files
        case portMapping
        case keyboard

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hub: "控制"
            case .terminal: "终端"
            case .files: "文件"
            case .portMapping: "端口"
            case .keyboard: "键盘"
            }
        }

        var headerTitle: String {
            switch self {
            case .hub: "控制中心"
            case .terminal: "远程终端"
            case .files: "文件传输"
            case .portMapping: "端口映射"
            case .keyboard: "远程键盘"
            }
        }

        var icon: RabbitIcon.Name {
            switch self {
            case .hub: .settings
            case .terminal: .terminal
            case .files: .fileTransfer
            case .portMapping: .portMap
            case .keyboard: .keyboard
            }
        }

        init(route: SessionControlRoute?) {
            switch route {
            case .terminal: self = .terminal
            case .files: self = .files
            case .portMapping: self = .portMapping
            case .keyboard: self = .keyboard
            default: self = .hub
            }
        }
    }

    var session: SessionService
    var device: Device
    var watchOnly: Bool
    var startedAt: Date = .now
    @Binding var keyboardVisible: Bool
    var request = SessionControlRequest()
    var onSwitchConnectionMode: ((ConnectionMode) -> Void)? = nil
    var onReplayGuide: (() -> Void)?
    var onClosePanel: () -> Void
    var onExitSession: () -> Void

    @State private var selectedTab: InspectorTab = .hub
    @State private var hubRequest = SessionControlRequest()
    @State private var confirmExit = false

    private var effectiveWatchOnly: Bool { watchOnly || session.effectiveWatchOnly }

    var body: some View {
        VStack(spacing: 0) {
            header

            if !effectiveWatchOnly {
                tabStrip
            }

            Group {
                if effectiveWatchOnly || selectedTab == .hub {
                    SessionControlHub(
                        session: session,
                        device: device,
                        watchOnly: watchOnly,
                        startedAt: startedAt,
                        keyboardVisible: $keyboardVisible,
                        request: hubRequest,
                        embeddedInInspector: true,
                        onSelectInspectorTool: { route in
                            withAnimation(.snappy(duration: 0.18)) {
                                selectedTab = InspectorTab(route: route)
                            }
                        },
                        onSwitchConnectionMode: onSwitchConnectionMode,
                        onReplayGuide: onReplayGuide,
                        onClose: onClosePanel,
                        onExit: onExitSession
                    )
                } else {
                    NavigationStack {
                        toolContent
                            .toolbar(.hidden, for: .navigationBar)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(RCColor.bgPage.ignoresSafeArea())
        .confirmationDialog("结束本次远程协助？", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("结束会话", role: .destructive, action: onExitSession)
            Button("取消", role: .cancel) {}
        }
        .onAppear {
            if !watchOnly, let sid = session.sessionID, session.isConnected {
                ToolService.shared.start(sessionID: sid)
            }
            apply(request)
        }
        .onChange(of: request) { _, newValue in
            apply(newValue)
        }
    }

    private func apply(_ request: SessionControlRequest) {
        let tab = InspectorTab(route: request.route)
        if !effectiveWatchOnly {
            selectedTab = tab
        }
        if tab == .hub {
            hubRequest = request
        }
    }

    @ViewBuilder private var toolContent: some View {
        switch selectedTab {
        case .terminal:
            if session.toolPermissions.allowTerminal {
                TerminalView().modifier(ConnectedTool(session: session))
            } else {
                forbiddenToolPlaceholder(title: "远程终端已被对方禁用")
            }
        case .files:
            if session.toolPermissions.allowFileTransfer {
                FileTransferView(device: device).modifier(ConnectedTool(session: session))
            } else {
                forbiddenToolPlaceholder(title: "文件传输已被对方禁用")
            }
        case .portMapping:
            if session.toolPermissions.allowPortMap {
                PortMappingView(device: device).modifier(ConnectedTool(session: session))
            } else {
                forbiddenToolPlaceholder(title: "端口映射已被对方禁用")
            }
        case .keyboard:
            RemoteKeyboard(session: session, deviceKind: device.kind).modifier(ConnectedTool(session: session))
        case .hub:
            EmptyView()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button("结束", role: .destructive) {
                confirmExit = true
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(RCColor.danger)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .accessibilityLabel("结束远程协助")
            .accessibilityIdentifier("inspector.end")

            Spacer(minLength: 4)

            VStack(spacing: 1) {
                Text(effectiveWatchOnly ? "观看设置" : selectedTab.headerTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RCColor.textPrimary)
                Text(device.name)
                    .font(.caption2)
                    .foregroundStyle(RCColor.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("完成", action: onClosePanel)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RCColor.accent)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .accessibilityIdentifier("inspector.close")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(RCColor.bgWindow)
        .overlay(alignment: .bottom) {
            RCColor.divider.frame(height: 0.5)
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    guard selectedTab != tab else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.snappy(duration: 0.18)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        RabbitIcon(tab.icon, size: 15)
                        Text(tab.title)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? RCColor.accent : RCColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(RCColor.bgWindow)
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.headerTitle)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("inspector.tab.\(tab.rawValue)")
            }
        }
        .padding(3)
        .background(RCColor.bgHover.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RCColor.bgWindow)
        .overlay(alignment: .bottom) {
            RCColor.divider.frame(height: 0.5)
        }
    }

    private func forbiddenToolPlaceholder(title: String) -> some View {
        VStack(spacing: 12) {
            RCInlineErrorView(error: CoreClient.resolveUiError(code: RCErrorCodes.toolForbidden))
                .padding(.horizontal, 16)
            Text(title)
                .font(.caption)
                .foregroundStyle(RCColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RCColor.bgPage)
    }
}
