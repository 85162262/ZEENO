import Foundation

/// 健康度评估里的一条依据（用于「健康状态」卡片里逐条展示）。
struct BatteryHealthReason: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    /// 该项扣了多少分（0 = 没扣分）
    let deduction: Int
    var ok: Bool { deduction == 0 }
}

/// 结合 BMS 保护板实时数据 + 云端电池信息算出来的健康报告。
struct BatteryHealthReport {
    enum Grade: Int {
        case excellent = 0, good, fair, poor, bad

        var title: String {
            switch self {
            case .excellent: return "优"
            case .good: return "良"
            case .fair: return "一般"
            case .poor: return "较差"
            case .bad: return "差"
            }
        }
    }

    enum Source {
        case bmsLive
        case bmsCached
        case cloud

        var badge: String {
            switch self {
            case .bmsLive: return "BMS 实时评估"
            case .bmsCached: return "BMS 离线 · 上次数据"
            case .cloud: return "云端数据 · 未连 BMS"
            }
        }
    }

    let score: Int
    let grade: Grade
    let source: Source
    /// 容量保持率 SOH（%），优先 BMS 上报，其次云端
    let soh: Double?
    let sohFromBMS: Bool
    /// 电芯压差（mV）
    let cellDeltaMV: Double?
    /// 压差是否在充放电途中测得（动态阈值更宽）
    let cellDeltaDynamic: Bool
    let maxTemp: Double?
    let tempSpread: Double?
    let cycles: Int?
    let hasProtection: Bool
    let hasAlarm: Bool
    let reasons: [BatteryHealthReason]
    let verdict: String
}

/// 电池健康度评估规则（参考公开资料整理）：
/// 1. 容量保持率 / SOH：SOH = 可用容量 ÷ 额定容量 × 100%。行业通行分档（IEEE 1188 及国内评估文献）：
///    ≥95% 良好、85–95% 衰退、80–85% 加速衰退、<80% 异常（更换参考线）；
///    工信部《电动自行车用锂离子电池健康评估工作指引》：放电容量衰减率 >50%（SOH <50%）、
///    内阻 >0.5Ω、频繁电压/电流/温度异常报警、循环次数超厂家规定 → 存在健康隐患、不建议继续使用。
/// 2. 电芯压差（单体一致性）：宁德时代公开的 LFP 参考范围 —— 静置 ≤10–20mV，充电 / 放电 20–50mV；
///    T/CAAMTB 动力电池性能评估：单体电压一致性偏差 ≤ 平均电压 ×2.5% ×0.25（3.2V 电芯约 20mV）。
/// 3. 温度：T/CAAMTB 温度一致性（最高-最低）：≤2.5℃ 不扣分，2.5–5℃ -1，5–7.5℃ -4，7.5–10℃ -6，>10℃ -10；
///    电芯温度 >45℃ 偏高、>55℃ 危险（常见锂电保护阈值 55–65℃）。
/// 4. 循环次数：电动车锂电池常见质保/寿命参考 500 次循环后容量保持 ≥80%（GB/T 36972、常见车规 400–600 次）。
/// 5. 保护板告警：频繁保护/告警本身即健康隐患（工信部指引第四条）。
/// 当前 ANT 协议未解出内阻，故内阻暂不计分。
enum BatteryHealthEvaluator {
    /// 权重：容量 45 / 压差 25 / 温度 10 / 循环 15 / 保护告警 15，满分 100。
    static func evaluate(bms: ANTBMSReading?,
                         bmsFresh: Bool,
                         cloud: BatteryInfo?,
                         fallbackCycleCount: Int? = nil) -> BatteryHealthReport? {
        let cloudSoh = cloud?.soh.flatMap { ($0 > 0 && $0 <= 100) ? $0 : nil }
        let bmsSoh: Double? = {
            guard let raw = bms?.stateOfHealth, (1...100).contains(raw) else { return nil }
            return Double(raw)
        }()
        let soh = bmsSoh ?? cloudSoh
        let cycles = cloud?.cycleCount ?? fallbackCycleCount
        let hasBMSData = bms != nil
        // 只有云端 score「优」而无 SOH/循环/保护板数据时不出综合评分，避免空维度算成 100 分
        guard hasBMSData || soh != nil || cycles != nil else { return nil }

        var reasons: [BatteryHealthReason] = []
        var deduction = 0

        // 1. 容量保持率（最多 -45）
        if let soh {
            let pts: Int
            switch soh {
            case 95...: pts = 0
            case 90..<95: pts = 3
            case 85..<90: pts = 6
            case 80..<85: pts = 12
            case 70..<80: pts = 22
            case 60..<70: pts = 32
            default: pts = 45
            }
            deduction += pts
            let note: String
            switch soh {
            case 95...: note = "容量充足，几乎无衰减"
            case 85..<95: note = "轻度衰减，属正常范围"
            case 80..<85: note = "已到行业 80% 更换参考线附近，留意续航变化"
            case 70..<80: note = "明显衰减，续航缩短"
            case 60..<70: note = "严重衰减"
            default: note = "容量衰减已接近或超过 50%"
            }
            let source = bmsSoh != nil ? "BMS 上报" : "云端接口"
            reasons.append(BatteryHealthReason(
                title: "容量保持率",
                detail: String(format: "%.0f%%（%@）· %@", soh, source, note),
                deduction: pts
            ))
        } else {
            reasons.append(BatteryHealthReason(
                title: "容量保持率",
                detail: "BMS 与云端均未上报 SOH，此项暂未计分",
                deduction: 0
            ))
        }

        // 2. 电芯压差（最多 -25）
        var cellDeltaMV: Double?
        var deltaDynamic = false
        if let bms, let deltaV = bms.cellDelta {
            let mv = deltaV * 1000
            cellDeltaMV = mv
            let amps = abs(bms.current)
            deltaDynamic = amps >= 0.5
            // 静置：≤20mV 满分；20–50 → 0~6；50–100 → 6~14；100–200 → 14~25
            // 充放电：阈值放宽到 ≤50 / 50–100 / 100–200 / 200–400
            let stops: [(Double, Int)] = deltaDynamic
                ? [(50, 0), (100, 6), (200, 14), (400, 25)]
                : [(20, 0), (50, 6), (100, 14), (200, 25)]
            let pts = scaled(mv, stops)
            deduction += pts
            let note: String
            if pts == 0 {
                note = "一致性好"
            } else if pts <= 6 {
                note = "在正常参考范围内，继续观察"
            } else if pts <= 14 {
                note = "压差偏大，建议做一次均衡"
            } else {
                note = "压差过大，可能存在单串落后或连接电阻偏大"
            }
            reasons.append(BatteryHealthReason(
                title: "电芯压差",
                detail: String(format: "%.0f mV（%@）· %@", mv, deltaDynamic ? "充放电中" : "静置", note),
                deduction: pts
            ))
        } else if bms != nil {
            reasons.append(BatteryHealthReason(
                title: "电芯压差",
                detail: "保护板未返回单体电压，此项未计分",
                deduction: 0
            ))
        }

        // 3. 温度 / 温差（最多 -10）
        var maxTemp: Double?
        var tempSpread: Double?
        if let bms {
            let temps = bms.temperatures.compactMap { $0 }
            if let hi = bms.maximumTemperature {
                maxTemp = hi
                var pts = scaled(hi, [(45, 0), (55, 6), (70, 6)])
                var parts: [String] = [String(format: "最高 %.0f℃", hi)]
                if temps.count >= 2, let lo = temps.min() {
                    let spread = hi - lo
                    tempSpread = spread
                    pts += scaled(spread, [(2.5, 0), (5, 1), (7.5, 3), (10, 6), (15, 10)])
                    if spread >= 1 { parts.append(String(format: "温差 %.1f℃", spread)) }
                }
                pts = min(pts, 10)
                deduction += pts
                let note: String
                if pts == 0 {
                    note = "温度正常"
                } else if hi > 55 {
                    note = "电芯温度过高，停止充放电并检查"
                } else if hi > 45 {
                    note = "温度偏高，避免高负载/暴晒"
                } else {
                    note = "电芯温差偏大，注意散热与均衡"
                }
                reasons.append(BatteryHealthReason(
                    title: "温度",
                    detail: parts.joined(separator: " · ") + " · " + note,
                    deduction: pts
                ))
            }
        }

        // 4. 循环次数（最多 -15）
        if let cycles {
            let pts = scaled(Double(cycles), [(100, 0), (300, 5), (500, 9), (800, 13), (1200, 15)])
            deduction += pts
            let note: String
            if cycles <= 100 {
                note = "循环很少，接近新电池"
            } else if cycles <= 300 {
                note = "正常使用中"
            } else if cycles <= 500 {
                note = "接近常见 500 次寿命参考线"
            } else if cycles <= 800 {
                note = "已超常见 500 次参考线，关注容量衰减"
            } else {
                note = "循环次数较高，注意容量与内阻变化"
            }
            reasons.append(BatteryHealthReason(
                title: "循环次数",
                detail: "\(cycles) 次 · \(note)",
                deduction: pts
            ))
        }

        // 5. 保护板告警（最多 -15）
        var hasProtection = false
        var hasAlarm = false
        if let bms {
            hasProtection = bms.protectionBits != 0
            hasAlarm = bms.alarmBits != 0
            var pts = 0
            if hasProtection { pts += 15 }
            if hasAlarm { pts += 8 }
            pts = min(pts, 15)
            deduction += pts
            let detail: String
            if hasProtection {
                detail = String(format: "保护板有保护动作（0x%llX）", bms.protectionBits)
            } else if hasAlarm {
                detail = String(format: "保护板有告警位（0x%llX）", bms.alarmBits)
            } else if bms.hasAlarm {
                detail = String(format: "保护板状态字异常（0x%llX）", bms.warningBits)
            } else {
                detail = "无保护 / 告警位"
            }
            reasons.append(BatteryHealthReason(title: "保护状态", detail: detail, deduction: pts))
        }

        let score = max(0, 100 - min(deduction, 100))
        let grade: BatteryHealthReport.Grade
        switch score {
        case 90...: grade = .excellent
        case 80..<90: grade = .good
        case 70..<80: grade = .fair
        case 60..<70: grade = .poor
        default: grade = .bad
        }

        let source: BatteryHealthReport.Source
        if bms != nil {
            source = bmsFresh ? .bmsLive : .bmsCached
        } else {
            source = .cloud
        }

        let verdict: String
        if hasProtection || hasAlarm {
            verdict = "保护板当前有保护/告警动作，先排查故障后再判断健康度。"
        } else if let soh, soh < 50 {
            verdict = "容量保持率低于 50%，按工信部《电动自行车用锂离子电池健康评估工作指引》属健康隐患，建议更换电池。"
        } else if grade == .bad {
            verdict = "健康度较差，建议尽快检测电芯并考虑更换。"
        } else if (soh ?? 100) < 80 || grade == .poor {
            verdict = "电池已明显衰减，建议做均衡后复测容量与压差，必要时更换。"
        } else {
            switch grade {
            case .excellent: verdict = "电池状态良好，保持正常使用与定期检查即可。"
            case .good: verdict = "整体健康，建议定期观察电芯压差。"
            case .fair: verdict = "可继续使用，注意压差变化与续航表现。"
            default: verdict = "电池状态一般，建议加强关注。"
            }
        }

        return BatteryHealthReport(
            score: score,
            grade: grade,
            source: source,
            soh: soh,
            sohFromBMS: bmsSoh != nil,
            cellDeltaMV: cellDeltaMV,
            cellDeltaDynamic: deltaDynamic,
            maxTemp: maxTemp,
            tempSpread: tempSpread,
            cycles: cycles,
            hasProtection: hasProtection,
            hasAlarm: hasAlarm,
            reasons: reasons,
            verdict: verdict
        )
    }

    /// 分段线性扣分：stops 为 (阈值, 该阈值时的扣分)，超过最后一个阈值按封顶值。
    private static func scaled(_ value: Double, _ stops: [(Double, Int)]) -> Int {
        guard let first = stops.first else { return 0 }
        if value <= first.0 { return first.1 }
        for index in 1..<stops.count {
            let prev = stops[index - 1]
            let next = stops[index]
            if value <= next.0 {
                let span = max(next.0 - prev.0, 0.0001)
                let t = (value - prev.0) / span
                return Int((Double(prev.1) + t * Double(next.1 - prev.1)).rounded())
            }
        }
        return stops.last!.1
    }
}
