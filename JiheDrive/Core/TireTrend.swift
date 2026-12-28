import Foundation
import Combine

/// 胎压趋势跟踪：记录前后轮历史胎压读数（bar），计算均值、波动与低压/异常漏气提示。
final class TireTrend: ObservableObject {
    static let shared = TireTrend()

    struct Sample: Codable, Identifiable {
        let id: UUID
        let date: Date
        let frontBar: Double?
        let rearBar: Double?
        let frontTempC: Double?
        let rearTempC: Double?
    }

    struct SideStats {
        let count: Int
        let latest: Double?
        let average: Double?
        let minValue: Double?
        let maxValue: Double?
        let deltaFromAverage: Double?
    }

    private enum Keys {
        static let samples = "zeenoTireTrendSamples"
    }

    @Published private(set) var samples: [Sample] = []

    private init() {
        load()
    }

    func record(frontBar: Double?, rearBar: Double?, frontTempC: Double? = nil, rearTempC: Double? = nil) {
        let validFront = (frontBar.map { $0 > 0.3 && $0 < 6.0 } == true) ? frontBar : nil
        let validRear = (rearBar.map { $0 > 0.3 && $0 < 6.0 } == true) ? rearBar : nil
        guard validFront != nil || validRear != nil else { return }

        // 与上一次记录至少间隔 5 分钟，避免高频轮询刷爆历史
        if let last = samples.last, Date().timeIntervalSince(last.date) < 300 {
            return
        }

        samples.append(Sample(
            id: UUID(),
            date: Date(),
            frontBar: validFront,
            rearBar: validRear,
            frontTempC: frontTempC,
            rearTempC: rearTempC
        ))
        if samples.count > 120 {
            samples.removeFirst(samples.count - 120)
        }
        save()
    }

    var frontStats: SideStats { stats(for: samples.compactMap(\.frontBar)) }
    var rearStats: SideStats { stats(for: samples.compactMap(\.rearBar)) }

    private func stats(for values: [Double]) -> SideStats {
        guard !values.isEmpty else {
            return SideStats(count: 0, latest: nil, average: nil, minValue: nil, maxValue: nil, deltaFromAverage: nil)
        }
        let avg = values.reduce(0, +) / Double(values.count)
        let latest = values.last
        return SideStats(
            count: values.count,
            latest: latest,
            average: avg,
            minValue: values.min(),
            maxValue: values.max(),
            deltaFromAverage: latest.map { $0 - avg }
        )
    }

    /// 较历史均值下降超过 0.25 bar 时提示疑似慢漏气。
    func leakWarningText() -> String? {
        if let d = frontStats.deltaFromAverage, frontStats.count >= 3, d <= -0.25 {
            return String(format: "前轮胎压较均值低 %.2f bar，建议检查气嘴或慢漏气", abs(d))
        }
        if let d = rearStats.deltaFromAverage, rearStats.count >= 3, d <= -0.25 {
            return String(format: "后轮胎压较均值低 %.2f bar，建议检查气嘴或慢漏气", abs(d))
        }
        return nil
    }

    func reset() {
        samples.removeAll()
        save()
    }

    func summaryText() -> String {
        let f = frontStats.average.map { String(format: "%.2f", $0) } ?? "--"
        let r = rearStats.average.map { String(format: "%.2f", $0) } ?? "--"
        return "记录数: \(samples.count), 前轮均值: \(f) bar, 后轮均值: \(r) bar"
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Keys.samples),
              let decoded = try? JSONDecoder().decode([Sample].self, from: data) else { return }
        samples = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        UserDefaults.standard.set(data, forKey: Keys.samples)
    }
}
