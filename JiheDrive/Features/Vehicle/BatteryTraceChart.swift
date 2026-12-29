import SwiftUI

enum BatteryTraceMetric: String, CaseIterable, Identifiable {
    case soc, voltage, current, power, temperature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soc: return "电量"
        case .voltage: return "电压"
        case .current: return "电流"
        case .power: return "功率"
        case .temperature: return "温度"
        }
    }

    var unit: String {
        switch self {
        case .soc: return "%"
        case .voltage: return "V"
        case .current: return "A"
        case .power: return "W"
        case .temperature: return "℃"
        }
    }

    var color: Color {
        switch self {
        case .soc: return Theme.brand
        case .voltage: return Color(hex: 0x0EA5E9)
        case .current: return Color(hex: 0xF59E0B)
        case .power: return Color(hex: 0x8B5CF6)
        case .temperature: return Color(hex: 0xEF4444)
        }
    }

    func value(_ sample: BatterySample) -> Double? {
        switch self {
        case .soc: return Double(sample.soc)
        case .voltage: return sample.v
        case .current: return sample.a
        case .power: return sample.w
        case .temperature: return sample.temp
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .soc: return String(format: "%.0f%%", value)
        case .voltage: return String(format: "%.1f V", value)
        case .current: return String(format: "%+.1f A", value)
        case .power: return String(format: "%.0f W", value)
        case .temperature: return String(format: "%.0f ℃", value)
        }
    }
}

struct BatteryTraceChart: View {
    let samples: [BatterySample]
    let metric: BatteryTraceMetric

    @State private var selectedIndex: Int?

    private var points: [(index: Int, value: Double, sample: BatterySample)] {
        samples.enumerated().compactMap { index, sample in
            guard let value = metric.value(sample), value.isFinite else { return nil }
            return (index, value, sample)
        }
    }

    var body: some View {
        let pts = points
        VStack(alignment: .leading, spacing: 6) {
            if pts.count >= 2 {
                GeometryReader { geo in
                    let size = geo.size
                    let values = pts.map(\.value)
                    let rawLo = values.min() ?? 0
                    let rawHi = values.max() ?? 1
                    let pad = max((rawHi - rawLo) * 0.12, metric == .soc ? 1 : 0.01)
                    let lo = rawLo - pad
                    let hi = rawHi + pad
                    let span = max(hi - lo, 0.001)
                    let left: CGFloat = 34
                    let bottom: CGFloat = 18
                    let plot = CGSize(width: max(size.width - left - 6, 1), height: max(size.height - bottom - 4, 1))

                    ZStack(alignment: .topLeading) {
                        ForEach(0..<4, id: \.self) { row in
                            let ratio = CGFloat(row) / 3
                            let y = plot.height * ratio
                            Path { path in
                                path.move(to: CGPoint(x: left, y: y))
                                path.addLine(to: CGPoint(x: left + plot.width, y: y))
                            }
                            .stroke(Theme.separator.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            Text(axisText(hi - Double(ratio) * span))
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.tertiary)
                                .frame(width: left - 4, alignment: .trailing)
                                .position(x: (left - 4) / 2, y: y)
                        }

                        let coords = pts.map { point in
                            CGPoint(
                                x: left + plot.width * xRatio(point.index, total: max(samples.count - 1, 1)),
                                y: plot.height * (1 - CGFloat((point.value - lo) / span))
                            )
                        }

                        if let first = coords.first, let last = coords.last {
                            Path { path in
                                path.move(to: CGPoint(x: first.x, y: plot.height))
                                for p in coords { path.addLine(to: p) }
                                path.addLine(to: CGPoint(x: last.x, y: plot.height))
                                path.closeSubpath()
                            }
                            .fill(
                                LinearGradient(
                                    colors: [metric.color.opacity(0.22), metric.color.opacity(0.01)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                            Path { path in
                                path.move(to: first)
                                for p in coords.dropFirst() { path.addLine(to: p) }
                            }
                            .stroke(
                                LinearGradient(colors: [metric.color, metric.color.opacity(0.75)], startPoint: .leading, endPoint: .trailing),
                                style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
                            )
                        }

                        if let last = coords.last {
                            Circle()
                                .fill(metric.color)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
                                .position(last)
                        }

                        if let index = selectedIndex, coords.indices.contains(index) {
                            let p = coords[index]
                            Path { path in
                                path.move(to: CGPoint(x: p.x, y: 0))
                                path.addLine(to: CGPoint(x: p.x, y: plot.height))
                            }
                            .stroke(metric.color.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            Circle()
                                .fill(Theme.surface)
                                .frame(width: 11, height: 11)
                                .overlay(Circle().strokeBorder(metric.color, lineWidth: 2.5))
                                .position(p)
                            Text(metric.format(pts[index].value))
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.label)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Theme.surface))
                                .overlay(Capsule().strokeBorder(Theme.separator.opacity(0.5), lineWidth: 0.5))
                                .shadow(color: Theme.cardShadow, radius: 6, y: 2)
                                .position(x: min(max(p.x, 48), plot.width + left - 42), y: max(12, p.y - 22))
                        }

                        ForEach(0..<4, id: \.self) { tick in
                            let ratio = CGFloat(tick) / 3
                            let sampleIndex = Int((ratio * CGFloat(max(samples.count - 1, 1))).rounded())
                            if samples.indices.contains(sampleIndex) {
                                Text(BatterySocTrace.clock(samples[sampleIndex]))
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(Theme.tertiary)
                                    .position(x: left + plot.width * ratio, y: plot.height + 10)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                let x = value.location.x - left
                                let ratio = max(0, min(1, x / max(plot.width, 1)))
                                let raw = ratio * CGFloat(max(samples.count - 1, 1))
                                let nearest = Int(raw.rounded())
                                if let match = pts.enumerated().min(by: { abs($0.element.index - nearest) < abs($1.element.index - nearest) }) {
                                    selectedIndex = selectedIndex == match.offset ? nil : match.offset
                                }
                            }
                    )
                }
                .frame(height: 154)

                if let index = selectedIndex, pts.indices.contains(index) {
                    let item = pts[index]
                    HStack(spacing: 6) {
                        Circle().fill(metric.color).frame(width: 7, height: 7)
                        Text(BatterySocTrace.clock(item.sample))
                            .foregroundStyle(Theme.secondary)
                        Text(item.sample.c ? "充电中" : "骑行 / 待机")
                            .foregroundStyle(item.sample.c ? Theme.green : Theme.tertiary)
                        Spacer(minLength: 0)
                        Text(metric.format(item.value))
                            .fontWeight(.bold)
                            .foregroundStyle(themeLabelColor)
                    }
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                }
            } else {
                Text(metric == .temperature ? "暂无温度采样；停留本页会自动记录" : "采样不足：停留本页会自动记录，约 20 秒记一点")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceAlt))
            }
        }
    }

    private var themeLabelColor: Color {
        metric.color // 只用指标色保持信息一致
    }

    private func xRatio(_ index: Int, total: Int) -> CGFloat {
        guard total > 0 else { return 0 }
        return CGFloat(index) / CGFloat(total)
    }

    private func axisText(_ value: Double) -> String {
        switch metric {
        case .soc: return String(format: "%.0f", value)
        case .voltage: return String(format: "%.1f", value)
        case .current: return String(format: "%.0f", value)
        case .power: return value >= 1000 ? String(format: "%.1fk", value / 1000) : String(format: "%.0f", value)
        case .temperature: return String(format: "%.0f", value)
        }
    }
}
