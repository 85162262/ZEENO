import Foundation

/// 本地累计电池「用电量」（放电能量 kWh）。
/// 云端 batteryInfo 的 powerUseToday / powerUseMonth 在部分车型上一直返回 0，
/// 这里按 SOC 下降量 × 每 1% 电量（优先用本地充电记录反推的 kWh/%，退而用容量×电压）
/// 在本地累计今日 / 本月放电量；首次运行用已有的电量曲线与本月充电记录做一次起步估算。
final class EnergyUsageStore {
    static let shared = EnergyUsageStore()

    struct Totals {
        let todayKWh: Double
        let monthKWh: Double
        let seeded: Bool
    }

    private struct State: Codable {
        var dayKey: String = ""
        var dayKWh: Double = 0
        var monthKey: String = ""
        var monthKWh: Double = 0
        var lastSOC: Int?
        var lastAt: Double = 0
        var seeded: Bool = false
    }

    // v2：修正跨天归属，旧状态作废重新起步
    private static let storeKey = "energyUsageState.v2"
    private let defaults = UserDefaults.standard
    private var states: [String: State]

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    private init() {
        if let data = defaults.data(forKey: Self.storeKey),
           let dict = try? JSONDecoder().decode([String: State].self, from: data) {
            states = dict
        } else {
            states = [:]
        }
    }

    /// 每次拿到电池读数时调用（ChargeCenterStore.ingest 里统一喂进来）。
    func ingest(soc: Int, charging: Bool, vin: String,
                capacityAh: Double = 0, voltage: Double = 0, now: Date = Date()) {
        guard (1...100).contains(soc) else { return }
        let key = vin.isEmpty ? "default" : vin
        var state = states[key] ?? State()
        let dayKey = Self.dayFormatter.string(from: now)
        let monthKey = Self.monthFormatter.string(from: now)
        let dayChanged = state.dayKey != dayKey
        let monthChanged = state.monthKey != monthKey
        if dayChanged {
            state.dayKey = dayKey
            state.dayKWh = 0
        }
        if monthChanged {
            state.monthKey = monthKey
            state.monthKWh = 0
        }

        let perPct = ChargeSession.kWhPerPercent(capacityAh: capacityAh, voltage: voltage)

        if !state.seeded {
            state.seeded = true
            if let perPct {
                state.monthKWh = seedMonthKWh(vin: vin, soc: soc, perPct: perPct, now: now)
                state.dayKWh = traceUsageToday(vin: vin, perPct: perPct, now: now)
                state.lastSOC = soc
            }
        }

        if let perPct {
            if charging {
                // 充电时 SOC 只会往上走，把锚点跟到最新读数即可
                state.lastSOC = soc
            } else if let last = state.lastSOC {
                if !monthChanged, soc < last {
                    let delta = last - soc
                    // 单次下降 >60% 多半是云端掉线/校正跳变，不计入
                    if delta >= 1, delta <= 60 {
                        let kwh = Double(delta) * perPct
                        state.monthKWh += kwh
                        // 跨天的那段下降来自昨天最后一次读数之后，只进本月账，不算「今日用电」
                        if !dayChanged { state.dayKWh += kwh }
                    }
                }
                state.lastSOC = soc
            } else {
                state.lastSOC = soc
            }
        } else if state.lastSOC == nil {
            state.lastSOC = soc
        }
        state.lastAt = now.timeIntervalSince1970
        states[key] = state
        persist()
    }

    func totals(vin: String, now: Date = Date()) -> Totals {
        let key = vin.isEmpty ? "default" : vin
        guard let state = states[key] else {
            return Totals(todayKWh: 0, monthKWh: 0, seeded: false)
        }
        let dayKey = Self.dayFormatter.string(from: now)
        let monthKey = Self.monthFormatter.string(from: now)
        let today = state.dayKey == dayKey ? state.dayKWh : 0
        let month = state.monthKey == monthKey ? state.monthKWh : 0
        return Totals(todayKWh: today, monthKWh: month, seeded: state.seeded)
    }

    // MARK: - 首次起步估算

    /// 本月用电 ≈ 本月充电量 + (月初首次已知 SOC − 当前 SOC) × 电池总能量。
    /// 「月初首次已知 SOC」取电量曲线最早采样和本月最早一条充电记录 startSOC 中更早的那个。
    private func seedMonthKWh(vin: String, soc: Int, perPct: Double, now: Date) -> Double {
        let cal = Calendar.current
        let monthCharge = ChargeSession.monthTotals(price: 1, now: now).kWh
        var candidates: [(Date, Int)] = []
        for s in BatterySocTrace.load(vin: vin) where cal.isDate(s.date, equalTo: now, toGranularity: .month) {
            candidates.append((s.date, s.soc))
        }
        for r in ChargeSession.loadRecords() where cal.isDate(r.date, equalTo: now, toGranularity: .month) {
            if !r.vin.isEmpty, !vin.isEmpty, !WidgetSnapshot.sameVin(r.vin, vin) { continue }
            candidates.append((r.date, r.startSOC))
        }
        guard let first = candidates.min(by: { $0.0 < $1.0 }) else {
            return max(0, monthCharge)
        }
        let packKWh = perPct * 100
        let netStored = Double(soc - first.1) / 100 * packKWh
        let used = monthCharge - netStored
        return max(0, used > 0.005 ? used : monthCharge)
    }

    /// 今日用电：把电量曲线里今天的非充电 SOC 下降段按每 1% 电量累加。
    private func traceUsageToday(vin: String, perPct: Double, now: Date) -> Double {
        let cal = Calendar.current
        // 只看今天的点：昨天最后一点 → 今天第一点之间的下降可能是昨晚骑的，不能算今天
        let samples = BatterySocTrace.load(vin: vin).filter { cal.isDate($0.date, inSameDayAs: now) }
        var anchor: Int?
        var total = 0.0
        for s in samples {
            if s.c {
                anchor = s.soc
                continue
            }
            if let a = anchor, s.soc < a {
                let delta = a - s.soc
                if delta >= 1, delta <= 60 {
                    total += Double(delta) * perPct
                }
            }
            anchor = s.soc
        }
        return total
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(states) {
            defaults.set(data, forKey: Self.storeKey)
        }
    }
}
