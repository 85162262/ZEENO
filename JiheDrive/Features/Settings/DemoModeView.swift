import SwiftUI

struct DemoModeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var demo = ObservableToken()
    @State private var busy = false

    var body: some View {
        SheetShell(title: "演示模式", subtitle: "不联网预览界面与交互", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Theme.brand.opacity(0.12))
                                    .frame(width: 42, height: 42)
                                Image(systemName: "play.rectangle.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Theme.brand)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("演示车数据")
                                    .font(.system(size: 15.5, weight: .bold))
                                    .foregroundStyle(Theme.label)
                                Text("AE5i Pro · 78% 电量 · 胎压 2.35 / 2.45 bar")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                        }
                        Text("开启后不会请求极核云端，也不会写入 Keychain；车辆、电池、胎压全部来自本机假数据。关闭后恢复真实账号状态并重新加载车辆。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))

                    Button {
                        busy = true
                        Task {
                            await model.setDemoMode(!DemoMode.shared.isOn)
                            await MainActor.run {
                                busy = false
                                demo.touch()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(.white).scaleEffect(0.8) }
                            Text(DemoMode.shared.isOn ? "退出演示模式" : "开启演示模式")
                                .font(.system(size: 16, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DemoMode.shared.isOn ? Theme.orange : Theme.brand))
                    }
                    .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                    .disabled(busy)

                    Text(DemoMode.shared.isOn ? "当前处于演示模式，所有数值均为假数据。" : "当前使用真实账号数据。")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DemoMode.shared.isOn ? Theme.orange : Theme.tertiary)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.medium, .large])
    }
}

/// 轻量刷新令牌，便于页面在 DemoMode 切换后重绘。
private final class ObservableToken: ObservableObject {
    @Published var value = 0
    func touch() { value += 1 }
}
