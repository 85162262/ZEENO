# ZEENO 1.0.24（Build 32）

## 锁屏后台自动投屏修复

- **根因**：日志显示 11:41–11:46 连续 4 次蓝牙触发都走了 `ReceiverViewController` 的界面等待——每次只等 45 秒就 `stop()`，同时关闭静音保活；等到 11:48 热点出现时只能靠 120 秒续投窗口/回到前台才恢复。1.0.20 的 3×60 秒重试只在无界面 `CarPlayBackgroundEngine` 内生效，App 打开过后锁屏并不会走引擎。
- **锁屏/后台唤醒改走后台引擎**：只要 `UIApplication.shared.applicationState != .active`，`handleAutoStartTrigger` 直接启动 `CarPlayBackgroundEngine` 并让界面接管显示；如果界面正在等待，会先交接给引擎重新计时。后台引擎保留静音保活 + 后台任务，支持 5 次 × 60 秒重试、锁屏读不到 SSID 时的 10930 端口探测和 40 秒首帧超时回收。
- **锁屏等待延长到 5 分钟**：`CarPlayBackgroundEngine.maxNetworkAttempts` 从 3 提升到 5（累计 300 秒）；界面自身自动等待同步改为 300 秒，并在日志与本地通知里显示新时长。
- **10 分钟自动续投窗口**：超时后的自动续投窗口由 120 秒延长到 600 秒；后台引擎最终超时也会写入续投标记。锁屏/后台时发现极核 Wi-Fi 就绪会转交后台引擎继续启动，不再要求用户回到前台手动点开始。
- **清理锁屏断连的残留 running**：`NativeReceiver` 增加 `onControlDisconnected`（仅真实会话被系统结束时触发，主动停止不触发）。锁屏/后台控制连接结束时界面立即 `stop()` 释放旧会话并保留续投标记，下一次蓝牙唤醒不会再被“CarPlay 已在运行”挡掉。
- **主线程兜底**：`handleAutoStartTrigger` 从任意队列调用时统一切回主线程。

## 版本与打包

- 版本号 **1.0.24（Build 32）**；主程序与 Widget 扩展同步为 **1.0.24（Build 32）**。
- 打包阶段继续执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。
