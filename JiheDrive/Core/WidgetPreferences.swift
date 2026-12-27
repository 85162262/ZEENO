import Foundation
import WidgetKit

/// 几何面板「系统展示」同一套 19 个统计指标（稳定 id，持久化兼容）。
enum WidgetStatField: String, CaseIterable, Codable, Hashable, Identifiable {
    case today, last, duration, total
    case soc, range, voltage, current, power
    case chargeState, fullAt, charged
    case tireFront, tireRear, tirePair, tireTempFront, tireTempRear
    case integral, unread

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今日骑行"
        case .last: return "上一次骑行"
        case .duration: return "骑行时长"
        case .total: return "总里程"
        case .soc: return "电量"
        case .range: return "仪表续航"
        case .voltage: return "电压"
        case .current: return "电流"
        case .power: return "功率"
        case .chargeState: return "充电状态"
        case .fullAt: return "充满时间"
        case .charged: return "已充时长"
        case .tireFront: return "前轮胎压"
        case .tireRear: return "后轮胎压"
        case .tirePair: return "胎压"
        case .tireTempFront: return "前胎温度"
        case .tireTempRear: return "后胎温度"
        case .integral: return "积分"
        case .unread: return "未读消息"
        }
    }

    var groupTitle: String {
        switch self {
        case .today, .last, .duration, .total: return "骑行"
        case .soc, .range, .voltage, .current, .power, .chargeState, .fullAt, .charged: return "电池与充电"
        case .tireFront, .tireRear, .tirePair, .tireTempFront, .tireTempRear: return "胎压与温度"
        case .integral, .unread: return "账号"
        }
    }

    static let defaultLarge: [WidgetStatField] = [.total, .tireFront, .tireRear, .voltage, .integral, .range]
    static let defaultMedium: [WidgetStatField] = [.total, .tirePair]
    static let defaultChargingLarge: [WidgetStatField] = [.voltage, .current, .power, .soc, .range, .total]
}

enum WidgetStatSize {
    case medium
    case large

    var slotCount: Int { self == .medium ? 2 : 6 }
}

/// 小组件外观与统计配置；主 App「系统展示」页编辑，桌面小组件/实时活动共用。
struct WidgetPreferences: Codable, Equatable {
    var showName = true
    var showTime = true
    /// -1 跟随系统 / 0 浅色 / 1 深色
    var darkMode = -1
    // 日常统计
    var stats: [WidgetStatField] = []
    var mediumStats: [WidgetStatField] = []
    // 充电态统计
    var chargingStats: [WidgetStatField] = []
    var mediumChargingStats: [WidgetStatField] = []
    /// 隐藏统计块（中号/大号）
    var statsHidden = false
    /// 灵动岛紧凑态左右指标
    var compactLeading: WidgetStatField = .soc
    var compactTrailing: WidgetStatField = .range
    /// 实时活动开关
    var liveVehicle = true
    var liveCharging = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case showName, showTime, darkMode, stats, mediumStats, chargingStats, mediumChargingStats
        case statsHidden, compactLeading, compactTrailing, liveVehicle, liveCharging
    }

    // 老版本/缺字段时用默认值补齐，避免整份配置被丢弃。
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        showName = (try? box.decodeIfPresent(Bool.self, forKey: .showName)) ?? true
        showTime = (try? box.decodeIfPresent(Bool.self, forKey: .showTime)) ?? true
        darkMode = (try? box.decodeIfPresent(Int.self, forKey: .darkMode)) ?? -1
        stats = (try? box.decodeIfPresent([WidgetStatField].self, forKey: .stats)) ?? []
        mediumStats = (try? box.decodeIfPresent([WidgetStatField].self, forKey: .mediumStats))
            ?? Array(stats.prefix(2))
        chargingStats = (try? box.decodeIfPresent([WidgetStatField].self, forKey: .chargingStats)) ?? []
        mediumChargingStats = (try? box.decodeIfPresent([WidgetStatField].self, forKey: .mediumChargingStats))
            ?? Array(chargingStats.prefix(2))
        statsHidden = (try? box.decodeIfPresent(Bool.self, forKey: .statsHidden)) ?? false
        compactLeading = (try? box.decodeIfPresent(WidgetStatField.self, forKey: .compactLeading)) ?? .soc
        compactTrailing = (try? box.decodeIfPresent(WidgetStatField.self, forKey: .compactTrailing)) ?? .range
        liveVehicle = (try? box.decodeIfPresent(Bool.self, forKey: .liveVehicle)) ?? true
        liveCharging = (try? box.decodeIfPresent(Bool.self, forKey: .liveCharging)) ?? true
    }

    func resolvedStats(size: WidgetStatSize, charging: Bool) -> [WidgetStatField] {
        let count = size.slotCount
        let configured: [WidgetStatField]
        let fallback: [WidgetStatField]
        if charging {
            configured = size == .medium ? mediumChargingStats : chargingStats
            if configured.isEmpty {
                if size == .medium {
                    return resolvedStats(size: .medium, charging: false)
                }
                fallback = WidgetStatField.defaultChargingLarge
            } else {
                fallback = WidgetStatField.defaultChargingLarge
            }
        } else {
            configured = size == .medium ? mediumStats : stats
            fallback = size == .medium ? WidgetStatField.defaultMedium : WidgetStatField.defaultLarge
        }
        var result: [WidgetStatField] = []
        for field in configured where !result.contains(field) { result.append(field) }
        for field in fallback where result.count < count && !result.contains(field) { result.append(field) }
        for field in WidgetStatField.allCases where result.count < count && !result.contains(field) {
            result.append(field)
        }
        return Array(result.prefix(count))
    }

    /// 选一个已被其他槽位占用的指标时交换两格，保持唯一性（与几何面板一致）。
    mutating func setField(_ field: WidgetStatField, size: WidgetStatSize, index: Int, charging: Bool) {
        let count = size.slotCount
        guard index >= 0, index < count else { return }
        var list = resolvedStats(size: size, charging: charging)
        if let existing = list.firstIndex(of: field) {
            list.swapAt(existing, index)
        } else {
            list[index] = field
        }
        list = Array(list.prefix(count))
        if charging {
            if size == .medium { mediumChargingStats = list } else { chargingStats = list }
        } else {
            if size == .medium { mediumStats = list } else { stats = list }
        }
    }

    /// 实时活动底部统计：日常默认电量+续航；充电默认电压/电流/功率/电量/续航/总里程。
    func activityStats(charging: Bool) -> [WidgetStatField] {
        if charging {
            let configured = chargingStats.filter { WidgetStatField.allCases.contains($0) }
            let base = configured.isEmpty ? WidgetStatField.defaultChargingLarge : configured
            var result: [WidgetStatField] = []
            for field in base + WidgetStatField.defaultChargingLarge where !result.contains(field) && result.count < 6 {
                result.append(field)
            }
            return result
        }
        let configured = stats.filter { WidgetStatField.allCases.contains($0) }
        let base = configured.isEmpty ? [WidgetStatField.soc, .range] : configured
        var result: [WidgetStatField] = []
        for field in base + [WidgetStatField.soc, .range] where !result.contains(field) && result.count < 6 {
            result.append(field)
        }
        return result
    }

    func isDark(system: Bool) -> Bool {
        switch darkMode {
        case 0: return false
        case 1: return true
        default: return system
        }
    }
}

enum WidgetPreferencesStore {
    static let key = "widget_preferences_v1"

    static func load() -> WidgetPreferences {
        let suite = UserDefaults(suiteName: WidgetSnapshot.suiteName)
        if let data = suite?.data(forKey: key) ?? UserDefaults.standard.data(forKey: key),
           let prefs = try? JSONDecoder().decode(WidgetPreferences.self, from: data) {
            return prefs
        }
        return WidgetPreferences()
    }

    static func save(_ prefs: WidgetPreferences) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(data, forKey: key)
        UserDefaults.standard.set(data, forKey: key)
    }
}