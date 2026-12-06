import SwiftUI
import UIKit

struct AssistHistoryItem: Identifiable, Equatable {
    let raw: String
    let isNineDigits: Bool
    let formatted: String
    let deviceName: String?
    let deviceOnline: Bool?
    let icon: RabbitIcon.Name

    var id: String { raw }
    var title: String { deviceName ?? formatted }
    var kindLabel: String {
        if deviceName != nil { return formatted }
        return isNineDigits ? "设备 ID" : "IP 直连"
    }

    init(raw: String, devices: [AccountDevice]) {
        self.raw = raw
        let compact = raw.replacingOccurrences(of: " ", with: "")
        isNineDigits = compact.count == 9 && compact.allSatisfy(\.isNumber)
        formatted = isNineDigits ? AssistView.display(compact) : raw
        let matched = isNineDigits
            ? devices.first { $0.deviceID.replacingOccurrences(of: " ", with: "") == compact }
            : nil
        deviceName = matched?.displayName
        deviceOnline = matched?.online
        icon = matched.map { Device.Kind(osString: $0.os).icon } ?? (isNineDigits ? .computer : .server)
    }
}

struct AssistHistoryRow: View {
    var item: AssistHistoryItem
    var recency: String?
    var isFavorite: Bool
    var isSelected = false
    var onSelect: () -> Void
    var onToggleFavorite: () -> Void

    private var subtitle: String {
        [item.kindLabel, recency].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                HStack(spacing: 12) {
                    RCIconTile(
                        icon: item.icon,
                        tint: isSelected ? RCColor.accent : (item.deviceName != nil ? RCTint.blue : RCTint.slate),
                        size: 36
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSelected ? RCColor.accent : RCColor.textPrimary)
                                .lineLimit(1)
                            if let online = item.deviceOnline {
                                Circle()
                                    .fill(online ? RCColor.online : RCColor.textDisabled)
                                    .frame(width: 6, height: 6)
                                    .accessibilityLabel(online ? "在线" : "离线")
                            }
                        }
                        Text(subtitle)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(RCColor.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("填入连接目标")

            Button(action: onToggleFavorite) {
                RabbitIcon(isFavorite ? .starFilled : .star, size: 16)
                    .foregroundStyle(isFavorite ? RCColor.warning : RCColor.textDisabled)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isFavorite ? "取消收藏 \(item.formatted)" : "收藏 \(item.formatted)")
        }
    }
}

struct ConnectionHistoryView: View {
    var onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var history = TargetHistory.shared
    @State private var confirmClear = false
    private var auth: AuthService { .shared }

    private var recentOnly: [String] {
        history.recent.filter { !history.favorites.contains($0) }
    }

    var body: some View {
        List {
            if !history.favorites.isEmpty {
                Section {
                    ForEach(history.favorites, id: \.self) { raw in
                        row(raw)
                    }
                } header: {
                    Text("收藏（\(history.favorites.count)）")
                }
            }
            if !recentOnly.isEmpty {
                Section {
                    ForEach(recentOnly, id: \.self) { raw in
                        row(raw)
                    }
                } header: {
                    Text("最近连接（\(recentOnly.count)）")
                } footer: {
                    Text("自动保留最近 12 次成功连接的目标。左滑可删除，右滑可收藏。")
                }
            }
        }
        .rcGroupedPage()
        .overlay {
            if history.ordered.isEmpty {
                emptyState
            }
        }
        .navigationTitle("连接记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !history.recent.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") { confirmClear = true }
                        .accessibilityIdentifier("history.clear")
                }
            }
        }
        .confirmationDialog("清空最近连接记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空最近连接", role: .destructive) {
                withAnimation(.snappy(duration: 0.25)) { history.clearRecent() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("收藏的目标会保留。")
        }
    }

    private func row(_ raw: String) -> some View {
        let favorite = history.isFavorite(raw)
        return AssistHistoryRow(
            item: AssistHistoryItem(raw: raw, devices: auth.devices),
            recency: history.lastConnectedText(raw),
            isFavorite: favorite,
            onSelect: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onSelect(raw)
                dismiss()
            },
            onToggleFavorite: {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.snappy(duration: 0.25)) { history.toggleFavorite(raw) }
            }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                withAnimation(.snappy(duration: 0.25)) { history.remove(raw) }
            } label: {
                Label("删除", rabbitIcon: .trash)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { history.toggleFavorite(raw) }
            } label: {
                Label(favorite ? "取消收藏" : "收藏", rabbitIcon: favorite ? .star : .starFilled)
            }
            .tint(RCColor.warning)
        }
        .accessibilityIdentifier("history.row.\(raw)")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            RCIconTile(icon: .history, tint: RCTint.slate, size: 56)
            Text("暂无连接记录")
                .font(.headline)
                .foregroundStyle(RCColor.textPrimary)
            Text("成功建立远程会话后，目标会自动保存在这里，点选即可一键回填。")
                .font(.footnote)
                .foregroundStyle(RCColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .padding(24)
        .accessibilityElement(children: .combine)
    }
}
