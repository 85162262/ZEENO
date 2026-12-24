# ZEENO 1.0.32（Build 40）加载提速版

## 红果短剧：预取下一集 + 秒播
- 新增下一集播放地址预取缓存（`seriesID|vid`，5 分钟有效），切集直接使用已缓存地址，免去切集时再等一次 `playInfo` 接口。
- 当前集起播成功后自动预取下一集地址并预热 `AVPlayerItem`；切集调用 `stop(keepPreload: true)` 保留预热项，复用已加载的播放项。
- 从头起播时跳过多余的 `seek(.zero)`，关闭 `automaticallyWaitsToMinimizeStalling` 长等待，有首帧即播；`preferredForwardBufferDuration` 调整为 2 秒，并保留续播精确定位。

## 抖音推荐流：打开即播 + 预载下一条
- 本机已保存登录态时，进入抖音页直接拉取推荐流，省掉进入前串行 `fetchSession` 的等待；若本机 Go 核心会话失效并返回 `.loginRequired`，自动用本机保存的 Cookie 重新注入并重试一次，仍失败才展示登录引导。
- 当前推荐视频开始播放后，自动预载后面 1～2 条推荐视频的 `AVPlayerItem`（保留 Referer 头），上下切换时直接复用，减少起播等待。
- 统一起播策略：关闭长起播等待、前向缓冲 2 秒，`stop(keepPreload: true)` 切换条目时保留预热缓存。

## 抖音登录：修复同步会话时崩溃
- `syncSession` 回调此前直接在非主线程更新 `DouyinAccountStore`、操作 UIKit 并调用 `dismiss`，可能触发主线程检查崩溃；现统一 `DispatchQueue.main.async` 回主线程后再更新登录资料、收起登录页并回调 `onFinished`。

## 版本
- 版本号 **1.0.32（Build 40）**；Widget 扩展同步为 **1.0.32（Build 40）**，打包流程保留 Widget plist 补键与断言校验。
- 包含 1.0.31 全部改动：融合地图全屏铺满、设置页抖音账号与推荐流登录入口修复。