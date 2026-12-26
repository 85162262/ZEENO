# ZEENO 1.0.50（Build 59）

发布日期：2026-12-27  
适用设备：极核 AE5i Pro 仪表（1024×600）  
系统要求：iPhone，iOS 16.0 起（桌面小组件 iOS 16.2 起）  
安装包：`ZEENO-1.0.50-unsigned.ipa`（未签名，支持 TrollStore / AltStore Classic / SideStore / Sideloadly）

> 本版新增：在「车辆设置 → 音效 → 音效设置」里完整复刻「车机音效」页面——音效市场、试验性音效应用、上传本地音频、当前音效槽位（开机 / 关机 / 报警 / Hello）与我的音效（试听 / 删除），并打通「裁剪编码 → 云端上传 → BLE 写入仪表 → 云端绑定 → 回读确认」全流程。

---

## 一、本版更新内容

### 1. 车辆设置新增「音效设置」入口

- 「车辆设置 → 音效」分组顶部新增「音效设置」行，点进去就是「车机音效」页，右侧保留原有「音量」调节。

### 2. 车机音效页（对照参考仓库 zeeho-dashboard-next 实现）

- **音效市场**：内置 28 条音效目录（`coui_audio_market.json`，粤语经典 / 搞笑人声 / 热门歌曲 / 港片名句），支持分类筛选、搜索、分页、试听；「用作音效」会自动下载前 60 秒、转成仪表 MP3、上传到我的音效，再选槽位写入。
- **试验性音效应用**：选槽位 → 选本地音频 → 裁剪 / 改名 → 上传成功后自动连仪表蓝牙写入该槽位，并完成云端绑定。
- **上传本地音频**：「选择音频并上传」支持系统音频文件选择（源文件 ≤10MB），可试听、输入 1–30 字名称、拖动起止裁剪（最长 60 秒）；使用内置 Shine 编码器转为 11025Hz 双声道 MP3，码率按 32 / 24 / 16 / 8 kbps 逐级回退，确保装进 BLE 单帧 65530 字节上限（同时满足云端 200KB 限制）。
- **当前音效**：读取云端 `actions` 的 1–4 号槽位，显示「开机音效 / 关机音效 / 报警音效 / Hello音效」，未绑定或未命名时显示「默认音效」；点开可选「我的音效」里的任意一条进行设置。
- **我的音效**：列表支持在线试听（播放 `audioUrl`）与删除（带确认弹窗，删除后回读列表确认；请求带 `cacheAudioId`）。

### 3. 云接口按原生抓包契约校准

- 上传 `POST /vehicleSet/customAudio/add`：无 query、无 cfmoto 签名，带 `Bearer` token；multipart 顺序固定 **file → vinNo → name**，文件名固定 `soundEffect.mp3`、文件 part `Content-Type: multipart/form-data`，各 part 带 `Content-Length`；响应 code 必须 10000，并校验回执名称 / MD5。
- 删除 `POST /vehicleSet/customAudio/del`：`{vinNo, audioId, cacheAudioId:""}`。
- 绑定 `PUT /vehicleSet/propertyOne/one`：`commond:"101"`、`commondParam:"{\"soundType\":<槽位>,\"nr\":\"<audioNo>\"}"`、`relatedFunctions:null`、`vcu:<vin>`、`version:"v2"`；写后重新拉 `customAudio/list?vehicleAction=<槽位>` 确认 `actions[].audioId` 等于所选音效。
- 音效槽位读取 `GET /vehicleSet/items?vinNo=` 找 `CUSTOM_AUDIO` 能力，`settingFlag` 缺省 `"1"`；列表与每个槽位可选项走 `customAudio/list`。

### 4. 仪表 BLE 音效协议按参考仓库重写（B555 / B356 / B357）

- 帧格式：`AB CD | 13 | rawLenLo rawLenHi | 00 00 | payloadLen(2B 大端) | audioNo | MP3 | sum8 | CF`，校验为从命令字节到 body 末尾的累加低 8 位，帧尾固定 `CF`。
- 分包 200 字节、相邻包间隔 90ms、`.withResponse` 带响应写入并等待 `didWriteValueFor` 后再发下一包；iOS 不能主动请求 MTU，实际按 `maximumWriteValueLength(for:.withResponse)` 与 200 字节取小拆包。
- 等待 8 字节 ACK `AB CD 93 01 00 00 94 CF`，`body[0] == 0` 才继续云端绑定；单次写 6 秒、发送完成等 ACK 20 秒超时。
- 蓝牙目标地址取 `vehicleHomePageV2/{vin}` 的 `bluetoothAddress` / `multimediaBluetoothName`，缺失时回退车辆字段 `hmiBluetoothAddress`；iOS 通过广播名称 / manufacturerData / B555 服务匹配外设。

## 二、使用方法

1. 覆盖安装 1.0.50 后打开「车辆设置 → 音效 → 音效设置」。
2. 首次进入会读取 `CUSTOM_AUDIO` 能力与四个槽位；读取失败时点右上角刷新。
3. 上传本地音频：点「选择音频并上传」→ 选文件 → 裁剪片段、填名称 → 上传，完成后在「当前音效」槽位里选中它并点「设置」。
4. 设置槽位时请打开手机蓝牙并靠近仪表；App 会依次提示连接仪表、传输音效、保存设置，仪表回 ACK 成功后才完成云端绑定。
5. 若提示未获取到蓝牙地址或连接失败，请确认车辆已登录同一账号、车辆在线且手机蓝牙已开启后重试。

## 三、版本与打包校验

- 主应用：`1.0.50（Build 59）`
- Widget 扩展：`1.0.50（Build 59）`，打包阶段执行嵌套 plist 补键与断言校验。
- 安装包内已确认包含 `coui_audio_market.json` 与 `soundEffect.mp3` 上传契约字符串。
- 发布后自动同步 AltStore 软件源，源内版本更新为 `1.0.50 / 59`。