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
    static let ae5iV299 = FirmwareReleaseInfo(
        id: "ae5i-v299-po25-full-fix",
        title: "AE5i 仪表固件 V299",
        subtitle: "按键穿透 · 解除25 · 全屏投屏60 fps · 罚站优化",
        badge: "FULL FIX",
        fileName: "AE5i_V299_po25_FULL_FIX.bin",
        sizeBytes: 128094208,
        md5: "0426095f585185432b9ddf3aaa5e2460",
        sha256: "8db7335051d843fdd1009bac823581f9f5ccd4a11addc4a43d71153d3b6a5ed3",
        releaseDate: "2026-12-26",
        downloadURLString: "https://github.com/85162262/ZEENO/releases/download/firmware-ae5i-v299/AE5i_V299_po25_FULL_FIX.bin",
        githubDirectoryURLString: "https://github.com/85162262/ZEENO/tree/main/firmware",
        githubIntroURLString: "https://github.com/85162262/ZEENO/blob/main/firmware/AE5i_V299_po25_FULL_FIX.md",
        githubReleaseURLString: "https://github.com/85162262/ZEENO/releases/tag/firmware-ae5i-v299",
        intro: """
================================================================
AE5i 仪表固件 V299 po25 FULL FIX 功能介绍
================================================================
适用固件：AE5i_V299_po25_FULL_FIX.bin
日期：2026-12-26

本版包含：按键穿透、解除25、全屏投屏60 fps、罚站优化。

================================================================
核心功能
================================================================
1. 按键穿透
   在 CarPlay / EasyConnect 投屏界面，车把按键可穿透到投屏端，
   直接用车把按键操作投屏界面。

2. 解除25
   解除仪表 25 km/h 显示上限，最高可显示 299 km/h。
   仪表显示真实车速，不改变电机控制器限速。

3. 全屏投屏60 fps
   投屏画面全屏显示，投屏帧率提升至 60 fps，画面更流畅。

4. 罚站优化
   优化仪表罚站问题。

"""
    )

    static let all: [FirmwareReleaseInfo] = [ae5iV299]
}
