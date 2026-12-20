# ZEENO 1.0.19（Build 26）

## 后台唤醒启动 CarPlay（锁屏 / 后台）

- **锁屏 / 后台直接启动**：新增无界面 `CarPlayBackgroundEngine`；`StartCarPlayIntent` 改为 `openAppWhenRun = false`，快捷指令自动化触发时不再尝试把 App 拉到前台。后台任务 + 静音保活读取 MFi 证书与热点密码，等待极核同网段地址稳定后直接建立 RTSP / iAP2 CarPlay 会话。
- **防误触发与超时兜底**：可读到 SSID 时必须匹配已绑定热点；锁屏 / 未授权定位读不到 SSID 时，1 秒超时探测 `192.168.0.1:10930`（强制 Wi-Fi）确认极核仪表可达；`.starting` 超过 40 秒未收到首帧自动收尾并释放后台保活；断网看门狗与 OTA 独占静默保持生效。
- **界面接管与停止闭环**：打开 App 后 `ReceiverViewController` 接管后台引擎状态显示，不重复创建接收器；“停止投屏”转发给后台引擎并只收尾一次。
- **Keychain 后台可读**：MFi 身份与 Wi-Fi 密码改为 `AfterFirstUnlockThisDeviceOnly`，启动阶段幂等迁移旧条目；锁屏不可读时不静默回退内置证书。
- **功耗与前后台优化**：锁屏 / 后台不占用屏幕常亮；后台自动降到 15 FPS 并在回前台恢复；前后台通知去重；等待热点轮询调整为 0.5 秒 × 3（维持约 1.5 秒稳定窗口）。
- **版本号**：主程序与 Widget 扩展同步为 **1.0.19（Build 26）**。
- **打包校验**：打包阶段执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。
