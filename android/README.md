# ZEENO 安卓版（CarLife → 极核 AE5i 仪表）

安卓版 ZEENO：用系统录屏采集手机上的百度 CarLife（`com.baidu.carlife`）画面，按比例缩放成 1024×600，H.264 编码后通过极核 Android PXC 投屏协议推到 AE5i 仪表。

## 功能

- 采集整个手机屏幕（打开 CarLife 即可），GL 等比缩放 + 黑边，不拉伸。
- H.264 Baseline，1024×600，15–30 FPS，1–4 Mbps（跟随仪表媒体配置）。
- 极核 Android 协议：10930 探针、10922 控制（RSA1024 身份 / 序列号校验）、10921 媒体（配置/启动/心跳）、10920 帧通道（0x72 拉帧 → 长度前缀 Annex-B）。
- 前台服务保持投屏，通知栏常驻；支持 20 秒等待仪表回连超时提示、录屏权限结束自动停止。
- 一键打开 CarLife、打开 Wi-Fi 设置、显示本机 Wi-Fi IP 与网段提示、实时日志。

## 使用步骤

1. 安装 `ZEENO-Android-1.0.0.apk`（Android 8.0+）。
2. 手机连接仪表热点 `ZEEHO-xxxx`，确认本机 IP 为 `192.168.0.x`，仪表地址默认 `192.168.0.1`。
3. 点「打开 CarLife」，进入导航界面并保持手机横屏。
4. 回到 ZEENO 点「开始投屏」，在系统弹窗允许录制屏幕。
5. 在仪表打开投屏页面，等待自动出画；状态显示「投屏中 · 1024×600 · 30 FPS」即成功。
6. 结束点「停止投屏」。

> 本版只推送画面，不转发触控；声音仍由手机或蓝牙播放。刷机/车辆操作请以实车安全为准。

## 构建

GitHub Actions 工作流：`.github/workflows/build-zeeno-android.yml`，手动触发或修改 `android/` 自动触发，产物为 `ZEENO-Android-1.0.0.apk`。

本地构建（需 Android SDK 34 + JDK17 + Gradle 8.6）：

```bash
cd android
gradle --no-daemon assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk ../ZEENO-Android-1.0.0.apk
```