import Foundation

/// 车辆档案：把云端各接口返回的只读字段整理成分组、可复制的参数清单。
/// 只做读取，不发送任何设置/车控写入。
struct VehicleArchiveItem: Identifiable, Hashable {
    let id: String
    let key: String
    let title: String
    let value: String
    let rawKey: String
}

struct VehicleArchiveSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let items: [VehicleArchiveItem]
}

struct VehicleArchiveResult {
    let vin: String
    let sections: [VehicleArchiveSection]
    let fetchedAt: Date
    let errors: [String]
}

enum VehicleArchiveService {
    struct Endpoint {
        let path: String
        let title: String
        let icon: String
        let query: [String: String]
    }

    static func fetch(vin: String) async -> VehicleArchiveResult {
        let endpoints: [Endpoint] = [
            Endpoint(path: "/v1.0/app/cfmotoserverapp/vehicle/list", title: "车辆列表档案", icon: "list.bullet.rectangle", query: [:]),
            Endpoint(path: "/v1.0/app/cfmotoserverapp/vehicleHomePage/\(vin)", title: "车辆首页详情", icon: "car.fill", query: [:]),
            Endpoint(path: "/v1.0/app/cfmotoserverapp/vehicleHomePageV2/\(vin)", title: "车辆首页 V2", icon: "car.2.fill", query: [:]),
            Endpoint(path: "/v1.0/app/cfmotoserverapp/batteryInfo/\(vin)", title: "电池与充电", icon: "bolt.batteryblock.fill", query: [:])
        ]
        var sections: [VehicleArchiveSection] = []
        var errors: [String] = []
        for endpoint in endpoints {
            do {
                let response = try await ZeehoClient.shared.get(endpoint.path, query: endpoint.query)
                let code = ZeehoClient.codeString(response["code"])
                if !code.isEmpty && code != "10000" {
                    errors.append("\(endpoint.title)：\(ZeehoClient.errorText(response) ?? "接口返回 \(code)")")
                    continue
                }
                guard let raw = response["data"] else { continue }
                let payload: Any
                if endpoint.path.contains("vehicle/list"), let list = raw as? [[String: Any]] {
                    payload = list.first { row in
                        let v = (row["vinNo"] as? String) ?? (row["vin"] as? String) ?? ""
                        return v.uppercased() == vin.uppercased()
                    } ?? list
                } else {
                    payload = raw
                }
                let items = flatten(payload, prefix: endpoint.title, depth: 0)
                if !items.isEmpty {
                    sections.append(VehicleArchiveSection(id: endpoint.path, title: endpoint.title, icon: endpoint.icon, items: items))
                }
            } catch {
                errors.append("\(endpoint.title)：\(error.localizedDescription)")
            }
        }
        return VehicleArchiveResult(vin: vin, sections: sections, fetchedAt: Date(), errors: errors)
    }

    private static func flatten(_ value: Any, prefix: String, depth: Int) -> [VehicleArchiveItem] {
        guard depth < 5 else { return [] }
        var out: [VehicleArchiveItem] = []
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                guard let child = dict[key] else { continue }
                if let nested = child as? [String: Any] {
                    out.append(contentsOf: flatten(nested, prefix: "\(prefix).\(key)", depth: depth + 1))
                } else if let list = child as? [[String: Any]] {
                    if list.isEmpty { continue }
                    if list.count <= 4, list.allSatisfy({ $0.values.allSatisfy { !($0 is [String: Any]) && !($0 is [[String: Any]]) } }) {
                        for (index, row) in list.enumerated() {
                            out.append(contentsOf: flatten(row, prefix: "\(prefix).\(key)[\(index + 1)]", depth: depth + 1))
                        }
                    } else {
                        out.append(item(for: key, raw: child, path: prefix, rawKey: key))
                    }
                } else if let array = child as? [Any] {
                    if array.isEmpty { continue }
                    let text = array.map { "\($0)" }.joined(separator: ", ")
                    out.append(VehicleArchiveItem(
                        id: "\(prefix).\(key)",
                        key: key,
                        title: label(for: key),
                        value: text,
                        rawKey: key
                    ))
                } else if child is NSNull {
                    continue
                } else {
                    out.append(item(for: key, raw: child, path: prefix, rawKey: key))
                }
            }
        } else if let array = value as? [Any] {
            for (index, child) in array.enumerated() {
                out.append(contentsOf: flatten(child, prefix: "\(prefix)[\(index + 1)]", depth: depth + 1))
            }
        } else if let scalar = value as? NSNumber, CFGetTypeID(scalar) != CFBooleanGetTypeID() {
            out.append(VehicleArchiveItem(id: prefix, key: prefix, title: label(for: prefix), value: "\(scalar)", rawKey: prefix))
        } else if let scalar = value as? String, !scalar.isEmpty {
            out.append(VehicleArchiveItem(id: prefix, key: prefix, title: label(for: prefix), value: scalar, rawKey: prefix))
        }
        return out
    }

    private static func item(for key: String, raw: Any, path: String, rawKey: String) -> VehicleArchiveItem {
        let value: String
        if let bool = raw as? Bool {
            value = bool ? "是" : "否"
        } else if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                value = number.boolValue ? "是" : "否"
            } else {
                let d = number.doubleValue
                value = d.rounded() == d && abs(d) < 1e15 ? String(format: "%.0f", d) : String(format: "%.2f", d)
            }
        } else {
            value = "\(raw)"
        }
        return VehicleArchiveItem(
            id: path,
            key: key,
            title: label(for: rawKey),
            value: value,
            rawKey: rawKey
        )
    }

    /// 常见字段的中文名；没有映射的字段把 camelCase 拆成可读英文，仍可复制原值。
    static func label(for key: String) -> String {
        let last = key.components(separatedBy: ".").last ?? key
        let cleaned = last.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        let base = cleaned.components(separatedBy: CharacterSet(charactersIn: "0123456789")).first ?? cleaned
        let names: [String: String] = [
            "vinNo": "VIN", "vin": "VIN", "name": "车辆名称", "vehicleName": "车辆名称",
            "modelName": "车型", "vehicleTypeName": "车型", "modelCode": "车型代码",
            "soc": "电量", "level": "电量", "rangeKm": "续航", "totalMileKm": "总里程",
            "isOnline": "在线状态", "online": "在线状态", "isLocked": "锁车状态",
            "lockState": "锁车状态", "isCharging": "充电状态", "charging": "充电状态",
            "gsmRxLevel": "信号格", "signal": "信号", "signalText": "信号",
            "latitude": "纬度", "longitude": "经度", "address": "位置",
            "locationTime": "定位时间", "refreshTime": "数据时间", "updatedAt": "更新时间",
            "voltage": "电压", "current": "电流", "power": "功率", "temperature": "温度",
            "cycleCount": "循环次数", "capacity": "容量", "soh": "SOH", "stateText": "状态",
            "firmwareVersion": "固件版本", "softwareVersion": "软件版本", "hardwareVersion": "硬件版本",
            "productKey": "ProductKey", "imei": "IMEI", "iccid": "ICCID", "sim": "SIM",
            "tireFrontKpa": "前轮胎压", "tireRearKpa": "后轮胎压",
            "frontPressure": "前轮胎压", "rearPressure": "后轮胎压",
            "frontTemp": "前轮胎温", "rearTemp": "后轮胎温",
            "headLockState": "坐垫状态", "seatLockState": "坐垫状态",
            "updateTime": "更新时间", "createTime": "创建时间", "activateTime": "激活时间"
        ]
        if let hit = names[cleaned] ?? names[base] { return hit }
        // camelCase -> words
        var out = ""
        for ch in cleaned {
            if ch.isUppercase, !out.isEmpty, out.last != " " { out.append(" ") }
            out.append(ch)
        }
        return out.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
