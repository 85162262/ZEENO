import Foundation
import Combine

/// 多源遥测字段枚举：同一辆车可能同时连接 OBD、BMS、外置电控、GPS 与云端。
enum TelemetryField: String, CaseIterable, Codable, Identifiable, Hashable {
    case speed
    case soc
    case voltage
    case current
    case power
    case controllerTemp
    case motorTemp
    case batteryTemp
    case cellDelta

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speed: return "车速 (km/h)"
        case .soc: return "电量 (%)"
        case .voltage: return "总压 (V)"
        case .current: return "电流 (A)"
        case .power: return "功率 (W)"
        case .controllerTemp: return "控温 (°C)"
        case .motorTemp: return "机温 (°C)"
        case .batteryTemp: return "电温 (°C)"
        case .cellDelta: return "压差 (mV)"
        }
    }

    var defaultPriority: [TelemetrySourceKind] {
        switch self {
        case .speed: return [.externalController, .obd, .gps, .cloud]
        case .soc: return [.bms, .obd, .cloud]
        case .voltage: return [.bms, .externalController, .obd, .cloud]
        case .current: return [.bms, .externalController, .obd]
        case .power: return [.externalController, .bms, .obd]
        case .controllerTemp: return [.externalController, .obd]
        case .motorTemp: return [.externalController, .obd]
        case .batteryTemp: return [.bms, .obd, .cloud]
        case .cellDelta: return [.bms]
        }
    }
}

enum TelemetrySourceKind: String, CaseIterable, Codable, Identifiable, Hashable {
    case obd
    case bms
    case externalController
    case gps
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .obd: return "整车 OBD"
        case .bms: return "BMS 保护板"
        case .externalController: return "外置电控"
        case .gps: return "手机 GPS"
        case .cloud: return "云端接口"
        }
    }
}

/// 总线标定参数：calibrated = raw * scale + offset
struct FieldCalibration: Codable, Equatable {
    var scale: Double
    var offset: Double

    static let identity = FieldCalibration(scale: 1.0, offset: 0.0)

    func apply(_ raw: Double) -> Double {
        raw * scale + offset
    }
}

/// 多源遥测选源偏好与总线标定存储。
final class TelemetrySourcePreferences: ObservableObject {
    static let shared = TelemetrySourcePreferences()

    private enum Keys {
        static let priorities = "zeeno.telemetry.priorities"
        static let calibrations = "zeeno.telemetry.calibrations"
    }

    @Published private(set) var priorities: [TelemetryField: [TelemetrySourceKind]] = [:]
    @Published private(set) var calibrations: [TelemetryField: FieldCalibration] = [:]

    private init() {
        load()
    }

    func priority(for field: TelemetryField) -> [TelemetrySourceKind] {
        priorities[field] ?? field.defaultPriority
    }

    func setPrimarySource(_ source: TelemetrySourceKind, for field: TelemetryField) {
        var list = priority(for: field).filter { $0 != source }
        list.insert(source, at: 0)
        priorities[field] = list
        save()
    }

    func moveSource(for field: TelemetryField, fromOffsets: IndexSet, toOffset: Int) {
        var list = priority(for: field)
        let moving = fromOffsets.sorted().map { list[$0] }
        for idx in fromOffsets.sorted(by: >) {
            list.remove(at: idx)
        }
        let adjusted = min(list.count, max(0, toOffset - fromOffsets.filter { $0 < toOffset }.count))
        list.insert(contentsOf: moving, at: adjusted)
        priorities[field] = list
        save()
    }

    func calibration(for field: TelemetryField) -> FieldCalibration {
        calibrations[field] ?? .identity
    }

    func setCalibration(_ cal: FieldCalibration, for field: TelemetryField) {
        let safeScale = (cal.scale.isFinite && cal.scale > 0) ? cal.scale : 1.0
        let safeOffset = cal.offset.isFinite ? cal.offset : 0.0
        calibrations[field] = FieldCalibration(scale: safeScale, offset: safeOffset)
        save()
    }

    func resetAll() {
        priorities.removeAll()
        calibrations.removeAll()
        save()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Keys.priorities),
           let raw = try? JSONDecoder().decode([String: [String]].self, from: data) {
            var map: [TelemetryField: [TelemetrySourceKind]] = [:]
            for (k, vs) in raw {
                if let field = TelemetryField(rawValue: k) {
                    let parsed = vs.compactMap(TelemetrySourceKind.init(rawValue:))
                    if !parsed.isEmpty { map[field] = parsed }
                }
            }
            priorities = map
        }
        if let data = UserDefaults.standard.data(forKey: Keys.calibrations),
           let raw = try? JSONDecoder().decode([String: FieldCalibration].self, from: data) {
            var map: [TelemetryField: FieldCalibration] = [:]
            for (k, v) in raw {
                if let field = TelemetryField(rawValue: k) { map[field] = v }
            }
            calibrations = map
        }
    }

    private func save() {
        let pRaw = Dictionary(uniqueKeysWithValues: priorities.map { ($0.key.rawValue, $0.value.map(\.rawValue)) })
        if let data = try? JSONEncoder().encode(pRaw) {
            UserDefaults.standard.set(data, forKey: Keys.priorities)
        }
        let cRaw = Dictionary(uniqueKeysWithValues: calibrations.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(cRaw) {
            UserDefaults.standard.set(data, forKey: Keys.calibrations)
        }
    }
}

/// 融合结果：包含最终采纳值与实际胜出的数据源。
struct MergedTelemetryValue {
    let field: TelemetryField
    let rawValue: Double
    let calibratedValue: Double
    let source: TelemetrySourceKind
}

/// 多源遥测融合器：按用户设定的字段优先级挑选首个有效读数，并应用总线标定系数。
enum VehicleTelemetryMerger {
    static func resolve(
        field: TelemetryField,
        candidates: [TelemetrySourceKind: Double],
        preferences: TelemetrySourcePreferences = .shared
    ) -> MergedTelemetryValue? {
        let order = preferences.priority(for: field)
        let cal = preferences.calibration(for: field)

        for source in order {
            if let value = candidates[source], value.isFinite {
                return MergedTelemetryValue(
                    field: field,
                    rawValue: value,
                    calibratedValue: cal.apply(value),
                    source: source
                )
            }
        }
        // 回退到任何未在优先级列表中的有效源
        if let fallback = candidates.first(where: { $0.value.isFinite }) {
            return MergedTelemetryValue(
                field: field,
                rawValue: fallback.value,
                calibratedValue: cal.apply(fallback.value),
                source: fallback.key
            )
        }
        return nil
    }

    static func mergeAll(
        sources: [TelemetrySourceKind: [TelemetryField: Double]],
        preferences: TelemetrySourcePreferences = .shared
    ) -> [TelemetryField: MergedTelemetryValue] {
        var result: [TelemetryField: MergedTelemetryValue] = [:]
        for field in TelemetryField.allCases {
            var candidates: [TelemetrySourceKind: Double] = [:]
            for (source, map) in sources {
                if let val = map[field] {
                    candidates[source] = val
                }
            }
            if let merged = resolve(field: field, candidates: candidates, preferences: preferences) {
                result[field] = merged
            }
        }
        return result
    }
}
