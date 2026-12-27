import ActivityKit
import SwiftUI
import WidgetKit

@available(iOS 16.2, *)
private struct SystemActivityViewData {
    let context: ActivityViewContext<SystemActivityAttributes>
    let date: Date

    var state: SystemActivityAttributes.ContentState { context.state }
    var snap: WidgetSnap { context.state.snapshot }
    var isChargingActivity: Bool { context.attributes.kind == .charging }
    var isStale: Bool {
        if #available(iOS 16.2, *) { return context.isStale }
        return false
    }
    var name: String { snap.name.isEmpty ? "极核" : snap.name }
    var status: String {
        if snap.charging {
            return snap.soc >= 100 ? "已充满" : "充电中"
        }
        return "未充电"
    }
    var icon: String {
        if snap.charging { return "bolt.fill" }
        switch snap.soc {
        case ..<12: return "battery.0"
        case ..<37: return "battery.25"
        case ..<62: return "battery.50"
        case ..<87: return "battery.75"
        default: return "battery.100"
        }
    }
    var stats: [WidgetStatValue] {
        state.stats.prefix(6).map { WidgetStatResolver.resolve($0, snap: snap, date: date) }
    }
    var compactLeading: String {
        WidgetStatResolver.resolve(state.compactLeading, snap: snap, date: date).value
    }
    var compactTrailing: String {
        WidgetStatResolver.resolve(state.compactTrailing, snap: snap, date: date).value
    }
    var updatedText: String {
        let stamp = snap.chargeUpdatedAt > 0 ? snap.chargeUpdatedAt : snap.updatedAt
        guard stamp > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let base = "更新于 " + formatter.string(from: Date(timeIntervalSince1970: stamp))
        return isStale ? base + " · 可能已过期" : base
    }
    var remainText: String {
        if snap.soc >= 100 { return "已充满" }
        guard snap.chargeRemainMin > 0 else { return "剩余计算中" }
        return "剩余 " + ChargeSession.shortText(snap.chargeRemainMin)
    }
    var powerText: String {
        guard snap.powerW > 1 else { return "— W" }
        return snap.powerW >= 1000
            ? String(format: "%.2f kW", snap.powerW / 1000)
            : String(format: "%.0f W", snap.powerW)
    }
}

@available(iOS 16.2, *)
private struct SystemActivityLockBanner: View {
    let context: ActivityViewContext<SystemActivityAttributes>

    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(data.name, systemImage: data.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(data.status)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(data.snap.charging ? Color.green : .white.opacity(0.6))
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("电量")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                    Text("\(data.snap.soc)%")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                if data.isChargingActivity || data.snap.charging {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(data.remainText)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green.opacity(0.92))
                        Text("\(data.powerText) · \(data.snap.rangeKm) km")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .monospacedDigit()
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(data.snap.rangeKm) km")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                        Text(data.snap.locked ? "已锁车" : "已开锁")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }

            if data.snap.charging {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x2BD4F2), Color.green],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: geo.size.width * CGFloat(min(max(data.snap.soc, 0), 100)) / 100)
                    }
                }
                .frame(height: 6)

                if let started = data.state.chargeStartedAt {
                    HStack(spacing: 6) {
                        Text("已充时长")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(timerInterval: Date(timeIntervalSince1970: started)...Date.distantFuture, countsDown: false)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 0)
                    }
                }
            }

            if !data.stats.isEmpty {
                let stats = Array(data.stats.prefix(6))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(stats.indices, id: \.self) { index in
                        let stat = stats[index]
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stat.label)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.52))
                                .lineLimit(1)
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(stat.value)
                                    .font(.system(size: 13, weight: .semibold))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)
                                if !stat.unit.isEmpty {
                                    Text(stat.unit)
                                        .font(.system(size: 9))
                                        .foregroundStyle(.white.opacity(0.5))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if !data.updatedText.isEmpty {
                Text(data.updatedText)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .foregroundStyle(.white)
        .padding(16)
    }
}

@available(iOS 16.2, *)
private struct SystemActivityExpandedLeading: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        VStack(alignment: .leading, spacing: 3) {
            Label(data.name, systemImage: data.icon)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(data.status)
                .font(.system(size: 10))
                .foregroundStyle(data.snap.charging ? Color.green : .secondary)
                .lineLimit(1)
        }
    }
}

@available(iOS 16.2, *)
private struct SystemActivityExpandedTrailing: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        VStack(alignment: .trailing, spacing: 2) {
            Text("\(data.snap.soc)%")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
            Text("电量")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

@available(iOS 16.2, *)
private struct SystemActivityExpandedBottom: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        VStack(alignment: .leading, spacing: 6) {
            if data.snap.charging {
                HStack(spacing: 8) {
                    Text("充电进度")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(min(max(data.snap.soc, 0), 100)), total: 100)
                        .tint(.green)
                    Text("\(data.snap.soc)%")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Text(data.remainText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                    Text(data.powerText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green.opacity(0.9))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Text("\(data.snap.rangeKm) km")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                }
            }
            let grid = Array(data.stats.prefix(6))
            if !grid.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                    ForEach(grid.indices, id: \.self) { index in
                        let stat = grid[index]
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(stat.label)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(stat.value)
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if !stat.unit.isEmpty {
                                Text(stat.unit)
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if !data.updatedText.isEmpty {
                Text(data.updatedText)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

@available(iOS 16.2, *)
private struct SystemActivityCompactLeading: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        Text(data.compactLeading)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

@available(iOS 16.2, *)
private struct SystemActivityCompactTrailing: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        let data = SystemActivityViewData(context: context, date: Date())
        Text(data.compactTrailing)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.green)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

@available(iOS 16.2, *)
private struct SystemActivityMinimal: View {
    let context: ActivityViewContext<SystemActivityAttributes>
    var body: some View {
        Text("\(context.state.snapshot.soc)%")
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
    }
}

@available(iOS 16.2, *)
struct SystemLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SystemActivityAttributes.self) { context in
            SystemActivityLockBanner(context: context)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SystemActivityExpandedLeading(context: context)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SystemActivityExpandedTrailing(context: context)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SystemActivityExpandedBottom(context: context)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 2)
                }
            } compactLeading: {
                SystemActivityCompactLeading(context: context)
            } compactTrailing: {
                SystemActivityCompactTrailing(context: context)
            } minimal: {
                SystemActivityMinimal(context: context)
            }
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}