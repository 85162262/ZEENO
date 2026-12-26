import SwiftUI

/// 消息中心：按几何面板消息页替换。
/// 标题「消息」；副标题按未读数/最近条数切换；顶部「一键已读」「一键清除」（清除需 3 秒内二次确认）；
/// 车辆消息列表（铃铛图标 + 标题 + 时间 + 未读圆点）；详情展示正文、位置、坐标、缩略图。
struct MessageInboxView: View {
    @ObservedObject var store: MessageStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: InboxMessage?
    @State private var working = false
    @State private var clearArmed = false
    @State private var clearArmToken = 0
    @State private var toastText: String?
    @State private var toastToken = 0
    @State private var openedLocally = false

    private var subtitle: String {
        if store.loading && store.items.isEmpty { return "正在读取消息…" }
        if store.error != nil && store.items.isEmpty { return "消息取不到" }
        if store.noRead > 0 && store.items.isEmpty { return "\(store.noRead) 条未读 · 列表暂未取到" }
        if store.noRead > 0 { return "\(store.noRead) 条未读" }
        if store.items.isEmpty { return "还没取到（要填账号 id 才查得了）" }
        return "最近 \(store.items.count) 条"
    }

    var body: some View {
        SheetShell(
            title: "消息",
            subtitle: subtitle,
            onClose: { dismiss() },
            trailing: {
                HStack(spacing: 8) {
                    headerButton(
                        icon: "checkmark.circle",
                        label: "一键已读",
                        disabled: working || (store.items.isEmpty && store.noRead == 0),
                        tint: nil
                    ) {
                        Task {
                            working = true
                            let ok = await store.markAllRead()
                            working = false
                            showToast(ok ? "已全部标为已读" : "标为已读失败：\(store.lastActionError ?? "请求失败")")
                        }
                    }
                    headerButton(
                        icon: "trash",
                        label: clearArmed ? "再点一次清除" : "一键清除",
                        disabled: working || (store.items.isEmpty && store.noRead == 0),
                        tint: clearArmed ? Theme.orange : nil
                    ) {
                        handleClearTapped()
                    }
                }
            }
        ) {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if let error = store.error, store.items.isEmpty {
                        SoftBanner(text: error, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                            .padding(.horizontal, Theme.page)
                            .padding(.top, 4)
                        emptyState(icon: "bell.slash", title: "消息取不到", detail: "下拉重试或稍后再看")
                    } else if store.loading && store.items.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.items.isEmpty {
                        emptyState(icon: "bell", title: "没有消息", detail: subtitle)
                    } else {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 10) {
                                ForEach(store.items) { item in
                                    Button {
                                        store.open(item)
                                        openedLocally = true
                                        selected = item
                                    } label: {
                                        messageRow(item)
                                    }
                                    .buttonStyle(PressableStyle(scale: 0.995, brightness: 0))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                            .padding(.bottom, 32)
                        }
                        .refreshable { await store.refresh(notifyNew: false) }
                    }
                }

                if let toastText {
                    Text(toastText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.82)))
                        .padding(.bottom, 24)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .sheetChrome(detents: [.large])
        .sheet(item: $selected) { item in
            MessageDetailView(item: item)
        }
        .task { await store.refresh(notifyNew: false) }
        .onDisappear {
            guard openedLocally else { return }
            Task { await store.markAllReadOnDismiss() }
        }
    }

    private func messageRow(_ item: InboxMessage) -> some View {
        let unread = item.unread && !store.isLocallyRead(item.id)
        return HStack(alignment: .center, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(unread ? Theme.brand : Theme.tertiary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.surfaceAlt))
                if unread {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Theme.surface, lineWidth: 1.5))
                        .offset(x: 1, y: -1)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title.isEmpty ? "消息" : item.title)
                    .font(.system(size: 15, weight: unread ? .semibold : .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(shortTime(item.timeText))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(alignment: .leading) {
            if unread {
                Capsule()
                    .fill(Theme.brand)
                    .frame(width: 3, height: 22)
                    .padding(.leading, 3)
            }
        }
    }

    private func shortTime(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 16 else { return text }
        // 兼容 "2026-12-27 10:20:30" / "2026/12/27 10:20" 等格式：优先保留月日时分
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let day = parts[0].split(whereSeparator: { $0 == "-" || $0 == "/" }).suffix(2).joined(separator: "-")
            let clock = parts[1].split(separator: ":").prefix(2).joined(separator: ":")
            if !day.isEmpty, !clock.isEmpty { return "\(day) \(clock)" }
        }
        return String(text.prefix(16))
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.tertiary)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.label)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func headerButton(icon: String, label: String, disabled: Bool, tint: Color?, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(disabled ? Theme.tertiary : (tint ?? Theme.secondary))
                .frame(width: 32, height: 32)
                .background(Circle().fill(tint?.opacity(0.16) ?? Theme.surfaceAlt))
        }
        .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private func handleClearTapped() {
        if clearArmed {
            clearArmed = false
            clearArmToken += 1
            Task {
                working = true
                let ok = await store.deleteAll()
                working = false
                showToast(ok ? "消息已清空" : "清除失败：\(store.lastActionError ?? "请求失败")")
            }
            return
        }
        clearArmed = true
        clearArmToken += 1
        let token = clearArmToken
        showToast("再点一次清除全部消息")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if clearArmToken == token, clearArmed { clearArmed = false }
        }
    }

    private func showToast(_ text: String) {
        toastText = text
        toastToken += 1
        let token = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if toastToken == token { toastText = nil }
        }
    }
}

/// 消息详情：标题 = 消息标题，副标题 = 时间；依次展示正文、位置、坐标、缩略图。
struct MessageDetailView: View {
    let item: InboxMessage
    @Environment(\.dismiss) private var dismiss

    private var detailText: String {
        if !item.content.isEmpty, item.content != item.title { return item.content }
        return ""
    }

    private var coordinateText: String {
        let parts = item.coordinate.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard parts.count >= 2 else { return item.coordinate }
        return "\(parts[0]), \(parts[1])"
    }

    var body: some View {
        SheetShell(
            title: item.title.isEmpty ? "消息" : item.title,
            subtitle: item.timeText,
            onClose: { dismiss() }
        ) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if !detailText.isEmpty {
                        Text(detailText)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.label)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.surface)
                            )
                    }

                    if !item.addressText.isEmpty || !item.coordinate.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            if !item.addressText.isEmpty {
                                detailRow(title: "位置", value: item.addressText)
                            }
                            if !item.coordinate.isEmpty {
                                detailRow(title: "坐标", value: coordinateText)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.surface)
                        )
                    }

                    if let url = item.imageURL {
                        CachedRemoteImage(url: url, contentMode: .fill)
                            .frame(height: 180)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
        }
        .sheetChrome(detents: [.large])
    }

    private func detailRow(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(value)
                .font(.system(size: 15))
                .foregroundStyle(Theme.label)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}