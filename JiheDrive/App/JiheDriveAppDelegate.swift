import UIKit

/// SwiftUI 生命周期下也保证后台冷启动（CoreBluetooth 状态恢复、AppIntent 后台执行）
/// 在 didFinishLaunching 阶段就完成 Keychain 迁移与自动唤醒武装，不依赖界面是否加载。
final class JiheDriveAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundRuntimeBootstrap.start()
        // 启动进程内抖音解析核心（DouyinCore.a），监听 127.0.0.1；未链接时自动回退外部 REST。
        DouyinCoreBridge.shared.start()
        return true
    }
}
