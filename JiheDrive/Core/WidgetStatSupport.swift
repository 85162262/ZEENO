import Foundation

struct WidgetStatValue {
    let label: String
    let value: String
    let unit: String
}

/// 把快照解析成 19 个统计指标的可展示文本；缺数据显示「—」，不补造数据。
enum WidgetStatResolver {
    static func resolve(_ field: WidgetStatField, snap: WidgetSnap, date: Date = Date()) -> WidgetStatValue {
        switch field {
        case .today:
            return .init(label: field.title, value: km(snap.todayKm), unit: "km")
        case .last:
            return .init(label: field.title, value: snap.lastKm > 0.01 ? km(snap.lastKm) : "—", unit: snap.lastKm > 0.01 ? "km" : "")
        case .duration:
            let minutes = max(0, snap.todayMin)
            return .init(label: field.title, value: duration(minutes), unit: "")
        case .total:
            return .init(label: field.title, value: snap.totalMile > 0.01 ? km(snap.totalMile, roundLarge: true) : "—", unit: snap.totalMile > 0.01 ? "km" : "")
        case .soc:
            return .init(label: field.title, value: "\(snap.soc)", unit: "%")
        case .range:
            return .init(label: field.title, value: "\(snap.rangeKm)", unit: "km")
        case .voltage:
            return .init(label: field.title, value: snap.voltage > 1 ? String(format: "%.1f", snap.voltage) : "—", unit: snap.voltage > 1 ? "V" : "")
        case .current:
            let amps = abs(snap.current)
            return .init(label: field.title, value: amps > 0.05 ? String(format: "%.1f", amps) : "—", unit: amps > 0.05 ? "A" : "")
        case .power:
            let watts = snap.powerW > 1 ? snap.powerW : (abs(snap.current) * snap.voltage)
            if watts <= 1 { return .init(label: field.title, value: "—", unit: "") }
            if watts >= 1000 {
                return .init(label: field.title, value: String(format: "%.2f", watts / 1000), unit: "kW")
            }
            return .init(label: field.title, value: String(format: "%.0f", watts), unit: "W")
        case .chargeState:
            return .init(label: field.title, value: snap.charging ? "充电中" : "未充电", unit: "")
        case .fullAt:
            if snap.soc >= 100 {
                return .init(label: field.title, value: "已充满", unit: "")
            }
            guard snap.charging, snap.chargeRemainMin > 0 else {
                return .init(label: field.title, value: "—", unit: "")
            }
            let target = date.addingTimeInterval(Double(snap.chargeRemainMin) * 60)
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return .init(label: field.title, value: formatter.string(from: target), unit: "")
        case .charged:
            guard snap.charging, snap.sessionStartAt > 0 else {
                return .init(label: field.title, value: "—", unit: "")
            }
            let seconds = max(0, date.timeIntervalSince1970 - snap.sessionStartAt)
            return .init(label: field.title, value: elapsed(seconds), unit: "")
        case .tireFront:
            return bar(snap.tireFrontBar, label: field.title)
        case .tireRear:
            return bar(snap.tireRearBar, label: field.title)
        case .tirePair:
            let front = snap.tireFrontBar > 0.3
            let rear = snap.tireRearBar > 0.3
            if front && rear {
                return .init(label: field.title, value: String(format: "%.1f/%.1f", snap.tireFrontBar, snap.tireRearBar), unit: "bar")
            }
            if front { return bar(snap.tireFrontBar, label: field.title) }
            if rear { return bar(snap.tireRearBar, label: field.title) }
            return .init(label: field.title, value: "—", unit: "")
        case .tireTempFront:
            return temp(snap.tireFrontTemp, label: field.title)
        case .tireTempRear:
            return temp(snap.tireRearTemp, label: field.title)
        case .integral:
            return .init(label: field.title, value: snap.pointsTotal > 0 ? "\(snap.pointsTotal)" : "—", unit: snap.pointsTotal > 0 ? "分" : "")
        case .unread:
            return .init(label: field.title, value: "\(max(0, snap.unreadCount))", unit: "条")
        }
    }

    private static func km(_ value: Double, roundLarge: Bool = false) -> String {
        if value >= 100 || roundLarge { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }

    private static func duration(_ minutes: Int) -> String {
        if minutes >= 60 {
            let h = minutes / 60
            let m = minutes % 60
            return m == 0 ? "\(h)h" : "\(h)h\(m)m"
        }
        return "\(minutes) min"
    }

    private static func elapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private static func bar(_ value: Double, label: String) -> WidgetStatValue {
        guard value > 0.3 else { return .init(label: label, value: "—", unit: "") }
        return .init(label: label, value: String(format: "%.1f", value), unit: "bar")
    }

    private static func temp(_ value: Double, label: String) -> WidgetStatValue {
        guard value != 0 else { return .init(label: label, value: "—", unit: "") }
        return .init(label: label, value: String(format: "%.0f", value), unit: "°C")
    }
}