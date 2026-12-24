# ZEENO 1.0.27（Build 35）融合地图 + 抖音进程内解析版

## 更新内容
- **融合地图流来源识别**：`ZeehoUltraRenderer` 渲染入口增加 `isAltMapStream` 参数，`ZeehoOutput` 在收到副屏 111 的纯苹果地图流时传入 `altImage != nil`。
- **副屏地图直接整帧铺满**：来自副屏 111 的纯地图流不再裁剪，直接等比铺满中间 500×460 圆角视窗。
- **主屏回退自动裁出地图卡片**：回退到主屏 110（CarPlay 首页分屏：左侧 Dock + 左半实时地图 + 右半音乐/推荐卡）时，按 10%/3% 起始、47%/94% 宽高裁剪左半实时地图区域后等比放大铺满，只保留实时地图，并将插值质量提升到高。
- **新增抖音播放（纯 Go 进程内解析核心）**：应用市场新增「抖音播放」入口；抖音解析服务以 Go 编写并编译为 `Frameworks/DouyinCore.a`（同时输出 `.h` 与 `.xcframework`），启动时在 `127.0.0.1` 拉起本机 HTTP 服务，完全不依赖外部服务器或 API Key；为避免与 Hongguo Go 核心各自携带一份 Go runtime 导致 26 个重复符号，App 构建时把 `DouyinCore` 合并进同一个 `HongguoCore.a`（单一 Go runtime，同时导出 `HongguoCoreStart/Stop` 与 `DouyinCoreStart/Stop`），独立 `DouyinCore.a` 仍作为产物上传。`DouyinCoreBridge` 通过 `dlopen/dlsym` 解析 `DouyinCoreStart/Stop`，带 TCP 探测、失败重启与 15 秒看门狗自愈，未链接核心时仍可回退外部 REST 地址。支持视频（mp4）与直播（HLS m3u8）同步解析，原生 AVPlayer 投屏并由仪表按键 ↑↓/SET/BACK 控制。
- **内置抖音解析能力**：`DouyinRestClient` 优先请求进程内核心，支持分享文案链接/aweme_id/直播间 URL 与 room_id，自动补全视频 Referer 与直播 Referer；兼容 `/api/v1/douyin/video`、`/api/v1/douyin/live`、`/api/v1/tasks/{task_id}` 路由。
- **修复抖音播放与解析细节**：修复异步任务完成响应中嵌套 `data` 解包问题；播放页接入 30fps 取帧重绘循环，补齐 `AppScreenHost` 触控分支。
- 包含 1.0.26 的 31 套主题原生直绘、主题预览缩略图路径修复，以及 1.0.25 的预览帧源路由与锁屏断网回连修复。
- 版本号 **1.0.27（Build 35）**；Widget 扩展同步为 **1.0.27（Build 35）**。
