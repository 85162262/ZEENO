# ZEENO · 1.0

极核（ZEEHO）AE5i Pro 车主的自用 iOS 客户端：手机当 CarPlay 车机，画面经 Wi-Fi 推到极核仪表（1024×600），并兼做车况、电池与固件工具。

> 非官方客户端。极核接口、CarPlay/iAP2 与投屏协议都可能随系统或车辆固件变更；仅供个人自用。

## 安装

| 项目 | 内容 |
|---|---|
| 版本 | **1.0（build 1）** |
| 安装包 | [Releases · v1.0](https://github.com/85162262/ZEENO/releases/tag/v1.0) → `ZEENO-v1.0.0-unsigned.ipa` |
| 大小 / SHA-256 | 15,022,866 B / `EF784364874127F62DED7D2DAE880C50700E9FEE06980E2469447F1FC7F6E8C8` |
| 系统 | iOS 16.0 起（小组件 16.2 起），仅 iPhone，arm64 |
| Bundle ID | `local.zynpj.jihe` / 组件 `local.zynpj.jihe.widget` |
| 安装方式 | 无签名 IPA，TrollStore / AltStore Classic / SideStore / Sideloadly |

软件源（自动推送更新）：

```
https://raw.githubusercontent.com/85162262/ZEENO/main/altstore-source.json
```

源里只有 1.0 一条。从旧版 2.1.x 升上来是同一 Bundle ID 的覆盖安装，但版本号是降的，AltStore 会判降级拒绝直装：先卸载旧版，或在 TrollStore 里直接 Install IPA 覆盖。

首次使用：

1. 安装后授予本地网络、蓝牙、定位、麦克风、相册权限。
2. 登录极核账号并选择车辆。
3. 手机连入极核仪表热点（`ZEEHO-...`），在「投屏CarPlay → 设置 → Wi-Fi 与网络」绑定 SSID/密码，或扫仪表二维码。
4. 确认 MFi 证书已载入（内置证书启动时自动导入）。
5. 在「车机蓝牙自动唤醒」里绑定车机经典蓝牙或 BLE，之后连蓝牙即自动投屏；也可直接打开 App，已在极核网段会自动开始。
6. BMS：`设置 → 电池与 BMS` 开启读取、扫描、选板型；红果首次使用需登录。

## 功能

### 车辆

- **登录**：手机号验证码，或直接粘贴 Token。
- **主视觉**：SceneKit / ModelIO 渲染 3D 车模，可旋转缩放、换车模，可换背景视频、静态壁纸与主题配色。
- **状态卡**：电量、剩余续航、总里程、胎压、电池与充电状态、最后位置、更新时间。
- **车控**：寻车（鸣笛/闪灯）、开启坐垫、开关锁；首次执行有风险确认，确认一次不再重复。
- **充电中心**：本月次数/度数/费用，按实时功率累计，可设电价，充满提醒支持 Bark 推送；附近充电站按 1/3/5 km 筛选，一键跳高德导航。
- **电池与胎压**：电池详情、胎压详情、单体与温度。
- **车辆设置**：读取并下发官方设置项，与官方 App 同步生效，部分项要求车辆在线。
- **消息与签到**：车辆消息收件箱、每日签到、积分/帖子/粉丝/获赞。
- **车辆管理**：多车切换、共享车辆入口、最后位置。
- **位置与导航**：车辆位置地图，支持高德/百度/腾讯/苹果/Google 坐标系转换与跳转。
- **真实续航预估**：接 BMS 后按 SOC 下降自动学习，约每降 2% 存一段；支持本地 JSON/CSV、钥匙串备份、重装恢复；累计降满 100% 且至少 2 段标记「精准」，否则显示「参考」。

### 投屏 CarPlay

**接收链路**

- 本机创建 Wi-Fi 配件端点（transport type 2），通过 iAP2 与 iPhone 建立配件会话。
- 默认从 Keychain 载入 MFi 证书，也支持导入 `certificate.p7b` + `identity.pk8` / `private.x963`。
- 走通 `0xAA00/01/02/03/05` 配件认证、`0x1D00/01/02` 配件识别、`0x4300` CarPlay 可用、`0x4301` 启动会话。
- 原生 RTSP 监听 `0.0.0.0:7000`，iPhone 直连本机 Wi-Fi 地址，媒体侧也可走 `127.0.0.1:7000`，不依赖 Bonjour。
- 极核侧同时对接：`10922` 会话控制、`10711` 媒体控制、`10710` 媒体数据、`10930` 探针；1024×600 能力协商、H.264 直通、断线自动重连。
- **恢复台账**：`wasLive / softStop / stopAcked / stopUnacked / round / lastDeviceID / lastRotation` 落盘 `carplay.recovery.*`，只有真收到 `0x4304` 才清异常标记，进程被杀、车断电都不丢。
- **接旧账**：会话没收干净时，下次启动第 1 轮沿用上次的配件端点回去确认；`0x4304` 不回也不换身份（iOS 按端点记会话缓存），控制连接超时后才清场重建，最多 4 轮。
- **自适应收尾**：控制连接、`0x4301`、清场用 `teardownToken` 互斥，不会出现自相矛盾的时序日志。

**画面与仪表模式**

- 默认 **1024×600 @ 30 FPS H.264**（约 3.5 Mbps），可切 60 / 30 / 25 / 20 FPS；分辨率与图标物理宽度（125/200/250/300 mm）可调。
- 60 FPS 约 6 Mbps，25/20 FPS 约 2.5 Mbps；热压力升到 serious/critical 自动降 25 FPS，低电钳 30，锁屏/后台降 15。
- **60 FPS 是实验档**：选中弹确认框，同时把 CarPlay 主屏请求抬到 60，采集/解码/重编码负载翻倍，只建议插电、前台、短时使用。
- **融合地图仪表**：苹果副屏 `altScreen` 111 地图叠加 OBD/BMS 实时数据（速度、SOC、功率、扭矩、转速、控制器温度、电池温度、SOH、总里程、小计、转向灯/大灯）。
- **全屏数字仪表**：电量、电气、驱动、电机、扭矩、剩余能量、总里程、小计、SOH。
- **CarPlay + 悬浮条**：主画面叠加 HUD；把件呼出快捷菜单（播放/暂停、音频优先级、系统音频面板、蓝牙通道校准、切换仪表样式、返回 CarPlay）。
- 主屏 110 直接转发极核推流引擎；副屏 111 用于融合地图，HEVC 配置解析不完整时会自动关闭 111 回退 110。

**仪表应用市场**（把件上下 / SET / BACK 操作）

- **红果短剧**：推荐、排行榜、剧场/上新日历、历史、收藏、预约、选集、续播、扫码登录；Go 核心本地提供接口，AVPlayer 拉帧直接进仪表推流。
- **WorkBuddy**：网页登录，语音或键盘输入；AI 问答与车控指令，覆盖打开/退出市场、红果各页、收藏/预约、播放暂停、上/下一集、返回、登录退出、帮助。
- **小游戏**：贪吃蛇、2048、俄罗斯方块。
- **天气空气**：实时天气、AQI、三天预报。
- **按键操作**：键位一览，映射可配置。

**音频与后台**

- 音频优先级默认 **耳机 > 车机 > 手机**，支持 A2DP 允许与抢回。
- 极核 Wi-Fi 只传画面，音乐与导航播报走 iOS 音频通道。
- 后台保活用混音模式，不抢音乐焦点，支持锁屏继续推流；后台模式 `audio` / `external-accessory` / `bluetooth-central`。
- 音频通道可手动校准：蓝牙设备名不含车机关键词时，可指定它属于耳机还是车机。

**自动唤醒与自动投屏**（按可用性从高到低）

1. **BLE 后台唤醒**（唯一支持锁屏/后台）：绑定车机 BLE 后，iPhone 在后台被 CoreBluetooth 状态恢复拉起；不在极核网段会先等网，App 不在前台则发一条本地通知，点开进投屏页。
2. **经典蓝牙路由变化**（App 驻留时有效）：绑定 `ZEEHO-...` 后音频路由切到车机即触发；App 被系统清掉后这条路不响。
3. **快捷指令 / URL Scheme**：`zynpgjh://start`、`zynpgjh://stop`，或 App Intent「启动极核 CarPlay」。

补充：冷启动即装载自动唤醒引擎；打开 App 若已在极核同 /24 网段直接切投屏页并在 0.8 秒后自动开始；蓝牙唤醒那几秒 Wi-Fi 未拿到地址有宽限期，不会误弹「加入热点」；离开热点达到设定时长自动关闭 CarPlay；退出前可发导航接管指令。**锁屏零点击做不到**——iOS 不允许锁屏拉前台，后台编码必 `-12903`，上限是自动识别 + 一条通知 + 点一次。

**网络、证书与调试**

- Wi-Fi 绑定：SSID/密码、开放网络、扫码识别极核投屏二维码、多网络保存、当前 Wi-Fi 读取、自动切换。
- MFi 证书：内置自动导入、外部多选导入、状态查看。
- Wi-Fi 固件 OTA 入口；运行日志与应用市场日志（市场/红果/WorkBuddy/小游戏/天气/按键分类），可导出 CarPlay 诊断报告。
- 局域网投屏模拟器：把 1024×600 推到同网段 PC 的 Soft_Tool，无需仪表和极核热点。
- OBD：绑定极核 I6328A 透传模块（XLCX/XLBLE/I6328/BLE 前缀或 FFE0 服务），订阅 FFE2 取实时车况。

### 系统诊断

- **固件备份检测**：识别 Telnet / 无线 ADB 入口，说明现有协议不能读 Raw NAND/UBI 的原因。
- **Key OTA 推包**：本机固件库 + 128 MB `GEMINI_PACK.BIN` 解析，AE5 出包 8 条硬门禁（包类型、长度、魔数、MD5SUM、分区索引、脚本 CRC、镜像表、spapp 超级块与软链接），不过门禁不允许推送。
- **镜像通道调试**、**P2P 升级**、文件服务器（HTTP 供仪表拉包）。
- 文件导入：文件选择器、分享面板「用其他应用打开」、文件夹整目录授权三条路都通。

### 骑行

- 本月里程、骑行次数、骑行分析。
- 全部行程列表，支持多选。
- 轨迹回放：2D/3D 地图、播放速度、速度曲线拖动定位、起终点与出发时间。
- 急刹/压弯按 GPS 轨迹估算（非车机 IMU），轨迹点约 10 秒一个，路线会有折角。

### 我的

- 极核账号资料：昵称、头像、签名、UID、积分、帖子、粉丝、获赞。
- 签到面板与自动签到；车辆管理、电池信息、最后位置。
- 外观：浅色 / 深色 / 自动；个性化：车辆背景主题、仪表壁纸。
- 支持作者、退出登录。

### 电池与 BMS

入口：`投屏CarPlay → 设置 → 电池与 BMS`。只读接入，不改保护板参数。

| 板型 | 协议/通道 | 支持与限制 |
|---|---|---|
| 蚂蚁 ANT | FFE0/FFE1 | 实时电压、电流、功率、SOC、容量、剩余、单体、温度、压差、保护/告警 |
| 彦阳 YYBMS | B 代 / 旧 A | B 代基础布局；旧 A 电流方向与 SOC 未确认，相关值隐藏 |
| 极空 JK | JK02 24S/32S、JK04 | JK04 仅单体、总压、均衡，不提供电流或 SOC |
| 蓝宝 | FA50 双表 | 总压、电流、SOC、温度；无逐串网格、MOS、SOH |
| 陆行 | EM2APP / EM02 | 总压、电流、功率、SOC、最多 30 串、有效温度、中继信息；无保护控制/SOH，待真机验证 |
| 嘉佰达 JBD | 经典 DD、FF00/FFE0 | 只读；需要登录的模块可填自己的密码与真实 MAC |

- 实时参数只显示最近 5 秒内有效数据；锁屏或 BLE 断开后保留最后读数最多 5 分钟。
- 支持自动回连、忘记设备、手动指定板型；BMS 数据叠加到 CarPlay 帧，手机与仪表同时可见。

### 红果 Go 核心

`Frameworks/HongguoCore.a` 是 `hongguo-tv` Go 核心的 iOS arm64 c-archive，导出 `HongguoCoreStart` / `HongguoCoreStop`，用 `-Wl,-force_load` 静态链进主二进制，进程内起 127.0.0.1 本地 HTTP 服务，数据目录在沙盒。未链接核心时 App 仍可构建，市场显示「核心未安装」。

### 小组件与实时活动

- 桌面小组件：SOC、剩余续航、今日里程/时长、充电/坐垫状态、胎压、积分与连签。
- 交互按钮：开关锁、打开坐垫、寻车（App Intent）。
- 充电实时活动：锁屏/灵动岛显示 SOC、续航、本次功率/度数/费用、本月统计（iOS 16.2 起）。

## 已知问题

- **冷启动 3.85 秒首帧，其中 2.5 秒是白等**：接旧账发 `0x4303` 后系统从不回 `0x4304`。可再试「0.9 秒补发即放行」或「`0x4303` 发完直接 `0x4301`、收到 `0x4302` 或控制超时再回落」，能省 1.6–2.6 秒，尚未实车验证。
- **60 FPS 不是稳定档**：长期高负载无新数据，只建议插电短测。
- **锁屏零点击不可行**：仅「自动识别 + 通知 + 点一次」。
- **副屏 111 抢在主屏 110 之前**：开融合地图时仪表可能黑屏约 10 秒，不需要时关副屏可立即出画面。
- **副屏 HEVC 配置解析不完整**：日志出现「不支持的 HEVC 配置」后自动关 111 回退 110。
- **部分车机事件被拒**：夜间模式、showUI、按键事件可能返 400/408；`408/503` 自动补发一次，视频流不受影响。
- **偶发 VideoToolbox -12903**：进后台后编解码会话失效，靠关键帧 88–94 ms 恢复。
- **免费证书**：`com.apple.developer.networking.wifi-info` 可能不生效，SSID 读取回退为手动输入。
- **BMS 只读**：不支持改参数、校准、MOS 开关；部分板型未真机验证。
- **无签名 IPA**：iOS 升级、证书过期、固件变更都可能导致失效。

## 构建

- 环境：macOS + Xcode（CI 用 `macos-15-intel`）、XcodeGen、Go 1.25.x（仅编译红果核心）。
- CI：`.github/workflows/build-zeeno.yml` 手动触发 → clone `hongguo-tv` 打补丁 → 编 `Frameworks/HongguoCore.a` → `xcodegen generate` → `xcodebuild` Release（`CODE_SIGNING_ALLOWED=NO`）→ 打包 `ZEENO-v2-unsigned.ipa` 上传 artifact。

```bash
gh workflow run build-zeeno.yml --repo 85162262/ZEENO --ref main
```

本地构建：

```bash
xcodegen generate
xcodebuild -project JiheDrive.xcodeproj -scheme JiheDrive \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  ONLY_ACTIVE_ARCH=NO ARCHS=arm64 build
mkdir -p Payload out
cp -R build/Build/Products/Release-iphoneos/JiheDrive.app Payload/
zip -qry out/ZEENO-v2-unsigned.ipa Payload
```

`Frameworks/HongguoCore.a` 不入库，本地构建前必须自备，否则 `-force_load` 失败。

## 目录

```text
JiheDrive/
  App/                     JiheDriveApp / RootView / MainTabView / CarWithinTabView
  Features/
    Login/                 手机号 / Token 登录
    Vehicle/               车辆主页、3D、电池、胎压、充电中心、续航、壁纸、消息、设置
    Ride/                  骑行首页、轨迹回放
    Map/                   车辆位置与地图跳转
    Settings/              我的、账号、签到、外观、个性化
    Diagnostics/           固件合规、Key OTA、镜像调试、P2P
  ZYNPGMirror/             CarPlay 接收、极核推流、BMS、应用市场、红果、WorkBuddy、音频、按键
  ZYNPGMirrorCore/         iAP2 / MFiSAP / Pairing / RTSP / OPACK / 视频与音频协议
JiheDriveWidget/           桌面小组件与充电实时活动
HongguoCorePatch/          红果 Go 核心 iOS 导出补丁
project.yml                XcodeGen 工程定义
```

## 免责

本项目是非官方自用客户端，与极核/ZEEHO 官方无关。车辆控制、投屏、BMS 读取都可能因车型、固件、iOS 版本不同而失效；使用前确认车辆周围安全，不要在骑行中操作手机。账号、证书、Wi-Fi 密码与行驶数据只保存在本机，除极核云服务、高德天气/充电站、红果内容与 WorkBuddy AI 网关等必要请求外不上传。