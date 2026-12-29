import SwiftUI

/// 胎压监测二级页：对齐小程序 tire.vue（双轮卡 + 压力区间 + 说明）
struct TireSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let vehicle: Vehicle

    @State private var refreshing = false
    @State private var reading: TireReading?
    @State private var history: TireHistory?
    @State private var histPeriod = "1"
    @State private var histBusy = false
    @State private var showThresholds = false
    @State private var localMode = "pressure"
    @State private var localSide = "front"
    @ObservedObject private var trend = TireTrend.shared

    private var lowBar: Double { trend.thresholds.lowBar }
    private var highBar: Double { trend.thresholds.highBar }
    private var tempWarn: Double { trend.thresholds.tempWarnC }

    var body: some View {
        SheetShell(
            title: "胎压监测",
            subtitle: "\(vehicle.name) · 实时胎压与胎温",
            onClose: { dismiss() }
        ) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if refreshing && !hasData {
                        loading
                    } else if !hasData {
                        empty
                        historyCard
                    } else {
                        if let banner = bannerText {
                            SoftBanner(text: banner, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                        }
                        if let tempBanner = trend.tempWarningText() {
                            SoftBanner(text: tempBanner, icon: "thermometer.high", tone: Theme.red)
                        }
                        duoCards
                        gaugeCard
                        localTrendCard
                        historyCard
                        tipsCard
                        if let updated = reading?.updatedAt ?? model.tire?.updatedAt {
                            Text("更新于 \(updated)")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.tertiary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 4)
                        }
                        refreshButton
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .refreshable { await reload() }
        }
        .sheetChrome(detents: [.medium, .large])
        .sheet(isPresented: $showThresholds) {
            TireThresholdEditorView()
        }
        .task {
            reading = model.tire
            await reload()
        }
    }

    // MARK: - 数据

    private var hasData: Bool {
        front != nil || rear != nil
    }

    private var front: WheelReading? {
        wheel(bar: reading?.frontBar ?? model.tire?.frontBar, temp: reading?.frontTemp ?? model.tire?.frontTemp, label: "前轮")
    }

    private var rear: WheelReading? {
        wheel(bar: reading?.rearBar ?? model.tire?.rearBar, temp: reading?.rearTemp ?? model.tire?.rearTemp, label: "后轮")
    }

    private var wheels: [WheelReading] {
        [front, rear].compactMap { $0 }
    }

    private func wheel(bar: Double?, temp: Double?, label: String) -> WheelReading? {
        guard let bar, bar > 0.3, bar < 6 else { return nil }
        let warn = (reading?.warning ?? model.tire?.warning ?? 0) != 0
        return WheelReading(label: label, pressure: bar, temp: temp, sensorWarn: warn)
    }

    private var bannerText: String? {
        let parts = wheels.compactMap { w -> String? in
            if w.sensorWarn { return "\(w.label)传感器告警" }
            if w.pressure < lowBar { return "\(w.label)胎压偏低（<\(String(format: "%.1f", lowBar)) bar）" }
            if w.pressure > highBar { return "\(w.label)胎压偏高" }
            return nil
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "；") + "，请及时检查"
    }

    // MARK: - 双轮卡

    private var duoCards: some View {
        HStack(spacing: 10) {
            if let front {
                wheelCard(front)
            } else {
                unboundCard("前轮")
            }
            if let rear {
                wheelCard(rear)
            } else {
                unboundCard("后轮")
            }
        }
    }

    private func unboundCard(_ title: String) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 0)
                Text("未绑定")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.surfaceAlt))
            }
            ZStack {
                Circle()
                    .strokeBorder(Theme.separator.opacity(0.5), lineWidth: 8)
                    .frame(width: 72, height: 72)
                Text("—")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
            }
            Text("未绑定")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
            Text("未安装或未上报传感器")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5)
        }
    }

    private func wheelCard(_ wheel: WheelReading) -> some View {
        let ok = wheel.isOk(low: lowBar, high: highBar)
        return VStack(spacing: 12) {
            HStack {
                Text(wheel.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Circle()
                        .fill(ok ? Theme.green : Theme.orange)
                        .frame(width: 6, height: 6)
                    Text(ok ? "正常" : statusText(wheel))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ok ? Theme.green : Theme.orange)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill((ok ? Theme.green : Theme.orange).opacity(0.12))
                )
            }

            ZStack {
                Circle()
                    .strokeBorder(ok ? Theme.brand.opacity(0.22) : Theme.orange.opacity(0.35), lineWidth: 8)
                    .frame(width: 72, height: 72)
                Circle()
                    .fill(Theme.surfaceAlt)
                    .frame(width: 34, height: 34)
                Text(wheel.temp.map { String(format: "%.0f°C", $0) } ?? "—")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .monospacedDigit()
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(format: "%.1f", wheel.pressure))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(ok ? Theme.label : Theme.orange)
                    .monospacedDigit()
                Text("bar")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }

            Text("胎温 \(wheel.temp.map { String(format: "%.0f ℃", $0) } ?? "—")")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5)
        }
    }

    private func statusText(_ wheel: WheelReading) -> String {
        if wheel.sensorWarn { return "告警" }
        if wheel.pressure < lowBar { return "偏低" }
        if wheel.pressure > highBar { return "偏高" }
        return "正常"
    }

    // MARK: - 压力区间（每轮一行刻度，避免针脚叠在一起）

    private var gaugeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("压力区间")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Button {
                    showThresholds = true
                } label: {
                    Label(String(format: "%.1f–%.1f bar", lowBar, highBar), systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.brand.opacity(0.10)))
                }
                .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
            }

            VStack(spacing: 14) {
                ForEach(wheels) { wheel in
                    wheelGauge(wheel)
                }
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        }
    }

    private func wheelGauge(_ wheel: WheelReading) -> some View {
        let ok = wheel.isOk(low: lowBar, high: highBar)
        let tint: Color = {
            if wheel.pressure < lowBar { return Theme.orange }
            if wheel.pressure > highBar { return Theme.red }
            return wheel.label == "前轮" ? Theme.brand : Color(hex: 0xFF8A3D)
        }()
        let scaleMax: Double = 4.0

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(wheel.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Text(statusText(wheel))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ok ? Theme.green : Theme.orange)
                Text(String(format: "%.1f bar", wheel.pressure))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(ok ? Theme.label : tint)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                let w = geo.size.width
                let lowX = w * CGFloat(lowBar / scaleMax)
                let highX = w * CGFloat(highBar / scaleMax)
                let needle = min(max(CGFloat(wheel.pressure / scaleMax), 0), 1) * w

                ZStack(alignment: .leading) {
                    // 三段色带：偏低 / 安全 / 偏高
                    HStack(spacing: 0) {
                        Capsule()
                            .fill(Theme.orange.opacity(0.28))
                            .frame(width: max(4, lowX))
                        Capsule()
                            .fill(Theme.green.opacity(0.42))
                            .frame(width: max(4, highX - lowX))
                        Capsule()
                            .fill(Theme.red.opacity(0.28))
                            .frame(maxWidth: .infinity)
                    }
                    .frame(height: 12)
                    .clipShape(Capsule())

                    // 刻度竖线
                    ForEach([lowBar, highBar], id: \.self) { mark in
                        Rectangle()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 1.5, height: 16)
                            .offset(x: w * CGFloat(mark / scaleMax) - 0.75)
                    }

                    Circle()
                        .fill(tint)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 2.5))
                        .shadow(color: tint.opacity(0.4), radius: 5, y: 1)
                        .offset(x: max(0, min(w - 18, needle - 9)))
                }
            }
            .frame(height: 18)

            HStack {
                Text("偏低")
                    .foregroundStyle(Theme.orange)
                Spacer()
                Text(String(format: "%.1f 安全区 %.1f", lowBar, highBar))
                    .foregroundStyle(Theme.green)
                Spacer()
                Text("偏高")
                    .foregroundStyle(Theme.red)
            }
            .font(.system(size: 10, weight: .semibold))
        }
    }

    // MARK: - 说明 / 状态

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            tip(String(format: "胎压低于 %.1f bar 判为偏低，能耗与磨损增大", lowBar))
            tip("胎压过高影响抓地与滤震，冷胎参考值以车架铭牌标注为准")
            tip("打开本页会重新拉取传感器读数；下拉或点刷新可立即更新")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        }
    }

    private func tip(_ text: String) -> some View {
        Text("· \(text)")
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var loading: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("正在读取胎压")
                .font(Theme.footnote)
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "circle.circle")
                .font(.system(size: 34))
                .foregroundStyle(Theme.tertiary)
            Text("暂无胎压传感器读数")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.label)
            Text("需要车辆安装胎压传感器并已上报有效读数")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            refreshButton
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private var refreshButton: some View {
        Button {
            Task { await reload() }
        } label: {
            HStack(spacing: 8) {
                if refreshing {
                    ProgressView().scaleEffect(0.8)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                }
                Text(refreshing ? "读取中…" : "重新读取")
                    .font(.system(size: 17, weight: .medium))
            }
            .foregroundStyle(Theme.brand)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                    .fill(Theme.surfaceAlt)
            )
        }
        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
        .disabled(refreshing)
    }

    // MARK: - 本地胎压/胎温曲线

    private var localTrendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地趋势")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Text("每 5 分钟采样 · 可看胎压与胎温变化")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
                Spacer()
                Button {
                    showThresholds = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .padding(7)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(PressableStyle(scale: 0.92, brightness: 0))
            }

            HStack(spacing: 8) {
                modeChip("胎压", id: "pressure")
                modeChip("胎温", id: "temp")
                Spacer()
                sideChip("前轮", id: "front")
                sideChip("后轮", id: "rear")
            }

            TireLocalTrendChart(
                samples: trend.samples,
                side: localSide,
                mode: localMode,
                lowBar: lowBar,
                highBar: highBar,
                tempWarn: tempWarn
            )
            HStack(spacing: 10) {
                legendDot(localSide == "front" ? Theme.brand : Color(hex: 0xFF8A3D), localSide == "front" ? "前轮" : "后轮")
                if localMode == "pressure" {
                    legendDot(Theme.green.opacity(0.6), "安全区")
                    legendDot(Theme.orange.opacity(0.7), "阈值线")
                } else {
                    legendDot(Theme.red.opacity(0.7), String(format: "预警 %.0f℃", tempWarn))
                }
                Spacer()
                Text("共 \(trend.samples.count) 个采样")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func modeChip(_ title: String, id: String) -> some View {
        let on = localMode == id
        return Button {
            withAnimation(Motion.quick) { localMode = id }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(on ? .white : Theme.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(on ? Theme.brand : Theme.surfaceAlt))
        }
        .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
    }

    private func sideChip(_ title: String, id: String) -> some View {
        let on = localSide == id
        return Button {
            withAnimation(Motion.quick) { localSide = id }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(on ? Theme.label : Theme.tertiary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(on ? Theme.surfaceAlt : Color.clear))
        }
        .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.tertiary)
        }
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("胎压走势")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Text(String(format: "纵轴是气压（bar），绿带是安全区 %.1f–%.1f", lowBar, highBar))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
                Spacer()
                HStack(spacing: 6) {
                    periodChip("24 小时", id: "1")
                    periodChip("近 7 天", id: "2")
                }
            }

            if histBusy && history == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
            } else if let history, !history.wheels.isEmpty {
                TireHistoryChart(
                    wheels: history.wheels,
                    period: histPeriod,
                    lowBar: lowBar,
                    highBar: highBar
                )
                .frame(height: 176)

                ForEach(history.wheels) { wheel in
                    historySummary(wheel)
                }
            } else {
                Text("传感器上报一段时间后可看走势")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        }
    }

    private func historySummary(_ wheel: TireHistoryWheel) -> some View {
        let name = wheel.pos == "front" ? "前轮" : "后轮"
        let tint = wheel.pos == "front" ? Theme.brand : Color(hex: 0xE08A2C)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text(historyInsight(wheel))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(historyInsightColor(wheel))
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                histStat("最低", wheel.min, tint)
                histStat("平均", wheel.avg, tint)
                histStat("最高", wheel.max, tint)
            }
        }
        .padding(.top, 2)
    }

    private func histStat(_ title: String, _ value: Double?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.map { String(format: "%.1f", $0) } ?? "--")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                Text("bar")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceAlt)
        )
    }

    private func historyInsight(_ wheel: TireHistoryWheel) -> String {
        if let min = wheel.min, min < lowBar { return "有偏低时段" }
        if let max = wheel.max, max > highBar { return "有偏高时段" }
        return "都在安全区"
    }

    private func historyInsightColor(_ wheel: TireHistoryWheel) -> Color {
        if let min = wheel.min, min < lowBar { return Theme.orange }
        if let max = wheel.max, max > highBar { return Theme.red }
        return Theme.green
    }

    private func periodChip(_ title: String, id: String) -> some View {
        let on = histPeriod == id
        return Button {
            histPeriod = id
            Task { await loadHistory() }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? .white : Theme.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(on ? Theme.brand : Theme.surfaceAlt))
        }
        .buttonStyle(.plain)
    }

    private func reload() async {
        refreshing = true
        await model.loadTire(vin: vehicle.vinNo)
        reading = model.tire
        refreshing = false
        if let tire = reading {
            trend.record(frontBar: tire.frontBar, rearBar: tire.rearBar, frontTempC: tire.frontTemp, rearTempC: tire.rearTemp)
            if let f = tire.frontBar, f > 0.3, f < lowBar {
                EventReminderService.shared.record(kind: .tireLow, title: "前轮胎压偏低", detail: String(format: "当前 %.2f bar，低于设定阈值 %.2f bar。", f, lowBar), level: 1, dedupeKey: "tire|front|\(vehicle.vinNo)")
            }
            if let r = tire.rearBar, r > 0.3, r < lowBar {
                EventReminderService.shared.record(kind: .tireLow, title: "后轮胎压偏低", detail: String(format: "当前 %.2f bar，低于设定阈值 %.2f bar。", r, lowBar), level: 1, dedupeKey: "tire|rear|\(vehicle.vinNo)")
            }
        }
        if let temp = trend.tempWarningText() {
            EventReminderService.shared.record(kind: .tireTemp, title: "胎温超过预警线", detail: temp, level: 1, dedupeKey: "tire|temp|\(vehicle.vinNo)")
        }
        await loadHistory()
    }

    private func loadHistory() async {
        histBusy = true
        defer { histBusy = false }
        history = await TireHistoryService.fetch(vin: vehicle.vinNo, period: histPeriod)
    }
}

private struct WheelReading: Identifiable {
    var id: String { label }
    let label: String
    let pressure: Double
    let temp: Double?
    let sensorWarn: Bool

    func isOk(low: Double, high: Double) -> Bool {
        !sensorWarn && pressure >= low && pressure <= high
    }
}

private struct TirePlotPoint: Identifiable {
    let id: String
    let name: String
    let date: Date
    let value: Double
}

private struct TireHistoryChart: View {
    let plot: [TirePlotPoint]
    let lastPoints: [TirePlotPoint]
    let xStart: Date
    let xEnd: Date
    let yLo: Double
    let yHi: Double
    let lowBar: Double
    let highBar: Double
    let period: String

    init(wheels: [TireHistoryWheel], period: String, lowBar: Double, highBar: Double) {
        var points: [TirePlotPoint] = []
        var lasts: [TirePlotPoint] = []
        for wheel in wheels {
            let name = wheel.pos == "front" ? "前轮" : "后轮"
            let sampled = Self.downsample(wheel.points)
            let mapped: [TirePlotPoint] = sampled.enumerated().map { index, item in
                TirePlotPoint(
                    id: "\(name)-\(index)",
                    name: name,
                    date: Date(timeIntervalSince1970: item.time / 1000),
                    value: item.value
                )
            }
            points.append(contentsOf: mapped)
            if let last = mapped.last {
                lasts.append(last)
            }
        }
        let values = points.map(\.value)
        let dates = points.map(\.date)
        self.plot = points
        self.lastPoints = lasts
        self.xStart = dates.min() ?? Date().addingTimeInterval(-3600)
        self.xEnd = dates.max() ?? Date()
        self.yLo = min(1.5, (values.min() ?? 1.8) - 0.2)
        self.yHi = max(3.5, (values.max() ?? 2.6) + 0.2)
        self.lowBar = lowBar
        self.highBar = highBar
        self.period = period
    }

    var body: some View {
        let front = plot.filter { $0.name == "前轮" }
        let rear = plot.filter { $0.name == "后轮" }
        let yMarks = [lowBar, 2.4, highBar]
        let xCount = period == "1" ? 4 : 5
        let span = max(xEnd.timeIntervalSince(xStart), 1)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                legendDot(Theme.brand, "前轮")
                legendDot(Color(hex: 0xE08A2C), "后轮")
                Spacer(minLength: 0)
                Text("绿带 = 安全")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.green)
            }

            GeometryReader { geo in
                let left: CGFloat = 28
                let bottom: CGFloat = 18
                let plotSize = CGSize(width: max(geo.size.width - left, 1), height: max(geo.size.height - bottom, 1))

                ZStack(alignment: .topLeading) {
                    safeBand(size: plotSize).offset(x: left)

                    ForEach(yMarks, id: \.self) { mark in
                        let y = leftY(mark, height: plotSize.height)
                        Path { path in
                            path.move(to: CGPoint(x: left, y: y))
                            path.addLine(to: CGPoint(x: left + plotSize.width, y: y))
                        }
                        .stroke(
                            mark == lowBar ? Theme.orange.opacity(0.55) : mark == highBar ? Theme.red.opacity(0.45) : Theme.separator.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1, dash: mark == 2.4 ? [] : [4, 3])
                        )
                        Text(String(format: "%.1f", mark))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.tertiary)
                            .position(x: 14, y: y)
                    }

                    line(front, size: plotSize, span: span)
                        .stroke(Theme.brand, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .offset(x: left)
                    line(rear, size: plotSize, span: span)
                        .stroke(Color(hex: 0xE08A2C), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .offset(x: left)

                    ForEach(lastPoints) { point in
                        let pos = locate(point, size: plotSize, span: span)
                        Circle()
                            .fill(point.name == "前轮" ? Theme.brand : Color(hex: 0xE08A2C))
                            .frame(width: 8, height: 8)
                            .position(x: left + pos.x, y: pos.y)
                        Text(String(format: "%.1f", point.value))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.label)
                            .position(x: left + pos.x, y: max(8, pos.y - 12))
                    }

                    ForEach(0..<xCount, id: \.self) { index in
                        let ratio = CGFloat(index) / CGFloat(max(xCount - 1, 1))
                        let date = xStart.addingTimeInterval(span * Double(ratio))
                        Text(Self.format(date, period: period))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.tertiary)
                            .position(x: left + plotSize.width * ratio, y: plotSize.height + 10)
                    }
                }
            }
        }
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
    }

    private func safeBand(size: CGSize) -> some View {
        let top = leftY(highBar, height: size.height)
        let bottom = leftY(lowBar, height: size.height)
        return Rectangle()
            .fill(Theme.green.opacity(0.14))
            .frame(width: size.width, height: max(4, bottom - top))
            .offset(y: top)
    }

    private func leftY(_ value: Double, height: CGFloat) -> CGFloat {
        let span = max(yHi - yLo, 0.3)
        let ratio = (value - yLo) / span
        return height * (1 - CGFloat(min(max(ratio, 0), 1)))
    }

    private func locate(_ point: TirePlotPoint, size: CGSize, span: TimeInterval) -> CGPoint {
        let x = size.width * CGFloat(min(max(point.date.timeIntervalSince(xStart) / span, 0), 1))
        return CGPoint(x: x, y: leftY(point.value, height: size.height))
    }

    private func line(_ points: [TirePlotPoint], size: CGSize, span: TimeInterval) -> Path {
        Path { path in
            guard let first = points.first else { return }
            let start = locate(first, size: size, span: span)
            path.move(to: start)
            for point in points.dropFirst() {
                path.addLine(to: locate(point, size: size, span: span))
            }
        }
    }

    private static func downsample(_ points: [TireHistoryPoint]) -> [TireHistoryPoint] {
        guard points.count > 72 else { return points }
        let step = Double(points.count - 1) / 71
        return (0..<72).map { index in
            points[min(points.count - 1, Int((Double(index) * step).rounded()))]
        }
    }

    private static func format(_ date: Date, period: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = period == "1" ? "HH:mm" : "M/d"
        return formatter.string(from: date)
    }
}
