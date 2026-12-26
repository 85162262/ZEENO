# ZEENO 1.0.49（Build 58）

发布日期：2026-12-26  
适用设备：极核 AE5i Pro 仪表（1024×600）  
系统要求：iPhone，iOS 16.0 起（桌面小组件 iOS 16.2 起）  
安装包：`ZEENO-1.0.49-unsigned.ipa`（未签名，支持 TrollStore / AltStore Classic / SideStore / Sideloadly）

> 本版修复：OTA 升级「探测端口」与壁纸 :10950 检测在仪表热点下报「等待：未能完成该操作。网络已关闭」、探测不到 10086 端口的问题。

---

## 一、本版更新内容

### 修复 OTA / 壁纸端口探测失败

- **现象**：iPhone 已连接仪表热点（如 `ZEEHO-xxxx`，车机地址 `192.168.0.1`），用 ZEEWHO 的 OTA 功能可以正常探测到 10086 端口，但 ZEENO 的「OTA升级 → 探测端口」报：
  `10086 不可达（等待：未能完成该操作。网络已关闭）`；
  「仪表自定义壁纸与主题」里的 `:10950` 检测也同样失败。
- **原因**：1.0.16 给本地 `NWConnection` 统一加了 `requiredInterfaceType = .wifi`。仪表热点通常没有外网，iOS 会把这条 Wi-Fi 路径判为不可用，强制绑定 Wi-Fi 接口的连接会直接进入 `waiting(ENETDOWN)`（错误文案就是「网络已关闭」），根本没发出 TCP SYN。ZEEWHO 的 OTA 探测不受这个限制，所以还能连通。
- **与 ZEEWHO 0.0.16 对照**：ZEEWHO 的 Key OTA 用 Dart `RawSocket`（BSD socket），先取本机 Wi-Fi（`en0`）IPv4 并把它作为 `sourceAddress` 绑定到 socket 上，再直连 `10086`；拿不到本机 Wi-Fi IP 时明确报「无法获取本机 Wi-Fi IP / 未连接 Wi-Fi」。BSD socket 绑定的是网卡地址本身，不要求 Wi-Fi 路径有外网，所以热点下能通。
- **修复**：
  - 移除 `TCPProbe`、`KeyOTAEngine`、`LinkPhoneWallpaperPusher`（探测 + 推送）、`LANSimulator` 共 5 处 `requiredInterfaceType = .wifi` 强制绑定。
  - 改为 `prohibitExpensivePaths = true`：禁止走蜂窝流量，但仍允许系统按路由表把 `192.168.0.x` 直接交给 Wi-Fi 接口，不再要求 Wi-Fi 路径处于「有外网」状态。
  - OTA 连接日志增加「本机 Wi-Fi IP」显示，便于核对手机当前是否拿到 `192.168.0.x` / `192.168.49.x` 地址。
  - OTA 推送、端口探测、壁纸 :10950 检测和推送统一恢复为可连通状态；行为与 1.0.16 之前（实测可连通 10086）的版本一致。

## 二、使用方法

1. 覆盖安装 1.0.49 后，连接仪表热点 `ZEEHO-xxxx`（或 `KeyOTA-xxxx`）。
2. 打开「我的 → OTA升级」，确认「仪表地址（端口 10086）」为 `192.168.0.1`，点「探测端口」。
3. 正常应显示「10086 可连通 · xx ms」，随后即可选择升级包并开始推送。
4. 壁纸页「检测 :10950 连接」同理，应显示「192.168.0.1:10950 在线可达」。

## 三、版本与打包校验

- 主应用：`1.0.49（Build 58）`
- Widget 扩展：`1.0.49（Build 58）`，打包阶段执行嵌套 plist 补键与断言校验。
- 发布后自动同步 AltStore 软件源，源内版本更新为 `1.0.49 / 58`。
