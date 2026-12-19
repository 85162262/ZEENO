# ZEENO 1.0.16（Build 21）

## 修复与改进

- **去掉自动切网弹窗**：移除 `waitForLocalNetwork` 启动时以及第 6 / 16 秒重试时自动调用 `triggerSilentHotspotJoinIfConfigured()` 的逻辑，避免系统「加入 Wi-Fi」弹窗抢走前台、重置无线接口并打断 `0x4301` 握手留下僵尸会话。手动点击「绑定/连接热点」按钮仍然保留。
- **增加 IP 稳定等待**：发起 `startSession` 前的极核 IP 稳定性要求从连续 2 次（约 0.5 秒）提高到连续 6 次（约 1.5 秒），确认网络稳定后再启动 CarPlay 会话。
- **连入车机 Wi-Fi 后自动投屏**：`wifiPathMonitor` 新增 `evaluateWiFiAutoStart()` 上升沿检测，检测到手机刚连入极核 `/24` 网段并稳定 2 秒后，自动调用 `handleAutoStartTrigger` 发起投屏；`attemptLaunchAutoStartIfOnBikeNetwork()` 不再强制依赖蓝牙绑定。手动停止后不会反复自启。
- **5 处 `NWConnection` 绑定 Wi-Fi 接口**：`DiagnosticsCore.swift`、`KeyOTAEngine.swift`、`DashboardThemeWallpaper.swift`（2 处）、`LANSimulator.swift` 均已补上 `params.requiredInterfaceType = .wifi`，避免手机同时连接 5G 时局域网探测包走错蜂窝网卡。
- **版本号**：主程序与 Widget 扩展同步为 **1.0.16（Build 21）**。
- **打包校验**：打包阶段已执行嵌套 `.appex` Info.plist 补键与断言校验，确保 `CFBundleExecutable` / `CFBundlePackageType` / `CFBundleIdentifier` 完整且版本一致。