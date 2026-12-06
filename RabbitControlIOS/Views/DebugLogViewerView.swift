import SwiftUI
import UIKit

/// 控制端调试日志实时查看、复制、分享导出与清理页面。
struct DebugLogViewerView: View {
    @State private var debugStore = DebugLogStore.shared
    @State private var tailText = ""
    @State private var totalBytes: UInt64 = 0
    @State private var logURLs: [URL] = []
    @State private var confirmClear = false

    private static let previewLineLimit = 40

    private var debugLogBinding: Binding<Bool> {
        Binding(
            get: { debugStore.isEnabled },
            set: { newValue in
                debugStore.setEnabled(newValue)
                Task { await refreshSnapshot() }
            }
        )
    }

    private var previewText: String {
        let lines = tailText.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(Self.previewLineLimit).joined(separator: "\n")
    }

    var body: some View {
        Form {
            Section {
                RCPageHeader(
                    icon: .terminalFollow,
                    tint: RCTint.slate,
                    message: "按 1 秒周期记录网络打洞（Route C P2P）、码率调控与解码帧率对账日志，用于排查连接与画质问题。"
                ) {
                    RCStatusChip(
                        text: debugStore.isEnabled ? "记录中" : "未开启",
                        tone: debugStore.isEnabled ? .positive : .neutral,
                        pulsing: debugStore.isEnabled
                    )
                }
            }

            Section {
                Toggle(isOn: debugLogBinding) {
                    RCSettingsLabel(title: "调试日志输出", subtitle: "1 秒帧级对账，关闭时零写入开销")
                }
                .accessibilityIdentifier("debugLog.toggle")

                LabeledContent("日志文件大小", value: DebugLogStore.formattedByteSize(totalBytes))
                    .monospacedDigit()

                LabeledContent("存储位置", value: "应用私有目录（不随 iCloud 备份）")
            } footer: {
                if debugStore.requiresRelaunchToFullyStopCoreLogger {
                    Text("已关闭调试日志偏好；本次启动已激活的底层内核采样将在下次打开应用后完全停止。")
                } else {
                    Text("主日志文件名为 debug-client.log（超出 16 MB 自动轮转为 debug-client.log.1），内核开关事件记录在 debug-host.log。")
                }
            }

            if !logURLs.isEmpty {
                Section("导出与管理") {
                    ShareLink(items: logURLs) {
                        RCSettingsLabel(
                            icon: .download,
                            tint: RCTint.blue,
                            title: logURLs.count == 1 ? "分享导出 \(logURLs[0].lastPathComponent)" : "分享导出全部日志",
                            value: logURLs.count == 1 ? nil : "\(logURLs.count) 个文件"
                        )
                    }
                    .accessibilityIdentifier("debugLog.share")

                    Button {
                        UIPasteboard.general.string = tailText
                        ToastCenter.shared.show("已复制最近调试日志")
                    } label: {
                        RCSettingsLabel(icon: .clipboard, tint: RCTint.teal, title: "复制最近日志内容")
                    }
                    .disabled(tailText.isEmpty)
                    .accessibilityIdentifier("debugLog.copy")

                    Button {
                        confirmClear = true
                    } label: {
                        RCSettingsLabel(icon: .trash, tint: RCTint.red, title: "清空本地调试日志", titleTint: RCColor.danger)
                    }
                    .accessibilityIdentifier("debugLog.clear")
                }
            }

            Section {
                logPreview
                    .rcClearRow()
            } header: {
                HStack {
                    Text("最新日志预览")
                    Spacer()
                    if !tailText.isEmpty {
                        Text("最近 \(Self.previewLineLimit) 行 · 实时刷新")
                    }
                }
            }
        }
        .rcGroupedPage()
        .navigationTitle("诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清空全部本地调试日志？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空日志", role: .destructive) {
                DebugLogStore.clearLogs()
                tailText = ""
                totalBytes = 0
                logURLs = []
                ToastCenter.shared.show("已清空调试日志")
            }
            Button("取消", role: .cancel) {}
        }
        .task {
            while !Task.isCancelled {
                await refreshSnapshot()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private var logPreview: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if tailText.isEmpty {
            VStack(spacing: 8) {
                RabbitIcon(.terminal, size: 26)
                    .foregroundStyle(RCColor.textDisabled)
                Text(debugStore.isEnabled ? "已开启日志记录，建立远控连接后将在此实时刷新 1 秒对账日志…" : "当前暂无调试日志。开启上方开关并连接远端设备后自动记录。")
                    .font(.footnote)
                    .foregroundStyle(RCColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 26)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(RCColor.bgWindow, in: shape)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                Text(previewText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(hex: 0xD5DEEA))
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x111722), in: shape)
            .overlay {
                shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            }
        }
    }

    private func refreshSnapshot() async {
        let snapshot = await Task.detached(priority: .utility) {
            let bytes = DebugLogStore.totalLogBytes()
            let urls = DebugLogStore.existingLogFileURLs()
            let tail = DebugLogStore.readTailText(maxBytes: 32 * 1024)
            return (bytes, urls, tail)
        }.value
        totalBytes = snapshot.0
        logURLs = snapshot.1
        tailText = snapshot.2
    }
}
