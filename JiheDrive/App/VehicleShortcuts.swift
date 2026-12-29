import AppIntents
import Foundation

/// 主 App 暴露给「快捷指令」的车控动作。与桌面小组件共用同一套云端接口，
/// 但每次都会显式指定目标状态，不依赖快照里的 locked 做反向 toggle。
enum VehicleShortcutActions {
    static func resolveVin(_ explicit: String?) -> String? {
        if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicit.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        WidgetLiveSync.hydrateSession()
        if let vin = WidgetSnapshot.selectedVin(), !vin.isEmpty { return vin }
        if let vin = WidgetSnapshot.read()?.vin, !vin.isEmpty { return vin }
        return nil
    }

    static func setLock(locked: Bool, vin explicit: String?) async -> String {
        WidgetLiveSync.hydrateSession()
        guard let vin = resolveVin(explicit) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.post(
                "/v1.0/app/cfmotoserverapp/vehicleSet/network/unlock",
                body: ["vinNo": vin, "lockFlag": locked ? 0 : 1]
            )
            try ZeehoClient.requireOK(res, fallback: locked ? "关锁失败" : "开锁失败")
            if let snap = WidgetSnapshot.readVin(vin) ?? WidgetSnapshot.read() {
                var next = snap
                next.vin = vin
                next.locked = locked
                next.updatedAt = Date().timeIntervalSince1970
                WidgetSnapshot.write(next)
            }
            return locked ? "关锁成功" : "开锁成功"
        } catch {
            return error.localizedDescription
        }
    }

    static func cushion(vin explicit: String?) async -> String {
        WidgetLiveSync.hydrateSession()
        guard let vin = resolveVin(explicit) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.put(
                "/v1.0/app/cfmotoserverapp/vehicleSet/propertyTwo/one",
                body: ["commond": "28", "commondParam": "1", "vcu": vin, "version": "v2"]
            )
            try ZeehoClient.requireOK(res, fallback: "坐垫解锁失败")
            return "坐垫解锁成功"
        } catch {
            return error.localizedDescription
        }
    }

    static func find(vin explicit: String?) async -> String {
        WidgetLiveSync.hydrateSession()
        guard let vin = resolveVin(explicit) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.put(
                "/v1.0/app/cfmotoserverapp/vehicleInfo/control/\(vin)"
            )
            try ZeehoClient.requireOK(res, fallback: "寻车失败")
            return "寻车指令已发送"
        } catch {
            return error.localizedDescription
        }
    }

    static func horn(vin explicit: String?) async -> String {
        WidgetLiveSync.hydrateSession()
        guard let vin = resolveVin(explicit) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.post(
                "/v1.0/app/cfmotoserverapp/vehicleInfo/controlV2",
                body: ["param": "4", "vin": vin]
            )
            try ZeehoClient.requireOK(res, fallback: "鸣笛失败")
            return "鸣笛指令已发送"
        } catch {
            return error.localizedDescription
        }
    }
}

struct ZeenoLockVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "锁车"
    static var description = IntentDescription("通过 ZEENO 远程锁止车辆")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN", description: "留空则使用当前选中的车辆")
    var vin: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VehicleShortcutActions.setLock(locked: true, vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ZeenoUnlockVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "解锁"
    static var description = IntentDescription("通过 ZEENO 远程解锁车辆")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN", description: "留空则使用当前选中的车辆")
    var vin: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VehicleShortcutActions.setLock(locked: false, vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ZeenoCushionIntent: AppIntent {
    static var title: LocalizedStringResource = "打开坐垫"
    static var description = IntentDescription("通过 ZEENO 远程打开坐垫")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN", description: "留空则使用当前选中的车辆")
    var vin: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VehicleShortcutActions.cushion(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ZeenoFindVehicleIntent: AppIntent {
    static var title: LocalizedStringResource = "寻车"
    static var description = IntentDescription("通过 ZEENO 寻车（鸣笛闪灯）")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN", description: "留空则使用当前选中的车辆")
    var vin: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VehicleShortcutActions.find(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ZeenoHornIntent: AppIntent {
    static var title: LocalizedStringResource = "鸣笛"
    static var description = IntentDescription("通过 ZEENO 远程鸣笛")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN", description: "留空则使用当前选中的车辆")
    var vin: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await VehicleShortcutActions.horn(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}
