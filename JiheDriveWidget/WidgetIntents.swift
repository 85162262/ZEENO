import AppIntents
import Foundation
import WidgetKit

// MARK: - 每实例选车（iOS 16 AppIntentConfiguration）

struct WidgetVehicleEntity: AppEntity, Identifiable, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "车辆")
    static var defaultQuery = WidgetVehicleQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name.isEmpty ? id : name)", subtitle: "\(id)")
    }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

struct WidgetVehicleQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetVehicleEntity] {
        let all = Self.all()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [WidgetVehicleEntity] {
        Self.all()
    }

    func defaultResult() async -> WidgetVehicleEntity? {
        Self.all().first
    }

    private static func all() -> [WidgetVehicleEntity] {
        var list = WidgetSnapshot.vehicleIndex().map { WidgetVehicleEntity(id: $0.vin, name: $0.name) }
        if list.isEmpty, let snap = WidgetSnapshot.read(), !snap.vin.isEmpty {
            list = [WidgetVehicleEntity(id: snap.vin, name: snap.name.isEmpty ? snap.vin : snap.name)]
        }
        return list
    }
}

struct VehicleWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "选择车辆"
    static var description = IntentDescription("为这个桌面小组件单独指定要显示的车辆；留空则跟随 App 当前选中的车辆。")

    @Parameter(title: "车辆")
    var vehicle: WidgetVehicleEntity?

    init() {}
}

/// 小组件远程指令：锁车 / 解锁 / 坐垫 / 寻车 / 鸣笛（不打开 App）。
/// 所有写操作都带显式目标状态，绝不按过期快照做“反向 toggle”。
enum WidgetVehicleActions {
    @discardableResult
    static func setLock(locked: Bool, vin explicitVin: String? = nil) async -> String {
        hydrate()
        let vin = targetVin(explicitVin)
        guard let vin else { return "未选择车辆" }
        let snap = WidgetSnapshot.readVin(vin)
            ?? (WidgetSnapshot.sameVin(WidgetSnapshot.read()?.vin, vin) ? WidgetSnapshot.read() : nil)
            ?? WidgetSnap()
        if let current = currentLocked(vin: vin), current == locked {
            return locked ? "车辆已锁止" : "车辆已解锁"
        }
        do {
            let res = try await ZeehoClient.shared.post(
                "/v1.0/app/cfmotoserverapp/vehicleSet/network/unlock",
                body: ["vinNo": vin, "lockFlag": locked ? 0 : 1]
            )
            try ZeehoClient.requireOK(res, fallback: locked ? "关锁失败" : "开锁失败")
            var next = snap
            next.vin = vin
            next.locked = locked
            next.updatedAt = Date().timeIntervalSince1970
            WidgetSnapshot.write(next)
            WidgetCenter.shared.reloadAllTimelines()
            return locked ? "关锁成功" : "开锁成功"
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    static func lock(vin: String? = nil) async -> String {
        await setLock(locked: true, vin: vin)
    }

    @discardableResult
    static func unlock(vin: String? = nil) async -> String {
        await setLock(locked: false, vin: vin)
    }

    @discardableResult
    static func cushion(vin explicitVin: String? = nil) async -> String {
        hydrate()
        guard let vin = targetVin(explicitVin) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.put(
                "/v1.0/app/cfmotoserverapp/vehicleSet/propertyTwo/one",
                body: [
                    "commond": "28",
                    "commondParam": "1",
                    "vcu": vin,
                    "version": "v2"
                ]
            )
            try ZeehoClient.requireOK(res, fallback: "坐垫解锁失败")
            return "坐垫解锁成功"
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    static func find(vin explicitVin: String? = nil) async -> String {
        hydrate()
        guard let vin = targetVin(explicitVin) else { return "未选择车辆" }
        do {
            let res = try await ZeehoClient.shared.put(
                "/v1.0/app/cfmotoserverapp/vehicleInfo/control/\(vin)"
            )
            if (try? ZeehoClient.requireOK(res, fallback: "寻车失败")) == nil {
                let fallback = try await ZeehoClient.shared.post(
                    "/v1.0/app/cfmotoserverapp/vehicleInfo/controlV2",
                    body: ["param": "4", "vin": vin]
                )
                try ZeehoClient.requireOK(fallback, fallback: "寻车失败")
            }
            return "寻车指令已发送"
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    static func horn(vin explicitVin: String? = nil) async -> String {
        hydrate()
        guard let vin = targetVin(explicitVin) else { return "未选择车辆" }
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

    private static func targetVin(_ explicit: String?) -> String? {
        if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicit.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return currentVin()
    }

    private static func currentVin() -> String? {
        if let vin = WidgetSnapshot.selectedVin(), !vin.isEmpty { return vin }
        if let vin = WidgetSnapshot.read()?.vin, !vin.isEmpty { return vin }
        return nil
    }

    /// 优先读该车快照；没有就退回全局选中车。
    private static func currentLocked(vin: String) -> Bool? {
        if let per = WidgetSnapshot.readVin(vin), WidgetSnapshot.sameVin(per.vin, vin) {
            return per.locked
        }
        if let global = WidgetSnapshot.read(), WidgetSnapshot.sameVin(global.vin, vin) {
            return global.locked
        }
        return nil
    }

    private static func hydrate() {
        WidgetLiveSync.hydrateSession()
    }
}

// MARK: - Intents

struct WidgetLockIntent: AppIntent {
    static var title: LocalizedStringResource = "锁车"
    static var description = IntentDescription("远程锁止车辆")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN")
    var vin: String?

    init() {}
    init(vin: String?) { self.vin = vin }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await WidgetVehicleActions.setLock(locked: true, vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct WidgetUnlockIntent: AppIntent {
    static var title: LocalizedStringResource = "解锁"
    static var description = IntentDescription("远程解锁车辆")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN")
    var vin: String?

    init() {}
    init(vin: String?) { self.vin = vin }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await WidgetVehicleActions.setLock(locked: false, vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct WidgetCushionIntent: AppIntent {
    static var title: LocalizedStringResource = "打开坐垫"
    static var description = IntentDescription("远程打开坐垫")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN")
    var vin: String?

    init() {}
    init(vin: String?) { self.vin = vin }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await WidgetVehicleActions.cushion(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct WidgetFindIntent: AppIntent {
    static var title: LocalizedStringResource = "寻车"
    static var description = IntentDescription("鸣笛闪灯寻车")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN")
    var vin: String?

    init() {}
    init(vin: String?) { self.vin = vin }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await WidgetVehicleActions.find(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct WidgetHornIntent: AppIntent {
    static var title: LocalizedStringResource = "鸣笛"
    static var description = IntentDescription("远程鸣笛")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    @Parameter(title: "车辆 VIN")
    var vin: String?

    init() {}
    init(vin: String?) { self.vin = vin }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await WidgetVehicleActions.horn(vin: vin)
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// 桌面小组件「刷新」按钮：立即让扩展自己拉一次车况并写回共享快照。
struct WidgetRefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新车况"
    static var description = IntentDescription("立刻重新查询一次车辆状态并更新小组件")
    static var openAppWhenRun = false
    static var isDiscoverable = true

    func perform() async throws -> some IntentResult {
        _ = await WidgetLiveSync.refresh()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
