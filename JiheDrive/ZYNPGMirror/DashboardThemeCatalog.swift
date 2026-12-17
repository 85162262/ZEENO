import Foundation
import UIKit

/// 全屏数字仪表主题布局原型（对应 31 套 NinebotDash 主题 + 极核经典）
enum DashboardClusterArchetype: String, Sendable {
    case classic
    case cyberArc
    case trackBars
    case daylightClean
    case motoSport
    case hyperCore
    case artworkHud
    case bladeSlash
    case kinetikRace
    case cockpitDual
    case navHud
    case warpTunnel
    case apexDial
    case auroraWave
    case moonMinimal
    case dotMatrix
    case retroArcade
    case retroCard
    case evaSlash
    case chromaPrism
    case wantedStars
}

struct DashboardClusterSpec: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let shortTag: String
    let subtitle: String
    let isDark: Bool
    let archetype: DashboardClusterArchetype
    let bgRGB: (Double, Double, Double)
    let surfaceRGB: (Double, Double, Double)
    let textPrimaryRGB: (Double, Double, Double)
    let textSecondaryRGB: (Double, Double, Double)
    let accentPrimaryRGB: (Double, Double, Double)
    let accentSecondaryRGB: (Double, Double, Double)
    let accentWarnRGB: (Double, Double, Double)
    let heroAssetName: String

    static func == (lhs: DashboardClusterSpec, rhs: DashboardClusterSpec) -> Bool {
        lhs.id == rhs.id
    }

    var bgColor: UIColor { UIColor(red: bgRGB.0, green: bgRGB.1, blue: bgRGB.2, alpha: 1.0) }
    var surfaceColor: UIColor { UIColor(red: surfaceRGB.0, green: surfaceRGB.1, blue: surfaceRGB.2, alpha: isDark ? 0.78 : 0.90) }
    var textPrimary: UIColor { UIColor(red: textPrimaryRGB.0, green: textPrimaryRGB.1, blue: textPrimaryRGB.2, alpha: 1.0) }
    var textSecondary: UIColor { UIColor(red: textSecondaryRGB.0, green: textSecondaryRGB.1, blue: textSecondaryRGB.2, alpha: 1.0) }
    var accentPrimary: UIColor { UIColor(red: accentPrimaryRGB.0, green: accentPrimaryRGB.1, blue: accentPrimaryRGB.2, alpha: 1.0) }
    var accentSecondary: UIColor { UIColor(red: accentSecondaryRGB.0, green: accentSecondaryRGB.1, blue: accentSecondaryRGB.2, alpha: 1.0) }
    var accentWarn: UIColor { UIColor(red: accentWarnRGB.0, green: accentWarnRGB.1, blue: accentWarnRGB.2, alpha: 1.0) }

    var heroImage: UIImage? {
        guard !heroAssetName.isEmpty else { return nil }
        if let path = Bundle.main.path(forResource: heroAssetName.replacingOccurrences(of: ".png", with: ""), ofType: "png", inDirectory: "ThemeAssets/\(id)"),
           let img = UIImage(contentsOfFile: path) {
            return img
        }
        return UIImage(named: heroAssetName)
    }
}

enum DashboardThemeCatalog {
    static let all: [DashboardClusterSpec] = [
        DashboardClusterSpec(
            id: "classic", name: "极核经典", shortTag: "默认三栏", subtitle: "三栏深色卡片 · 220° 弧形速度表",
            isDark: true, archetype: .classic,
            bgRGB: (0.04, 0.055, 0.086), surfaceRGB: (0.063, 0.086, 0.133),
            textPrimaryRGB: (0.95, 0.96, 0.98), textSecondaryRGB: (0.57, 0.62, 0.68),
            accentPrimaryRGB: (0.30, 0.78, 1.00), accentSecondaryRGB: (0.29, 0.84, 0.54), accentWarnRGB: (0.96, 0.74, 0.29),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "apex", name: "钛曜巨盘", shortTag: "超大主表盘", subtitle: "纯白巨型座拱表盘 · 极简线性功率 · 单轴无框底栏",
            isDark: true, archetype: .apexDial,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.047, 0.055, 0.071),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.886, 0.918, 0.965), accentSecondaryRGB: (0.643, 0.682, 0.745), accentWarnRGB: (1.0, 0.62, 0.173),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "asuka", name: "明日香 · 贰号机", shortTag: "插入栓座舱", subtitle: "中央驾驶员 · 同步率光带 · 双模导航",
            isDark: true, archetype: .evaSlash,
            bgRGB: (0.07, 0.03, 0.04), surfaceRGB: (0.14, 0.06, 0.08),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.28, 0.18), accentSecondaryRGB: (1.0, 0.68, 0.24), accentWarnRGB: (0.96, 0.92, 0.82),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "aurorachord", name: "极光弦澜", shortTag: "极简天际光幕", subtitle: "全屏丝绸光幕 · 随速天际流翼 · 潮汐峰脊负载",
            isDark: true, archetype: .auroraWave,
            bgRGB: (0.02, 0.04, 0.08), surfaceRGB: (0.06, 0.11, 0.19),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.24, 0.92, 0.78), accentSecondaryRGB: (0.48, 0.62, 1.0), accentWarnRGB: (0.72, 0.48, 1.0),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "bigfish", name: "蓝色大肥鱼", shortTag: "深海鲸鱼娘", subtitle: "三挡变阻器神圣进化 · 挥手摇尾扇耳 · 导航同屏",
            isDark: true, archetype: .artworkHud,
            bgRGB: (0.03, 0.07, 0.14), surfaceRGB: (0.07, 0.14, 0.26),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.36, 0.78, 1.0), accentSecondaryRGB: (0.34, 0.94, 0.84), accentWarnRGB: (1.0, 0.76, 0.34),
            heroAssetName: "bigfish_body.png"
        ),
        DashboardClusterSpec(
            id: "blade", name: "锋线竞速", shortTag: "折线功率条", subtitle: "折线功率条 · 超大斜体车速 · 橙黑运动风",
            isDark: true, archetype: .bladeSlash,
            bgRGB: (0.03, 0.04, 0.06), surfaceRGB: (0.08, 0.09, 0.13),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.28, 0.2), accentSecondaryRGB: (0.96, 0.74, 0.22), accentWarnRGB: (0.96, 0.97, 0.99),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "chromaflux", name: "流光速域", shortTag: "流光速域", subtitle: "渐变斜刻度 · 双侧功率弧",
            isDark: true, archetype: .warpTunnel,
            bgRGB: (0.02, 0.04, 0.08), surfaceRGB: (0.07, 0.09, 0.16),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.98, 0.32, 0.84), accentSecondaryRGB: (0.18, 0.88, 1.0), accentWarnRGB: (0.98, 0.78, 0.22),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "claudenoble", name: "傲娇大小姐", shortTag: "暖橘贵族风", subtitle: "三挡变阻器神圣进化 · 傲娇歪头圣女 · 导航同屏",
            isDark: true, archetype: .artworkHud,
            bgRGB: (0.09, 0.05, 0.08), surfaceRGB: (0.17, 0.09, 0.15),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.98, 0.44, 0.62), accentSecondaryRGB: (0.98, 0.8, 0.42), accentWarnRGB: (0.76, 0.58, 1.0),
            heroAssetName: "claude_body.png"
        ),
        DashboardClusterSpec(
            id: "cockpit", name: "超跑座舱", shortTag: "金属红针表盘", subtitle: "金属红针表盘 · 响应式圆表 · 双侧对称数据区",
            isDark: true, archetype: .cockpitDual,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.039, 0.051, 0.075),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.965, 0.11, 0.188), accentSecondaryRGB: (0.855, 0.894, 0.957), accentWarnRGB: (1.0, 0.714, 0.267),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "coinop", name: "投币乐园", shortTag: "紫晶游乐厅", subtitle: "投币街机 · 像素道具 · 棋盘计分",
            isDark: true, archetype: .retroArcade,
            bgRGB: (0.11, 0.07, 0.24), surfaceRGB: (0.18, 0.12, 0.36),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.8, 0.24), accentSecondaryRGB: (1.0, 0.36, 0.68), accentWarnRGB: (0.3, 0.92, 0.88),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "cyber", name: "运动霓虹", shortTag: "霓虹圆弧", subtitle: "双弧速度表 · 响应式导航 · 功率G值一体",
            isDark: true, archetype: .cyberArc,
            bgRGB: (0.02, 0.027, 0.051), surfaceRGB: (0.047, 0.071, 0.125),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.0, 0.878, 1.0), accentSecondaryRGB: (0.329, 0.627, 1.0), accentWarnRGB: (1.0, 0.682, 0.243),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "daylight", name: "极简高亮", shortTag: "强光白底", subtitle: "超大高对比字号 · 强光直视 · 响应式导航",
            isDark: false, archetype: .daylightClean,
            bgRGB: (0.949, 0.961, 0.98), surfaceRGB: (1.0, 1.0, 1.0),
            textPrimaryRGB: (0.08, 0.11, 0.16), textSecondaryRGB: (0.36, 0.42, 0.5),
            accentPrimaryRGB: (0.0, 0.4, 1.0), accentSecondaryRGB: (0.055, 0.596, 0.361), accentWarnRGB: (0.894, 0.424, 0.047),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "firefly", name: "流萤 · 萨姆", shortTag: "Live2D 萨姆", subtitle: "崩铁流萤 Live2D · 萨姆光翼觉醒 · 萤火燃烧特效",
            isDark: true, archetype: .artworkHud,
            bgRGB: (0.04, 0.06, 0.07), surfaceRGB: (0.07, 0.12, 0.13),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.3, 0.95, 0.78), accentSecondaryRGB: (1.0, 0.58, 0.26), accentWarnRGB: (0.98, 0.76, 0.3),
            heroAssetName: "firefly_sam_core.png"
        ),
        DashboardClusterSpec(
            id: "freedom", name: "自由高达 · X10A", shortTag: "光翼壁纸·五彩大炮", subtitle: "3/4 电影级蓝粉火焰光翼壁纸 · 红粒排气 · 虚空锁定五彩大炮",
            isDark: true, archetype: .artworkHud,
            bgRGB: (0.04, 0.06, 0.11), surfaceRGB: (0.08, 0.12, 0.21),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.2, 0.76, 1.0), accentSecondaryRGB: (1.0, 0.34, 0.56), accentWarnRGB: (0.98, 0.8, 0.26),
            heroAssetName: "freedom_wallpaper.png"
        ),
        DashboardClusterSpec(
            id: "gearshift", name: "脉冲档域", shortTag: "全屏换挡变色", subtitle: "九号蓝牙实时档位 · 居中巨字光幕 · 全屏斜切展开变色",
            isDark: true, archetype: .trackBars,
            bgRGB: (0.03, 0.04, 0.06), surfaceRGB: (0.07, 0.09, 0.14),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.98, 0.42, 0.18), accentSecondaryRGB: (0.22, 0.86, 1.0), accentWarnRGB: (0.98, 0.82, 0.22),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "hajimiao", name: "哈吉喵", shortTag: "异色瞳猫娘", subtitle: "三挡变阻器神圣进化 · 眨眼Wink摇尾 · 导航同屏",
            isDark: true, archetype: .artworkHud,
            bgRGB: (0.06, 0.05, 0.09), surfaceRGB: (0.13, 0.1, 0.19),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.56, 0.74), accentSecondaryRGB: (0.5, 0.86, 1.0), accentWarnRGB: (1.0, 0.82, 0.36),
            heroAssetName: "hajimiao_body.png"
        ),
        DashboardClusterSpec(
            id: "hyper", name: "超维引擎", shortTag: "曲速反应堆", subtitle: "曲速星流 · 反应堆速度环 · 随速旋转涡轮",
            isDark: true, archetype: .hyperCore,
            bgRGB: (0.02, 0.03, 0.06), surfaceRGB: (0.06, 0.09, 0.16),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.0, 0.9, 1.0), accentSecondaryRGB: (0.58, 0.36, 1.0), accentWarnRGB: (1.0, 0.52, 0.2),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "kinetik", name: "动能竞速", shortTag: "中置功率环", subtitle: "中置功率弧环 · 红白竞速美学 · 峰值动态光晕",
            isDark: true, archetype: .kinetikRace,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.055, 0.039, 0.063),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.949, 0.125, 0.267), accentSecondaryRGB: (1.0, 0.439, 0.525), accentWarnRGB: (1.0, 0.698, 0.251),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "lightdots", name: "光点", shortTag: "金色光点环", subtitle: "光点阵列 · 0.32 秒恒定脉冲 · 整瓦功率",
            isDark: true, archetype: .dotMatrix,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.078, 0.075, 0.145),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.769, 0.235), accentSecondaryRGB: (0.773, 0.545, 1.0), accentWarnRGB: (1.0, 0.588, 0.157),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "moon", name: "月球", shortTag: "月面光环", subtitle: "矢量月面 · 随负荷变色光环 · 双向功率弧",
            isDark: true, archetype: .moonMinimal,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.047, 0.055, 0.078),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.471, 0.745, 1.0), accentSecondaryRGB: (0.773, 0.545, 1.0), accentWarnRGB: (1.0, 0.682, 0.235),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "motosport", name: "Moto Sport", shortTag: "机车 TFT 运动", subtitle: "机车运动 TFT · 172pt 主车速 · 动态能量梯尺",
            isDark: true, archetype: .motoSport,
            bgRGB: (0.03, 0.04, 0.06), surfaceRGB: (0.07, 0.09, 0.13),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.98, 0.25, 0.28), accentSecondaryRGB: (0.18, 0.8, 1.0), accentWarnRGB: (0.98, 0.72, 0.18),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "navhud", name: "战机导航", shortTag: "对称地图导航", subtitle: "自适应高德地图 · 对称战机HUD · 骑行转向指引",
            isDark: true, archetype: .navHud,
            bgRGB: (0.0, 0.0, 0.0), surfaceRGB: (0.024, 0.047, 0.086),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.0, 0.878, 1.0), accentSecondaryRGB: (0.471, 0.965, 1.0), accentWarnRGB: (1.0, 0.729, 0.22),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "orbitalpost", name: "星轨邮局", shortTag: "深夜星邮", subtitle: "暗夜星河 · 月牙刻度 · 星兔邮差",
            isDark: true, archetype: .retroCard,
            bgRGB: (0.03, 0.05, 0.11), surfaceRGB: (0.08, 0.11, 0.2),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.98, 0.76, 0.36), accentSecondaryRGB: (0.44, 0.78, 1.0), accentWarnRGB: (0.96, 0.46, 0.36),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "outproud", name: "OUT & PROUD", shortTag: "多彩竞速", subtitle: "六色光谱 · 几何竞速 · 专属氮气特效",
            isDark: true, archetype: .chromaPrism,
            bgRGB: (0.04, 0.04, 0.06), surfaceRGB: (0.1, 0.1, 0.14),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.42, 0.58), accentSecondaryRGB: (0.28, 0.88, 1.0), accentWarnRGB: (0.98, 0.82, 0.22),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "papaya720", name: "McLaren 720S", shortTag: "720S", subtitle: "Silver dial · papaya gear · split telemetry gauge",
            isDark: true, archetype: .cockpitDual,
            bgRGB: (0.047, 0.051, 0.078), surfaceRGB: (0.11, 0.106, 0.153),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.58, 0.141), accentSecondaryRGB: (0.973, 0.408, 0.137), accentWarnRGB: (1.0, 0.706, 0.31),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "pocketarcade", name: "掌上街机", shortTag: "口袋骑手", subtitle: "街机时速 · 本次极速 · 24 小时时钟",
            isDark: true, archetype: .retroArcade,
            bgRGB: (0.05, 0.06, 0.09), surfaceRGB: (0.1, 0.13, 0.19),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.42, 0.96, 0.52), accentSecondaryRGB: (0.98, 0.8, 0.22), accentWarnRGB: (0.98, 0.34, 0.44),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "puremap", name: "全屏地图", shortTag: "原色全屏导航", subtitle: "高德原色街景基底 · 左上常驻车速 · 全屏路线导航",
            isDark: false, archetype: .daylightClean,
            bgRGB: (0.961, 0.953, 0.925), surfaceRGB: (0.98, 0.984, 0.992),
            textPrimaryRGB: (0.08, 0.11, 0.16), textSecondaryRGB: (0.36, 0.42, 0.5),
            accentPrimaryRGB: (0.086, 0.467, 1.0), accentSecondaryRGB: (0.0, 0.698, 0.455), accentWarnRGB: (0.851, 0.467, 0.024),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "sixstars", name: "六星通缉 SIX STARS", shortTag: "落日街头", subtitle: "迈阿密落日 · 游戏 HUD · 六星通缉",
            isDark: true, archetype: .wantedStars,
            bgRGB: (0.04, 0.04, 0.06), surfaceRGB: (0.1, 0.1, 0.14),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.76, 0.18), accentSecondaryRGB: (0.98, 0.26, 0.26), accentWarnRGB: (0.3, 0.86, 1.0),
            heroAssetName: "sixstars_coast_feather.png"
        ),
        DashboardClusterSpec(
            id: "studio4580012345", name: "Ferrari Giallo", shortTag: "Ferrari Giallo", subtitle: "Adaptive instrument cluster",
            isDark: true, archetype: .apexDial,
            bgRGB: (0.094, 0.09, 0.106), surfaceRGB: (0.094, 0.09, 0.106),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.953, 0.757, 0.02), accentSecondaryRGB: (0.953, 0.757, 0.02), accentWarnRGB: (1.0, 0.753, 0.451),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "track", name: "赛道遥测", shortTag: "赛道转速条", subtitle: "顶部转速条 · 响应式导航 · 功率G值一体",
            isDark: true, archetype: .trackBars,
            bgRGB: (0.024, 0.027, 0.039), surfaceRGB: (0.071, 0.078, 0.102),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (1.0, 0.776, 0.094), accentSecondaryRGB: (0.0, 0.882, 1.0), accentWarnRGB: (1.0, 0.647, 0.188),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "warp", name: "曲速穿梭", shortTag: "动态科幻穿梭", subtitle: "动态3D曲速隧道 · 随速星流穿梭 · 等离子能量翼",
            isDark: true, archetype: .warpTunnel,
            bgRGB: (0.02, 0.04, 0.08), surfaceRGB: (0.05, 0.1, 0.18),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.28, 0.78, 1.0), accentSecondaryRGB: (0.55, 0.45, 1.0), accentWarnRGB: (0.98, 0.74, 0.28),
            heroAssetName: ""
        ),
        DashboardClusterSpec(
            id: "windline", name: "风切线", shortTag: "弯线赛道", subtitle: "朱红骑手 · 赛道弯线 · 冲线旗",
            isDark: true, archetype: .auroraWave,
            bgRGB: (0.02, 0.04, 0.09), surfaceRGB: (0.06, 0.1, 0.18),
            textPrimaryRGB: (0.96, 0.97, 0.99), textSecondaryRGB: (0.58, 0.65, 0.74),
            accentPrimaryRGB: (0.34, 0.86, 1.0), accentSecondaryRGB: (0.24, 0.94, 0.72), accentWarnRGB: (0.96, 0.72, 0.26),
            heroAssetName: ""
        ),
    ]

    static func spec(for id: String) -> DashboardClusterSpec {
        all.first { $0.id == id } ?? all[0]
    }
}

/// 线程安全的胎压实时快照（供 CarPlay 悬浮条与全屏数字仪表直接读取）
struct TirePressureSnapshot: Equatable, Sendable {
    var frontBar: Double? = nil
    var rearBar: Double? = nil
    var frontTemp: Double? = nil
    var rearTemp: Double? = nil
    var warning: Int = 0
    var updatedAt: String? = nil

    var hasData: Bool { frontBar != nil || rearBar != nil }

    var isFrontAlert: Bool {
        guard let f = frontBar else { return false }
        return f < 1.8 || f > 3.2
    }

    var isRearAlert: Bool {
        guard let r = rearBar else { return false }
        return r < 1.8 || r > 3.2
    }

    var isAlert: Bool { warning != 0 || isFrontAlert || isRearAlert }

    var alertSummary: String? {
        if warning != 0 { return "胎压告警" }
        if isFrontAlert && isRearAlert { return "前后胎压异常" }
        if isFrontAlert { return "前轮\(frontBar! < 1.8 ? "偏低" : "偏高")" }
        if isRearAlert { return "后轮\(rearBar! < 1.8 ? "偏低" : "偏高")" }
        return nil
    }

    var compactText: String {
        let f = frontBar.map { String(format: "%.1f", $0) } ?? "--"
        let r = rearBar.map { String(format: "%.1f", $0) } ?? "--"
        return "前 \(f)  后 \(r)"
    }
}

final class AppTireSnapshotStore {
    static let shared = AppTireSnapshotStore()
    private let lock = NSLock()
    private var current = TirePressureSnapshot()

    var snapshot: TirePressureSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func update(frontBar: Double?, rearBar: Double?, frontTemp: Double? = nil, rearTemp: Double? = nil, warning: Int = 0, updatedAt: String? = nil) {
        lock.lock()
        current = TirePressureSnapshot(
            frontBar: frontBar,
            rearBar: rearBar,
            frontTemp: frontTemp,
            rearTemp: rearTemp,
            warning: warning,
            updatedAt: updatedAt
        )
        lock.unlock()
    }

    func updateFallbackKpa(frontKpa: Double?, rearKpa: Double?) {
        lock.lock()
        defer { lock.unlock() }
        if current.frontBar == nil, let f = frontKpa, f > 0 { current.frontBar = f / 100.0 }
        if current.rearBar == nil, let r = rearKpa, r > 0 { current.rearBar = r / 100.0 }
    }

    func clear() {
        lock.lock()
        current = TirePressureSnapshot()
        lock.unlock()
    }
}
