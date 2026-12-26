import AVFoundation
import SwiftUI

/// 本地音频裁剪 + 编码 + 上传；可选在上传后直接写入指定槽位（试验性音效应用）。
struct AudioEditorView: View {
    @ObservedObject var store: CustomAudioStore
    let source: LocalAudioSource
    let applySlot: CustomAudioAction?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var start: Double = 0
    @State private var end: Double
    @State private var busyText: String?
    @State private var errorText: String?
    @State private var previewing = false
    @State private var previewPlayer: AVAudioPlayer?
    @State private var previewTask: Task<Void, Never>?

    init(store: CustomAudioStore, source: LocalAudioSource, applySlot: CustomAudioAction?) {
        self.store = store
        self.source = source
        self.applySlot = applySlot
        let total = max(0.5, source.duration)
        let initialEnd = min(total, CustomAudioMP3Encoder.maxDuration)
        _name = State(initialValue: String(source.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)))
        _end = State(initialValue: initialEnd)
    }

    private var total: Double { max(0.5, source.duration) }
    private var maxEnd: Double { min(total, start + CustomAudioMP3Encoder.maxDuration) }
    private var clipDuration: Double { max(0.1, end - start) }
    private var displayEnd: Double { max(end, start + 0.5) }
    private var isWorking: Bool { busyText != nil || store.busy != nil }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SheetShell(
            title: applySlot == nil ? "上传本地音频" : "试验性音效应用",
            subtitle: applySlot.map { "将设置到「\(soundSlotTitle($0))」" } ?? "最长 60 秒，自动压成仪表 MP3",
            onClose: {
                stopPreview()
                dismiss()
            }
        ) {
            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        infoCard
                        if applySlot != nil {
                            SoftBanner(
                                text: "上传成功后会自动连接仪表蓝牙并写入「\(soundSlotTitle(applySlot!))」，再同步到云端。",
                                icon: "bolt.horizontal.circle.fill",
                                tone: Theme.brand
                            )
                            .padding(.top, 12)
                        }
                        trimCard
                        previewCard
                        uploadButton

                        if let errorText {
                            SoftBanner(text: errorText, tone: Theme.orange)
                                .padding(.top, 14)
                        }

                        Text("音频最长 60 秒；会自动裁剪并转成 11025Hz 双声道 MP3，\n压缩到仪表 64KB 传输上限以内后上传。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 16)
                            .padding(.horizontal, 8)
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }

                if isWorking {
                    SoundBusyOverlay(text: busyText ?? store.busy ?? "处理中…")
                }
            }
        }
        .onDisappear {
            stopPreview()
            previewTask?.cancel()
            try? FileManager.default.removeItem(at: source.url)
        }
    }

    // MARK: - 卡片

    private var infoCard: some View {
        AppleCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("音频文件")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    Text(source.name.isEmpty ? "本地音频" : source.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                HairLine(inset: 14)
                HStack {
                    Text("总时长")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    Spacer()
                    Text(formatTime(source.duration))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.label)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                HairLine(inset: 14)
                HStack(spacing: 10) {
                    Text("名称")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    TextField("音效名称（1–30 字）", text: $name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.label)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: name) { newValue in
                            if newValue.count > 30 { name = String(newValue.prefix(30)) }
                        }
                    Text("\(name.count)/30")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .padding(.top, 12)
    }

    private var trimCard: some View {
        VStack(spacing: 0) {
            SectionHeader("裁剪片段")
            AppleCard(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("\(formatTime(start)) – \(formatTime(displayEnd))")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label)
                        Spacer()
                        Text("截取 \(String(format: "%.1f", clipDuration)) 秒")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.brand)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("起点")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                        Slider(value: startBinding, in: 0...total)
                            .tint(Theme.brand)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("终点")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                        Slider(value: endBinding, in: 0...total)
                            .tint(Theme.brand)
                    }

                    Text("最长可截取 60 秒；超出 64KB 会自动降低 MP3 码率以适配仪表传输。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var previewCard: some View {
        AppleCard(padding: 0) {
            Button {
                togglePreview()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: previewing ? "stop.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                    Text(previewing ? "停止试听" : "试听裁剪片段")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Spacer()
                    Text("\(formatTime(start)) – \(formatTime(displayEnd))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
        }
        .padding(.top, 14)
    }

    private var uploadButton: some View {
        Button {
            Task { await upload() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: applySlot == nil ? "arrow.up.circle.fill" : "bolt.horizontal.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                Text(applySlot == nil ? "上传到我的音效" : "上传并写入\(applySlot.map { soundSlotTitle($0) } ?? "仪表")")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(trimmedName.isEmpty ? Theme.tertiary : Theme.brand)
            )
        }
        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0.02))
        .disabled(trimmedName.isEmpty || isWorking)
        .padding(.top, 16)
    }

    // MARK: - 绑定

    private var startBinding: Binding<Double> {
        Binding(get: { start }, set: { newValue in
            stopPreview()
            let clamped = min(max(0, newValue), max(0, total - 0.5))
            start = clamped
            if end > min(total, start + CustomAudioMP3Encoder.maxDuration) {
                end = min(total, start + CustomAudioMP3Encoder.maxDuration)
            }
            if end < start + 0.5 {
                end = min(total, start + 0.5)
            }
        })
    }

    private var endBinding: Binding<Double> {
        Binding(get: { displayEnd }, set: { newValue in
            stopPreview()
            let lower = start + 0.5
            let upper = min(total, start + CustomAudioMP3Encoder.maxDuration)
            end = min(max(lower, newValue), max(lower, upper))
        })
    }

    // MARK: - 试听

    private func togglePreview() {
        if previewing {
            stopPreview()
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: source.url)
            player.currentTime = start
            player.prepareToPlay()
            guard player.play() else {
                store.flash("试听失败")
                return
            }
            previewPlayer = player
            previewing = true
            previewTask?.cancel()
            let duration = clipDuration
            previewTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, duration) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                stopPreview()
            }
        } catch {
            store.flash("试听失败")
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewPlayer?.stop()
        previewPlayer = nil
        previewing = false
    }

    // MARK: - 上传

    private func upload() async {
        guard !isWorking else { return }
        guard !trimmedName.isEmpty else {
            errorText = "请输入音效名称"
            return
        }
        guard trimmedName.count <= 30 else {
            errorText = "名称长度必须在 1–30 字"
            return
        }
        stopPreview()
        errorText = nil
        busyText = "正在裁剪并编码 MP3…"
        do {
            let mp3 = try await CustomAudioMP3Encoder.encodeFit(
                sourceURL: source.url,
                start: start,
                duration: clipDuration
            )
            busyText = "正在上传到我的音效…（\(max(1, mp3.count / 1024))KB）"
            let uploaded = try await CustomAudioService.add(
                vin: store.vehicle.vinNo,
                name: trimmedName,
                mp3Data: mp3
            )
            await store.load()
            if let slot = applySlot {
                busyText = nil
                let ok = await store.apply(effect: uploaded, to: slot, overrideData: mp3)
                if ok {
                    busyText = nil
                    dismiss()
                    return
                }
                errorText = "已上传到我的音效，但写入仪表失败：\(store.error ?? "请重试")"
            } else {
                busyText = nil
                store.flash("「\(trimmedName)」已上传到我的音效")
                dismiss()
                return
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        busyText = nil
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, seconds.isFinite ? seconds : 0)
        let minutes = Int(total) / 60
        let secs = total - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, secs)
    }
}