# ZEENO 1.0.23 修复版 (Build 31)

## 更新内容
- **CarPlay 顶部悬浮条优化**（`ZeehoUltraRenderer.swift`）：
  - 左上角「续航」改为优先读取手机端 BMS 真实续航预估（`RangeEstimateStore.shared.estimate.remainingRangeKm`），次选本地历史样本 × OBD 实时电量，均无数据时兜底原车/OBD 默认续航。
  - 右上角「气温 / 电池 / 控温 / 电机」数值字号由 `17pt` 放大至 `20pt`（与「续航」一致），并微调右半区列宽与分隔线，避免 `-0.5℃` 等数值与标签或分隔线重叠。
- **双主题 1:1 原版直绘**（新增 `ZeehoThemeNativeRenderers.swift`）：
  - `09-cockpit-超跑座舱`：还原拉丝铬金属表圈、左上 3D 功率圆表、红区渐变扇面与发光红针速度主表、对称数据栈及真实续航接入。
  - `31-sixstars-六星通缉 SIX STARS`：使用内置 `sixstars_coast_* / sixstars_midnight_*` 双场景原画无缝拼接（19:00–06:00 自动切换夜景），还原六星通缉星标、斜切紫黑座舱、`本次最高车速`、电量/功率格条及真实续航接入。

## 补充修复（日志定位）
- **修复后台投屏模式下「全屏数字仪表」切换无效**：`CarPlayBackgroundEngine` 新增 `setUltraDisplayMode` / `switchUltraMode` 并同步 `onUltraDisplayModeToggled`，`ReceiverViewController` 的应用市场入口与模式切换控件不再只改空闲的前台 `receiver`，解决日志中“已切换为全屏数字仪表”后仍回落为 `CarPlay + 悬浮条` 以及“触摸未发送：CarPlay 会话尚未建立”的问题。
- **修复拧油门实时功率停在 `0.0 kW`**：`ZeehoVehicleState.toTelemetry(at:)` 当 `0x59` 控制器母线功率 `< 5 W` 且 `0x49` BMS 存在新鲜非零电流（`> 0.2 A`）时，不再用 `0.0 W` 遮挡，自动回落使用 BMS 实时电流 × 电压计算功率。
