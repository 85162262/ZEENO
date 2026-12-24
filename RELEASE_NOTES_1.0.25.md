# ZEENO 1.0.25（Build 33）

## 1. App 内 CarPlay 预览卡在“应用市场”旧画面

- **原因**：`CarPlayPreviewPump` 固定从界面的 `NativeReceiver` 取帧；界面接管后台引擎后，界面接收器没有会话，`previewFrame()` 返回 nil，预览保留锁屏前的应用市场最后一帧并显示“等待 CarPlay 画面…”，而仪表端仍由后台引擎正常推流，所以仪表还能操控。
- **修复**：新增 `CarPlayPreviewSource` / `CarPlayPreviewRouter`，预览取帧、预览解码开关和触控按当前活跃会话动态路由：
  - 后台引擎活跃时走 `CarPlayBackgroundEngine.previewFrame()` / `setPreviewActive()` / `sendTouch()`；
  - 否则走界面自己的 `NativeReceiver`。
- **旧帧清理**：回前台重新开始预览、以及退到后台停掉预览时调用 `carPlayPreview.reset()`，不再残留应用市场画面盖住提示文案。
- **状态同步**：后台引擎快照补充 `zeehoPhase`，并在变化时通知界面；接管后状态显示“正在投屏”、连接步骤 4/4，不再停在“画面已就绪 3/4”。

## 2. 锁屏已连极核 Wi-Fi 仍不自动投屏

- **原因**：日志 13:03:45 显示 Wi-Fi 离开极核网段，随后 5 秒“断网自动关闭”把后台 CarPlay 和静音保活全部关闭；App 被系统挂起后，手机锁屏重新连回极核热点时没有代码在监听 Wi-Fi 变化，必须解锁进入 App 才触发。
- **修复**：`CarPlayBackgroundEngine` 在锁屏/后台因 `断网自动关闭` 停止、且蓝牙自动唤醒开启时，延迟约 0.8 秒重新进入 `断网后等待极核 Wi-Fi 回连` 的等待流程，保留 5 分钟（5×60 秒）静音保活 + NWPathMonitor + 10930 探测；手机锁着重新连上极核热点后自动续投。
- **不打扰**：该回连等待最终超时不发送“CarPlay 后台自动启动失败”本地通知（仍写日志并保留 10 分钟续投窗口）；手动停止投屏、关闭蓝牙自动唤醒、OTA 静默或模拟器模式不会触发回连等待。

## 版本与打包

- 版本号 **1.0.25（Build 33）**；主程序与 Widget 扩展同步为 **1.0.25（Build 33）**。
- 打包阶段继续执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。
