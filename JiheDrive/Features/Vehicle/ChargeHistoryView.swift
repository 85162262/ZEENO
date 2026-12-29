import SwiftUI

struct ChargeHistoryView: View {
    @ObservedObject var store: ChargeCenterStore
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss

    @State private var selectedRecord: ChargeRecord?
    @State private var exportURL: URL?
    @State private var confirmClear = false

    private var records: [ChargeRecord] {
        store.records
            .filter { $0.vin.isEmpty || WidgetSnapshot.sameVin($0.vin, vehicle.vinNo) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        SheetShell(
            title: "充电记录",
            subtitle: "\(vehicle.name) · 共 \(records.count) 条",
            onClose: { dismiss() },
            trailing: {
                if !records.isEmpty {
                    Menu {
                        if let exportURL {
                            ShareLink(item: exportURL) {
                                Label("导出 CSV", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button(role: .destructive) { confirmClear = true } label: {
                            Label("清空全部记录", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Theme.surfaceAlt))
                    }
                }
            }
        ) {
            ScrollView(showsIndicators: false) {
                if records.isEmpty {
                    empty
                } else {
                    LazyVStack(spacing: 10) {
                        summaryStrip
                        ForEach(records) { record in
                            Button {
                                selectedRecord = record
                            } label: {
                                recordRow(record)
                            }
                            .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                            .contextMenu {
                                Button(role: .destructive) {
                                    withAnimation(Motion.spring) { store.deleteRecord(id: record.id) }
                                } label: {
                                    Label("删除这条记录", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
            }
        }
        .sheetChrome(detents: [.large])
        .task(id: records.map(\.id).joined()) { buildExport() }
        .onAppear { buildExport() }
        .sheet(item: $selectedRecord) { record in
            ChargeRecordDetailView(record: record)
                .sheetChrome(detents: [.large])
        }
        .confirmationDialog("清空全部充电记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { withAnimation(Motion.spring) { store.clearRecords() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除本机保存的充电记录，不影响车辆数据。")
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.tertiary)
            Text("还没有充电记录")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.label)
            Text("App 在充电期间每 15 秒采样一次功率与电量；\n充电结束后会自动生成一条带曲线的记录。")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
        .padding(.horizontal, 24)
    }

    private var summaryStrip: some View {
        let totalKWh = records.reduce(0) { $0 + $1.kWh }
        let totalCost = records.reduce(0) { $0 + ($1.cost ?? 0) }
        return HStack(spacing: 0) {
            summaryCell("\(records.count)", "次", "累计充电")
            divider
            summaryCell(String(format: "%.1f", totalKWh), "度", "累计电量")
            divider
            summaryCell(String(format: "%.1f", totalCost), "元", "估算电费")
        }
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var divider: some View {
        Rectangle().fill(Theme.separator).frame(width: 0.5, height: 26)
    }

    private func summaryCell(_ value: String, _ unit: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.label)
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func recordRow(_ record: ChargeRecord) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.green.opacity(0.12))
                    .frame(width: 42, height: 42)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.green)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(Self.dateFormatter.string(from: record.date))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    if let source = record.source, !source.isEmpty {
                        Text(source)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.tertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.surfaceAlt))
                    }
                }
                HStack(spacing: 8) {
                    Text("\(record.startSOC)% → \(record.endSOC)%")
                        .foregroundStyle(Theme.secondary)
                    Text("+\(String(format: "%.1f", record.kWh)) 度")
                        .foregroundStyle(Theme.green)
                    if let cost = record.cost, cost > 0 {
                        Text("¥\(String(format: "%.2f", cost))")
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .font(.system(size: 12, weight: .medium, design: .rounded))
                if let peak = record.peakPowerW, peak > 0 {
                    Text("峰值 \(Int(peak)) W · 时长 \(durationText(record.durationSeconds))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func durationText(_ seconds: Double) -> String {
        let mins = Int((seconds / 60).rounded())
        if mins >= 60 { return "\(mins / 60) 小时 \(mins % 60) 分" }
        return "\(max(1, mins)) 分钟"
    }

    private func buildExport() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines = ["时间,开始电量,结束电量,充入电量(kWh),估算电费(元),峰值功率(W),平均功率(W),时长(分钟)"]
        for r in records {
            lines.append([
                formatter.string(from: r.date),
                "\(r.startSOC)",
                "\(r.endSOC)",
                String(format: "%.3f", r.kWh),
                String(format: "%.2f", r.cost ?? 0),
                String(format: "%.0f", r.peakPowerW ?? 0),
                String(format: "%.0f", r.avgPowerW ?? 0),
                String(format: "%.0f", r.durationSeconds / 60)
            ].joined(separator: ","))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ZEENO-充电记录.csv")
        try? lines.joined(separator: "\n").data(using: .utf8)?.write(to: url, options: .atomic)
        exportURL = url
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()
}

private struct ChargeRecordDetailView: View {
    let record: ChargeRecord
    @Environment(\.dismiss) private var dismiss
    @State private var showPower = false

    var body: some View {
        SheetShell(
            title: "充电详情",
            subtitle: Self.dateFormatter.string(from: record.date),
            onClose: { dismiss() }
        ) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    hero
                    metrics
                    if let points = record.points, points.count >= 2 {
                        chartCard(points)
                    } else {
                        SoftBanner(text: "这条记录来自 1.0.60 之前，没有保存逐点曲线；后续充电会自动记录。", icon: "info.circle", tone: Theme.secondary)
                    }
                    sourceNote
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
    }

    private var hero: some View {
        VStack(spacing: 8) {
            Text(String(format: "%.2f", record.kWh))
                .font(.system(size: 42, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.label)
                .monospacedDigit()
            Text("本次充入 · 度")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
            HStack(spacing: 10) {
                pill("\(record.startSOC)%", "开始")
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
                pill("\(record.endSOC)%", "结束")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background(
            LinearGradient(colors: [Theme.green.opacity(0.14), Theme.brand.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func pill(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.label)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Capsule().fill(Theme.surface))
    }

    private var metrics: some View {
        AppleCard {
            VStack(spacing: 10) {
                InfoRow(title: "估算电费", value: String(format: "¥%.2f", record.cost ?? 0))
                InfoRow(title: "充电时长", value: durationText)
                InfoRow(title: "峰值功率", value: record.peakPowerW.map { "\(Int($0)) W" } ?? "—")
                InfoRow(title: "平均功率", value: record.avgPowerW.map { "\(Int($0)) W" } ?? "—")
                InfoRow(title: "数据来源", value: record.source ?? "App 本地")
            }
        }
    }

    private var durationText: String {
        let mins = Int((record.durationSeconds / 60).rounded())
        if mins <= 0 { return "—" }
        if mins >= 60 { return "\(mins / 60) 小时 \(mins % 60) 分" }
        return "\(mins) 分钟"
    }

    private func chartCard(_ points: [ChargePoint]) -> some View {
        AppleCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("充电曲线")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Spacer()
                    Picker("", selection: $showPower) {
                        Text("电量").tag(false)
                        Text("功率").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
                ChargePointChart(points: points, showPower: showPower)
                    .frame(height: 170)
            }
        }
    }

    private var sourceNote: some View {
        Text("记录由 ZEENO 在充电期间按 15 秒间隔采样，充电结束后自动落盘。旧记录仅保留起止电量与充入电量，因此没有曲线和功率。")
            .font(.system(size: 11))
            .foregroundStyle(Theme.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()
}

private struct ChargePointChart: View {
    let points: [ChargePoint]
    let showPower: Bool

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let left: CGFloat = 36
            let bottom: CGFloat = 16
            let plot = CGSize(width: max(size.width - left - 6, 1), height: max(size.height - bottom - 4, 1))
            let values = points.map { showPower ? $0.power : Double($0.soc) }
            let lo = showPower ? 0 : max(0, (values.min() ?? 0) - 5)
            let hi = showPower ? max((values.max() ?? 1) * 1.1, 1) : min(100, (values.max() ?? 100) + 5)
            let span = max(hi - lo, 0.001)
            let firstT = points.first?.t ?? 0
            let lastT = points.last?.t ?? 1
            let timeSpan = max(lastT - firstT, 0.001)

            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { row in
                    let ratio = CGFloat(row) / 3
                    let y = plot.height * ratio
                    Path { path in
                        path.move(to: CGPoint(x: left, y: y))
                        path.addLine(to: CGPoint(x: left + plot.width, y: y))
                    }
                    .stroke(Theme.separator.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Text(axisLabel(hi - Double(ratio) * span))
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: left - 4, alignment: .trailing)
                        .position(x: (left - 4) / 2, y: y)
                }

                let coords = points.map { p in
                    CGPoint(
                        x: left + plot.width * CGFloat((p.t - firstT) / timeSpan),
                        y: plot.height * (1 - CGFloat(((showPower ? p.power : Double(p.soc)) - lo) / span))
                    )
                }
                if let first = coords.first, let last = coords.last {
                    Path { path in
                        path.move(to: CGPoint(x: first.x, y: plot.height))
                        for p in coords { path.addLine(to: p) }
                        path.addLine(to: CGPoint(x: last.x, y: plot.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.01)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: first)
                        for p in coords.dropFirst() { path.addLine(to: p) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                }
                ForEach(0..<4, id: \.self) { tick in
                    let ratio = CGFloat(tick) / 3
                    let t = firstT + timeSpan * Double(ratio)
                    Text(Self.clock(t))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                        .position(x: left + plot.width * ratio, y: plot.height + 10)
                }
            }
        }
    }

    private var color: Color { showPower ? Color(hex: 0x8B5CF6) : Theme.brand }

    private func axisLabel(_ value: Double) -> String {
        if showPower { return value >= 1000 ? String(format: "%.1fk", value / 1000) : String(format: "%.0f", value) }
        return String(format: "%.0f%%", value)
    }

    private static func clock(_ t: Double) -> String {
        let date = Date(timeIntervalSince1970: t > 10_000_000_000 ? t / 1000 : t)
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
