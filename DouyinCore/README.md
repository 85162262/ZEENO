# DouyinCore (in-process Go resolver)

`DouyinCore` 是 ZEENO 的抖音进程内解析核心，编译为 iOS arm64 静态库 `Frameworks/DouyinCore.a` 链接进 App，不再依赖外部解析服务器。

## 导出 C 接口

```c
int32_t DouyinCoreStart(int32_t preferredPort, const char *dataDir);
void DouyinCoreStop(void);
```

- `DouyinCoreStart` 成功返回实际监听的端口（> 0），失败返回 `-1`。
- 仅监听 `127.0.0.1`。
- `preferredPort > 0` 时优先尝试该端口，不可用则回退 8000，再回退随机空闲端口。
- `dataDir` 非空时会创建目录，预留给核心数据。

Swift 侧由 `JiheDrive/ZYNPGMirror/DouyinCoreBridge.swift` 通过 `dlopen(nil)` + `dlsym` 解析这两个符号；未链接静态库时 App 仍可编译运行并回退外部 REST 地址。

## HTTP 路由（与 DouyinRestClient 对齐）

| 路由 | 参数 | 说明 |
| --- | --- | --- |
| `GET /api/v1/douyin/video` | `url`（分享链接/分享文案/aweme_id）或 `aweme_id` | 返回 `title`、`description`、`media.video.url`（mp4 直链）、`media.covers`、`media.access.referer` |
| `GET /api/v1/douyin/live` | `url`（live.douyin.com/v.douyin.com/分享文案）、`room_id` 或 `web_rid` | 返回 `title`、`is_live`、`cover`、`streams`（`format=hls` 的 m3u8 列表） |
| `GET /health` | — | 健康检查 |

`/api/v1/tasks/{task_id}` 路由保留：本地核心为同步解析，不会返回 202，因此客户端不会轮询；直接访问会返回 404 JSON。

## 实现

- `douyin/`：纯 Go 抖音分享页/RouterData/WAF PoW/a_bogus 解析（MIT，来自 `Miku0139oao/douyin-go`，见 `LICENSE-douyin-go`）。
- `core/live.go`：直播 `webcast/room/web/enter`（web_rid）与 `webcast/room/reflow/info`（room_id）解析，提取 `hls_pull_url_map`。
- `core/server.go`：本地 HTTP 服务与 v5 兼容 JSON envelope。
- `cmd/douyincore/main.go`：cgo `//export DouyinCoreStart` / `DouyinCoreStop`。

## 本地编译 / 测试

```bash
cd DouyinCore
go test ./...
go build ./cmd/douyincore   # 非 cgo 环境只验证 core 包；iOS 静态库用 scripts/build_douyin_core.sh
```

App 构建有两种链接方式：

1. **与 Hongguo 核心合并（当前 CI 使用）**：`HongguoCorePatch/douyin_ios_export.go` 和本模块一起编进同一个 `HongguoCore.a`，共用单个 Go runtime，同时导出 `HongguoCoreStart/Stop` 与 `DouyinCoreStart/Stop`，避免两个 Go c-archive 的 `__cgo_topofstack` / `crosscall2` 等重复符号；`project.yml` 只 `-force_load` 合并后的 `HongguoCore.a`。
2. **独立链接**：单独链接 `Frameworks/DouyinCore.a` 时，`OTHER_LDFLAGS` 需要 `-Wl,-force_load,$(SRCROOT)/Frameworks/DouyinCore.a -Wl,-u,_DouyinCoreStart -Wl,-u,_DouyinCoreStop`（不能再同时链接另一份 Go c-archive）。

iOS 静态库（macOS + Xcode）：

```bash
./scripts/build_douyin_core.sh DouyinCore
```

会生成独立的 `Frameworks/DouyinCore.a`、`DouyinCore.h` 和 `DouyinCore.xcframework`，供产物归档/独立集成；App 内实际符号由合并后的 `HongguoCore.a` 提供。