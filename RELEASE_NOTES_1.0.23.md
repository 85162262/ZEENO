# ZEENO 1.0.23 (Build 30)

## 更新内容
- **CarPlay 顶部悬浮条优化**（`ZeehoUltraRenderer.swift`）：
  - 左上角「续航」改为优先读取手机端 BMS 真实续航预估（`RangeEstimateStore.shared.estimate.remainingRangeKm`），次选本地历史样本 × OBD 实时电量，均无数据时兜底原车/OBD 默认续航。
  - 右上角「气温 / 电池 / 控温 / 电机」数值字号由 `17pt` 放大至 `20pt`（与「续航」一致），并微调右半区列宽与分隔线，避免 `-0.5℃` 等数值与标签或分隔线重叠。
- **双主题 1:1 原版直绘**（新增 `ZeehoThemeNativeRenderers.swift`）：
  - `09-cockpit-超跑座舱`：还原拉丝铬金属表圈、左上 3D 功率圆表、红区渐变扇面与发光红针速度主表、对称数据栈及真实续航接入。
  - `31-sixstars-六星通缉 SIX STARS`：使用内置 `sixstars_coast_* / sixstars_midnight_*` 双场景原画无缝拼接（19:00–06:00 自动切换夜景），还原六星通缉星标、斜切紫黑座舱、`本次最高车速`、电量/功率格条及真实续航接入。
