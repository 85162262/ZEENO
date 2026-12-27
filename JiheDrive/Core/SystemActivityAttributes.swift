import Foundation
import ActivityKit

enum ZeehoActivityKind: String, Codable, Hashable {
    case vehicle
    case charging
}

/// 统一锁屏 / 灵动岛实时活动：车况与充电共用一套属性，几何面板同款结构。
@available(iOS 16.2, *)
struct SystemActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var snapshot: WidgetSnap
        var stats: [WidgetStatField]
        var compactLeading: WidgetStatField
        var compactTrailing: WidgetStatField
        /// 充电开始时间（epoch 秒），锁屏/灵动岛计时用
        var chargeStartedAt: Double?
    }

    var vin: String
    var kind: ZeehoActivityKind
}
