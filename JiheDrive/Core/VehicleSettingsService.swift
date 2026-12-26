import Foundation

// MARK: - Public row model (mirrors ZEEHO web panel MODEL_SETTINGS)

enum VehicleSettingRowKind: String {
    case toggle = "switch"
    case select
    case value
    case version
    case action
    case palette
    case band
    case none
}

struct VehicleSettingOption: Identifiable, Hashable {
    let value: String
    let label: String
    var id: String { value }
}

struct VehicleSettingSub: Identifiable, Hashable {
    let title: String
    let value: String
    var id: String { title + "=" + value }
}

struct VehicleSettingRow: Identifiable {
    let id: String                 // code
    let code: String
    let title: String
    let kind: VehicleSettingRowKind
    let binary: Bool
    let rawValue: Any?
    let display: String
    let subs: [VehicleSettingSub]
    let note: String
    let tip: String
    let desc: String
    let state: String
    let stateMore: [String]
    let options: [VehicleSettingOption]
    let choices: [VehicleSettingOption]
    let palette: [LightPaletteColor]
    let color: LightPaletteColor?
    let mono: Bool
    let unsupported: Bool
    let panel: Bool
    let write: VehicleSettingWriteSpec?
    let group: String

    var isWritable: Bool { write != nil && write?.ready == true && !unsupported }
    var switchOn: Bool {
        guard kind == .toggle else { return false }
        if binary { return Truthy(rawValue) }
        return false
    }
}

final class LightPaletteColor: Identifiable, Hashable {
    let id: Int
    let name: String
    let hex: String
    let label: String

    init(id: Int, name: String, hex: String, label: String) {
        self.id = id
        self.name = name
        self.hex = hex
        self.label = label
    }

    static func == (lhs: LightPaletteColor, rhs: LightPaletteColor) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.hex == rhs.hex
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(hex)
    }
}

struct VehicleSettingGroup: Identifiable {
    let id: String
    let title: String
    let icon: String
    let rows: [VehicleSettingRow]
}

struct VehicleSettingWriteSpec {
    let ep: String
    let kind: String
    let commond: String?
    let on: Any
    let off: Any
    let param: String?
    let version: String
    let field: String?
    let rideModel: String?
    let switchCommond: String?
    let valueCommond: String?
    let commondOf: [String: String]
    let verifyKeys: [String]
    let sideEffectKeys: [String]
    let ready: Bool
}

enum VehicleSettingEndpoint {
    case propertyOne
    case soundSize
    case lowPowerRule
    case motoPlay
    case lowPowerPhoneRemind

    static func from(_ ep: String) -> VehicleSettingEndpoint {
        switch ep {
        case "set_sound_size": return .soundSize
        case "set_lowpower": return .lowPowerRule
        case "set_motoPlay": return .motoPlay
        case "set_low_power_phone_remind": return .lowPowerPhoneRemind
        default: return .propertyOne
        }
    }
}

enum VehicleSettingError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - JSON helpers

func jsString(_ value: Any?) -> String {
    guard let value = value, !(value is NSNull) else { return "" }
    if let s = value as? String { return s }
    if let n = value as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() {
            return n.boolValue ? "1" : "0"
        }
        if n.doubleValue == Double(n.int64Value) { return String(n.int64Value) }
        return String(n.doubleValue)
    }
    return String(describing: value)
}

private func jsInt(_ value: Any?) -> Int? {
    if let n = value as? NSNumber { return n.intValue }
    if let s = value as? String { return Int(s) }
    return nil
}

func jsBoolFlag(_ value: Any?) -> Bool {
    guard let value = value else { return false }
    if let n = value as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return n.intValue != 0
    }
    if let s = value as? String {
        let low = s.lowercased()
        return s == "1" || low == "true" || low == "y" || low == "yes"
    }
    return false
}

/// JS truthiness for `_0x2c312c` (binary "on" conversion)
private func Truthy(_ value: Any?) -> Bool {
    guard let value = value, !(value is NSNull) else { return false }
    if let s = value as? String {
        return s == "1" || s.lowercased() == "true" || s.lowercased() == "y" || s.lowercased() == "yes"
    }
    if let n = value as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return n.doubleValue != 0
    }
    return false
}

private func isBinary(_ value: Any?) -> Bool {
    guard let value = value, !(value is NSNull) else { return false }
    if let s = value as? String { return s == "1" || s == "0" }
    if let n = value as? NSNumber {
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return true }
        return n.doubleValue == 0 || n.doubleValue == 1
    }
    return false
}

private func lookup(_ object: Any?, _ path: String) -> Any? {
    var cur: Any? = object
    for part in path.split(separator: ".").map(String.init) {
        guard let dict = cur as? [String: Any] else { return nil }
        cur = dict[part]
    }
    return cur
}

private func asDict(_ value: Any?) -> [String: Any] {
    value as? [String: Any] ?? [:]
}

private func asArray(_ value: Any?) -> [Any] {
    value as? [Any] ?? []
}

/// Keep JS style object string-key ordering: numeric keys ascending first.
private func sortedOptionKeys(_ dict: [String: Any]) -> [String] {
    let keys = dict.keys.filter { !($0.isEmpty) }
    return keys.sorted { a, b in
        if let na = Double(a), let nb = Double(b), na != nb { return na < nb }
        return a < b
    }
}

// MARK: - Model resource

final class VehicleSettingsModelData {
    static let shared = VehicleSettingsModelData()

    let setRows: [String: [String: Any]]
    let extraRows: [[String: Any]]
    let writeTable: [String: [String: Any]]
    let buttonActions: [[String: Any]]
    let comboActions: [[String: Any]]
    let lightPalette: [LightPaletteColor]
    let chargePowerDefaults: [Int]

    private init() {
        var data: [String: Any] = [:]
        if let url = Bundle.main.url(forResource: "vehicle_settings_model", withExtension: "json"),
           let raw = try? Data(contentsOf: url),
           let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            data = obj
        }
        setRows = data["setRows"] as? [String: [String: Any]] ?? [:]
        extraRows = data["extraRows"] as? [[String: Any]] ?? []
        writeTable = data["write"] as? [String: [String: Any]] ?? [:]
        buttonActions = data["buttonActions"] as? [[String: Any]] ?? []
        comboActions = data["comboActions"] as? [[String: Any]] ?? []
        let rawPalette = data["lightPalette"] as? [[String: Any]] ?? []
        lightPalette = rawPalette.compactMap { item in
            let id = jsInt(item["id"]) ?? 0
            let name = jsString(item["name"])
            let hex = jsString(item["hex"])
            return LightPaletteColor(id: id, name: name, hex: hex, label: name.isEmpty ? "色号 \(id)" : name)
        }
        chargePowerDefaults = data["chargePowerDefaults"] as? [Int] ?? [350, 450, 550, 650, 750, 1900]
    }

    func lightColor(_ raw: Any?) -> LightPaletteColor {
        let id = jsInt(raw) ?? 0
        if let match = lightPalette.first(where: { $0.id == id }) { return match }
        let text = jsString(raw)
        if text.isEmpty {
            return LightPaletteColor(id: 0, name: "", hex: "", label: "—")
        }
        return LightPaletteColor(id: id, name: "", hex: "", label: "色号 \(text)")
    }

    static func writeSpec(_ raw: [String: Any]) -> VehicleSettingWriteSpec {
        let kind = jsString(raw["kind"])
        let commond = raw["commond"].map { jsString($0) }
        var commondOf: [String: String] = [:]
        if let map = raw["commondOf"] as? [String: Any] {
            for (k, v) in map { commondOf[k] = jsString(v) }
        } else if let map = raw["commondOf"] as? [AnyHashable: Any] {
            for (k, v) in map { commondOf[jsString(k)] = jsString(v) }
        }
        let ready = (kind != "commond") || ((commond ?? "").isEmpty == false)
        return VehicleSettingWriteSpec(
            ep: jsString(raw["ep"]),
            kind: kind,
            commond: commond,
            on: raw["on"] ?? "1",
            off: raw["off"] ?? "0",
            param: raw["param"].map { jsString($0) },
            version: jsString(raw["version"]),
            field: raw["field"].map { jsString($0) },
            rideModel: raw["rideModel"].map { jsString($0) },
            switchCommond: raw["switchCommond"].map { jsString($0) },
            valueCommond: raw["valueCommond"].map { jsString($0) },
            commondOf: commondOf,
            verifyKeys: (raw["verifyKeys"] as? [Any])?.map { jsString($0) } ?? [],
            sideEffectKeys: (raw["sideEffectKeys"] as? [Any])?.map { jsString($0) } ?? [],
            ready: ready
        )
    }
}

// MARK: - Vehicle profile

struct VehicleProfile {
    let type: String
    let family: String
    let isAE7: Bool

    init(homeRaw: [String: Any]) {
        let rawType = jsString(homeRaw["vehicleType"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        type = rawType
        if rawType.hasPrefix("AE7") { family = "AE7" }
        else if rawType.hasPrefix("AE5I") { family = "AE5I" }
        else if rawType.hasPrefix("AE5") { family = "AE5" }
        else { family = rawType.isEmpty ? "UNKNOWN" : rawType }
        isAE7 = family == "AE7"
    }

    var model: String { type }

    var firmwareQuery: Bool {
        ["AE3", "AE3PRO", "AE3I", "AE3IPRO", "AE5", "AE5I", "AE5IPRO"].contains(type)
    }

    var ota: Bool {
        ["AE5", "AE5I", "AE5IPRO"].contains(type)
    }

    func allows(_ def: [String: Any]) -> Bool {
        let models = (def["models"] as? [Any])?.map { jsString($0) } ?? []
        if models.isEmpty { return true }
        return models.contains { family == $0 || family.hasPrefix($0) }
    }
}

struct InstrumentCapabilities {
    let model: String
    let ota: Bool
    let firmwareQuery: Bool
    let supported: Bool?

    init(profile: VehicleProfile, capsData: [[String: Any]], homeRaw: [String: Any]) {
        model = profile.model
        ota = profile.ota
        firmwareQuery = profile.firmwareQuery
        let cap = capsData.first { jsString($0["functionCode"]) == "INSTRUMENT_SET_CUSTOM_WALLPAPER" }
        if let flag = cap?["isSupport"] {
            if let n = flag as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                supported = n.intValue != 0
            } else {
                supported = jsBoolFlag(flag)
            }
        } else if let flag = homeRaw["supportCustomWallpaper"] {
            if let n = flag as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                supported = n.intValue != 0
            } else {
                supported = jsBoolFlag(flag)
            }
        } else {
            supported = nil
        }
    }
}

// MARK: - Service

enum VehicleSettingsService {

    private static let model = VehicleSettingsModelData.shared

    static func fetch(curated: Bool = true,
                      client: ZeehoClient = .shared,
                      vehicle: Vehicle) async throws -> (groups: [VehicleSettingGroup], info: [String: Any], capsCount: Int) {
        let vin = vehicle.vinNo
        async let capsTask: [String: Any] = client.get(
            "/v1.0/app/cfmotoserverapp/vehicleSet/items",
            query: ["homepageInvoke": "1", "vinNo": vin]
        )
        async let infoTask: [String: Any] = client.get(
            "/v1.0/app/cfmotoserverapp/vehicleSet/vehicleSetInfo/\(vin)"
        )
        async let homeTask: [String: Any]? = try? await client.get(
            "/v1.0/app/cfmotoserverapp/vehicleHomePageV2/\(vin)"
        )
        async let batteryTask: [String: Any]? = try? await client.get(
            "/v1.0/app/cfmotoserverapp/batteryInfo/\(vin)"
        )
        let (capsResp, infoResp, homeResp, batteryResp) = try await (capsTask, infoTask, homeTask, batteryTask)
        let capsData = (capsResp["data"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        let info = infoResp["data"] as? [String: Any] ?? [:]
        let homeRaw = homeResp?["data"] as? [String: Any] ?? [:]
        let batteryRaw = batteryResp?["data"] as? [String: Any] ?? [:]

        var chargeOptions: [String: Any]? = nil
        if capsData.contains(where: { jsString($0["functionCode"]) == "CHARGING_POWER_AE8" }) {
            chargeOptions = try? await client.get(
                "/v1.0/app/cfmotoserverapp/vehicleSet/chargePower/options",
                query: ["flag": "0", "vinNo": vin]
            )
        }
        let groups = buildGroups(capsData: capsData, info: info, homeRaw: homeRaw,
                                 batteryRaw: batteryRaw, chargeOptions: chargeOptions,
                                 curated: curated)
        return (groups, info, capsData.count)
    }

    static func fetchInfo(vin: String, client: ZeehoClient = .shared) async throws -> [String: Any] {
        let resp = try await client.get("/v1.0/app/cfmotoserverapp/vehicleSet/vehicleSetInfo/\(vin)")
        return resp["data"] as? [String: Any] ?? [:]
    }

    // MARK: Row building

    static func buildGroups(capsData: [[String: Any]],
                            info: [String: Any],
                            homeRaw: [String: Any],
                            batteryRaw: [String: Any],
                            chargeOptions: [String: Any]?,
                            curated: Bool) -> [VehicleSettingGroup] {
        let profile = VehicleProfile(homeRaw: homeRaw)
        let instrument = InstrumentCapabilities(profile: profile, capsData: capsData, homeRaw: homeRaw)
        let capByCode: [String: [String: Any]] = Dictionary(capsData.map {
            (jsString($0["functionCode"]).isEmpty ? "?" : jsString($0["functionCode"]), $0)
        }, uniquingKeysWith: { _, last in last })
        let disabled = asArray(info["disabledContent"])

        var rowsByGroup: [String: [VehicleSettingRow]] = [:]
        var seenKeys = Set<String>()
        var seenDefs = Set<String>()
        var addedCodes = Set<String>()
        let capCodes = Set(capsData.map { jsString($0["functionCode"]) })

        func identity(_ def: [String: Any]) -> String {
            let key = jsString(def["key"])
            if !key.isEmpty {
                return jsString(def["g"]) + "::" + jsString(def["t"]) + "::" + key + "::" + jsString(def["writeKey"])
            }
            return jsString(def["t"]) + "::" + jsString(def["g"])
        }

        func makeRow(code: String, def: [String: Any], cap: [String: Any]?, unsupported: Bool) -> VehicleSettingRow {
            let keyPath = jsString(def["key"])
            let from = jsString(def["from"])
            var base: [String: Any] = info
            if from == "home" { base = homeRaw }
            else if from == "battery" { base = batteryRaw }
            var raw: Any? = keyPath.isEmpty ? nil : lookup(base, keyPath)
            if let gate = def["gate"] as? String, !gate.isEmpty {
                let gateVal = lookup(base, gate)
                let closed = gateVal == nil || gateVal is NSNull || jsString(gateVal) == "" || jsString(gateVal) == "0" || jsString(gateVal).lowercased() == "false"
                let displayKey = (def["displayKey"] as? String) ?? keyPath
                raw = closed ? 0 : (lookup(base, displayKey) ?? 0)
            }
            if def["kind"] as? String == "version", let suffixKey = def["suffixKey"] as? String {
                let a = jsString(lookup(base, keyPath))
                let b = jsString(lookup(base, suffixKey))
                raw = a.isEmpty ? "" : a + " – " + b
            }
            let firstKey = keyPath.split(separator: ".").first.map(String.init) ?? ""
            let stateList: [String] = disabled.compactMap { item -> String? in
                let dict = asDict(item)
                let fn = jsString(dict["functionName"]).split(separator: "_").first.map(String.init) ?? ""
                guard fn == firstKey else { return nil }
                let content = jsString(dict["content"])
                return content.isEmpty ? nil : content
            }
            let subs: [VehicleSettingSub] = asArray(def["subs"]).compactMap { item in
                let sub = asDict(item)
                let subKey = jsString(sub["key"])
                let v = lookup(base, subKey)
                guard let value = v, !(value is NSNull), jsString(value) != "" else { return nil }
                let isColorKey = subKey.range(of: "^lightEffectSetting\\.(eco|street|sport)Color$", options: .regularExpression) != nil
                let text: String
                if isColorKey {
                    let c = model.lightColor(value)
                    text = c.name.isEmpty ? jsString(value) : c.name
                } else if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() {
                    text = n.boolValue ? "开" : "关"
                } else if let b = value as? Bool {
                    text = b ? "开" : "关"
                } else {
                    text = jsString(value)
                }
                let unit = jsString(sub["unit"])
                return VehicleSettingSub(title: jsString(sub["t"]), value: text + (unit.isEmpty ? "" : " " + unit))
            }

            let kindRaw = jsString(def["kind"])
            let kind = VehicleSettingRowKind(rawValue: kindRaw) ?? .none
            let noState = jsBoolFlag(def["noState"])
            let binary = noState || isBinary(raw)
            let missing = raw == nil || raw is NSNull || jsString(raw).isEmpty
            var optionsDict: [String: Any] = asDict(def["options"])
            if let speedRange = def["speedRange"] as? [String: Any] {
                let mode = jsString(speedRange["mode"]).uppercased()
                let cfg = asArray(capByCode["CUSTOMIZE_MAX_SPEED"]?["functionConfig"])
                if let item = cfg.map({ asDict($0) }).first(where: { jsString($0["driveMode"]).uppercased() == mode }),
                   let minV = jsInt(item["minSpeed"]), let maxV = jsInt(item["maxSpeed"]), maxV > minV {
                    var built: [String: Any] = [:]
                    for v in minV...maxV { built[String(v)] = "\(v) km/h" }
                    if let unlimited = speedRange["unlimited"], jsString(unlimited) != "" {
                        built[jsString(unlimited)] = "无限制"
                    }
                    optionsDict = built
                }
            }
            if jsBoolFlag(def["chargeOptions"]), let chargeOptions = chargeOptions {
                if let parsed = parseChargePowerOptions(chargeOptions) {
                    optionsDict = parsed
                }
            }

            var display = ""
            switch kind {
            case .toggle:
                if missing { display = "—" }
                else if binary { display = Truthy(raw) ? "已开启" : "已关闭" }
                else { display = "档位 " + jsString(raw) }
            case .select:
                let key = jsString(raw)
                if let label = optionsDict[key] {
                    display = jsString(label)
                } else if missing {
                    display = "—"
                } else {
                    display = key
                }
            case .palette:
                let c = model.lightColor(raw)
                display = c.name.isEmpty ? c.label : "\(c.name) · \(c.id)"
            case .value, .version:
                let choices = asArray(def["choices"]).map { asDict($0) }
                if let choice = choices.first(where: { jsString($0["value"]) == jsString(raw) }) {
                    display = jsString(choice["label"])
                } else if missing {
                    display = "—"
                } else {
                    let unit = jsString(def["unit"])
                    display = jsString(raw) + (unit.isEmpty ? "" : " " + unit)
                }
            default:
                display = ""
            }

            let writeKey = jsString(def["writeKey"]).isEmpty ? keyPath : jsString(def["writeKey"])
            let rawWrite = def["key"] != nil && !jsBoolFlag(def["noWrite"]) ? model.writeTable[writeKey] : nil
            let writeSpec = rawWrite.map { VehicleSettingsModelData.writeSpec($0) }
            let writable = writeSpec?.ready == true
            let hasPanel = jsBoolFlag(def["panel"])
            var desc = ""
            if writable || hasPanel {
                let explicit = jsString(def["desc"])
                let note = jsString(def["note"])
                desc = !explicit.isEmpty ? explicit : note
            } else {
                let explicit = jsString(def["desc"])
                let note = jsString(def["note"])
                let base = !explicit.isEmpty ? explicit : note
                desc = base.isEmpty ? "未适配：云端指令码还没实测到" : base + " · 未适配：云端指令码还没实测到"
            }

            let rowCode = code.isEmpty ? jsString(def["t"]) : code
            return VehicleSettingRow(
                id: rowCode,
                code: rowCode,
                title: jsString(def["t"]),
                kind: kind,
                binary: binary,
                rawValue: raw,
                display: display,
                subs: subs,
                note: jsString(def["note"]),
                tip: jsString(def["obs"]),
                desc: desc,
                state: stateList.first ?? "",
                stateMore: Array(stateList.dropFirst()),
                options: sortedOptionKeys(optionsDict).map { VehicleSettingOption(value: $0, label: jsString(optionsDict[$0])) },
                choices: kind == .value ? buildChoices(def: def, capByCode: capByCode, profile: profile) : [],
                palette: kind == .palette ? model.lightPalette : [],
                color: kind == .palette ? model.lightColor(raw) : nil,
                mono: jsBoolFlag(def["mono"]),
                unsupported: unsupported,
                panel: hasPanel,
                write: writeSpec,
                group: jsString(def["g"])
            )
        }

        // 1) Capability-driven rows
        for cap in capsData {
            let code = jsString(cap["functionCode"])
            let isSupport = cap["isSupport"]
            guard var def = model.setRows[code] else { continue }
            let unsupported: Bool
            if let n = isSupport as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                unsupported = n.intValue == 0
            } else if let b = isSupport as? Bool {
                unsupported = !b
            } else {
                unsupported = false
            }
            if !profile.allows(def) { continue }
            if code == "E_CUSHION_SENSOR" {
                let voList = asArray(info["rideFunctionVOList"]).map { asDict($0) }
                if voList.contains(where: { jsString($0["parentCode"]) == code && jsString($0["functionCode"]) == "2.0" }) {
                    def["key"] = "ecushionSensor"
                    def["subs"] = []
                }
            }
            let ident = identity(def)
            if seenKeys.contains(ident) || seenDefs.contains(ident) { continue }
            seenKeys.insert(ident)
            seenDefs.insert(ident)
            addedCodes.insert(code)
            let row = makeRow(code: code, def: def, cap: cap, unsupported: unsupported)
            rowsByGroup[row.group, default: []].append(row)
        }

        // 2) Speed rows fallback when capability table misses them
        for code in ["ecoMaxSpeed", "streetMaxSpeed", "sportMaxSpeed"] {
            guard let def = model.setRows[code], !seenDefs.contains(identity(def)), !capCodes.contains(code) else { continue }
            seenDefs.insert(identity(def))
            addedCodes.insert(code)
            let row = makeRow(code: code, def: def, cap: nil, unsupported: false)
            rowsByGroup[row.group, default: []].append(row)
        }

        // 3) AE7 fallback rows
        if profile.isAE7 {
            for code in ["CUSTOM_BUTTON_LEFT", "CUSTOM_BUTTON_COMBINATION", "lightEffectSetting.ecoColor", "lightEffectSetting.streetColor", "lightEffectSetting.sportColor", "lightEffectSetting.lowBeamLight", "lightEffectSetting.parkingDynamicEffect", "lightEffectSetting.cyclingDynamicEffect", "lightEffectSetting.chargingDynamicEffect", "CHARGING_INFO_AE7"] {
                guard let def = model.setRows[code], !seenDefs.contains(identity(def)), !addedCodes.contains(code) else { continue }
                seenDefs.insert(identity(def))
                addedCodes.insert(code)
                let row = makeRow(code: code, def: def, cap: nil, unsupported: false)
                rowsByGroup[row.group, default: []].append(row)
            }
        }

        // 4) EXTRA_ROWS
        for extra in model.extraRows {
            if !profile.allows(extra) { continue }
            if let capCode = extra["capCode"] as? String, !capCode.isEmpty, capCodes.contains(capCode) { continue }
            if jsString(extra["key"]) == "radarRcw" {
                let topType = jsString(homeRaw["vehicleType"]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if topType == "AE5" { continue }
                let bsd = capByCode["RADAR_BLIND_MONITOR"]
                let rcw = capByCode["RADAR_RCW"]
                let rcwOn = rcw.map { jsBoolFlag($0["isSupport"]) } ?? false
                let bsdOn = bsd.map { jsBoolFlag($0["isSupport"]) } ?? false
                let bsdHasRcw = asArray(bsd?["blueToothServiceCodeList"]).map { asDict($0) }.contains {
                    jsString($0["functionName"]) == "RADAR_RCW" && jsString($0["isSupportSetting"]) != "0" && jsString($0["isSupportSetting"]).lowercased() != "false"
                }
                if !(rcwOn || (bsdOn && bsdHasRcw)) { continue }
            }
            let ident = identity(extra)
            if seenDefs.contains(ident) || seenKeys.contains(ident) { continue }
            seenDefs.insert(ident)
            let row = makeRow(code: "", def: extra, cap: nil, unsupported: false)
            rowsByGroup[row.group, default: []].append(row)
        }

        // 5) Smart tire band local row
        let tireBandRow = VehicleSettingRow(
            id: "local_tire_band", code: "local_tire_band", title: "胎压警戒区间",
            kind: .band, binary: false, rawValue: nil, display: "", subs: [],
            note: "", tip: "", desc: "按胎压监测常用区间标记偏高偏低（本地保存）",
            state: "", stateMore: [], options: [], choices: [], palette: [],
            color: nil, mono: false, unsupported: false, panel: false, write: nil, group: "smart"
        )
        rowsByGroup["smart", default: []].append(tireBandRow)

        // 6) Remaining static uppercase rows (when capability table misses them)
        for (code, def) in model.setRows {
            guard code.range(of: "^[A-Z0-9_]+$", options: .regularExpression) != nil else { continue }
            guard !capCodes.contains(code), profile.allows(def) else { continue }
            let ident = identity(def)
            if seenDefs.contains(ident) || seenKeys.contains(ident) { continue }
            seenDefs.insert(ident)
            let row = makeRow(code: code, def: def, cap: nil, unsupported: false)
            rowsByGroup[row.group, default: []].append(row)
        }

        // 7) Same order as settings(): JS sort puts switches before non-switch (stable in modern V8)
        for (g, var rows) in rowsByGroup {
            let order = Dictionary(rows.enumerated().map { ($0.element.code, $0.offset) }, uniquingKeysWith: { first, _ in first })
            rows.sort { a, b in
                let sa = a.kind == .toggle ? 1 : 0
                let sb = b.kind == .toggle ? 1 : 0
                if sa != sb { return sb > sa }
                return (order[a.code] ?? 0) < (order[b.code] ?? 0)
            }
            rowsByGroup[g] = rows
        }

        guard curated else {
            let ordered = ["ride", "assist", "key", "safety", "sensor", "meter", "sound", "light", "shortcut", "battery", "smart", "recorder"]
            let titles = groupTitles
            let icons = groupIcons
            return ordered.compactMap { gid in
                guard let rows = rowsByGroup[gid], !rows.isEmpty else { return nil }
                return VehicleSettingGroup(id: gid == "shortcut" ? "customkey" : gid,
                                           title: titles[gid] ?? gid, icon: icons[gid] ?? "gearshape", rows: rows)
            }
        }

        // MARK: Curated groups (exact order from ZEEHO web panel)

        var allRows: [VehicleSettingRow] = rowsByGroup.values.flatMap { $0 }
        func find(_ codeOrTitle: String) -> VehicleSettingRow? {
            allRows.first { $0.code == codeOrTitle }
        }
        func localAction(_ code: String, _ title: String, _ desc: String, kind: VehicleSettingRowKind = .action) -> VehicleSettingRow {
            VehicleSettingRow(id: code, code: code, title: title, kind: kind, binary: false, rawValue: nil,
                              display: "", subs: [], note: "", tip: "", desc: desc, state: "", stateMore: [],
                              options: [], choices: [], palette: [], color: nil, mono: false, unsupported: false,
                              panel: false, write: nil, group: "")
        }

        if let customKey = find("CUSTOM_KEY_SET") {
            let updated = copyRow(customKey, subs: [])
            allRows = allRows.map { $0.code == "CUSTOM_KEY_SET" ? updated : $0 }
        }

        let capCustomAudio = capByCode["CUSTOM_AUDIO"]
        let settingFlag = jsString(capCustomAudio?["isSupportSetting"]).lowercased()
        let customAudioSupported = capCustomAudio != nil && settingFlag != "false" && settingFlag != "0"
        var customAudioRow: VehicleSettingRow? = nil
        if customAudioSupported, let row = find("CUSTOM_AUDIO") {
            customAudioRow = copyRow(row, desc: "管理音效与车辆动作声音")
        }

        var curatedGroups: [(id: String, title: String, icon: String, rows: [VehicleSettingRow])] = []

        // key
        let keyRows: [VehicleSettingRow] = [
            find("感应解锁距离"), find("PASSWORD_UNLOCKING"), find("CUSTOM_NFC")
        ].compactMap { $0 }
        curatedGroups.append(("key", "解锁与钥匙", "key", keyRows))

        // ride
        var rideRows: [VehicleSettingRow] = []
        if profile.isAE7 { rideRows.append(contentsOf: [find("POWER_MODE")].compactMap { $0 }) }
        rideRows.append(contentsOf: [
            find("ecoMaxSpeed"), find("streetMaxSpeed"), find("sportMaxSpeed"),
            find("MAXIMUM_SPEED"), find("KINETIC_ENERGY_RECOVERY"), find("氮气加速"),
            find("CRUISE_CONTROL_HOLD"), find("E_TCS_TRACTION_CONTROL"), find("BRAKE_POWER"),
            find("STEEP_SLOPE_DESCENT"), find("PRECISION_ENDURANCE"),
            find("LOW_BATTERY_LONG_RANGE") ?? find("EXTENDED_RANGE")
        ].compactMap { $0 })
        curatedGroups.append(("ride", "骑行偏好", "speed", rideRows))

        // assist
        let assistRows: [VehicleSettingRow] = [
            find("RADAR_BLIND_MONITOR"), find("RCW 后碰撞预警"), find("VISUAL_ASSIST_DRIVING"),
            find("REVERSE_IMAGING"), find("AUTOMATIC_PARKING_GO")
        ].compactMap { $0 }
        curatedGroups.append(("assist", "辅助驾驶", "radar", assistRows))

        // safety
        let safetyRows: [VehicleSettingRow] = [
            find("INDUCED_VIBRATION_GO"), find("AUTO_SHUTDOWN_TIME_GO"), find("离车关机时长"),
            find("AUTOMATIC_SHUTDOWN_TIMEOUT"), find("超时关机时间")
        ].compactMap { $0 }
        curatedGroups.append(("safety", "安防设置", "shield", safetyRows))

        // sensor
        let sensorRows: [VehicleSettingRow] = [
            find("EASY_RIDE") ?? find("QUICK_RIDE"), find("EASY_RIDE_V2"), find("E_CUSHION_SENSOR"),
            find("EDGE_SUPPORT_SENSING")
        ].compactMap { $0 }
        curatedGroups.append(("sensor", "便捷骑行", "seat", sensorRows))

        // meter
        var meterRows: [VehicleSettingRow] = [
            find("里程单位"), find("温度单位"), find("时间格式")
        ].compactMap { $0 }
        meterRows.append(contentsOf: [
            localAction("local_cast", "车机投屏", "无线直连，将手机画面投到仪表"),
            localAction("local_carplay", "CarPlay", "将 CarPlay 画面投送到极核仪表")
        ])
        if instrument.ota || instrument.supported != false {
            meterRows.append(localAction("local_wallpaper", "车机壁纸", "自定义仪表壁纸，按车保存"))
        }
        if instrument.firmwareQuery {
            meterRows.append(localAction("local_firmware", "仪表固件", "查看固件版本并检查更新"))
        }
        curatedGroups.append(("meter", "仪表设置", "gauge", meterRows))

        // sound
        let soundRows: [VehicleSettingRow] = [find("音量"), customAudioRow].compactMap { $0 }
        curatedGroups.append(("sound", "音效", "volume", soundRows))

        // light
        var lightRows: [VehicleSettingRow] = []
        if profile.isAE7 {
            lightRows.append(contentsOf: [
                find("lightEffectSetting.ecoColor"), find("lightEffectSetting.streetColor"),
                find("lightEffectSetting.sportColor"), find("lightEffectSetting.lowBeamLight"),
                find("lightEffectSetting.parkingDynamicEffect"), find("lightEffectSetting.cyclingDynamicEffect"),
                find("lightEffectSetting.chargingDynamicEffect"), find("LIGHTING_EFFECT")
            ].compactMap { $0 })
        }
        lightRows.append(contentsOf: [
            find("COME_HOME_WITH_YOU"), find("伴我回家时长"), find("EMERGENCY_BRAKE_FLASH")
        ].compactMap { $0 })
        curatedGroups.append(("light", "灯效设置", "bulb", lightRows))

        // battery
        var batteryRows: [VehicleSettingRow] = [find("CHARGING_POWER_AE8")].compactMap { $0 }
        if profile.isAE7 { batteryRows.append(contentsOf: [find("CHARGING_INFO_AE7")].compactMap { $0 }) }
        batteryRows.append(contentsOf: [
            find("LOW_BATTERY_WARN"), find("LOW_POWER_PHONE_REMIND"),
            localAction("local_nominal_cap", "电池规格", "按电池铭牌填写额定电压和容量")
        ].compactMap { $0 })
        curatedGroups.append(("battery", "电池与充电", "battery", batteryRows))

        // smart
        curatedGroups.append(("smart", "智能外设", "bt", [find("local_tire_band")].compactMap { $0 }))

        // customkey
        var customKeyRows: [VehicleSettingRow] = []
        if profile.isAE7 {
            customKeyRows.append(localAction("local_ck_mode", "按键模式", "独立＝左右各设一个；组合＝两键同按设一个"))
            customKeyRows.append(contentsOf: [
                find("CUSTOM_BUTTON_LEFT"), find("CUSTOM_BUTTON_HIGH"), find("CUSTOM_BUTTON_COMBINATION")
            ].compactMap { $0 })
        } else {
            customKeyRows.append(contentsOf: [find("CUSTOM_KEY_SET")].compactMap { $0 })
        }
        curatedGroups.append(("customkey", "自定义按键", "flash", customKeyRows))

        // Append leftovers from settings() groups, mapped shortcut -> customkey
        let existingCodes = Set(curatedGroups.flatMap { $0.rows.map { $0.code } })
        let groupOrder = ["ride", "assist", "key", "safety", "sensor", "meter", "sound", "light", "shortcut", "battery", "smart", "recorder"]
        var extraByGroup: [String: [VehicleSettingRow]] = [:]
        for gid in groupOrder {
            guard let rows = rowsByGroup[gid] else { continue }
            let leftovers = rows.filter { !$0.code.isEmpty && !existingCodes.contains($0.code) }
            if leftovers.isEmpty { continue }
            let mapped = gid == "shortcut" ? "customkey" : gid
            if let idx = curatedGroups.firstIndex(where: { $0.id == mapped }) {
                curatedGroups[idx].rows.append(contentsOf: leftovers)
            } else {
                extraByGroup[mapped, default: []].append(contentsOf: leftovers)
            }
        }
        for (gid, rows) in extraByGroup where !rows.isEmpty {
            curatedGroups.append((gid, groupTitles[gid] ?? gid, groupIcons[gid] ?? "gearshape", rows))
        }

        return curatedGroups.compactMap { item in
            guard !item.rows.isEmpty else { return nil }
            return VehicleSettingGroup(id: item.id, title: item.title, icon: item.icon, rows: item.rows)
        }
    }

    private static func copyRow(_ row: VehicleSettingRow, desc: String? = nil, subs: [VehicleSettingSub]? = nil) -> VehicleSettingRow {
        VehicleSettingRow(
            id: row.id, code: row.code, title: row.title, kind: row.kind, binary: row.binary,
            rawValue: row.rawValue, display: row.display, subs: subs ?? row.subs, note: row.note,
            tip: row.tip, desc: desc ?? row.desc, state: row.state, stateMore: row.stateMore,
            options: row.options, choices: row.choices, palette: row.palette, color: row.color,
            mono: row.mono, unsupported: row.unsupported, panel: row.panel, write: row.write, group: row.group
        )
    }

    private static func parseChargePowerOptions(_ raw: [String: Any]) -> [String: Any]? {
        guard let items = raw["data"] as? [Any] else { return nil }
        var values: [Int] = []
        for item in items {
            guard let dict = item as? [String: Any], let key = jsInt(dict["key"]), key > 0 else { continue }
            if !values.contains(key) { values.append(key) }
        }
        guard !values.isEmpty else { return nil }
        values.sort()
        var out: [String: Any] = [:]
        for v in values { out[String(v)] = "\(v) W" }
        return out
    }

    /// Merge dynamic custom button actions with static fallback, same as mergeButtonActions().
    private static func buildChoices(def: [String: Any], capByCode: [String: [String: Any]], profile: VehicleProfile) -> [VehicleSettingOption] {
        let staticChoices = asArray(def["choices"]).map { asDict($0) }
        let actionCode = jsString(def["actionCode"])
        let isCombo = actionCode == "CUSTOM_BUTTON_COMBINATION"
        let lower = capByCode["CUSTOM_BUTTON_LOW"]
        let customList = asDict(lower?["customButtonCodeList"])
        let keys = isCombo ? ["buttonTypeCombination"] : ["customButtonSingle", "buttonTypeLongPress"]
        var dynamic: [[String: Any]] = []
        var seenValues = Set<Int>()
        for key in keys {
            for item in asArray(customList[key]) {
                let d = asDict(item)
                guard let v = jsInt(d["commandCode"] ?? d["value"]), !seenValues.contains(v) else { continue }
                seenValues.insert(v)
                dynamic.append(d)
            }
        }
        let base: [[String: Any]] = isCombo ? model.comboActions : model.buttonActions
        let merged: [[String: Any]]
        if dynamic.isEmpty {
            merged = staticChoices.isEmpty ? base : staticChoices
        } else {
            func norm(_ s: String) -> String {
                s.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "坐垫", with: "座垫")
            }
            var cloud: [[String: Any]] = []
            var cloudValues = Set<Int>()
            var cloudLabels = Set<String>()
            for item in dynamic {
                guard let v = jsInt(item["commandCode"] ?? item["value"]) else { continue }
                let rawLabel = [item["functionName"], item["commandName"], item["label"]].compactMap { $0 as? String }.first(where: { !$0.isEmpty }) ?? "功能 \(v)"
                cloud.append(["label": rawLabel, "value": v, "tier": "cloud"])
                cloudValues.insert(v)
                cloudLabels.insert(norm(rawLabel))
            }
            let rest = base.filter { item in
                let v = jsInt(item["value"]) ?? 0
                let label = norm(jsString(item["label"]))
                return !cloudValues.contains(v) && !cloudLabels.contains(label)
            }
            merged = cloud + rest
        }
        return merged.compactMap { item in
            guard let value = jsInt(item["value"]) else { return nil }
            return VehicleSettingOption(value: String(value), label: jsString(item["label"]))
        }
    }

    // MARK: Write

    /// Build one or more request bodies following ZEEHO writeBody(); returns body dictionaries.
    static func writeBodies(spec: VehicleSettingWriteSpec, value: Any, vin: String, info: [String: Any]) -> [[String: Any]] {
        switch spec.kind {
        case "commond":
            let key = jsString(value)
            let cmd = spec.commondOf[key] ?? spec.commond ?? ""
            return [[
                "commond": cmd,
                "commondParam": spec.param ?? key,
                "relatedFunctions": NSNull(),
                "vcu": vin,
                "version": spec.version
            ]]
        case "rideSpeed":
            let num = jsInt(value) ?? Int(Double(jsString(value)) ?? 0)
            let paramObj: [String: Any] = ["rideModel": spec.rideModel ?? "", "speed": num]
            let data = try? JSONSerialization.data(withJSONObject: paramObj, options: [])
            let param = data.flatMap { String(data: $0, encoding: .utf8) } ?? "{\"rideModel\":\"\(spec.rideModel ?? "")\",\"speed\":\(num)}"
            return [[
                "commond": spec.commond ?? "63",
                "commondParam": param,
                "relatedFunctions": NSNull(),
                "vcu": vin,
                "version": spec.version.isEmpty ? "v2" : spec.version
            ]]
        case "soundSize":
            let n = max(0, min(100, jsInt(value) ?? 0))
            return [["size": n, "vcu": vin]]
        case "lowPower":
            return [["ruleId": "", "value": jsString(value), "vcu": vin]]
        case "lowPowerPhoneRemind":
            let fmt: (Any?, String) -> String = { v, fallback in
                let s = jsString(v)
                return s.range(of: "^\\d{2}:\\d{2}(:\\d{2})?$", options: .regularExpression) != nil ? s : fallback
            }
            let start = fmt(info["withdrawalStartTime"], "07:00:00")
            let end = fmt(info["withdrawalEndTime"], "21:00:00")
            return [[
                "lowPowerPhoneReminder": Truthy(value) ? 1 : 0,
                "lowPowerPhoneReminderStartTime": start,
                "lowPowerPhoneReminderEndTime": end,
                "vinNo": vin
            ]]
        case "maxSpeed":
            let s = jsString(value)
            func body(_ cmd: String, _ param: String) -> [String: Any] {
                ["commond": cmd, "commondParam": param, "relatedFunctions": NSNull(), "vcu": vin, "version": spec.version.isEmpty ? "v2" : spec.version]
            }
            if s == "0" { return [body(spec.switchCommond ?? "71", "0")] }
            return [body(spec.switchCommond ?? "71", "1"), body(spec.valueCommond ?? "69", s)]
        case "chargePower":
            return [[
                "commond": spec.commond ?? "45",
                "commondParam": jsString(value),
                "relatedFunctions": NSNull(),
                "vcu": vin,
                "version": spec.version
            ]]
        default: // field (motoPlay)
            return [["vinNo": vin, spec.field ?? "motoPlay": value]]
        }
    }

    static func verifyResult(spec: VehicleSettingWriteSpec, info: [String: Any], value: Any) -> [(key: String, want: String, got: String?, ok: Bool)] {
        let want = jsString(value)
        let wantNum = Double(want)
        return spec.verifyKeys.map { key in
            let raw = lookup(info, key)
            let gotString = raw.map { jsString($0) } ?? ""
            let ok = !gotString.isEmpty && (gotString == want || (wantNum != nil && Double(gotString) == wantNum))
            return (key, want, gotString.isEmpty ? nil : gotString, ok)
        }
    }

    /// Sends all bodies for a row. Throws a user-facing error when any request is rejected.
    static func write(row: VehicleSettingRow, value: Any, vin: String, info: [String: Any], client: ZeehoClient = .shared) async throws {
        guard let spec = row.write else { throw VehicleSettingError.message("尚未适配这条设置") }
        guard spec.ready else { throw VehicleSettingError.message("云端指令码还没实测到") }
        let bodies = writeBodies(spec: spec, value: value, vin: vin, info: info)
        let endpoint = VehicleSettingEndpoint.from(spec.ep)
        for body in bodies {
            let resp: [String: Any]
            switch endpoint {
            case .propertyOne:
                resp = try await client.put("/v1.0/app/cfmotoserverapp/vehicleSet/propertyOne/one", body: body)
            case .soundSize:
                resp = try await client.put("/v1.0/app/cfmotoserverapp/vehicleSet/soundSize", body: body)
            case .lowPowerRule:
                resp = try await client.put("/v1.0/app/cfmotoserverapp/vehicleSet/lowPowerRule/one", body: body)
            case .motoPlay:
                resp = try await client.put("/v1.0/app/cfmotoserverapp/vehicleSet/motoPlay/one", body: body)
            case .lowPowerPhoneRemind:
                resp = try await client.post("/v1.0/app/cfmotoserverapp/vehicleSet/lowPowerPhoneReminder", body: body)
            }
            if let flag = resp["data"] as? Bool, flag == false {
                throw VehicleSettingError.message("设置失败，请稍后重试")
            }
        }
    }

    // MARK: Group metadata

    static let groupTitles: [String: String] = [
        "key": "解锁与钥匙",
        "ride": "骑行偏好",
        "assist": "辅助驾驶",
        "safety": "安防设置",
        "sensor": "便捷骑行",
        "meter": "仪表设置",
        "sound": "音效",
        "light": "灯效设置",
        "battery": "电池与充电",
        "smart": "智能外设",
        "shortcut": "自定义按键",
        "customkey": "自定义按键",
        "recorder": "记录仪设置"
    ]

    static let groupIcons: [String: String] = [
        "key": "key.fill",
        "ride": "speedometer",
        "assist": "wave.3.right.circle",
        "safety": "shield.lefthalf.filled",
        "sensor": "figure.seated.side",
        "meter": "gauge",
        "sound": "speaker.wave.2.fill",
        "light": "lightbulb.fill",
        "battery": "battery.75",
        "smart": "dot.radiowaves.left.and.right",
        "shortcut": "bolt.circle.fill",
        "customkey": "bolt.circle.fill",
        "recorder": "video.fill"
    ]
}

// MARK: - Store

@MainActor
final class VehicleSettingsStore: ObservableObject {
    @Published private(set) var groups: [VehicleSettingGroup] = []
    @Published private(set) var loading = false
    @Published private(set) var refreshing = false
    @Published var error: String?
    @Published var toast: String?
    @Published var busyKey: String?
    @Published private(set) var info: [String: Any] = [:]
    @Published private(set) var capsCount = 0
    @Published private(set) var chargeOptions: [String: Any]?

    private let vehicle: Vehicle
    private var capsData: [[String: Any]] = []
    private var homeRaw: [String: Any] = [:]
    private var batteryRaw: [String: Any] = [:]

    init(vehicle: Vehicle) {
        self.vehicle = vehicle
    }

    func load(showSpinner: Bool = true) async {
        if loading { return }
        if showSpinner { loading = true }
        refreshing = true
        error = nil
        defer {
            loading = false
            refreshing = false
        }
        do {
            let vin = vehicle.vinNo
            async let capsTask: [String: Any] = ZeehoClient.shared.get(
                "/v1.0/app/cfmotoserverapp/vehicleSet/items",
                query: ["homepageInvoke": "1", "vinNo": vin]
            )
            async let infoTask: [String: Any] = ZeehoClient.shared.get(
                "/v1.0/app/cfmotoserverapp/vehicleSet/vehicleSetInfo/\(vin)"
            )
            async let homeTask: [String: Any]? = try? await ZeehoClient.shared.get(
                "/v1.0/app/cfmotoserverapp/vehicleHomePageV2/\(vin)"
            )
            async let batteryTask: [String: Any]? = try? await ZeehoClient.shared.get(
                "/v1.0/app/cfmotoserverapp/batteryInfo/\(vin)"
            )
            let (capsResp, infoResp, homeResp, batteryResp) = try await (capsTask, infoTask, homeTask, batteryTask)
            capsData = (capsResp["data"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            info = infoResp["data"] as? [String: Any] ?? [:]
            homeRaw = homeResp?["data"] as? [String: Any] ?? [:]
            batteryRaw = batteryResp?["data"] as? [String: Any] ?? [:]
            capsCount = capsData.count
            chargeOptions = nil
            if capsData.contains(where: { jsString($0["functionCode"]) == "CHARGING_POWER_AE8" }) {
                chargeOptions = try? await ZeehoClient.shared.get(
                    "/v1.0/app/cfmotoserverapp/vehicleSet/chargePower/options",
                    query: ["flag": "0", "vinNo": vin]
                )
            }
            rebuild()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func rebuild() {
        groups = VehicleSettingsService.buildGroups(
            capsData: capsData, info: info, homeRaw: homeRaw, batteryRaw: batteryRaw,
            chargeOptions: chargeOptions, curated: true
        )
    }

    private func refreshInfoOnly() async -> Bool {
        do {
            info = try await VehicleSettingsService.fetchInfo(vin: vehicle.vinNo)
            rebuild()
            return true
        } catch {
            return false
        }
    }

    func toggle(_ row: VehicleSettingRow) async {
        guard let spec = row.write, row.kind == .toggle, !row.unsupported else { return }
        let target: Any = row.switchOn ? spec.off : spec.on
        await perform(row: row, value: target)
    }

    func choose(_ row: VehicleSettingRow, value: String) async {
        guard row.write != nil, !row.unsupported else { return }
        await perform(row: row, value: value)
    }

    func perform(row: VehicleSettingRow, value: Any) async {
        guard let spec = row.write, !row.unsupported else { return }
        if busyKey != nil { return }
        busyKey = row.code
        error = nil
        let oldInfo = info
        defer { busyKey = nil }
        do {
            try await VehicleSettingsService.write(row: row, value: value, vin: vehicle.vinNo, info: info)
            toast = "\(row.title) 指令已接受（\(jsString(value))），刷新中…"
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let okRead = await refreshInfoOnly()
            if spec.verifyKeys.isEmpty {
                toast = okRead ? "已按车机回报更新" : "指令已发送，暂未取到车机新状态"
            } else {
                let checks = VehicleSettingsService.verifyResult(spec: spec, info: info, value: value)
                let allOK = !checks.isEmpty && checks.allSatisfy { $0.ok }
                if allOK {
                    toast = "已确认：\(row.title) → \(displayResult(row: row, value: value))（回读一致）"
                } else {
                    let failed = checks.filter { !$0.ok }.map { "\($0.key)=\($0.got ?? "空")" }.joined(separator: "、")
                    if okRead {
                        toast = "已发送，但回读未变：" + (failed.isEmpty ? "目标字段" : failed)
                    } else {
                        toast = "指令已发送，暂未取到车机新状态"
                    }
                }
            }
            if !spec.sideEffectKeys.isEmpty {
                let changed = spec.sideEffectKeys.filter { key in
                    jsString(lookup(oldInfo, key)) != jsString(lookup(info, key))
                }
                if !changed.isEmpty {
                    toast = (toast ?? "") + " · 连带变化：" + changed.joined(separator: "、")
                }
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            toast = message
        }
    }

    private func displayResult(row: VehicleSettingRow, value: Any) -> String {
        if let match = row.options.first(where: { $0.value == jsString(value) }) { return match.label }
        if row.kind == .toggle { return Truthy(value) ? "开" : "关" }
        return jsString(value)
    }

    func clearToast() {
        toast = nil
    }
}