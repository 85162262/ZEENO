import AVFoundation
import SwiftUI

/// 现场录音：最长 60 秒，录完直接进入现有裁剪/编码/上传管线。
struct AudioRecorderView: View {
    let onComplete: (LocalAudioSource) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var recorder: AVAudioRecorder?
    @State private var delegateBox = RecorderDelegateBox()
    @State private var recording = false
    @State private var elapsed: TimeInterval = 0
    @State private var levels: [CGFloat] = []
    @State private var timer: Timer?
    @State private var permissionDenied = false
    @State private var errorText: String?
    @State private var currentURL: URL?

    private let maxDuration: TimeInterval = 60

    var body: some View {
        SheetShell(
            title: "录音制作",
            subtitle: "最长 60 秒 · 录完可裁剪",
            onClose: { close() }
        ) {
            VStack(spacing: 18) {
                Spacer(minLength: 8)
                ZStack {
                    Circle()
                        .fill(Theme.brand.opacity(0.10))
                        .frame(width: 190, height: 190)
                        .scaleEffect(recording ? 1.08 : 0.96)
                        .animation(recording ? Motion.breathe : .default, value: recording)
                    Circle()
                        .strokeBorder(Theme.brand.opacity(0.24), lineWidth: 1)
                        .frame(width: 150, height: 150)
                    VStack(spacing: 4) {
                        Text(timeText)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.label)
                            .monospacedDigit()
                        Text(recording ? "正在录音" : "准备录音")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(recording ? Theme.red : Theme.secondary)
                    }
                }

                waveformCard

                if permissionDenied {
                    SoftBanner(text: "未获得麦克风权限，请到系统「设置 → ZEENO → 麦克风」开启后再试。", icon: "mic.slash.fill", tone: Theme.orange)
                }
                if let errorText {
                    SoftBanner(text: errorText, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                }

                Spacer(minLength: 0)

                Button {
                    if recording { stopRecording() } else { startRecording() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: recording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 17, weight: .bold))
                        Text(recording ? "停止并裁剪" : "开始录音")
                            .font(.system(size: 17, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(recording ? Theme.red : Theme.brand)
                    )
                    .shadow(color: (recording ? Theme.red : Theme.brand).opacity(0.25), radius: 16, y: 8)
                }
                .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                .padding(.bottom, 8)

                Text("录音仅保存在本机临时目录，裁剪/压缩后才会通过蓝牙写入仪表并同步云端。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .padding(.horizontal, Theme.page)
        }
        .sheetChrome(detents: [.large])
        .onDisappear { cleanup() }
    }

    private var timeText: String {
        let total = min(maxDuration, elapsed)
        let m = Int(total) / 60
        let s = Int(total) % 60
        let tenth = Int((total - floor(total)) * 10)
        return String(format: "%01d:%02d.%d", m, s, tenth)
    }

    private var waveformCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("输入电平")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Text(String(format: "%.1f / 60 秒", min(elapsed, maxDuration)))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
                    .monospacedDigit()
            }
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.brand, Theme.brand.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, 54 * level))
                }
                if levels.isEmpty {
                    Text(recording ? "正在采集声音…" : "点下方按钮开始录音")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 56)
            .animation(.easeOut(duration: 0.12), value: levels)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func startRecording() {
        errorText = nil
        permissionDenied = false
        let proceed: () -> Void = {
            DispatchQueue.main.async { self.beginRecording() }
        }
        let session = AVAudioSession.sharedInstance()
        if session.responds(to: #selector(AVAudioSession.requestRecordPermission(_:))) {
            session.requestRecordPermission { granted in
                if granted { proceed() } else { DispatchQueue.main.async { permissionDenied = true } }
            }
        } else {
            proceed()
        }
    }

    private func beginRecording() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("zeeno-recording-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                AVEncoderBitRateKey: 128_000
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.prepareToRecord()
            let box = RecorderDelegateBox()
            box.onFinish = { [weak self] in
                guard let self, self.recording else { return }
                self.stopRecording()
            }
            rec.delegate = box
            delegateBox = box
            guard rec.record() else {
                errorText = "无法开始录音，请检查麦克风是否被其他应用占用"
                return
            }
            recorder = rec
            currentURL = url
            recording = true
            elapsed = 0
            levels = []
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                DispatchQueue.main.async { tick() }
            }
        } catch {
            errorText = "录音启动失败：\(error.localizedDescription)"
        }
    }

    private func tick() {
        guard recording, let rec = recorder else { return }
        elapsed = rec.currentTime
        rec.updateMeters()
        let power = rec.averagePower(forChannel: 0)
        // -50 dB -> 0.12，0 dB -> 1.0
        let normalized = max(0.12, min(1, (Double(power) + 50) / 50))
        if levels.count > 46 { levels.removeFirst(levels.count - 46) }
        levels.append(CGFloat(normalized))
        if elapsed >= maxDuration { stopRecording() }
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        timer?.invalidate()
        timer = nil
        let rec = recorder
        let duration = max(0.2, rec?.currentTime ?? elapsed)
        rec?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        guard let url = currentURL, FileManager.default.fileExists(atPath: url.path) else {
            errorText = "录音文件未生成，请重试"
            return
        }
        let source = LocalAudioSource(url: url, name: "我的录音", duration: min(maxDuration, duration))
        onComplete(source)
    }

    private func close() {
        if recording {
            recording = false
            timer?.invalidate()
            timer = nil
            recorder?.stop()
            recorder = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
        cleanup()
        dismiss()
    }

    private func cleanup() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
    }
}

private final class RecorderDelegateBox: NSObject, AVAudioRecorderDelegate {
    var onFinish: (() -> Void)?
    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in self?.onFinish?() }
    }
}
