import SwiftUI

/// 消息中心：官方 App 四类消息（车辆 / 系统 / 互动 / 交易），版式沿用几何面板消息页。
/// 顶部四个分类 pill；标题「消息」；副标题按总未读/最近条数切换；
/// 右上「一键已读」「一键清除」（清除需 3 秒内二次确认）；列表展示图标、标题、已读状态、时间与未读圆点。
struct MessageInboxView: View {
    @ObservedObject var store: MessageStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedItem: InboxMessage?
    @State private var working = false
    @State private var clearArmed = false
    @State private var clearArmToken = 0
    @State private var toastText: String?
    @State private var toastToken = 0

    private var category: MessageCategory { store.selected }

    private var subtitle: String {
        if store.loading && store.totalUnread == 0 && store.items(for: category).isEmpty { return "正在读取消息…" }
        if store.error != nil && store.items(for: category).isEmpty { return "消息取不到" }
        if store.totalUnread > 0 { return "\(store.totalUnread) 条未读" }
        let total = MessageCategory.displayOrder.reduce(0) { $0 + store.items(for: $1).count }
        if total > 0 { return "最近 \(total) 条" }
        return "还没有消息"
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
                    categoryBar
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 8)

                    if let error = store.error, store.items.isEmpty {
                        SoftBanner(text: error, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                            .padding(.horizontal, Theme.page)
                            .padding(.top, 4)
                        emptyState(icon: "bell.slash", title: "消息取不到", detail: "下拉重试或稍后再看")
                    } else if store.loading && store.items.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.items.isEmpty {
                        emptyState(icon: category.icon, title: "没有\(category.title)", detail: "官方有新消息时会自动出现")
                    } else {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 10) {
                                ForEach(store.items) { item in
                                    Button {
                                        store.open(item)
                                        selectedItem = item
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
        .sheet(item: $selectedItem) { item in
            MessageDetailView(item: item, category: category)
        }
        .task { await store.refresh(notifyNew: false) }
        .onDisappear {
            Task { await store.markAllReadOnDismiss() }
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MessageCategory.displayOrder) { cat in
                    let on = cat == category
                    let badge = store.noRead(for: cat)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            store.select(cat)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: cat.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(cat.title)
                                .font(.system(size: 14, weight: on ? .semibold : .medium))
                            if badge > 0 {
                                Text("\(badge)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Theme.red))
                            }
                        }
                        .foregroundStyle(on ? Theme.label : Theme.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(on ? Theme.surface : Theme.surfaceAlt.opacity(0.55))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(on ? Theme.separator.opacity(0.45) : Color.clear, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func messageRow(_ item: InboxMessage) -> some View {
        let unread = item.unread && !store.isLocallyRead(item.id)
        return HStack(alignment: .center, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: category.icon)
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
                Text(item.title.isEmpty ? category.title : item.title)
                    .font(.system(size: 15, weight: unread ? .semibold : .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(category == .system ? 4 : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(unread ? "未读" : "已读") · \(shortTime(item.timeText))")
                    .font(.system(size: 12))
                    .foregroundStyle(unread ? Theme.brand : Theme.tertiary)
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
                showToast(ok ? "\(category.title)已清空" : "清除失败：\(store.lastActionError ?? "请求失败")")
            }
            return
        }
        clearArmed = true
        clearArmToken += 1
        let token = clearArmToken
        showToast("再点一次清除全部\(category.title)")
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
    var category: MessageCategory = .vehicle
    @Environment(\.dismiss) private var dismiss

    private var detailText: String {
        if !item.content.isEmpty, item.content != item.title { return item.content }
        if category == .system, !item.content.isEmpty, item.content == item.title { return "" }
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
            title: item.title.isEmpty ? category.title : item.title,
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

                    if !item.actorName.isEmpty || !item.addressText.isEmpty || !item.coordinate.isEmpty || category == .interaction {
                        VStack(alignment: .leading, spacing: 12) {
                            if !item.actorName.isEmpty {
                                detailRow(title: "用户", value: item.actorName + (item.actionText.isEmpty ? "" : " · \(item.actionText)"))
                            }
                            if !item.addressText.isEmpty {
                                detailRow(title: "位置", value: item.addressText)
                            }
                            if !item.coordinate.isEmpty {
                                detailRow(title: "坐标", value: coordinateText)
                            }
                            if !item.quote.isEmpty {
                                detailRow(title: "原文", value: item.quote)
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