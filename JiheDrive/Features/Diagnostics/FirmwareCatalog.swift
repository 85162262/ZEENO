import Foundation

/// 固件下载页展示的版本信息。
struct FirmwareReleaseInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    let fileName: String
    let sizeBytes: Int
    let md5: String
    let sha256: String
    let releaseDate: String
    let downloadURLString: String
    let githubDirectoryURLString: String
    let githubIntroURLString: String
    let githubReleaseURLString: String
    let intro: String

    var sizeText: String {
        String(format: "%.1f MB", Double(sizeBytes) / 1_048_576.0)
    }

    var downloadURL: URL? { URL(string: downloadURLString) }
    var githubDirectoryURL: URL? { URL(string: githubDirectoryURLString) }
    var githubIntroURL: URL? { URL(string: githubIntroURLString) }
    var githubReleaseURL: URL? { URL(string: githubReleaseURLString) }
}

enum FirmwareCatalog {
    static let ae5iV5 = FirmwareReleaseInfo(
        id: "ae5i-v5",
        title: "AE5i 仪表固件 v5",
        subtitle: "WS 2.90 功能版 · 启动优化 · 解除 25 km/h 上限",
        badge: "v5",
        fileName: "GEMINI_PACK_AE5i_1.0.1_V299_po25_FULL_FIX_V5.BIN",
        sizeBytes: 128094208,
        md5: "9a98f889e58a3c9367780375d027ec10",
        sha256: "6f55b56cf141d1259f4e4a14c6c821a892d7938c97a93f2786479089b2ee2317",
        releaseDate: "2026-12-25",
        downloadURLString: "https://github.com/85162262/ZEENO/releases/download/firmware-ae5i-v5/GEMINI_PACK_AE5i_1.0.1_V299_po25_FULL_FIX_V5.BIN",
        githubDirectoryURLString: "https://github.com/85162262/ZEENO/tree/main/firmware",
        githubIntroURLString: "https://github.com/85162262/ZEENO/blob/main/firmware/AE5i_v5_%E5%8A%9F%E8%83%BD%E4%BB%8B%E7%BB%8D.md",
        githubReleaseURLString: "https://github.com/85162262/ZEENO/releases/tag/firmware-ae5i-v5",
        intro: """
================================================================
AE5i 仪表固件 v5 功能介绍
================================================================
适用固件：GEMINI_PACK_AE5i_1.0.1_V299_po25_FULL_FIX_V5.BIN（WS 2.90 功能版）
日期：2026-12-25

本版包含：v4 启动时间优化和原有功能，以及 WS 2.90 的六项新功能。

按键操作：↑ ↓ 选择或调整数值，SET 确认/修改/保存，BACK 返回。
设置入口：仪表设置菜单中的对应功能条目。

================================================================
一、启动时间优化（v4 已有）
================================================================
1. 无线芯片只探测一次
   开机时 Wi‑Fi 和蓝牙共用的无线芯片由 read_bt_chip.sh 统一检测一次，
   检测结果写入 btlib.ini，并通过 sys.wireless.chip_ready 状态通知
   其他服务，避免多个服务重复执行 chipcheck。

2. Wi‑Fi / 蓝牙并行启动
   Wi‑Fi 驱动启动脚本和等待脚本放在 rootfs，开机即可执行；
   Wi‑Fi 驱动、蓝牙客户端、蓝牙服务端都等待同一个芯片检测结果，
   检测完成后各自继续启动，不再重复等待。

3. 避免重复加载驱动
   驱动加载前先检查模块是否已经存在；已经加载的模块直接跳过，
   不重复 insmod。

效果：减少开机阶段无线芯片的重复探测、重复等待和重复加载驱动，
使 Wi‑Fi 和蓝牙更早进入可用状态，缩短开机启动时间。

================================================================
二、原有功能（v4 已有）
================================================================

1. 解除 25 km/h 显示上限
   仪表车速显示上限解锁，最高可显示到 299 km/h。
   显示使用真实车速，不改变电机控制器限速。

2. BACK 倒车
   请求倒车：
   - 车辆完全停车，处于 READY 状态且油门回零。
   - 单独长按 BACK 约 0.8 秒，仪表发出倒车请求。
   - 或捏住刹车再按住 BACK，约 0.4 秒后发出倒车请求。
   - 仪表显示 R 后即可倒车；保持按住 BACK，松开刹车后请求保持；
     松开 BACK 撤销请求。
   - 投屏页面、设置页面也识别上述操作。

   进入 R 挡：
   - 停车后捏住刹车，单击定速键；松开刹车后仍保持倒车请求。

   退出 R 挡：
   - 再按定速键、重新捏刹车、升降挡或按 P 键，任一操作均可撤销请求。
   - 实际挡位以控制器反馈为准。

3. CarPlay / EasyConnect 按键穿透
   在 CarPlay / EasyConnect 投屏界面，车把按键可穿透到投屏端，
   用于操作投屏界面；保留原有按键穿透逻辑。

4. EasyConnect 投屏显示配置
   保持 1024×600 的投屏分辨率和 6MB 视频缓冲配置，适配 AE5i 仪表屏。

================================================================
三、新增功能（WS 2.90）
================================================================

1. 速度卡
   把仪表车速区域显示为速度卡样式。
   可选择“单卡”或“双卡”，并可调整卡片透明度。
   进入方式：设置 → 速度卡 → 选择单卡/双卡或透明度。

2. 实时功率数字
   在仪表上叠加显示实时功率数字。
   可开启或关闭；功率单位可切换 kW / W；显示位置可调。
   进入方式：设置 → 实时功率数字 → 选择开启/关闭、
   功率单位、功率位置。

3. 离线壁纸
   使用车机本地壁纸槽位显示壁纸。
   打开后由本地槽位提供壁纸；关闭后恢复原有壁纸显示。
   进入方式：设置 → 离线壁纸 → 开启/关闭。

4. 电池参数 / 精准续航
   可设置电池容量和预设续航，用于仪表续航估算。
   - 电池容量：1-999 Ah
   - 预设续航：0-999 km
   - 留空时自动估算
   - 可一键“恢复原车数据”
   进入方式：设置 → 电池参数 / 精准续航 → 调整数字 →
   保存并返回；需要还原时选择“恢复原车数据”。

5. 智能转向灯回位
   车辆转弯结束后，自动将转向灯回位。
   可选择“默认”或“自定义”，并可在“回位参数设定”中调整参数。
   进入方式：设置 → 智能转向灯回位 → 开启 →
   选择默认/自定义 → 回位参数设定。

6. 骑行分析
   生成并查看月度骑行数据，包括：
   - 总里程
   - 极速
   - 压弯角度 / 极限压弯
   - 急加速次数
   - 急减速次数
   进入方式：设置 → 骑行分析 → 按 SET 生成 →
   按 ↑ ↓ 切换月份 → 按 BACK 返回。

================================================================
四、设置保存
================================================================
各项设置保存在车机 /media/flash/userdata/ 目录下的配置文件中，
重新上电后保留。
"""
    )

    static let all: [FirmwareReleaseInfo] = [ae5iV5]
}
