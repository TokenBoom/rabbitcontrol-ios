import SwiftUI

/// 远端画面视图:Metal 视图驱动取帧,触控层负责手势与归一化输入映射。
struct RemoteVideoView: View {
    var session: SessionService
    var watchOnly: Bool
    var zoomPan: ZoomPanState
    var inputEnabled = true
    var previewDeviceID: String?
    /// 四指轻点或 ⌃⌥⌘C：显示 / 收起会话工具条。
    var onToggleControls: () -> Void = {}

    @State private var showCaptureHint = false
    @Environment(\.scenePhase) private var phase

    private var streamFps: Int {
        if let fps = session.display?.fps, fps > 0 { return fps }
        if case .negotiated(_, _, let fps, _, _) = session.state, fps > 0 { return fps }
        return 60
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RCColor.stageBg
                MetalVideoView(
                    zoomPan: zoomPan,
                    previewDeviceID: previewDeviceID,
                    targetFps: streamFps,
                    onFourFingerTap: onToggleControls
                )
                if inputEnabled {
                    TouchInputView(
                        session: session,
                        zoomPan: zoomPan,
                        watchOnly: watchOnly,
                        onToggleControls: onToggleControls
                    )
                } else if !watchOnly {
                    SplitCursorOverlayView(
                        zoomPan: zoomPan,
                        leftHeld: session.isSustainedLeftHold,
                        mouseMode: session.mouseMode,
                        cursorShape: session.cursorShape
                    )
                        .allowsHitTesting(false)
                }
                if !zoomPan.hasPresentedFrame {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text("已连接，等待桌面画面…").font(.subheadline.weight(.semibold))
                        if showCaptureHint {
                            Text("长时间没有画面？请在被控端检查「屏幕录制」系统权限。")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .background(RCColor.hudBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                    }
                    .padding(24)
                    .allowsHitTesting(false)
                    .task {
                        try? await Task.sleep(for: .seconds(8))
                        if !Task.isCancelled { showCaptureHint = true }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onDisappear {
                session.releasePressedInput()
            }
            .onChange(of: phase) {
                if phase != .active { session.releasePressedInput() }
            }
        }
    }
}
