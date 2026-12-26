import SwiftUI

/// 音效市场：内置 coui_audio_market.json，支持分类 / 搜索 / 分页 / 试听 / 用作音效
struct AudioMarketView: View {
    @ObservedObject var store: CustomAudioStore
    @Environment(\.dismiss) private var dismiss

    @State private var catalog: [MarketAudio] = AudioMarketCatalog.load()
    @State private var category: String = ""
    @State private var query: String = ""
    @State private var page = 1
    @State private var applyTarget: MarketAudio?

    private let pageSize = 12

    private var categories: [String] {
        [""] + Array(Set(catalog.map(\.category).filter { !$0.isEmpty })).sorted()
    }

    private var visible: [MarketAudio] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalog.filter { item in
            (category.isEmpty || item.category == category)
                && (keyword.isEmpty || (item.name + item.tags + item.author).localizedCaseInsensitiveContains(keyword))
        }
    }

    private var pageItems: [MarketAudio] {
        let start = (page - 1) * pageSize
        guard start >= 0, start < visible.count else { return [] }
        return Array(visible.dropFirst(start).prefix(pageSize))
    }

    var body: some View {
        SheetShell(
            title: "音效市场",
            subtitle: "浏览车友分享的铃声与音效",
            onClose: {
                store.stopPreview()
                dismiss()
            }
        ) {
            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        categoryBar
                        searchCard
                        if pageItems.isEmpty {
                            AppleCard(padding: 0) {
                                Text(catalog.isEmpty ? "音效市场资源读取失败" : "没有找到匹配的音效")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.tertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 16)
                            }
                            .padding(.top, 12)
                        } else {
                            AppleCard(padding: 0) {
                                VStack(spacing: 0) {
                                    ForEach(Array(pageItems.enumerated()), id: \.element.id) { index, item in
                                        if index > 0 { HairLine(inset: 14) }
                                        marketRow(item)
                                    }
                                }
                            }
                            .padding(.top, 12)
                        }
                        pager
                        Text("市场音效来自第三方铃声站，仅供个人非商业试听与使用；\n「用作音效」会裁剪前 60 秒、转成仪表 MP3 并上传到我的音效。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 16)
                            .padding(.horizontal, 8)
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.bottom, 32)
                }

                if let busy = store.busy {
                    SoundBusyOverlay(text: busy)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toast {
                    ToastView(text: toast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                }
            }
        }
        .onAppear {
            if catalog.isEmpty { catalog = AudioMarketCatalog.load() }
        }
        .onChange(of: category) { _ in page = 1 }
        .onChange(of: query) { _ in page = 1 }
        .sheet(item: $applyTarget) { item in
            SlotSelectSheet(store: store, title: "选择音效槽位", subtitle: "把「\(item.name)」设置到") { action in
                applyTarget = nil
                Task {
                    let ok = await store.applyMarket(item, to: action)
                    if ok { dismiss() }
                }
            }
            .sheetChrome()
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { value in
                    let selected = value == category
                    Button {
                        category = value
                    } label: {
                        Text(value.isEmpty ? "全部" : value)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected ? .white : Theme.label)
                            .padding(.horizontal, 13)
                            .frame(height: 32)
                            .background(
                                Capsule().fill(selected ? Theme.brand : Theme.surface)
                            )
                    }
                    .buttonStyle(PressableStyle(scale: 0.96, brightness: 0))
                }
            }
            .padding(.vertical, 12)
        }
    }

    private var searchCard: some View {
        AppleCard(padding: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                TextField("搜索音效名称 / 标签 / 作者", text: $query)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.tertiary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func marketRow(_ item: MarketAudio) -> some View {
        let previewId = "market-" + item.id
        let playing = store.isPlaying(previewId)
        return HStack(alignment: .center, spacing: 10) {
            Button {
                store.togglePreview(id: previewId, url: URL(string: item.url))
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.surfaceAlt))
            }
            .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
            .accessibilityLabel(playing ? "暂停试听" : "试听")

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                Text(subtitle(item))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(item.durationText)
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiary)

            Button("用作音效") {
                store.stopPreview()
                applyTarget = item
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Theme.brand))
            .buttonStyle(PressableStyle(scale: 0.94, brightness: 0.02))
            .disabled(store.busy != nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func subtitle(_ item: MarketAudio) -> String {
        var pieces: [String] = []
        if !item.category.isEmpty { pieces.append(item.category) }
        if !item.author.isEmpty { pieces.append(item.author) }
        if !item.tags.isEmpty { pieces.append(item.tags) }
        return pieces.joined(separator: " · ")
    }

    private var pager: some View {
        let totalPages = max(1, Int(ceil(Double(visible.count) / Double(pageSize))))
        return HStack(spacing: 12) {
            Button("上一页") { page = max(1, page - 1) }
                .disabled(page <= 1)
            Spacer()
            Text("第 \(min(page, totalPages)) / \(totalPages) 页 · 共 \(visible.count) 条")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            Spacer()
            Button("下一页") { page = min(totalPages, page + 1) }
                .disabled(page >= totalPages)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 6)
        .padding(.top, 14)
    }
}

// MARK: - 槽位选择（市场 / 试验性入口复用）

struct SlotSelectSheet: View {
    @ObservedObject var store: CustomAudioStore
    let title: String
    let subtitle: String
    let onPick: (CustomAudioAction) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetShell(title: title, subtitle: subtitle, onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if store.actions.isEmpty {
                        SoftBanner(
                            text: "未读取到音效槽位，请返回车机音效页刷新重试。",
                            icon: "info.circle.fill",
                            tone: Theme.brand
                        )
                        .padding(.top, 16)
                    } else {
                        AppleCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(store.actions.enumerated()), id: \.element.id) { index, action in
                                    if index > 0 { HairLine(inset: 14) }
                                    Button {
                                        dismiss()
                                        onPick(action)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Text(soundSlotTitle(action))
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundStyle(Theme.label)
                                            Spacer()
                                            Text(store.currentName(for: action))
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(Theme.tertiary)
                                                .lineLimit(1)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Theme.tertiary)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 14)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                    Text("选择后会先连接仪表蓝牙写入音效，收到确认后再同步到云端。")
                        .font(Theme.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)
                }
                .padding(.horizontal, Theme.page)
                .padding(.bottom, 32)
            }
        }
        .task {
            if store.actions.isEmpty { await store.load() }
        }
    }
}