# ZEENO 1.0.17（Build 24）

## 稳定性与安全改进

- **去掉 93 处 `[unowned self]`**：`ReceiverViewController.swift`（79 处）与 `BMSUIManager.swift`（14 处）全部改为 `[weak self]` 安全捕获，按返回类型分别处理空返回、`nil`、`UIViewController()` 与 `return`，避免页面销毁后回调触发闪退。
- **网络与钥匙串安全解包**：`ZeehoClient.makeURL` 与 `H5Client.send` 移除 `URLComponents(...)!` 强制解包，改为 `guard let` 安全抛错；`AccessoryIdentityStore.swift` 增加 `CFGetTypeID(value) == SecKeyGetTypeID()` 类型校验。
- **补齐扫码异常日志**：`WiFiQRScannerViewController.swift` 的 2 处空 `catch {}` 改为写入 `DiagnosticsLog`（`wifi` 分类，记录具体错误描述）。
- **复用 `DateFormatter`**：`CommunityTask.swift` 与 `Models.swift` 中的函数内重复创建改为静态缓存实例（`Asia/Shanghai` 北京时间）。
- **版本号**：主程序与 Widget 扩展同步为 **1.0.17（Build 24）**。
- **打包校验**：打包阶段已执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。