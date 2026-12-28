import Foundation
import Combine

/// 续航自学习器：记录每次骑行段的里程增量与 SOC 消耗，
/// 用指数滑动平均（EMA）动态修正每 1% 电量对应的真实续航。
final class RangeLearner: ObservableObject {
    static let shared = RangeLearner()

    struct Segment: Codable, Identifiable {
        let id: UUID
        let date: Date
        let distanceKm: Double
        let socUsedPercent: Double
        let avgSpeedKmh: Double
        let ambientTempC: Double?

        var kmPerPercent: Double {
            guard socUsedPercent > 0 else { return 0 }
            return distanceKm / socUsedPercent
        }
    }

    private enum Keys {
        static let segments = "zeenoRangeLearnerSegments"
    }

    @Published private(set) var segments: [Segment] = []

    /// 学习到的每 1% 电量真实续航（km/%）。样本不足时返回 nil。
    var learnedKmPerPercent: Double? {
        guard !segments.isEmpty else { return nil }
        let ordered = segments.sorted { $0.date < $1.date }
        var ema = ordered[0].kmPerPercent
        let alpha = 0.25
        for seg in ordered.dropFirst() {
            ema = alpha * seg.kmPerPercent + (1.0 - alpha) * ema
        }
        return ema
    }

    private init() {
        load()
    }

    func recordSegment(distanceKm: Double, socUsedPercent: Double, avgSpeedKmh: Double = 0, ambientTempC: Double? = nil) {
        // 过滤极短/异常样本，避免噪声污染模型
        guard distanceKm >= 1.0, socUsedPercent >= 2.0 else { return }
        let ratio = distanceKm / socUsedPercent
        guard ratio >= 0.15, ratio <= 3.5 else { return }

        let seg = Segment(
            id: UUID(),
            date: Date(),
            distanceKm: distanceKm,
            socUsedPercent: socUsedPercent,
            avgSpeedKmh: max(0, avgSpeedKmh),
            ambientTempC: ambientTempC
        )
        segments.append(seg)
        if segments.count > 60 {
            segments.removeFirst(segments.count - 60)
        }
        save()
    }

    /// 给定当前 SOC(%)，返回（保守 / 标准 / 激进）估算续航（km）。
    func estimateRange(socPercent: Double) -> (conservative: Double, expected: Double, optimistic: Double)? {
        guard socPercent > 0, let kpp = learnedKmPerPercent else { return nil }
        let expected = kpp * socPercent
        return (expected * 0.85, expected, expected * 1.12)
    }

    /// 估算充满所需时间（分钟）。
    static func estimateChargeMinutes(currentSOC: Double, targetSOC: Double = 100, batteryWh: Double, chargerWatts: Double) -> Int? {
        guard targetSOC > currentSOC, batteryWh > 0, chargerWatts > 0 else { return nil }
        let neededWh = batteryWh * (targetSOC - currentSOC) / 100.0
        // 考虑充电末尾恒压降流，效率按 0.88 估算
        let hours = neededWh / (chargerWatts * 0.88)
        return max(1, Int((hours * 60.0).rounded()))
    }

    func reset() {
        segments.removeAll()
        save()
    }

    func summaryText() -> String {
        guard let kpp = learnedKmPerPercent else {
            return "样本数: \(segments.count)（积累至少 1 段 >=1km 且 >=2% 耗电骑行后生效）"
        }
        return "样本数: \(segments.count), 真实能耗: \(String(format: "%.2f", kpp)) km/%, 满电估算: \(String(format: "%.1f", kpp * 100)) km"
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Keys.segments),
              let decoded = try? JSONDecoder().decode([Segment].self, from: data) else { return }
        segments = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(segments) else { return }
        UserDefaults.standard.set(data, forKey: Keys.segments)
    }
}
