# ZEENO

**ZEENO** 是给极核（ZEEHO）AE5i Pro 做的自用 iOS 客户端：把 iPhone 变成 CarPlay 车机，画面经 Wi‑Fi 推到极核仪表（1024×600），同时把车辆数据、电池 BMS、外接控制器、应用市场与固件工具整合到一个 App 里。

> 非官方客户端，与极核 / ZEEHO 官方无关，仅供个人自用。

## 最新版本

| 项目 | 内容 |
|---|---|
| 版本 | **1.0.54（Build 63）** |
| 安装包 | [Releases · v1.0.54](https://github.com/85162262/ZEENO/releases/tag/v1.0.54) → `ZEENO-1.0.54-unsigned.ipa` |
| 大小 / SHA‑256 | 29,398,175 B / `f145230fd8f02a0b683926e49d97d65ab57c620e002a6ec9e673c8fab5005a62` |
| 系统要求 | iOS 16.0 起（小组件 16.2 起），仅 iPhone，arm64 |
| Bundle ID | `local.zynpj.jihe` / 小组件 `local.zynpj.jihe.widget` |
| 安装方式 | 无签名 IPA，支持 TrollStore / AltStore Classic / SideStore / Sideloadly |

AltStore 软件源（发布 Release 后自动更新）：

```text
https://raw.githubusercontent.com/85162262/ZEENO/main/altstore-source.json
```

> 从旧版 2.1.x 覆盖安装时版本号会下降，AltStore 会判降级拒绝直装：请先卸载旧版，或在 TrollStore 里直接 Install IPA 覆盖。

## 功能介绍

### CarPlay 投屏与仪表显示

- 手机端建立 Wi‑Fi 配件端点，通过 MFi / iAP2 与 iPhone 建立 CarPlay 配件会话，不依赖额外车机硬件。
- 原生 RTSP + 极核推流协议输出 **1024×600 H.264**，支持 30 / 25 / 20 FPS，60 FPS 为实验档。
- 极核侧对接 `10922` 会话控制、`10711` 媒体控制、`10710` 媒体数据与 `10930` 探针，支持断线自动重连与会话恢复台账。
- **融合地图仪表**：左右为极核实车数据卡片，中间为 CarPlay / 地图圆角视窗，触摸坐标按视窗等比换算。
- **全屏数字仪表**：电量、电气、驱动、电机、扭矩、转速、温度、SOH、总里程等全屏显示。
- **CarPlay + 悬浮 HUD**：实时车速、功率、电压、电量、续航、挡位、转向与灯光状态，可切换顶部全宽状态条。
- 手机端实时预览车机画面，点按画面等于触摸车机；支持横屏全屏与自动方向切换。
- 自动唤醒与自动投屏：BLE 后台唤醒、经典蓝牙路由唤醒、快捷指令 / URL Scheme。

### 仪表主题与个性化

- 全屏数字仪表内置 **32 套主题**：极核经典 + 31 套 NinebotDash 风格主题（官方 16 套 + 社区 15 套），主题选择器横向切换即时生效。
- 内置极夜青、烈焰橙、赛道绿、紫电蓝、极简白 5 套主题配色。
- 支持相册自定义仪表壁纸、遮罩强度与主题同步；全屏数字仪表固定纯深色底色，显示环境气温、控制器温度、电机温度、电芯温度与压差 ΔV。
- 全屏仪表接入前后胎压读数与异常告警：低于 1.8 bar / 高于 3.2 bar 或传感器告警时高亮提示。

### 车辆与电池

- 手机号验证码 / Token 登录，3D 车模主视觉，车辆状态卡、车控（寻车、坐垫、开关锁）。
- 充电中心：本月次数 / 度数 / 费用、实时功率累计、电价设置、充满提醒（Bark 推送）与附近充电站。
- 电池与胎压详情、电池健康度综合评分、真实续航预估、位置地图与多坐标系跳转。
- 极核设置、消息收件箱、每日签到、任务、车辆管理与多车切换。
- 骑行统计、行程列表与 2D / 3D 轨迹回放。

### 电池 BMS 与外接控制器

- BMS 只读接入：蚂蚁 ANT、彦阳 YYBMS、极空 JK、蓝宝、陆行、嘉佰达 JBD，支持单体电压、温度、压差、SOC、保护 / 告警与自动回连。
- 外接控制器独立蓝牙遥测：远驱、凌博、速牛、SPD（好盈）、AUSI、APT、雁鑫、蓝石（BlueStone / BST）。
- 车辆数据三通道并行：OBD 模块、外接控制器、保护板互不抢占。
- 蓝石专用协议：握手 / 实时查询帧、CRC‑32 与物理量范围校验。

### 应用市场

- 抖音播放：推荐流、搜索播放队列、手机搜索内容并投到仪表（三列封面网格、分页 20 条、结果缓存、验证网页直接点视频投送）。
- 红果短剧：推荐、排行榜、剧场 / 上新日历、历史、收藏、预约、选集、续播、扫码登录。
- WorkBuddy：网页登录、语音或键盘输入、AI 问答与车控指令。
- 小游戏：贪吃蛇、2048、俄罗斯方块。
- 天气空气：实时天气、AQI 与三天预报。
- 按键操作：把件（旋钮 / 按键）映射与快捷菜单，仪表应用一键切换。

### 系统诊断与 OTA

- 固件备份检测：Telnet / 无线 ADB 入口识别与风险说明。
- **OTA升级**：位于「我的」页「系统诊断」下方；支持本机固件库、文件 / 文件夹选择、直链下载，`GEMINI_PACK.BIN` 解析与 AE5 出包 8 条硬门禁（包类型、长度、魔数、MD5SUM、分区索引、脚本 CRC、镜像表、spapp 超级块与软链接）。
- **固件下载**：内置 AE5i 仪表固件 V299 po25 FULL FIX（按键穿透、解除25、全屏投屏 60 fps、罚站优化），显示大小 / MD5 / SHA‑256 / GitHub 链接，下载后校验并写入本机固件库，可直接跳转 OTA升级。
- OTA 整车安全预检：OBD 蓝牙、实时档位（P 档 / 静止）、动力电池电量（≥30%）。
- AE5 / AE4 进入 OTA Update 的长按指引与倒计时，升级包落盘后独立触发并二次确认。
- 高级工具：固件备份检测、镜像通道调试、P2P 固件升级、文件服务器与局域网投屏模拟器。
- 运行日志、应用市场日志与 CarPlay 诊断报告导出。

### 小组件、更新与构建

- 桌面小组件：SOC、续航、今日里程 / 时长、充电 / 坐垫状态、胎压、积分与连签。
- 交互按钮：开关锁、打开坐垫、寻车（App Intent）。
- 充电实时活动：锁屏 / 灵动岛显示 SOC、续航、本次功率 / 度数 / 费用与本月统计。
- 软件更新：多通道回退（jsDelivr / Fastly / raw.githubusercontent / GitHub API），自动检查更新与 AltStore 源推送。
- `altstore-source.json` 自动跟随 Release，内含最新版本与历史版本下载入口。

## 更新介绍

### 1.0.54（最新）

- 车机顶栏功率优先显示外接控制器实时功率（控制器已连接且数据新鲜时）；未连接或过期自动回退车辆总线功率。
- 完整更新说明见 [`RELEASE_NOTES_1.0.54.md`](RELEASE_NOTES_1.0.54.md)。

### 1.0.53

- 复刻几何面板小组件 / 实时活动：重新启用小/中/大桌面小组件（19 项可配置统计、主题、车名/更新时间、车控与刷新按钮）；锁屏 / 灵动岛实时活动升级为车况 + 充电双模式，支持自定义统计与紧凑态左右指标；「我的 → 外观 → 系统展示」新增配置页。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.53.md`](RELEASE_NOTES_1.0.53.md)。

### 1.0.52

- 消息中心补齐官方四类消息：车辆消息 / 系统消息 / 互动消息 / 交易消息四个分类标签，分别拉取 `Message/list_v2` 的 `messageKind=3/1/2/4`，各自显示未读角标与列表；一键已读、一键清除、关闭自动已读按当前分类调用 `Message/read`、`Message/delete`；详情按分类展示正文、用户、位置、坐标与缩略图。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.52.md`](RELEASE_NOTES_1.0.52.md)。

### 1.0.51

- 车辆设置整体替换为几何面板版本：按车型能力动态生成分组，复刻 `propertyOne` / `rideSpeed` / `soundSize` / `lowPowerRule` / `motoPlay` / `lowPowerPhoneReminder` 写入与回读确认，并保留车机音效、投屏/CarPlay、壁纸、固件、电池规格、胎压区间与车辆分享。
- 消息中心整体替换为几何面板版本：`messageKind=3` 列表与 `noRead` 未读口径、本地已读 `zeeho.msgread.v1`、标题「消息」、一键已读、一键清除（两次确认）、正文/位置/坐标/缩略图详情，关闭面板自动已读。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.51.md`](RELEASE_NOTES_1.0.51.md)。

### 1.0.50

- 车辆设置 → 音效新增「音效设置」入口：完整复刻车机音效页，包含音效市场（28 条内置目录，分类 / 搜索 / 分页 / 试听 / 用作音效）、试验性音效应用、上传本地音频（选择文件 / 裁剪最长 60 秒 / 改名 / Shine MP3 编码）、当前音效（开机 / 关机 / 报警 / Hello 四个槽位）与我的音效（试听 / 删除）。
- 按参考仓库校准云端上传、删除、槽位绑定与回读接口；BLE 按 B555 / B356 / B357 新协议（200B 分包 / 90ms 间隔 / sum8 + CF / 0x93 ACK）下发，仪表确认后再同步云端。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.50.md`](RELEASE_NOTES_1.0.50.md)。

### 1.0.49

- 修复 OTA 端口探测与壁纸 :10950 检测在仪表热点下报「等待：未能完成该操作。网络已关闭」：移除本地 `NWConnection` 的 `requiredInterfaceType = .wifi` 强制绑定，改为 `prohibitExpensivePaths = true`，裸连 10086 / 10950 恢复正常。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.49.md`](RELEASE_NOTES_1.0.49.md)。

### 1.0.48

- 修复投屏页底部卡片和快捷按钮被截断、页面拖不下去、点不到：滚动内容上下改用等式约束撑开滚动范围，版本页脚并入滚动内容底部，滚动区铺到屏幕底部并预留悬浮 TabBar 高度，三张状态卡和扫码/热点/按键/市场快捷按钮都能完整滚出并点击。
- 投屏页顶部「主题」按钮左侧新增「抖音」搜索快捷入口，一键进入「搜索抖音内容」并投到仪表。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.48.md`](RELEASE_NOTES_1.0.48.md)。

### 1.0.47

- 修复抖音搜索结果投送到仪表后画面正常但没有音频：抖音/红果 `AVPlayer` 起播前主动把 `AVAudioSession` 切到 `.playback` + `.mixWithOthers`，静音键打开也能出声；首页循环视频不再把播放会话降级成 `.ambient`；抖音日志新增「播放音频会话」记录当前路由。
- 修复搜索队列部分视频「无法打开 / 你没有访问所请求的资源的许可」：搜索条目起播前先走详情接口刷新直链，失败再回退缓存；抖音核心新增本机媒体代理，带浏览器 UA、Referer 取流并透传 Range。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.47.md`](RELEASE_NOTES_1.0.47.md)。

### 1.0.46

- 新增手机搜索抖音内容并投到仪表：三列封面网格、每页 20 条、关键词结果缓存、手动加载更多、验证入口；验证网页里直接点视频卡片即可投到仪表播放。
- 「Key OTA 推包」改名为「OTA升级」并移到「我的」页「系统诊断」下方；新增「固件下载」入口。
- 固件下载上架 **AE5i 仪表固件 V299 po25 FULL FIX**：按键穿透、解除25、全屏投屏 60 fps、罚站优化；下载后校验 SHA‑256 并写入本机固件库。
- 完整更新说明与使用方法见 [`RELEASE_NOTES_1.0.46.md`](RELEASE_NOTES_1.0.46.md)。

- 全屏数字仪表新增 **32 套主题**：极核经典 + 31 套 NinebotDash 风格主题（官方 16 套 + 社区 15 套），支持横向主题选择器即时切换。
- 新增主题立绘与贴图资源：蓝色大肥鱼、哈吉喵、傲娇大小姐、流萤 · 萨姆、自由高达 · X10A、六星通缉 SIX STARS 等。
- 全屏仪表接入胎压监测：经典仪表顶部新增前 / 后胎压，主题仪表新增胎压条与告警角标；胎压低于 1.8 bar、高于 3.2 bar 或传感器告警时高亮提示。
- 曲速穿梭与极光弦澜在行驶 / 动画状态下按 10Hz 刷新仪表缓存。

### 近期更新

| 版本 | 更新重点 |
|---|---|
| 1.0.14 | 全屏仪表新增环境气温；修复无效 SOH / 电芯温度 0 显示 |
| 1.0.13 | 车辆数据扩展：转把电压、能量回收、自动驻车、陡坡缓降、13 串单体电压、三相电压 / 电流、后雷达 / BSD / 坐垫 / 保养状态 |
| 1.0.12 | 全屏仪表新增控制器温度与电机温度上下叠放显示，按温度阈值变色 |
| 1.0.11 | 顶部全宽直角状态信息条，CarPlay 画面等比缩放至下方区域，新增电机温度 |
| 1.0.10 | 蓝石协议改为 `0xE0` 通道 2/3 均接收，精简协议支持字段；修复任务发帖自动删除 |
| 1.0.9 | 控制器连接日志新增「一键复制全部日志」 |
| 1.0.8 | 蓝石独立协议驱动（握手帧、实时查询帧、CRC‑32 校验） |
| 1.0.7 | 自定义仪表壁纸与 5 套主题；OTA 安全预检 / 独立触发 / 独占静默 |
| 1.0.6 | 支持蓝石 / BlueStone 控制器，连接超时延长至 25 秒 |
| 1.0.5 | 外接控制器独立蓝牙遥测；车辆数据 OBD / 控制器 / 保护板三通道并行 |
| 1.0.4 | 融合地图三栏布局与触摸坐标映射；应用市场新增全屏数字仪表入口 |
| 1.0.3 | 用电统计口径修正：今日只统计当天采样区间，跨天下降只计本月 |
| 1.0.2 | 电池健康状态结合 BMS 保护板综合评估；修复今日 / 本月用电 0.0 度 |
| 1.0.1 | 多通道更新检查、Key OTA 直传优化、投屏页横屏全屏 |

完整更新记录见 [`CHANGELOG.md`](CHANGELOG.md)。

## 安装与首次使用

1. 安装 IPA 并授予本地网络、蓝牙、定位、麦克风与相册权限。
2. 登录极核账号并选择车辆。
3. 手机连入极核仪表热点（`ZEEHO-...`），在「投屏 CarPlay → 设置 → Wi‑Fi 与网络」绑定 SSID / 密码，或扫仪表二维码。
4. 确认 MFi 证书已载入（内置证书启动时自动导入）。
5. 在「车机蓝牙自动唤醒」中绑定车机经典蓝牙或 BLE；也可直接打开 App，已在极核网段会自动开始。
6. BMS：`设置 → 电池与 BMS` 开启读取、扫描并选择板型。

## 构建

- 环境：macOS + Xcode、XcodeGen、Go 1.25.x（仅编译红果核心）。
- CI：GitHub Actions `build-zeeno.yml` 手动触发 → 编译 `HongguoCore.a` → `xcodegen generate` → `xcodebuild` Release → 打包 `ZEENO-v2-unsigned.ipa`。
- 发布：`release-zeeno.yml` 下载构建产物并创建 Release，`update-altstore-source.yml` 自动重建 `altstore-source.json`。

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

`Frameworks/HongguoCore.a` 不入库，本地构建前需要先编译红果 Go 核心。

## 目录

```text
JiheDrive/
  App/                     App 入口 / RootView / MainTabView
  Features/                登录、车辆、骑行、地图、设置、系统诊断
  ZYNPGMirror/             CarPlay 接收、极核推流、BMS、应用市场、音频、按键
  ZYNPGMirrorCore/         iAP2 / MFiSAP / Pairing / RTSP / OPACK / 音视频协议
JiheDriveWidget/           桌面小组件与充电实时活动
HongguoCorePatch/          红果 Go 核心 iOS 导出补丁
branding/                  品牌资源与图标源文件
docs/                      ZEEWHO 协议逆向资料
scripts/                   AltStore 软件源生成脚本
source/                    软件源图标与横幅
project.yml                XcodeGen 工程定义
CHANGELOG.md               1.0.x 更新日志
```

## 免责声明

本项目是非官方自用客户端，与极核 / ZEEHO 官方无关。车辆控制、投屏、BMS 读取与 OTA 功能可能因车型、固件、iOS 版本不同而失效；使用前确认车辆周围安全，不要在骑行中操作手机。账号、证书、Wi‑Fi 密码与行驶数据仅保存在本机，除极核云服务、高德天气 / 充电站、红果内容与 WorkBuddy AI 网关等必要请求外不上传。