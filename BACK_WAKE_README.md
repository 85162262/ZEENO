# ZEENO 后台唤醒启动 CarPlay

基线：`main` @ `2b12b9c`（1.0.19 / Build 26），当前 **1.0.21（Build 28）**。包含完整工程源码与后台唤醒启动优化（1.0.20 Wi-Fi 等待自动重试、1.0.21 蓝牙唤醒设置页与快捷指令文案澄清）。

## 解决的问题

- 快捷指令 `StartCarPlayIntent` 原来 `openAppWhenRun = true`，锁屏时系统禁止把 App 拉到前台，自动化触发了但 CarPlay 不会真正启动。
- 原 `AppAutoStartCoordinator` 必须等 `ReceiverViewController.attach()` 才能启动；冷后台启动（蓝牙状态恢复 / 快捷指令未加载界面）时只会排队并弹“轻点打开”通知。
- MFi 证书和 Wi-Fi 密码原来存为 `WhenUnlockedThisDeviceOnly`，锁屏后台进程读 Keychain 会得到 `errSecInteractionNotAllowed`。

## 改动文件

### 新增

| 文件 | 作用 |
|---|---|
| `JiheDrive/ZYNPGMirror/CarPlayBackgroundEngine.swift` | 无界面后台 CarPlay 会话引擎（单例，主线程驱动状态机）：后台任务 + 静音保活 → 读取 MFi 证书/热点密码 → 等待极核同网段 IP 稳定 1.5 秒（可读 SSID 时校验 SSID）→ 直接创建 `NativeReceiver` + `SameDeviceProbe` 建立 RTSP/iAP2 会话；处理视频启动、断网自动停止、OTA 独占静默、前后台/锁屏降载（后台 15 FPS、`hard` 阶段、回前台恢复并刷新外观）与状态通知、日志。 |
| `JiheDrive/App/BackgroundRuntimeBootstrap.swift` | 幂等引导：迁移 MFi/Wi-Fi 的 Keychain 可访问级别为 `AfterFirstUnlockThisDeviceOnly`；武装 `AppAutoStartCoordinator`（蓝牙状态恢复/OBD 复用）；初始化后台引擎 OTA 观察者；监听 `didBecomeActive` 与 `protectedDataDidBecomeAvailable` 补迁移。 |
| `JiheDrive/App/JiheDriveAppDelegate.swift` | SwiftUI `@UIApplicationDelegateAdaptor` 的 AppDelegate，确保后台冷启动在 `didFinishLaunching` 阶段完成 Keychain 迁移和自动唤醒武装，不依赖界面加载。 |

### 修改

| 文件 | 改动 |
|---|---|
| `JiheDrive/App/JiheDriveApp.swift` | 挂载 `@UIApplicationDelegateAdaptor`；启动时改调 `BackgroundRuntimeBootstrap.start()`。 |
| `JiheDrive/ZYNPGMirror/CarPlayShortcuts.swift` | `StartCarPlayIntent.openAppWhenRun = false`（锁屏/后台直接执行，不拉前台），仍通过 `AppAutoStartCoordinator.requestStart(bypassCooldown: true)` 触发。 |
| `JiheDrive/ZYNPGMirror/VehicleBluetoothAutoStart.swift` | 协调器无界面时不再只排队通知，而是直接同步启动 `CarPlayBackgroundEngine`；`attach` 返回 `UUID` token 并新增 `detach(token:)`；`requestStop` 同时通知后台引擎收尾（按“退出 CarPlay 自动结束导航”偏好）。 |
| `JiheDrive/ZYNPGMirror/ReceiverViewController.swift` | 观察 `.carPlayBackgroundEngineDidChange`；`viewDidLoad` / 自动唤醒入口接管正在运行的后台引擎（只更新界面状态，不重复创建 `NativeReceiver`，接管时停止按钮保持可点）；取消接管时界面生命周期不再操作自己的空接收器/保活；停止时把请求转给后台引擎并只收尾一次；`deinit` 解除协调器 token/观察者；后台引擎日志不重复写 AppDebugLog。 |
| `JiheDrive/ZYNPGMirror/AccessoryIdentityStore.swift` | 新写入的 MFi 证书/私钥改 `AfterFirstUnlockThisDeviceOnly`；新增 `migrateAccessibilityForBackgroundUse()`；`loadAvailable(allowBundledImport:)` 支持后台严格模式，锁屏 Keychain 不可读时不再静默回退内置证书。 |
| `JiheDrive/ZYNPGMirror/AirPlayCredentials.swift` | `WiFiCredentials` 保存的密码改 `AfterFirstUnlockThisDeviceOnly`；新增 `migrateAccessibilityForBackgroundUse()` 迁移旧条目。 |

XcodeGen 的 `project.yml` 按 `JiheDrive` 目录自动收录 Swift 文件，新增文件无需手动改 pbxproj。

## 后台启动流程

1. **触发**：快捷指令自动化（`StartCarPlayIntent`）或已绑定车机 BLE/OBD 连接（`CBCentralManager` 带恢复标识 `local.zynpg.jh.vehicle-autowake-ble`，状态恢复回调 `willRestoreState`）→ `AppAutoStartCoordinator.requestStart`。
2. **无界面分支**：协调器没挂接界面时，直接调用 `CarPlayBackgroundEngine.shared.start(reason:)`；先 `beginBackgroundTask` + `BackgroundKeepAlive` 静音保活。
3. **读取配置**：后台队列严格读取 Keychain 中的 MFi 身份与已保存热点密码（不回退内置证书），读取 `WiFiPresetStore.lastBound() ?? selected()` 的 SSID/信道/开放网络标记。
4. **等待热点**：`NWPathMonitor(.wifi)` + 0.5 秒轮询检测 `192.168.0.0/24` 本机地址连续 3 次稳定（约 1.5 秒）。1.0.20 起最多尝试 3 次、每次 60 秒（累计最长 3 分钟）：前两次超时不释放后台保活，重置 SSID / 10930 探测状态并重建 `NWPathMonitor` 后自动继续等待；能读到当前 SSID 且与绑定 SSID 不一致时继续等待（避免家庭 192.168.0.1 误启动）。
5. **建立会话**：按持久化的帧率/图标宽度/显示模式/预览触控等设置生成 `ReceiverConfiguration` 并 `validate`；启动 `NativeReceiver`，监听就绪后启动 `SameDeviceProbe`；控制连接建立后保持运行，视频流启动后结束后台任务、靠 audio + external-accessory/audio 后台模式继续运行。
6. **界面接管**：用户打开 App 时 `ReceiverViewController` 读取引擎 `snapshot`，映射 `running/waitingForNetwork/receivedVideo/probeStep` 到现有 UI；不会建第二套接收器；界面点停止会停止后台引擎并收尾一次。
7. **停止/失败**：断网看门狗（`wifiDisconnectAutoStopSeconds`，默认 5 秒）、OTA 独占静默、外部 `StopCarPlayIntent` / `zynpgjh://stop` 均会停止引擎；后台失败会发本地通知并在界面显示真实失败原因。

## 已做检查与未做检查

- 已用 tree-sitter Swift 语法解析检查全部改动文件（无新增语法错误）；人工核对了引用类型/方法签名、`ReceiverConfiguration` 校验约束（`maxFPS % 5 == 0`、图标宽度 100–400 等）。
- 当前环境为 Linux，无 Xcode / iOS SDK，**未执行 `xcodebuild` 编译，未真机验证**。请在 Mac 上用 Xcode/XcodeGen 打开工程编译核实。

## 真机验证要点

1. 先**解锁并打开一次**新版 App（触发 Keychain 迁移与通知/定位权限），确认热点已绑定、MFi 证书正常、车机蓝牙自动唤醒开关已开。
2. 锁屏后触发快捷指令自动化（加入 `ZEEHO-xxxxxx` Wi-Fi）或车机 BLE 连接；观察仪表 CarPlay 是否启动、App 切后台/锁屏后是否保持。
3. 解锁打开 App：投屏页应显示“后台接管”的运行/投屏状态，点“停止投屏”能结束会话。
4. 查日志关键字：`[ZYNPG_JH][BG]`、`后台自动启动开始`、`RTSP 监听已就绪`、`CarPlay 控制连接已建立（后台引擎）`、`后台 CarPlay 视频流已启动`。

## 系统限制（真机验证前请知悉）

- 用户**上划强杀 App** 后，CoreBluetooth 状态恢复不会再拉起进程，需手动打开一次 App。
- 设备重启后**首次解锁前** `AfterFirstUnlock` Keychain 不可读，后台启动会失败并提示解锁打开一次 App；首次解锁后恢复。
- 锁屏下无法弹出“加入热点”系统确认框，必须是系统已记住并自动加入极核热点；引擎只等待热点，不主动触发 `NEHotspotConfigurationManager` 弹窗。
- 快捷指令自动化需在系统设置中允许锁屏/后台运行；App 需保留 `bluetooth-central`、`audio`、`external-accessory` 后台模式（原有 Info.plist 已具备）。
- 车机 BLE 唤醒依赖已绑定且可重连的 BLE 外设（仪表/OBD）。
## 后台唤醒专项优化（2026-12-20）

1. **锁屏/后台不占屏幕常亮**：`IdleTimerManager.setActive(true, owner: "carplay.background")` 仅在 App 处于前台时激活，切后台或锁屏立即释放，避免解锁看桌面/其他 App 时不自动息屏。
2. **首帧超时兜底（40 秒）**：`.starting` 阶段超过 40 秒仍未收到 `onVideoStarted` 时，自动收尾并释放 `BackgroundKeepAlive` 静音保活，避免后台空转耗电。
3. **锁屏读不到 SSID 防误触发**：当 `NEHotspotNetwork.fetchCurrent` 拿不到 SSID 时，发起 1 秒极核仪表 `10930` 端口快速 TCP 探测（强制 `.wifi`），确认是极核热点才启动会话。
4. **网络等待轮询降频**：`waitingNetwork` 兜底轮询从 `0.25s × 6` 放宽至 `0.5s × 3`（维持 1.5 秒稳定窗口，减半 `getifaddrs()` 调用）。
5. **前后台状态去重**：避免 `willResignActive` 与 `didEnterBackground` 重复触发 `keepAlive.start()` 与 `setTargetFPS(15)`。
