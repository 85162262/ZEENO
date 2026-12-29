import SwiftUI
import UniformTypeIdentifiers

struct LocalAudioSource: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let duration: Double
}

func soundSlotTitle(_ action: CustomAudioAction) -> String {
    switch action.code {
    case "1": return "开机音效"
    case "2": return "关机音效"
    case "3": return "报警音效"
    case "4": return "Hello音效"
    default: return action.name.isEmpty ? "音效\(action.code)" : action.name
    }
}

/// 车辆设置 → 音效 → 音效设置：车机音效页（音效市场 / 试验性音效应用 / 上传本地音频 / 当前音效 / 我的音效）
struct CustomAudioView: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store: CustomAudioStore
    @State private var showMarket = false
    @State private var showExperimental = false
    @State private var showFileImporter = false
    @State private var showRecorder = false
    @State private var pickerAction: CustomAudioAction?
    @State private var editingSource: LocalAudioSource?
    @State private var editorApplySlot: CustomAudioAction?
    @State private var deleteTarget: CustomAudioEffect?

    init(vehicle: Vehicle) {
        self.vehicle = vehicle
        _store = StateObject(wrappedValue: CustomAudioStore(vehicle: vehicle))
    }

    var body: some View {
        SheetShell(
            title: "车机音效",
            subtitle: vehicle.name,
            onClose: {
                store.stopPreview()
                dismiss()
            },
            trailing: {
                Button {
                    store.stopPreview()
                    Task { await store.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
                .disabled(store.loading)
                .accessibilityLabel("刷新")
            }
        ) {
            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        marketCards
                        uploadSection
                        currentSection
                        mySoundsSection

                        if let error = store.error {
                            SoftBanner(text: error, tone: Theme.orange)
                                .padding(.top, 14)
                        }

                        Text("选择音效后会先通过蓝牙写入仪表，再同步到云端。\n请保持手机靠近车辆并开启蓝牙。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 18)
                            .padding(.horizontal, 10)
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.bottom, 36)
                }

                if store.loading && store.setting == nil {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.15)
                        Text("正在读取车机音效…")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.groupedBackground.opacity(0.86))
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
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Motion.spring, value: store.toast)
        }
        .task { await store.load() }
        .fullScreenCover(isPresented: $showMarket) {
            AudioMarketView(store: store)
        }
        .fullScreenCover(isPresented: $showExperimental) {
            ExperimentalSoundApplyView(store: store)
        }
        .sheet(item: $pickerAction) { action in
            SoundPickerSheet(store: store, action: action)
                .sheetChrome()
        }
        .sheet(item: $editingSource) { source in
            AudioEditorView(store: store, source: source, applySlot: editorApplySlot)
                .sheetChrome()
        }
        .sheet(isPresented: $showRecorder) {
            AudioRecorderView { source in
                showRecorder = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    editorApplySlot = nil
                    editingSource = source
                }
            }
            .sheetChrome(detents: [.large])
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .confirmationDialog(
            "删除「\(deleteTarget?.showName ?? "")」？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                let target = deleteTarget
                deleteTarget = nil
                if let target {
                    Task { await store.delete(target) }
                }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("删除后仪表和云端都会移除这条自定义音效。")
        }
    }

    // MARK: - 顶部两个入口

    private var marketCards: some View {
        AppleCard(padding: 0) {
            VStack(spacing: 0) {
                navRow(title: "音效市场", desc: "浏览车友分享的铃声与音效") {
                    showMarket = true
                }
                HairLine(inset: 14)
                navRow(title: "试验性音效应用", desc: "选择本地音频并直接下发到仪表") {
                    showExperimental = true
                }
            }
        }
        .padding(.top, 12)
    }

    private func navRow(title: String, desc: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.label)
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
    }

    // MARK: - 上传本地音频

    private var uploadSection: some View {
        VStack(spacing: 0) {
            SectionHeader("制作自定义音效")
            AppleCard(padding: 0) {
                VStack(spacing: 0) {
                    Button {
                        showRecorder = true
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Theme.brand.opacity(0.12))
                                    .frame(width: 38, height: 38)
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.brand)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("现场录音")
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(Theme.label)
                                Text("录下你的专属提示音，最长 60 秒，可裁剪")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.tertiary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))

                    HairLine(inset: 14)

                    Button {
                        showFileImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Theme.surfaceAlt)
                                    .frame(width: 38, height: 38)
                                Image(systemName: "folder.fill.badge.plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("选择音频文件")
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(Theme.label)
                                Text("从文件 App 选择已有音频并上传")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.tertiary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                }
            }
        }
    }

    // MARK: - 当前音效

    private var currentSection: some View {
        VStack(spacing: 0) {
            SectionHeader("当前音效")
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
                            slotRow(action)
                        }
                    }
                }
            }
        }
    }

    private func slotRow(_ action: CustomAudioAction) -> some View {
        Button {
            store.stopPreview()
            pickerAction = action
        } label: {
            HStack(spacing: 12) {
                Text(soundSlotTitle(action))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 8)
                Text(store.currentName(for: action))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
    }

    // MARK: - 我的音效

    private var mySoundsSection: some View {
        VStack(spacing: 0) {
            SectionHeader("我的音效")
            if store.audioList.isEmpty {
                AppleCard(padding: 0) {
                    Text(store.loading ? "正在读取…" : "还没有自定义音效，点上方「选择音频并上传」添加")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 16)
                }
            } else {
                AppleCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(store.audioList.enumerated()), id: \.element.id) { index, effect in
                            if index > 0 { HairLine(inset: 14) }
                            audioRow(effect)
                        }
                    }
                }
            }
        }
    }

    private func audioRow(_ effect: CustomAudioEffect) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(effect.showName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                if effect.audioNo > 0 {
                    Text("音效编号 \(effect.audioNo)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            Spacer(minLength: 8)
            Button {
                store.togglePreview(effect: effect)
            } label: {
                Image(systemName: store.isPlaying(effect.id) ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.surfaceAlt))
            }
            .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
            .disabled(effect.url == nil)
            .opacity(effect.url == nil ? 0.4 : 1)
            .accessibilityLabel(store.isPlaying(effect.id) ? "暂停试听" : "试听")

            Button {
                deleteTarget = effect
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.surfaceAlt))
            }
            .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
            .disabled(store.busy != nil)
            .accessibilityLabel("删除")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - 文件选择

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            store.flash("选择音频失败")
        case .success(let urls):
            guard let url = urls.first else { return }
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
                editorApplySlot = nil
                editingSource = LocalAudioSource(url: dest, name: displayName, duration: duration)
            }
        }
    }
}

// MARK: - 槽位选择 Sheet

struct SoundPickerSheet: View {
    @ObservedObject var store: CustomAudioStore
    let action: CustomAudioAction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let options = store.options(for: action)
        SheetShell(
            title: soundSlotTitle(action),
            subtitle: "选择要设置的自定义音效",
            onClose: { dismiss() }
        ) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if options.isEmpty {
                        SoftBanner(
                            text: "暂无可选音效。请先回到车机音效页，上传本地音频或从音效市场添加。",
                            icon: "info.circle.fill",
                            tone: Theme.brand
                        )
                        .padding(.top, 16)
                    } else {
                        AppleCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(options.enumerated()), id: \.element.id) { index, effect in
                                    if index > 0 { HairLine(inset: 14) }
                                    optionRow(effect)
                                }
                            }
                        }
                        .padding(.top, 12)
                    }
                    Text("选择后会先通过蓝牙把音效写入仪表，收到仪表确认后再同步到云端。")
                        .font(Theme.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)
                        .padding(.horizontal, 12)
                }
                .padding(.horizontal, Theme.page)
                .padding(.bottom, 32)
            }
        }
    }

    private func optionRow(_ effect: CustomAudioEffect) -> some View {
        let selected = !action.audioId.isEmpty && action.audioId == effect.audioId
        return HStack(spacing: 10) {
            Button {
                store.togglePreview(effect: effect)
            } label: {
                Image(systemName: store.isPlaying(effect.id) ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.surfaceAlt))
            }
            .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
            .disabled(effect.url == nil)
            .opacity(effect.url == nil ? 0.4 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(effect.showName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                if effect.audioNo > 0 {
                    Text("音效编号 \(effect.audioNo)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            Spacer(minLength: 6)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.brand)
            }
            Button("设置") {
                store.stopPreview()
                dismiss()
                Task { await store.apply(effect: effect, to: action) }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Theme.brand))
            .buttonStyle(PressableStyle(scale: 0.94, brightness: 0.02))
            .disabled(store.busy != nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

// MARK: - 进度遮罩

struct SoundBusyOverlay: View {
    let text: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .scaleEffect(1.15)
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: 300)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.surface)
                    .shadow(color: Theme.softShadow, radius: 24, x: 0, y: 8)
            )
            .padding(.horizontal, 32)
        }
    }
}