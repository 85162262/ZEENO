# ZEENO 1.0.51（Build 60）

发布日期：2026-12-27  
适用设备：极核 AE5i Pro 仪表（1024×600）  
系统要求：iPhone，iOS 16.0 起（桌面小组件 iOS 16.2 起）  
安装包：`ZEENO-1.0.51-unsigned.ipa`（未签名，支持 TrollStore / AltStore Classic / SideStore / Sideloadly）

> 本版把「车辆设置」和「消息中心」整体换成几何面板（zeeho-dashboard-next）的实现：设置分组、读取/写入接口、回读确认，以及消息列表、未读口径、一键已读/清除和详情页全部对齐。

---

## 一、本版更新内容

### 1. 车辆设置（几何面板完整移植）

- **动态分组**：进入时并发读取 `vehicleSet/items?homepageInvoke=1&vinNo=`、`vehicleSet/vehicleSetInfo/{vin}`、`vehicleHomePageV2/{vin}`、`batteryInfo/{vin}`，按车型能力生成「解锁与钥匙 / 骑行偏好 / 辅助驾驶 / 安防设置 / 便捷骑行 / 仪表设置 / 音效 / 灯效设置 / 电池与充电 / 智能外设 / 自定义按键 / 记录仪设置」。
- **写入指令**：
  - 通用设置走 `PUT /v1.0/app/cfmotoserverapp/vehicleSet/propertyOne/one`（复刻几何面板 commond 映射：车速/骑行模式、感应解锁、自动关机、坐垫感应、雷达 BSD/RCW、动能回收、定速、氮气加速、自定义按键、灯色/灯效等）。
  - 骑行限速走 `PUT /vehicleSet/rideSpeed`（JSON `{rideModel, speed}`）；音量走 `PUT /vehicleSet/soundSize`；低电规则走 `PUT /vehicleSet/lowPowerRule/one`；手机低电提醒走 `POST /vehicleSet/lowPowerPhoneReminder`；投屏/播放走对应 `motoPlay` 字段。
  - 写入后提示「指令已接受，刷新中…」，等待约 1.2 秒重新读取 `vehicleSetInfo` 并按 `verifyKeys` 回读确认，附带连带变化提示。
- **本地页面全部保留**：音效设置进入原有「车机音效」；车机投屏 / CarPlay 关闭设置页后切到投屏 Tab；车机壁纸、仪表固件、电池规格、胎压警戒区间、车辆分享（新增/取消分享、定位/骑行记录开关）均直连对应页面或接口。
- 自定义按键：AE5i 走 `CUSTOM_KEY_SET` 下拉；AE7 显示左右键 / 组合键与按键模式提示。

### 2. 消息中心（几何面板消息页）

- **数据口径**：`GET /v1.0/mine/cfmotoservermine/app/Message/list_v2?messageKind=3&page=1&pageSize=20&userId=`，未读数取 `data.noRead`，单条 `unread=="0"` 为未读；本地已读使用 `zeeho.msgread.v1.<uid>`，兼容迁移旧版已读记录，最多保留最近 500 条。
- **页面**：标题「消息」，副标题按「正在读取消息… / 消息取不到 / N 条未读 · 列表暂未取到 / N 条未读 / 最近 N 条」切换；顶部「一键已读」「一键清除」两个按钮。
- **一键已读**：`GET /v1.0/mine/cfmotoservermine/app/Message/read?messageKind=3`，成功提示「已全部标为已读」，失败提示具体原因。
- **一键清除**：第一次点击进入待确认并提示「再点一次清除全部消息」，3 秒内再次点击才调用 `GET /v1.0/mine/cfmotoservermine/app/Message/delete?messageKind=3`，成功后清空本地已读与列表。
- **详情页**：展示消息标题、时间、正文、位置、坐标与缩略图；点击消息先本地记已读；关闭消息面板自动调用一键已读（与几何面板一致）。
- 保留后台本地通知与未读角标。几何面板消息页的「评论回复」段依赖音效市场评论数据，ZEENO 暂无该数据源，本版只展示车辆消息。

## 二、使用方法

1. 覆盖安装 1.0.51 后打开「车辆设置」，右上角刷新可重新读取能力表与当前车机值。
2. 开关类直接切换；选项类点击后选择档位；写入后等待约 1–2 秒回读确认。
3. 消息入口保持原位置；进入消息页后右上角按钮分别是一键已读与一键清除（清除需点两次）。

## 三、版本与打包校验

- 主应用：`1.0.51（Build 60）`
- Widget 扩展：`1.0.51（Build 60）`，打包阶段执行嵌套 plist 补键与断言校验。
- 安装包内已确认包含 `vehicle_settings_model.json` 与 `coui_audio_market.json`。
- 发布后自动同步 AltStore 软件源，源内版本更新为 `1.0.51 / 60`。
