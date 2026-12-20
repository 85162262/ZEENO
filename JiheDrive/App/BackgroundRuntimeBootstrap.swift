import UIKit

/// 后台唤醒运行时引导：
/// - 迁移 MFi 证书 / Wi-Fi 密码 Keychain 可访问级别，锁屏也能读取；
/// - 让 AppAutoStartCoordinator 尽早武装蓝牙状态恢复与 OBD 复用触发；
/// - 触发 CarPlayBackgroundEngine 单例初始化（挂 OTA 独占静默观察者）。
enum BackgroundRuntimeBootstrap {
    private static let lock = NSLock()
    private static var started = false
    private static var activationObserver: NSObjectProtocol?
    private static var protectedDataObserver: NSObjectProtocol?

    static func start() {
        // 每次触发都幂等迁移一次（已迁移项 SecItemUpdate 直接成功，开销很小）；
        // 锁屏 / 首次解锁前 Keychain 不可读时直接跳过，等 protectedDataDidBecomeAvailable / didBecomeActive。
        migrateKeychainIfNeeded()
        let shouldStart = lock.withLock { () -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        AppAutoStartCoordinator.shared.bootstrapOnLaunch()
        CarPlayBackgroundEngine.shared.prepare()

        if Thread.isMainThread {
            installActivationObserverIfNeeded()
        } else {
            DispatchQueue.main.async { installActivationObserverIfNeeded() }
        }
    }

    private static func installActivationObserverIfNeeded() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            migrateKeychainIfNeeded()
        }
        // 重启后首次解锁（即使 App 在后台）也会收到该通知，及时把旧证书迁成 AfterFirstUnlock。
        protectedDataObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { _ in
            migrateKeychainIfNeeded()
        }
    }

    /// 幂等且开销很小：每次触发 / 回前台 / 首次解锁后再跑一遍，保证老版本证书和密码被迁移。
    private static func migrateKeychainIfNeeded() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { migrateKeychainIfNeeded() }
            return
        }
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        AccessoryIdentityStore.migrateAccessibilityForBackgroundUse()
        WiFiCredentials.migrateAccessibilityForBackgroundUse()
    }
}
