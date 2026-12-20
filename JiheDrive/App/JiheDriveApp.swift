import SwiftUI
import UIKit
import UserNotifications

@main
struct JiheDriveApp: App {
    @UIApplicationDelegateAdaptor(JiheDriveAppDelegate.self) private var appDelegate

    init() {
        // 2.1.19：老版本默认值是 30 秒，升级后一次性迁到 5 秒离车保护；
        // 用户明确选过其它档位的不覆盖。
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "didAdoptFastDisconnect219") {
            let saved = defaults.object(forKey: "wifiDisconnectAutoStopSeconds") as? Int
            if saved == nil || saved == 30 {
                defaults.set(ReceiverConfiguration.DisconnectAutoStop.sec5.rawValue,
                             forKey: "wifiDisconnectAutoStopSeconds")
            }
            defaults.set(true, forKey: "didAdoptFastDisconnect219")
        }
        ResourceCache.bootstrap()
        // 固件库目录必须在启动时建好，否则「文件」App 里看不到 App 的 OTA 文件夹。
        FirmwareLibrary.shared.bootstrap()
        UNUserNotificationCenter.current().delegate = NotificationGate.shared
        // 之前开启过 BMS 的用户，冷启动直接开始连接保护板；不再依赖进入电池页手动点。
        BMSBootstrapper.startIfConfigured()
        // 之前开启并配置过外接控制器的用户，冷启动自动发起独立蓝牙连接。
        ExternalControllerManager.shared.startIfConfigured()
        // 车机蓝牙自动唤醒必须在冷启动就武装：挂经典蓝牙路由监听、BLE 待连接、OBD 复用触发；
        // 同时把 Keychain 迁移成 AfterFirstUnlock，锁屏/后台无界面也能读取证书与热点密码。
        // 注意：调用方可能是后台冷启动（蓝牙状态恢复），这里不做任何强制拉起界面的操作。
        BackgroundRuntimeBootstrap.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    // 微信/QQ 分享进来的固件包（.bin/.zip）不在「文件」App 里，
                    // 只能从分享菜单「用其他应用打开」直达这里。
                    OTAImportInbox.shared.receive(url)
                }
        }
    }
}

/// 前台也弹出横幅，否则人在 App 里时新消息没提示
final class NotificationGate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationGate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge, .list]
    }
}
