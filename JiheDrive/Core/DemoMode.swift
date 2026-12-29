import Foundation

/// 演示模式：不联网、不写 Keychain，用本地假数据预览界面。
/// 只存在于本机，切换回真实模式后所有真实数据重新拉取。
final class DemoMode {
    static let shared = DemoMode()
    private let key = "zeeno.demo.v1"
    private(set) var isOn: Bool

    private init() {
        isOn = UserDefaults.standard.bool(forKey: key)
    }

    func set(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: key)
    }

    static let demoVin = "ZEENO2026DEMO0001"

    static func vehicle() -> Vehicle {
        Vehicle(
            vinNo: demoVin,
            name: "AE5i Pro · 演示车",
            modelName: "极核 AE5i Pro",
            hmiBluetoothAddress: nil,
            soc: 78,
            rangeKm: 86,
            totalMileKm: 1286.4,
            isOnline: true,
            onlineKnown: true,
            isLocked: true,
            isCharging: false,
            signalLevel: 4,
            signalText: "良好",
            latitude: 28.2282,
            longitude: 112.9388,
            locationTime: "刚刚",
            address: "湖南省长沙市 · 演示位置",
            imageURL: nil,
            monthMileage: "126.8",
            monthRideMinutes: "342",
            tireFrontKpa: 235,
            tireRearKpa: 245,
            voltage: 74.8,
            temperature: 27,
            cycleCount: 86,
            model3DURL: nil,
            wallpaperOutlines: nil,
            isCarMaster: true,
            shareNickName: nil,
            seat: SeatState(isClosed: true, sampledAt: Date())
        )
    }

    static func battery() -> BatteryInfo {
        BatteryInfo(
            id: "demo-battery",
            name: "主电池 · 演示",
            level: 78,
            voltage: 74.8,
            temperature: 27,
            current: -8.4,
            power: 628,
            type: "锂电池",
            stateText: "放电中",
            chargeState: 2,
            isPulledOut: false,
            abnormal: nil,
            chargeMinutes: nil,
            fullChargeText: nil,
            chargeTimeString: nil,
            etaFullText: nil,
            cycleCount: 86,
            capacity: 42.8,
            soh: 98,
            score: "A",
            rangeKm: 86,
            refreshTime: "刚刚",
            powerUseToday: 1.82,
            powerUseMonth: 34.6,
            powerChargeMonth: 31.2,
            chargeCount: 12,
            isOnline: true,
            batteryLevel: 2,
            detailId: nil
        )
    }

    static func tire() -> TireReading {
        TireReading(frontBar: 2.35, rearBar: 2.45, frontTemp: 31, rearTemp: 33, warning: 0, updatedAt: "刚刚")
    }
}
