# ZEENO 1.0.52

## 更新内容（2026-12-27）
- **修复消息中心只显示车辆消息，补齐官方四类消息**：
  - 按官方 ZEEHO 3.1.3 `SCMessageCenterVC` 的接口口径，消息中心改为同时拉取 `Message/list_v2` 的四个 `messageKind`：
    - 车辆消息：`messageKind=3`
    - 系统消息：`messageKind=1`
    - 互动消息：`messageKind=2`
    - 交易消息：`messageKind=4`
  - 顶部新增四个分类标签：车辆消息 / 系统消息 / 互动消息 / 交易消息，各分类独立维护列表、未读数与未读红点；带未读数的标签显示角标，四类总未读显示在标题副标题「N 条未读」。
  - 一键已读、一键清除（3 秒内二次确认）以及关闭消息面板时的自动已读，均作用于当前选中的分类，对应官方 `Message/read`、`Message/delete` 的 `messageKind` 参数。
  - 保留本地已读记录（按账号隔离，兼容旧 `jihe.message.local.read`），消息详情按分类展示正文、用户、位置、坐标与缩略图；空列表/失败/加载状态分别提示。
- 版本号 **1.0.52（Build 61）**；Widget 扩展同步为 **1.0.52（Build 61）**，打包阶段执行嵌套 plist 补键与断言校验。
- 发布后自动同步 AltStore 软件源。
