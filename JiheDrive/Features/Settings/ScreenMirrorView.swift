import ReplayKit
import SwiftUI

/// 整屏镜像入口：用系统广播扩展采集屏幕并投到车机。
struct ScreenMirrorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var frames = 0
    @State private var receiving = false

    var body: some View {
        SheetShell(title: "整屏镜像", subtitle: "系统屏幕 → 车机 1024×600", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    heroCard
                    pickerCard
                    stepsCard
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
        .task {
            ReplayKitMirrorHost.shared.start()
            while !Task.isCancelled {
                let count = ReplayKitMirrorHost.shared.receivedFrames
                await MainActor.run {
                    frames = count
                    receiving = ReplayKitMirrorHost.shared.isReceiving
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(colors: [Theme.brand, Color(hex: 0x4B5BFF)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 54, height: 54)
                    Image(systemName: "rectangle.inset.filled.and.person.filled")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("把 iPhone 屏幕投到仪表")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text("H.264 硬件编码 · 本机回环 19788 · 约 8 fps")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Circle().fill(receiving ? Theme.green : Theme.tertiary).frame(width: 8, height: 8)
                Text(receiving ? "正在接收镜像 · 已 \(frames) 帧" : (frames > 0 ? "等待屏幕数据 · 已 \(frames) 帧" : "未开始录屏"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(receiving ? Theme.green : Theme.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(receiving ? Theme.green.opacity(0.10) : Theme.surfaceAlt))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var pickerCard: some View {
        VStack(spacing: 12) {
            Text("点下面的系统录屏按钮，选择「ZEENO 镜像」开始广播")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Theme.brand.opacity(0.12)).frame(width: 72, height: 72)
                    BroadcastPickerView()
                        .frame(width: 60, height: 60)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("开始 / 停止系统录屏")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text("点按圆环内的录屏按钮即可启动广播，停止时再点一次或在状态栏点红色胶囊。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surfaceAlt))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            tipRow(index: "1", title: "保持投屏已启动", detail: "在首页打开「投屏」或连接 CarPlay，让车机屏幕处于投屏画面。")
            Divider().opacity(0.4)
            tipRow(index: "2", title: "启动整屏镜像", detail: "点上面的录屏按钮 → 选择「ZEENO 镜像」。系统会弹出广播确认。")
            Divider().opacity(0.4)
            tipRow(index: "3", title: "镜像优先显示", detail: "收到系统屏幕帧时自动盖过 App 内投屏；停止广播 3 秒后回落到 App 投屏。")
            Divider().opacity(0.4)
            tipRow(index: "4", title: "横竖屏自适应", detail: "竖屏内容会等比缩放居中显示，两侧留黑边，不拉伸变形。")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func tipRow(index: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.brand))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Theme.label)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct BroadcastPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        view.preferredExtension = "local.zynpj.jihe.replaykit"
        view.showsMicrophoneButton = false
        view.backgroundColor = .clear
        if let button = view.subviews.compactMap({ $0 as? UIButton }).first {
            button.imageView?.tintColor = UIColor(Theme.brand)
        }
        return view
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
