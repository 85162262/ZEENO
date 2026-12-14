# ZEEWHO 0.0.16 Key OTA 逆向结论（2026-12-14）

样本：`ZEEWHO-0.0.16.ipa`（Flutter iOS，`Payload/Runner.app`）+ `ZEEWHO-0.0.16-android.apk`（同版本，中文文案在 `lib/arm64-v8a/libapp.so` 里是明文）。

Dart AOT 不能直接出 C 级伪代码，这里只记录**能从二进制里直接读到、可复核**的证据，以及据此推断的流程；推断部分明确标注。

## 1. 直接证据（字符串/符号）

| 证据 | 出处 | 说明 |
|---|---|---|
| `package:zeewho_app/ota/key_ota.dart`、`package:zeewho_app/ota/firmware.dart` | App.framework/App（iOS）/ libapp.so（Android） | OTA 源码文件路径，逻辑在 Dart 侧 |
| `KeyOTAProtocol`、`KeyOTAUpdateManager`、`_KeyOtaSocketSession`、`KeyOTAPhase`、`KeyOTAErrorKind` | 同上 | Key OTA 有独立协议、状态机、socket 会话 |
| `KeyOTAPackagePreparer`、`KeyOTAPackage`、`KeyOTAPackageKind`、`KeyOTAGeminiInfo`、`KeyOTAGeminiEntry`、`_geminiMagic` | 同上 | 推包前先「准备/解析」GEMINI 包 |
| `GEMINI_PACK.BIN`、`GEMINI` 魔数、`MD5SUM` 校验区 | 同上 | 包格式：GEMINI 包头 + 条目表 + MD5SUM 区 |
| `端口 10086`、`10086 已连通`、`连接 10086 超时`、`仪表已主动断开 10086 连接` | Android libapp.so 中文串 | 固件主通道是 TCP **10086** |
| `请先让仪表进入 Key OTA 并完成 P2P 组网` | 同上 | 连接前的前置条件 |
| `[0/4] 本地暂存包二次 SHA-256 复验通过`、`[4/4] 已发送 OTA；仪表开始 VerifyChecksum 与底层刷写`、`累计收到仪表 ACK` | 同上 | 四步流程 + 仪表 ACK |
| `排空等待超过 25 秒仍有持续回包，为防止误触发刷写已中止` | 同上 | 发 OTA 触发前先等 ACK 排空，超 25 秒中止 |
| `只落盘不刷写`、`传完后发送 OTA 触发刷写` | 同上 | 支持「只落盘」与「落盘后触发」两种模式 |
| `KeyOTA-`、`192.168.49.1` | iOS Dart 快照 | KeyOTA 专用热点前缀 + 仪表地址；常规 `ZEEHO-` 热点仍是 `192.168.0.1` |
| `FirmwareFileServer`、`/mmi_upgrade_files.txt`、`HTTP firmware server ready`、`audiofinished`、`cfmoto_audio.zip` | 同上 | HTTP 文件服务是**音频/MMI 资源**通道（仪表落盘后自动 `audiofinished`），不是固件主通道 |
| `不是含 GEMINI_PACK.BIN 的 ZIP`、`暂不支持 ZIP64 条目` | 同上 | 官方也接受「含 GEMINI_PACK.BIN 的 ZIP」，并明确拒绝 ZIP64 |
| `升级包 SHA-256 校验不一致`、`暂存升级包大小变化` | 同上 | 推前/推后各校验一次，防换包 |

## 2. 推断的完整流程

1. 仪表进入 Key OTA 模式并完成 P2P 组网，手机连上 `KeyOTA-xxxx` 热点（仪表 `192.168.49.1`）；常规 ZEEHO 热点则是 `192.168.0.1`。
2. App 连 `仪表:10086`（TCP），先做版本/握手查询。
3. 解析 `GEMINI_PACK.BIN`：检查 `GEMINI` 魔数、包头声明大小、内部条目数量、`MD5SUM` 校验区；ZIP 则先解出 `GEMINI_PACK.BIN`。
4. 分包推送（4 KB 分片），期间累计仪表 ACK；本地暂存包做 SHA-256 二次复验。
5. 分片发完后进入「排空等待」：等仪表把 ACK 排空（持续回包超过 25 秒则中止，防止误触发）。
6. 发 OTA 结束/触发命令，仪表执行 `VerifyChecksum` 与底层刷写；不想刷写时只落盘、不发触发。
7. 刷写结果以仪表屏幕/重启进度为准（仪表不回传刷写结果）。

## 3. 没能还原的部分

- 帧头与命令字的**具体字节**：Dart AOT 只有字符串池，没有可读的常量表；`KeyOTAProtocol` 的 cmd 枚举值未落成字符串。
- 因此 2.1.51 仍沿用 AE5I-OTA-Tool 从仪表 `libapis.so.1.0.0` 逆出来的帧格式：`00 00 | cmd(大端32) | length(大端32)`，命令 `0x10000001..0x10000007`（同属凌阳 Sunplus Gemini 平台、同为 10086）。
- 如后续抓到官方 App 与仪表的真实报文，只需替换 `OTAWire.Cmd` 的枚举值，UI/包解析/排空逻辑不用动。

## 4. 2.1.51 落地映射

| ZEEWHO 行为 | 2.1.51 实现 |
|---|---|
| 只认 `GEMINI` 魔数、防变砖 | `FirmwareAnalyzer` 增加 `GEMINI` 包头识别；旧 `Gemini_ISP_image` 仍兼容 |
| 含 `GEMINI_PACK.BIN` 的 ZIP | 新增 `MiniZip`（store/deflate、拒绝 ZIP64/加密），选 `.zip` 自动解出 BIN |
| 官方固件清单/云端下载 | 「本机固件库」+「从链接下载」，不依赖 ZEEHO 账号 |
| `KeyOTA-` / `192.168.49.1` | 地址栏加 `ZEEHO 192.168.0.1` / `KeyOTA 192.168.49.1` 两个预设 |
| `[0/4]`…`[4/4]`、ACK 排空、25 秒中止 | 引擎补 `draining` 阶段、分步日志、排空超时中止 |
| 连接超时提示 | 改为「连接 10086 超时；请先让仪表进入 Key OTA 并完成 P2P 组网」 |
| 只落盘不刷写 | 保留 `triggerFlash` 开关，关闭时不发 OTA_END |
