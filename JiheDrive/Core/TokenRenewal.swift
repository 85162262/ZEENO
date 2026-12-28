import Foundation

/// Token 有效期探测与提醒助手：仅在本地记录与检查剩余有效期，
/// 距到期不足阈值时给出提示，避免骑行中突然掉线。
enum TokenRenewal {
    struct Status {
        let isExpiringSoon: Bool
        let message: String
        let remainingHours: Double?
    }

    static func evaluate(expiresAt: Date?, warningThresholdHours: Double = 24, now: Date = Date()) -> Status {
        guard let expiresAt else {
            return Status(isExpiringSoon: false, message: "当前凭证未返回过期时间", remainingHours: nil)
        }
        let remaining = expiresAt.timeIntervalSince(now) / 3600.0
        if remaining <= 0 {
            return Status(isExpiringSoon: true, message: "登录凭证已过期，请重新登录以恢复同步", remainingHours: 0)
        }
        if remaining <= warningThresholdHours {
            return Status(
                isExpiringSoon: true,
                message: String(format: "登录凭证将在 %.1f 小时后到期，建议尽快重新登录或刷新", remaining),
                remainingHours: remaining
            )
        }
        return Status(
            isExpiringSoon: false,
            message: String(format: "登录状态正常（剩余约 %.0f 小时）", remaining),
            remainingHours: remaining
        )
    }
}
