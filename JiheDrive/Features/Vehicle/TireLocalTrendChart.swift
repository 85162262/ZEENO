import SwiftUI

/// 本地胎压/胎温趋势图（来自 TireTrend 的 5 分钟采样，不依赖云端历史接口）
struct TireLocalTrendChart: View {
    let samples: [TireTrend.Sample]
    let side: String
    let mode: String // "pressure" | "temp"
    let lowBar: Double
    let highBar: Double
    let tempWarn: Double

    private var points: [(Date, Double)] {
        samples.compactMap { s in
            let v: Double?
            if mode == "pressure" {
                v = side == "front" ? s.frontBar : s.rearBar
            } else {
                v = side == "front" ? s.frontTempC : s.rearTempC
            }
            guard let v else { return nil }
            return (s.date, v)
        }
    }

    var body: some View {
        if points.count < 2 {
            VStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.tertiary)
                Text("本地采样不足 2 个点")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("打开胎压页或保持 App 前台，每 5 分钟记录一次")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 130)
        } else {
            Canvas { context, size in
                let left: CGFloat = 38
                let right: CGFloat = 10
                let top: CGFloat = 12
                let bottom: CGFloat = 22
                let w = max(1, size.width - left - right)
                let h = max(1, size.height - top - bottom)
                let values = points.map(\.1)
                let mode = self.mode
                let baseLow = mode == "pressure" ? min(lowBar, (values.min() ?? lowBar) - 0.15) : min((values.min() ?? 0) - 5, tempWarn - 30)
                let baseHigh = mode == "pressure" ? max(highBar, (values.max() ?? highBar) + 0.15) : max((values.max() ?? 40) + 5, tempWarn + 5)
                let span = max(0.01, baseHigh - baseLow)
                let yOf: (Double) -> CGFloat = { value in
                    top + h - CGFloat((value - baseLow) / span) * h
                }
                let sorted = points.sorted { $0.0 < $1.0 }
                let t0 = sorted.first!.0.timeIntervalSince1970
                let t1 = max(t0 + 1, sorted.last!.0.timeIntervalSince1970)
                let xOf: (Date) -> CGFloat = { date in
                    left + CGFloat((date.timeIntervalSince1970 - t0) / (t1 - t0)) * w
                }

                // 安全区
                if mode == "pressure" {
                    let y1 = yOf(highBar)
                    let y2 = yOf(lowBar)
                    context.fill(Path(CGRect(x: left, y: y1, width: w, height: max(0, y2 - y1))), with: .color(Theme.green.opacity(0.08)))
                    for mark in [lowBar, highBar] {
                        let y = yOf(mark)
                        var line = Path()
                        line.move(to: CGPoint(x: left, y: y))
                        line.addLine(to: CGPoint(x: left + w, y: y))
                        context.stroke(line, with: .color(mark == lowBar ? Theme.orange.opacity(0.55) : Theme.red.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                } else {
                    let y = yOf(tempWarn)
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: y))
                    line.addLine(to: CGPoint(x: left + w, y: y))
                    context.stroke(line, with: .color(Theme.red.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }

                // 纵轴刻度
                for i in 0...3 {
                    let value = baseLow + span * Double(i) / 3
                    let y = yOf(value)
                    var tick = Path()
                    tick.move(to: CGPoint(x: left - 4, y: y))
                    tick.addLine(to: CGPoint(x: left, y: y))
                    context.stroke(tick, with: .color(Theme.separator.opacity(0.6)), lineWidth: 0.6)
                    let text = mode == "pressure" ? String(format: "%.1f", value) : String(format: "%.0f°", value)
                    context.draw(Text(text).font(.system(size: 9, design: .rounded)).foregroundColor(Theme.tertiary),
                                 at: CGPoint(x: left - 16, y: y), anchor: .center)
                }

                // 折线
                var area = Path()
                var line = Path()
                for (index, point) in sorted.enumerated() {
                    let p = CGPoint(x: xOf(point.0), y: yOf(point.1))
                    if index == 0 {
                        line.move(to: p)
                        area.move(to: CGPoint(x: p.x, y: top + h))
                        area.addLine(to: p)
                    } else {
                        line.addLine(to: p)
                        area.addLine(to: p)
                    }
                }
                if let last = sorted.last {
                    area.addLine(to: CGPoint(x: xOf(last.0), y: top + h))
                    area.closeSubpath()
                }
                let tint: Color = mode == "pressure" ? (side == "front" ? Theme.brand : Color(hex: 0xFF8A3D)) : Color(hex: 0xFF5E57)
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.25), tint.opacity(0.01)]),
                    startPoint: CGPoint(x: left, y: top),
                    endPoint: CGPoint(x: left, y: top + h)
                ))
                context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = sorted.last {
                    let p = CGPoint(x: xOf(last.0), y: yOf(last.1))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(tint))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(tint.opacity(0.22)))
                }
            }
            .frame(height: 132)
        }
    }
}
