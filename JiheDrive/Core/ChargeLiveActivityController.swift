import Foundation
import ActivityKit

/// 锁屏 / 灵动岛实时活动控制：按「系统展示」开关同时支持车况与充电两种活动。
#if !WIDGET_EXTENSION
@available(iOS 16.2, *)
enum ChargeLiveActivityController {
    static func sync(vehicle: Vehicle, battery: BatteryInfo?, preferences: WidgetPreferences = WidgetPreferencesStore.load()) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        var snap = WidgetSnapshot.read() ?? WidgetSnap()
        snap.name = vehicle.name
        snap.vin = vehicle.vinNo
        if vehicle.soc > 0 { snap.soc = vehicle.soc }
        if vehicle.rangeKm > 0 { snap.rangeKm = vehicle.rangeKm }
        snap.locked = vehicle.isLocked
        snap.online = vehicle.isOnline
        snap.charging = vehicle.isCharging

        let live = battery.flatMap { $0.id.hasPrefix("vehicle-") ? nil : $0 }
        if let live {
            snap.soc = min(max(live.level, 0), 100)
            if let range = live.rangeKm, range > 0 { snap.rangeKm = range }
            snap.charging = live.isLiveCharging
            if live.voltage > 0 { snap.voltage = live.voltage }
            if let amps = live.current { snap.current = amps }
            let watts = live.power ?? {
                guard let amps = live.current, live.voltage > 0 else { return nil }
                return abs(amps) * live.voltage
            }()
            if let watts { snap.powerW = max(0, watts) }
        }
        if !snap.charging { snap.powerW = 0 }
        let price = ChargeSession.price()
        let session = ChargeSession.load()
        let month = ChargeSession.monthTotals(price: price)
        let energy = ChargeSession.energy(of: session)
        snap.sessionKWh = energy
        snap.sessionCost = energy * price
        snap.sessionStartAt = session.startAt
        snap.monthChargeCount = month.count
        snap.monthChargeKWh = month.kWh
        snap.monthChargeCost = month.cost
        snap.updatedAt = Date().timeIntervalSince1970

        let kind = selectedKind(snap: snap, preferences: preferences)
        enqueue(snapshot: snap, kind: kind, preferences: preferences)
    }

    /// 设置页切换开关或点「同步实时活动」时，用已有快照立即起/停活动。
    static func syncFromLatest(preferences: WidgetPreferences = WidgetPreferencesStore.load()) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let snap = WidgetSnapshot.read(), !snap.vin.isEmpty else {
            enqueue(snapshot: nil, kind: nil, preferences: preferences)
            return
        }
        enqueue(snapshot: snap, kind: selectedKind(snap: snap, preferences: preferences), preferences: preferences)
    }

    static func endAll() {
        enqueue(snapshot: nil, kind: nil, preferences: WidgetPreferencesStore.load())
    }

    private static func selectedKind(snap: WidgetSnap, preferences: WidgetPreferences) -> ZeehoActivityKind? {
        if preferences.liveCharging && snap.charging { return .charging }
        if preferences.liveVehicle { return .vehicle }
        return nil
    }

    private static func enqueue(snapshot: WidgetSnap?, kind: ZeehoActivityKind?, preferences: WidgetPreferences) {
        var clean = snapshot
        clean?.imageData = nil
        Task { @MainActor in
            await apply(snapshot: clean, kind: kind, preferences: preferences)
        }
    }

    @MainActor
    private static func apply(snapshot: WidgetSnap?, kind: ZeehoActivityKind?, preferences: WidgetPreferences) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let existing = Activity<SystemActivityAttributes>.activities

        guard let snapshot, let kind, !snapshot.vin.isEmpty else {
            for activity in existing {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }

        for activity in existing where activity.attributes.vin != snapshot.vin || activity.attributes.kind != kind {
            await activity.end(nil, dismissalPolicy: .immediate)
        }

        let state = SystemActivityAttributes.ContentState(
            snapshot: snapshot,
            stats: preferences.activityStats(charging: kind == .charging),
            compactLeading: preferences.compactLeading,
            compactTrailing: preferences.compactTrailing,
            chargeStartedAt: snapshot.charging && snapshot.sessionStartAt > 0 ? snapshot.sessionStartAt : nil
        )
        let content = ActivityContent(
            state: state,
            staleDate: Date().addingTimeInterval(45 * 60)
        )
        let matched = Activity<SystemActivityAttributes>.activities.filter {
            $0.attributes.vin == snapshot.vin && $0.attributes.kind == kind
        }
        if let activity = matched.first {
            await activity.update(content)
        } else {
            let attributes = SystemActivityAttributes(vin: snapshot.vin, kind: kind)
            _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }
}
#endif