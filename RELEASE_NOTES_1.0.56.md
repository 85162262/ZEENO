# ZEENO v1.0.56 (Build 65) 更新说明与使用手册

> 基线版本：`ZEENO-1.0.55 (Build 64)`  
> 升级版本：`ZEENO-1.0.56 (Build 65)`  
> 入口路径：**我的 → 系统诊断 → 实用工具与优化 → 进阶扩展（v1.0.56 新增）**

---

## 一、本次新增的 5 大核心模块

### 1. 多源遥测融合与总线标定（`JiheDrive/Core/TelemetryFusionKit.swift`）
- **背景**：同时连接整车 OBD、BMS 保护板、外置电控、手机 GPS 和云端时，车速 / 电量 / 电压 / 电流 / 功率等指标容易“多个数打架”。
- **功能**：
  - 覆盖 9 个核心字段：`speed`、`soc`、`voltage`、`current`、`power`、`controllerTemp`、`motorTemp`、`batteryTemp`、`cellDelta`。
  - **选源优先级**：为每个字段单独指定主数据源（`整车 OBD` / `BMS 保护板` / `外置电控` / `手机 GPS` / `云端接口`），主源无效时按顺序自动回退。
  - **总线标定**：支持为每个字段配置缩放系数 `scale` 与零点偏移 `offset`，统一按 `calibrated = raw × scale + offset` 校正。
- **使用方法**：进入 **多源遥测融合与总线标定** → 点选任意字段 → 选定主数据源 →（可选）填入 `scale` 与 `offset` 点击「保存标定」。

### 2. 自动化规则引擎与 IMU 倾倒/冲击监测（`JiheDrive/Core/AutomationRuleEngine.swift`）
- **功能**：
  - 支持基于 `车速`、`电量`、`总压`、`功率`、`压差`、`电池温度`、`倾角`、`冲击加速度 (G)` 设置阈值规则（`>` / `>=` / `<` / `<=`）。
  - 支持 3 类动作：**系统通知**、**边缘爆闪提醒**（发通知 `.zeenoEdgeStrobeTrigger` 并联动仪表高对比通知气泡）、**Webhook POST 推送**（JSON payload）。
  - 内置 3 条默认规则（压差过高预警、低电量提醒、异常倾角提醒），并自带冷却防抖（`cooldownSeconds`）与最近 50 条触发日志。
  - 集成 **CoreMotion IMU 监测器**（`IMUTelemetryMonitor`），开启后以 0.25s 周期输出实时倾角与合成 G 值并直接投喂规则引擎。
- **使用方法**：进入 **自动化规则与 IMU 监测** → 打开「开启手机 IMU 倾倒/冲击监测」→ 按需开关或左滑删除规则，或点「新增规则」自定义阈值与 Webhook。

### 3. GitHub 加速代理与并发分片下载（`JiheDrive/Core/GitHubProxyManager.swift`）
- **功能**：
  - 内置代理镜像预设：**直连**、`ghfast.top`、`gh-proxy.com` 及**自定义前缀**。
  - 自动接入 `AppUpdateChecker.swift`，仅对 `github.com` 与 `raw.githubusercontent.com` 生效且防止重复拼接前缀。
  - 提供 `ConcurrentPackageDownloader`：自动 `HEAD` 探测 `Accept-Ranges: bytes`，支持 1～6 并发分片下载并合并；不支持 Range 时自动回退单流下载。
- **使用方法**：进入 **GitHub 代理与并发下载** → 选择合适节点（或填入自建代理前缀）→ 调整并发分片数（建议 `3`）。

### 4. 仪表通知气泡与分享链接直发导航（`DashboardNotificationBubble.swift` + `SharedDestinationResolver.swift`）
- **仪表通知气泡**：
  - 支持 **紧凑 / 标准 / 高对比警告** 三种样式、**顶部居中 / 底部居中** 位置以及 `2～12` 秒停留时间。
  - 提供 FIFO 队列管理与 `drawIfNeeded(in:canvasSize:)` CoreGraphics 绘制方法，可直接叠加在融合仪表 / 主题仪表画面上。
- **分享链接直发导航**：
  - 支持识别粘贴或剪贴板中的高德 / 百度 / 苹果地图链接（`dlat/dlon`、`lat/lng`、`location=lng,lat`、`ll=lat,lng`）以及纯文本坐标对 `lat,lng`。
  - 一键唤起高德导航（`iosamap://navi`），未安装高德时自动回退至 Apple 地图。
- **使用方法**：进入 **仪表通知气泡与直发导航** → 可点「发送一条测试气泡」预览配置；粘贴位置文本后点「从剪贴板识别」→「直发导航」。

### 5. 骑行导出 / 备注筛选与 App 内崩溃面板（`RideExportAndNotes.swift` + `CrashMonitorService.swift`）
- **骑行备注与 CSV 导出**：
  - 为每条骑行记录保存备注与分类标签（`通勤` / `跑山` / `夜骑` / `长途` / `测试`）。
  - 支持按标签筛选，并一键导出带 **UTF-8 BOM** 的 `.csv` 表格（Excel / Numbers 打开中文不乱码）。
- **App 内崩溃摘要面板**：
  - 自动扫描沙盒 `Documents`、`Caches`、`Application Support` 下最近 10 个 `.ips` / `.crash` 文件。
  - 解析显示版本、异常类型/信号、崩溃线程及栈顶前 6 帧，无需跳转系统设置查找日志。
- **使用方法**：进入 **骑行导出 / 备注与崩溃面板** → 添加/筛选备注并点「导出骑行记录汇总（CSV）」；下滑即可查看或重新扫描崩溃日志。

---

## 二、涉及文件清单

### 新增（8 个 Swift 文件）
- `JiheDrive/Core/TelemetryFusionKit.swift`
- `JiheDrive/Core/AutomationRuleEngine.swift`
- `JiheDrive/Core/GitHubProxyManager.swift`
- `JiheDrive/ZYNPGMirror/DashboardNotificationBubble.swift`
- `JiheDrive/Core/SharedDestinationResolver.swift`
- `JiheDrive/Core/RideExportAndNotes.swift`
- `JiheDrive/Features/Diagnostics/CrashMonitorService.swift`
- `JiheDrive/Features/Settings/EnhancedSubToolsViews.swift`

### 修改（3 个文件）
- `JiheDrive/Features/Settings/EnhancedToolsView.swift`（新增 5 个子页面 `NavigationLink` 入口）
- `JiheDrive/Core/AppUpdateChecker.swift`（请求 URL 接入 `GitHubProxyManager.shared.rewrittenURL(from:)`）
- `JiheDrive/Info.plist`（版本升至 `1.0.56`，Build 升至 `65`）

---

## 三、Xcode 编译与后续业务挂钩说明

1. **构建方式**：本次是在 Linux 沙盒完成的源码修改，所有 10 个新增/修改 Swift 文件已通过括号与定界符平衡检查（`remaining=0`），但未在 macOS/Xcode 实际编译。请回到 Mac 后重新运行 `xcodegen`（如项目使用 `project.yml`）并用 Xcode 编译真机测试。
2. **推荐的轻量挂钩点**（让后台实时数据自动流经新模块）：
   - 在遥测汇总处调用 `VehicleTelemetryMerger.mergeAll(sources:)`，并将关键数值传入 `AutomationRuleEngine.shared.evaluate(metrics:)`；
   - 在 `ZeehoUltraRenderer` / 融合仪表渲染尾声调用 `DashboardNotificationBubble.shared.drawIfNeeded(in: ctx, canvasSize: size)`；
   - 在 `FirmwareDownloadView` 中调用 `ConcurrentPackageDownloader().download(from:to:progress:)` 即可启用分片并发下载与代理加速。
   - 在主视图监听 `.zeenoEdgeStrobeTrigger` 即可实现屏幕边缘红色爆闪提示动画。
