import SwiftUI

struct TireThresholdEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var trend = TireTrend.shared
    @State private var low: Double = 1.9
    @State private var high: Double = 3.2
    @State private var tempWarn: Double = 60
    @State private var loaded = false

    var body: some View {
        SheetShell(title: "胎压与胎温阈值", subtitle: "按你的车型与骑行习惯设定预警线", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    previewCard
                    sliderCard(title: "低压预警", detail: "低于该值提示胎压偏低", icon: "arrow.down.circle.fill", tint: Theme.orange, value: $low, range: 1.2...2.6, format: "%.2f bar")
                    sliderCard(title: "高压预警", detail: "高于该值提示胎压偏高", icon: "arrow.up.circle.fill", tint: Theme.red, value: $high, range: 2.2...4.2, format: "%.2f bar")
                    sliderCard(title: "胎温预警", detail: "胎温达到该值提示检查", icon: "thermometer.high", tint: Theme.red, value: $tempWarn, range: 35...100, format: "%.0f ℃")
                    if high <= low + 0.2 {
                        SoftBanner(text: "高压阈值需要至少比低压阈值高 0.3 bar，保存时会自动修正。", icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                    }
                    Button {
                        trend.updateThresholds(low: low, high: high, tempWarn: tempWarn)
                        dismiss()
                    } label: {
                        Text("保存阈值")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.brand))
                    }
                    .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                    .padding(.top, 2)

                    Button {
                        low = 1.9; high = 3.2; tempWarn = 60
                    } label: {
                        Text("恢复推荐值（1.9 / 3.2 bar / 60℃）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                    }
                    .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
        .onAppear {
            guard !loaded else { return }
            low = trend.thresholds.lowBar
            high = trend.thresholds.highBar
            tempWarn = trend.thresholds.tempWarnC
            loaded = true
        }
    }

    private var previewCard: some View {
        HStack(spacing: 10) {
            previewStat("低压", String(format: "%.2f", low), "bar", Theme.orange)
            previewStat("高压", String(format: "%.2f", high), "bar", Theme.red)
            previewStat("胎温", String(format: "%.0f", tempWarn), "℃", Theme.orange)
        }
    }

    private func previewStat(_ title: String, _ value: String, _ unit: String, _ tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.tertiary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundStyle(tint)
                Text(unit).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
    }

    private func sliderCard(title: String, detail: String, icon: String, tint: Color, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.label)
                    Text(detail).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                }
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: 0.05)
                .tint(tint)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }
}
