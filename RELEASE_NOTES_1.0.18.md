# ZEENO 1.0.18（Build 25）

## 网络、稳定性与体验优化

- **网络超时与安全解包**：`AppWeather.swift` 移除 2 处 `components.url!` 强制解包并增加 10 秒超时；`AmapChargerService.swift` 同样改为 10 秒超时，切到无外网车机 Wi-Fi 时不再长时间干等。
- **移除 12 处弃用的 `UserDefaults.synchronize()`**：清理 `WidgetSnapshot.swift`、`ZeehoClient.swift`、`CommunityTask.swift`、`WidgetLiveSync.swift` 中的强刷磁盘调用。
- **主队列回调补全 `[weak self]`**：为 `AdvancedTools.swift`、`DiagnosticsCore.swift`、`KeyOTAEngine.swift`、`AppMarket.swift`、`WorkBuddyVoice.swift` 中的主队列回调补齐弱引用捕获，避免回调持有已销毁对象。
- **全局屏幕常亮引用计数（防互踩）**：`DiagnosticsCore.swift` 新增 `IdleTimerManager`（基于 `activeOwners` 集合），替代 `ReceiverViewController.swift`（3 处）和 `SystemDiagnosticsView.swift`（6 处）直接覆写 `isIdleTimerDisabled`；投屏中开关诊断 / OTA 页不再误关屏幕常亮。
- **SwiftUI 单例规范化**：`SettingsView.swift`、`TasksPageView.swift` 和 `VehicleView.swift` 共 6 处 `.shared` 单例从 `@StateObject` 改为 `@ObservedObject`。
- **蓝牙扫描节能**：`ExternalControllerBLETransport.swift` 将 `CBCentralManagerScanOptionAllowDuplicatesKey` 设为 `false`，降低扫描期间的 CPU 与耗电占用。
- **版本号**：主程序与 Widget 扩展同步为 **1.0.18（Build 25）**。
- **打包校验**：打包阶段已执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。