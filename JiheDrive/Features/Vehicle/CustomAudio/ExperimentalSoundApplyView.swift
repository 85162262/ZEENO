import SwiftUI
import UniformTypeIdentifiers

/// 试验性音效应用（参考仓库 sound_apply 路由）：选本地音频 → 裁剪编码 → 上传 → 直接写入所选槽位
struct ExperimentalSoundApplyView: View {
    @ObservedObject var store: CustomAudioStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCode = "1"
    @State private var showFileImporter = false
    @State private var editingSource: LocalAudioSource?
    @State private var applySlot: CustomAudioAction?

    private var selectedAction: CustomAudioAction? {
        store.actions.first(where: { $0.code == selectedCode }) ?? store.actions.first
    }

    var body: some View {
        SheetShell(
            title: "试验性音效应用",
            subtitle: "选择本地音频并直接下发到仪表",
            onClose: { dismiss() }
        ) {
            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        SectionHeader("选择音效槽位")
                        AppleCard(padding: 0) {
                            if store.actions.isEmpty {
                                Text(store.loading ? "正在读取…" : "未读取到音效槽位")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.tertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 16)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(Array(store.actions.enumerated()), id: \.element.id) { index, action in
                                        if index > 0 { HairLine(inset: 14) }
                                        Button {
                                            selectedCode = action.code
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: action.code == selectedCode ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 17))
                                                    .foregroundStyle(action.code == selectedCode ? Theme.brand : Theme.tertiary)
                                                Text(soundSlotTitle(action))
                                                    .font(.system(size: 15, weight: .medium))
                                                    .foregroundStyle(Theme.label)
                                                Spacer()
                                                Text(store.currentName(for: action))
                                                    .font(.system(size: 12.5))
                                                    .foregroundStyle(Theme.tertiary)
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 13)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                                    }
                                }
                            }
                        }

                        SectionHeader("选择本地音频")
                        AppleCard(padding: 0) {
                            Button {
                                showFileImporter = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.brand)
                                    Text("选择音频并继续")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Theme.label)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                            .disabled(selectedAction == nil || store.busy != nil)
                        }

                        SoftBanner(
                            text: "这是试验性入口：选好本地音频后可以裁剪、改名，上传成功会直接通过蓝牙写入「\(selectedAction.map(soundSlotTitle) ?? "所选槽位")」并在云端绑定。",
                            icon: "bolt.horizontal.circle.fill",
                            tone: Theme.brand
                        )
                        .padding(.top, 14)

                        Text("需要手机靠近仪表并开启蓝牙；音频最长 60 秒，会自动压缩到仪表 64KB 上限内。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 16)
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.bottom, 32)
                }

                if let busy = store.busy {
                    SoundBusyOverlay(text: busy)
                }
            }
        }
        .task {
            if store.actions.isEmpty { await store.load() }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .sheet(item: $editingSource) { source in
            AudioEditorView(store: store, source: source, applySlot: applySlot)
                .sheetChrome()
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            store.flash("选择音频失败")
        case .success(let urls):
            guard let url = urls.first, let slot = selectedAction else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values?.fileSize, size > 10 * 1024 * 1024 {
                store.flash("本地音频不能超过 10MB")
                return
            }
            let ext = url.pathExtension.isEmpty ? "audio" : url.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("sound-src-\(UUID().uuidString).\(ext)")
            do {
                try FileManager.default.copyItem(at: url, to: dest)
            } catch {
                store.flash("读取本地音频失败")
                return
            }
            let displayName = url.deletingPathExtension().lastPathComponent
            Task { @MainActor in
                let duration = await CustomAudioMP3Encoder.audioDuration(of: dest)
                guard duration >= 0.5 else {
                    try? FileManager.default.removeItem(at: dest)
                    store.flash("所选文件不包含可用的音频")
                    return
                }
                applySlot = slot
                editingSource = LocalAudioSource(url: dest, name: displayName, duration: duration)
            }
        }
    }
}