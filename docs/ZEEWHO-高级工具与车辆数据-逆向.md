# ZEEWHO 0.0.16 高级工具与车辆数据逆向（2.1.52 移植依据）

样本：
- iOS `ZEEWHO-0.0.16.ipa`，`Payload/Runner.app/Frameworks/App.framework/App`（15,060,688 B）
- Android `ZEEWHO-0.0.16-android.apk`，`lib/arm64-v8a/libapp.so`（14,156,680 B）

方法：Dart AOT 字符串池不按页聚集，先 UTF-16LE 双对齐提取，再用 jieba 常用字过滤随机 CJK 噪声，最后按关键词窗口人工复核。

## 1. 固件备份检测

原文：
- `AE5 使用 Raw NAND + UBI。检测到端口仅代表存在候选入口；必须进一步确认认证和 root 权限，才会开放真实 Dump。`
- `发现 Telnet 入口，但仍需有效账号及 root 权限后才能读取 NAND。`
- `发现无线 ADB，但仍需验证授权与 root 权限后才能读取 NAND。`
- `未发现无线 shell；现有 App 协议不能读取 Raw NAND/UBI，暂不可直接备份。`

结论：原版**不做 NAND Dump**，只探测候选入口并给权限判定。2.1.52 按此实现：
- 探测 `23 Telnet`、`5555 ADB`、`10086 Key OTA`、`8080 HTTP`、`80 HTTP`
- 结论只由 23/5555 决定；其余端口不参与“可备份”判断
- 保留原厂 ADB 路径：USB 调试口 → `adb shell` → `cf_emctl restart cf_upgrade`

## 2. 镜像通道调试

相关符号：`ECPMirrorControl.parse`、`ECPRoundScreenMirrorPosition.parse`、`R2AMirrorStart.parse`、`_MirrorControlDebugPage`、`iOS mirrorControl observed control=`。
常量：
- `镜像控制 0x00020590`，JSON `{"control":1/0}`
- `0x00020430 payload`（圆屏镜像位置）
- 启动 identifier `6`，停止 `UInt32.max`

2.1.52 实现：
- `ZeehoConnection` 的反向控制通道建立后，向 `MirrorDebugHub` 注册发送闭包
- `control(_:)` 循环入口记录全部 RX；`mirrorControl` 与手动发送记录 TX
- 页面可看最近 40 帧（命令字、负载 JSON/HEX、时间、字节数）
- 可发 `0x20590 {"control":1}` / `{"control":0}`，也可手输任意命令与 HEX 负载

## 3. P2P 固件升级

原文：
- `P2P 固件升级`、`P2P 直连已宣告，等待车机回连`、`请确认已连接车机热点或 P2P`
- `FirmwareFileServer`、`/mmi_upgrade_files.txt`、`<!DOCTYPE html>…<h1>Firmware Package</h1><ul>`
- `HTTP firmware server ready`、`文件服务器已启动:`、`启动文件服务器失败:`
- `openFTPResult`、`sendOpenFTPResult`、`已通知车机文件服务就绪 (openFTPResult)`、`P2C openFTPResult isOk=`
- `C2P setFtpBandwidth ACK 0x10691 sent`
- 后门页四功能：`p2pUpdate / exportLog / resetFactory / wifiInf`
- 仪表侧：`cf_emctl restart cf_upgrade`

2.1.52 实现：
- 本机 `NWListener` HTTP 服务，默认 `8080`
- `GET /` → `Firmware Package` 列表页
- `GET /mmi_upgrade_files.txt` → `文件名\n`
- `GET /文件名` → 固件本体，1 MiB 分块流式发送
- 请求日志、复制清单地址、浏览器自检、端口可改
- `openFTPResult` 发送按钮：负载 `{"isOk":true}`，命令码可填

未确认项（不伪造）：
- `openFTPResult` 的数值命令码：Dart AOT 只保留 `0x10690/0x10691` 这一组 FTP 簇命令，默认填 `0x10690`，抓到真实帧后可直接改
- 原版文件服务器端口未出现在字符串中，默认 `8080` 可改

## 4. 车辆数据三 tab

原文：
- 标题 `车辆数据`，右上 `数据源`
- tab `OBD模块 / 控制器 / 保护板`
- `整车透传 · 正在建立只读通道`
- `正在建立只读电控通道`、`正在建立只读保护板通道`
- `正在连接 CD07443E`、`1 / 3`、`蓝牙链路 / 发现服务 / 校验数据`
- `设备响应较慢，正在继续等待（若旧版 App 或其他手机正连着模块，请先断开）`
- `取消连接`、`连接日志`
- `暂无连接日志，发起扫描或连接后将自动记录`

2.1.52 实现：
- 大设备名 + 只读通道副标 + 环形设备图 + 右上功能徽标
- 三阶段进度卡：`1/3` 蓝牙链路、`2/3` 发现服务、`3/3` 校验数据
- 连接超过 8 秒显示原厂橙色提示
- 红色 `取消连接` 仅断开链路、保留绑定
- `连接日志` 进入统一协议日志页
- `数据源` sheet：OBD 蓝牙 / 控制器 / 保护板三条来源与状态，重扫、重连、断开、恢复默认
