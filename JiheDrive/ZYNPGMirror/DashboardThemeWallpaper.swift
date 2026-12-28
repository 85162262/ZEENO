import Combine
import CryptoKit
import Foundation
import Network
import PhotosUI
import SwiftUI
import UIKit

extension Notification.Name {
    static let zeenoDashboardThemeDidChange = Notification.Name("ZEENODashboardThemeDidChange")
}

// MARK: - 投屏仪表主题预设

enum DashboardThemePreset: String, CaseIterable, Identifiable {
    case iceCyan
    case blazeOrange
    case trackGreen
    case neonViolet
    case pureSilver

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iceCyan: return "极夜青"
        case .blazeOrange: return "烈焰橙"
        case .trackGreen: return "赛道绿"
        case .neonViolet: return "紫电蓝"
        case .pureSilver: return "极简白"
        }
    }

    var accentHex: String {
        switch self {
        case .iceCyan: return "#38D4FF"
        case .blazeOrange: return "#FF6B2C"
        case .trackGreen: return "#00E58B"
        case .neonViolet: return "#A855F7"
        case .pureSilver: return "#E2E8F0"
        }
    }

    var secondaryHex: String {
        switch self {
        case .iceCyan: return "#00E58B"
        case .blazeOrange: return "#FFB340"
        case .trackGreen: return "#38D4FF"
        case .neonViolet: return "#60A5FA"
        case .pureSilver: return "#38D4FF"
        }
    }

    var backdropHex: String {
        switch self {
        case .iceCyan: return "#05080F"
        case .blazeOrange: return "#0B0706"
        case .trackGreen: return "#040B08"
        case .neonViolet: return "#07050F"
        case .pureSilver: return "#0B1120"
        }
    }

    var accentUIColor: UIColor { Self.uiColor(hex: accentHex) }
    var secondaryUIColor: UIColor { Self.uiColor(hex: secondaryHex) }
    var backdropUIColor: UIColor { Self.uiColor(hex: backdropHex) }
    var accentColor: Color { Color(accentUIColor) }
    var secondaryColor: Color { Color(secondaryUIColor) }
    var backdropColor: Color { Color(backdropUIColor) }

    private static func uiColor(hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - 主题仪表主题布局（可插拔多套动态主题）

enum DashboardClusterStyle: String, CaseIterable, Identifiable {
    case classic
    case apex
    case track
    case warp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "极核经典"
        case .apex: return "钛曜巨盘"
        case .track: return "赛道遥测"
        case .warp: return "曲速穿梭"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "三栏对称 · 弧形表盘"
        case .apex: return "巨型单表盘 · 右翼遥测"
        case .track: return "顶部灯带 · 双向功率条"
        case .warp: return "透视星流 · 科幻双弧"
        }
    }

    var iconName: String {
        switch self {
        case .classic: return "gauge.with.dots.needle.33percent"
        case .apex: return "dial.high"
        case .track: return "waveform.path.ecg.rectangle"
        case .warp: return "sparkles"
        }
    }
}

// MARK: - 渲染线程安全快照

struct DashboardThemeRenderSnapshot {
    let clusterThemeID: String
    let clusterStyle: DashboardClusterStyle
    let theme: DashboardThemePreset
    let wallpaperEnabled: Bool
    let wallpaperDimAlpha: CGFloat
    let wallpaperImage: CGImage?
    let version: Int
}

final class DashboardThemeStore: ObservableObject {
    static let shared = DashboardThemeStore()

    private enum Keys {
        static let clusterStyleID = "zeeno_dash_cluster_style"
        static let clusterThemeID = "zeeno_dash_cluster_theme_id"
        static let themeID = "zeeno_dash_theme_id"
        static let wallpaperEnabled = "zeeno_dash_wallpaper_enabled"
        static let wallpaperDim = "zeeno_dash_wallpaper_dim"
        static let wallpaperVersion = "zeeno_dash_wallpaper_version"
    }

    private let lock = NSLock()
    private var cachedCGImage: CGImage?
    private var cachedUIImage: UIImage?

    @Published private(set) var selectedClusterThemeID: String
    @Published private(set) var selectedClusterStyle: DashboardClusterStyle
    @Published private(set) var selectedTheme: DashboardThemePreset
    @Published private(set) var wallpaperEnabled: Bool
    @Published private(set) var wallpaperDim: Double
    @Published private(set) var version: Int
    @Published private(set) var previewUIImage: UIImage?

    private init() {
        let defaults = UserDefaults.standard
        let styleRaw = defaults.string(forKey: Keys.clusterStyleID) ?? DashboardClusterStyle.classic.rawValue
        let savedClusterID = defaults.string(forKey: Keys.clusterThemeID) ?? styleRaw
        let savedClusterValid = DashboardThemeCatalog.all.contains(where: { $0.id == savedClusterID })
            || ExternalThemeID.isExternal(savedClusterID)
        self.selectedClusterThemeID = savedClusterValid ? savedClusterID : "classic"
        self.selectedClusterStyle = DashboardClusterStyle(rawValue: styleRaw) ?? .classic
        let themeRaw = defaults.string(forKey: Keys.themeID) ?? DashboardThemePreset.iceCyan.rawValue
        self.selectedTheme = DashboardThemePreset(rawValue: themeRaw) ?? .iceCyan
        self.wallpaperEnabled = defaults.object(forKey: Keys.wallpaperEnabled) as? Bool ?? true
        let savedDim = defaults.object(forKey: Keys.wallpaperDim) as? Double ?? 0.45
        self.wallpaperDim = min(max(savedDim, 0.0), 0.85)
        self.version = max(1, defaults.integer(forKey: Keys.wallpaperVersion))
        let loaded = Self.loadWallpaperFromDisk()
        self.cachedUIImage = loaded
        self.cachedCGImage = loaded?.cgImage
        self.previewUIImage = loaded
    }

    static var wallpaperFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("zeeno_custom_wallpaper.png")
    }

    var renderSnapshot: DashboardThemeRenderSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return DashboardThemeRenderSnapshot(
            clusterThemeID: selectedClusterThemeID,
            clusterStyle: selectedClusterStyle,
            theme: selectedTheme,
            wallpaperEnabled: wallpaperEnabled && cachedCGImage != nil,
            wallpaperDimAlpha: CGFloat(wallpaperDim),
            wallpaperImage: cachedCGImage,
            version: version
        )
    }

    var summaryLabel: String {
        if let rawID = ExternalThemeID.raw(from: selectedClusterThemeID) {
            let name = ExternalThemeRegistry.shared.package(rawID: rawID)?.name ?? "扩展主题"
            return "\(name) · 扩展主题"
        }
        let spec = DashboardThemeCatalog.spec(for: selectedClusterThemeID)
        let wpText = (wallpaperEnabled && previewUIImage != nil) ? "壁纸" : (spec.isDark ? "深色" : "高亮")
        return "\(spec.name) · \(wpText)"
    }

    @MainActor
    func setClusterThemeID(_ id: String) {
        lock.lock()
        selectedClusterThemeID = id
        if let mapped = DashboardClusterStyle(rawValue: id) {
            selectedClusterStyle = mapped
        }
        version += 1
        let nextVer = version
        lock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(id, forKey: Keys.clusterThemeID)
        defaults.set(nextVer, forKey: Keys.wallpaperVersion)
        if let rawExternalID = ExternalThemeID.raw(from: id) {
            ThemeFeedStore.shared.activeExternalThemeID = rawExternalID
        } else if ThemeFeedStore.shared.activeExternalThemeID != nil {
            ThemeFeedStore.shared.activeExternalThemeID = nil
        }
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    @MainActor
    func setClusterStyle(_ style: DashboardClusterStyle) {
        setClusterThemeID(style.rawValue)
    }

    @MainActor
    func setTheme(_ theme: DashboardThemePreset) {
        lock.lock()
        selectedTheme = theme
        version += 1
        let nextVer = version
        lock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(theme.rawValue, forKey: Keys.themeID)
        defaults.set(nextVer, forKey: Keys.wallpaperVersion)
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    @MainActor
    func setWallpaperEnabled(_ enabled: Bool) {
        lock.lock()
        wallpaperEnabled = enabled
        version += 1
        let nextVer = version
        lock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: Keys.wallpaperEnabled)
        defaults.set(nextVer, forKey: Keys.wallpaperVersion)
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    @MainActor
    func setWallpaperDim(_ dim: Double) {
        let clamped = min(max(dim, 0.0), 0.85)
        lock.lock()
        wallpaperDim = clamped
        version += 1
        let nextVer = version
        lock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(clamped, forKey: Keys.wallpaperDim)
        defaults.set(nextVer, forKey: Keys.wallpaperVersion)
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    @MainActor
    func saveCustomWallpaper(_ image: UIImage) {
        let cropped = WallpaperImageProcessor.aspectFillCrop(image, size: CGSize(width: 1024, height: 600), rotate180: false)
        guard let cropped, let png = cropped.pngData() else { return }
        try? png.write(to: Self.wallpaperFileURL, options: .atomic)

        lock.lock()
        cachedUIImage = cropped
        cachedCGImage = cropped.cgImage
        previewUIImage = cropped
        wallpaperEnabled = true
        version += 1
        let nextVer = version
        lock.unlock()

        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Keys.wallpaperEnabled)
        defaults.set(nextVer, forKey: Keys.wallpaperVersion)
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    @MainActor
    func clearCustomWallpaper() {
        try? FileManager.default.removeItem(at: Self.wallpaperFileURL)

        lock.lock()
        cachedUIImage = nil
        cachedCGImage = nil
        previewUIImage = nil
        version += 1
        let nextVer = version
        lock.unlock()

        UserDefaults.standard.set(nextVer, forKey: Keys.wallpaperVersion)
        NotificationCenter.default.post(name: .zeenoDashboardThemeDidChange, object: nil)
    }

    private static func loadWallpaperFromDisk() -> UIImage? {
        guard let data = try? Data(contentsOf: wallpaperFileURL) else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - 实车仪表壁纸推送 (:10950 LinkPhone)

enum WallpaperPushMode: String, CaseIterable, Identifiable {
    case fullBackgroundAndClearCards
    case homeAndCard
    case backgroundOnly
    case clearSpeedCardOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullBackgroundAndClearCards: return "整屏+透明卡（推荐）"
        case .homeAndCard: return "背景+速度卡"
        case .backgroundOnly: return "仅整屏背景"
        case .clearSpeedCardOnly: return "仅透明速度卡"
        }
    }

    var description: String {
        switch self {
        case .fullBackgroundAndClearCards:
            return "先推送整屏背景 (2_1024_600.png, num=2)，再推送全幅 α=3 透明速度卡 (1_top/1_bot, num=1)，避免默认黑卡遮挡壁纸。"
        case .homeAndCard:
            return "单阶段推送 num=1：顶部 1_top.png (1024×600) + 底部速度卡 1_bot.png (1024×1024)；未选速度卡图时自动生成 α=3 透明图。"
        case .backgroundOnly:
            return "单阶段推送 num=2：仅更新整屏背景 2_1024_600.png (1024×600)，不改动当前速度卡图层。"
        case .clearSpeedCardOnly:
            return "无需选图：直接生成全幅 α=3 近似透明的 1_top.png (1024×600) + 1_bot.png (1024×1024) 并推送 num=1，显出底层壁纸。"
        }
    }
}

enum WallpaperImageProcessor {
    static func aspectFillCrop(_ image: UIImage, size: CGSize, rotate180: Bool) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cgCtx = ctx.cgContext
            if rotate180 {
                cgCtx.translateBy(x: size.width, y: size.height)
                cgCtx.rotate(by: .pi)
            }
            let srcSize = image.size
            guard srcSize.width > 0, srcSize.height > 0 else { return }
            let scale = max(size.width / srcSize.width, size.height / srcSize.height)
            let drawW = srcSize.width * scale
            let drawH = srcSize.height * scale
            let drawRect = CGRect(
                x: (size.width - drawW) * 0.5,
                y: (size.height - drawH) * 0.5,
                width: drawW,
                height: drawH
            )
            image.draw(in: drawRect)
        }
    }

    /// 生成全幅 α=3/255 近似透明图（避免纯 alpha=0 被仪表端忽略）。
    static func makeNearTransparentPNG(width: Int, height: Int) -> Data? {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let img = renderer.image { ctx in
            UIColor(white: 0.0, alpha: 3.0 / 255.0).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        return img.pngData()
    }
}

enum WallpaperZipBuilder {
    struct Entry {
        let name: String
        let data: Data
    }

    static func buildStoredZip(_ entries: [Entry]) -> Data {
        var out = Data()
        var centralDir = Data()
        var offset: UInt32 = 0

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            // Local file header
            out.appendLE(UInt32(0x04034b50))
            out.appendLE(UInt16(20)) // version needed
            out.appendLE(UInt16(0x0800)) // UTF-8
            out.appendLE(UInt16(0)) // compression: store
            out.appendLE(UInt16(0)) // mod time
            out.appendLE(UInt16(0)) // mod date
            out.appendLE(crc)
            out.appendLE(size)
            out.appendLE(size)
            out.appendLE(UInt16(nameData.count))
            out.appendLE(UInt16(0)) // extra len
            out.append(nameData)
            out.append(entry.data)

            // Central directory header
            centralDir.appendLE(UInt32(0x02014b50))
            centralDir.appendLE(UInt16(20))
            centralDir.appendLE(UInt16(20))
            centralDir.appendLE(UInt16(0x0800))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(crc)
            centralDir.appendLE(size)
            centralDir.appendLE(size)
            centralDir.appendLE(UInt16(nameData.count))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt32(0))
            centralDir.appendLE(offset)
            centralDir.append(nameData)

            offset = UInt32(out.count)
        }

        let cdOffset = UInt32(out.count)
        let cdSize = UInt32(centralDir.count)
        out.append(centralDir)

        // End of central directory
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(entries.count))
        out.appendLE(UInt16(entries.count))
        out.appendLE(cdSize)
        out.appendLE(cdOffset)
        out.appendLE(UInt16(0))
        return out
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

@MainActor
final class LinkPhoneWallpaperPusher: ObservableObject {
    @Published var isPushing = false
    @Published var probeSummary = "尚未检测 :10950 通道（点击下方按钮测试可达性）"
    @Published var logs: [String] = []

    private enum Cmd: UInt32 {
        case info = 0x10000043
        case slice = 0x10000044
        case complete = 0x10000045
        case verify = 0x10000046
    }

    private let headerSize = 10
    private let chunkSize = 32 * 1024

    func appendLog(_ message: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        logs.append("[\(df.string(from: Date()))] \(message)")
        if logs.count > 120 {
            logs.removeFirst(logs.count - 120)
        }
    }

    func probe10950(host: String, port: UInt16 = 10950) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            probeSummary = "地址格式无效"
            return
        }
        probeSummary = "正在探测 \(trimmedHost):\(port)..."
        appendLog("检测 :10950 连接 -> \(trimmedHost):\(port)")

        // 1.0.49：只禁止蜂窝，不强制 Wi-Fi 接口，避免仪表热点无外网时探测直接报 ENETDOWN。
        let params = NWParameters.tcp
        params.prohibitExpensivePaths = true
        let conn = NWConnection(host: NWEndpoint.Host(trimmedHost), port: nwPort, using: params)
        let queue = DispatchQueue(label: "zeeno.wallpaper.probe")
        var finished = false

        let timeout = DispatchWorkItem { [weak self] in
            guard !finished else { return }
            finished = true
            conn.cancel()
            Task { @MainActor in
                self?.probeSummary = "\(trimmedHost):\(port) 无应答超时（请确认已连入车机热点 192.168.0.x）"
                self?.appendLog("探测超时：\(trimmedHost):\(port) 未响应")
            }
        }
        queue.asyncAfter(deadline: .now() + 3.0, execute: timeout)

        conn.stateUpdateHandler = { [weak self] state in
            guard !finished else { return }
            switch state {
            case .ready:
                finished = true
                timeout.cancel()
                conn.cancel()
                Task { @MainActor in
                    self?.probeSummary = "\(trimmedHost):\(port) 在线可达（LinkPhone 壁纸通道就绪）"
                    self?.appendLog("探测成功：\(trimmedHost):\(port) 已就绪")
                }
            case .failed(let err):
                finished = true
                timeout.cancel()
                conn.cancel()
                Task { @MainActor in
                    self?.probeSummary = "\(trimmedHost):\(port) 不可达（\(err.localizedDescription)）"
                    self?.appendLog("探测失败：\(err.localizedDescription)")
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    func push(host: String,
              port: UInt16 = 10950,
              mode: WallpaperPushMode,
              primaryImage: UIImage?,
              speedCardImage: UIImage?,
              rotate180: Bool) async {
        guard !isPushing else { return }
        isPushing = true
        defer { isPushing = false }

        let preflight = OTAPreflightSnapshot.capture()
        if preflight.obdConnected {
            if !preflight.isParkOrStopped {
                appendLog("壁纸推送预检拦截：当前非 P 挡或车速不为 0（\(preflight.gearText) / \(preflight.speedText)）")
                return
            }
            if let soc = preflight.socPercent, soc < 20 {
                appendLog("壁纸推送预检拦截：电量低于 20%（当前 \(soc)%）")
                return
            }
        } else {
            appendLog("提示：OBD/BMS 未连接，跳过车速与电量硬校验（请确保车辆处于 P 挡静止且电量 ≥ 20%）")
        }

        appendLog("开始壁纸推送 · 模式：\(mode.title)")
        appendLog("正在裁剪与生成标准 PNG...")

        var stages: [(title: String, wallpaperNum: Int, zipData: Data)] = []

        switch mode {
        case .fullBackgroundAndClearCards:
            guard let primary = primaryImage,
                  let bgImg = WallpaperImageProcessor.aspectFillCrop(primary, size: CGSize(width: 1024, height: 600), rotate180: rotate180),
                  let bgPNG = bgImg.pngData() else {
                appendLog("错误：当前模式需要选择一张主壁纸图片")
                return
            }
            appendLog("生成 2_1024_600.png：\(bgPNG.count) B (1024×600, rotate180=\(rotate180))")
            let stage1Zip = WallpaperZipBuilder.buildStoredZip([
                .init(name: "2_1024_600.png", data: bgPNG)
            ])
            stages.append(("阶段 1/2：整屏背景 (num=2)", 2, stage1Zip))

            guard let topClear = WallpaperImageProcessor.makeNearTransparentPNG(width: 1024, height: 600),
                  let botClear = WallpaperImageProcessor.makeNearTransparentPNG(width: 1024, height: 1024) else {
                appendLog("错误：生成透明速度卡失败")
                return
            }
            appendLog("生成透明速度卡：1_top.png=\(topClear.count) B, 1_bot.png=\(botClear.count) B (α=3)")
            let stage2Zip = WallpaperZipBuilder.buildStoredZip([
                .init(name: "1_top.png", data: topClear),
                .init(name: "1_bot.png", data: botClear)
            ])
            stages.append(("阶段 2/2：透明速度卡 (num=1)", 1, stage2Zip))

        case .homeAndCard:
            guard let primary = primaryImage,
                  let topImg = WallpaperImageProcessor.aspectFillCrop(primary, size: CGSize(width: 1024, height: 600), rotate180: rotate180),
                  let topPNG = topImg.pngData() else {
                appendLog("错误：当前模式需要选择顶部/主壁纸图片")
                return
            }
            let botPNG: Data
            if let card = speedCardImage,
               let botImg = WallpaperImageProcessor.aspectFillCrop(card, size: CGSize(width: 1024, height: 1024), rotate180: rotate180),
               let data = botImg.pngData() {
                botPNG = data
                appendLog("生成 1_top.png=\(topPNG.count) B, 1_bot.png=\(botPNG.count) B (自定义速度卡)")
            } else if let clear = WallpaperImageProcessor.makeNearTransparentPNG(width: 1024, height: 1024) {
                botPNG = clear
                appendLog("生成 1_top.png=\(topPNG.count) B, 1_bot.png=\(botPNG.count) B (α=3 透明速度卡)")
            } else {
                appendLog("错误：生成速度卡图层失败")
                return
            }
            let zip = WallpaperZipBuilder.buildStoredZip([
                .init(name: "1_top.png", data: topPNG),
                .init(name: "1_bot.png", data: botPNG)
            ])
            stages.append(("背景+速度卡 (num=1)", 1, zip))

        case .backgroundOnly:
            guard let primary = primaryImage,
                  let bgImg = WallpaperImageProcessor.aspectFillCrop(primary, size: CGSize(width: 1024, height: 600), rotate180: rotate180),
                  let bgPNG = bgImg.pngData() else {
                appendLog("错误：当前模式需要选择整屏背景图")
                return
            }
            appendLog("生成 2_1024_600.png：\(bgPNG.count) B (1024×600, rotate180=\(rotate180))")
            let zip = WallpaperZipBuilder.buildStoredZip([
                .init(name: "2_1024_600.png", data: bgPNG)
            ])
            stages.append(("仅整屏背景 (num=2)", 2, zip))

        case .clearSpeedCardOnly:
            guard let topClear = WallpaperImageProcessor.makeNearTransparentPNG(width: 1024, height: 600),
                  let botClear = WallpaperImageProcessor.makeNearTransparentPNG(width: 1024, height: 1024) else {
                appendLog("错误：生成全幅透明图失败")
                return
            }
            appendLog("生成全幅透明图：1_top.png=\(topClear.count) B, 1_bot.png=\(botClear.count) B")
            let zip = WallpaperZipBuilder.buildStoredZip([
                .init(name: "1_top.png", data: topClear),
                .init(name: "1_bot.png", data: botClear)
            ])
            stages.append(("仅透明速度卡 (num=1)", 1, zip))
        }

        for (index, stage) in stages.enumerated() {
            appendLog("开始 \(stage.title)，ZIP \(stage.zipData.count) B...")
            do {
                try await sendStage(host: host, port: port, wallpaperNum: stage.wallpaperNum, zipData: stage.zipData)
                appendLog("\(stage.title) 完成")
                if index + 1 < stages.count {
                    appendLog("等待 2.2s 让第一阶段壁纸落盘生效...")
                    try? await Task.sleep(nanoseconds: 2_200_000_000)
                }
            } catch {
                appendLog("推送失败（\(stage.title)）：\(error.localizedDescription)")
                return
            }
        }
        appendLog("壁纸推送流程全部成功，仪表已应用新壁纸")
    }

    private func sendStage(host: String, port: UInt16, wallpaperNum: Int, zipData: Data) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "Wallpaper", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效端口 \(port)"])
        }
        // 1.0.49：只禁止蜂窝，不强制 Wi-Fi 接口，避免仪表热点无外网时推送直接报 ENETDOWN。
        let params = NWParameters.tcp
        params.prohibitExpensivePaths = true
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        let queue = DispatchQueue(label: "zeeno.wallpaper.push")

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            conn.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume()
                case .failed(let err):
                    resumed = true
                    cont.resume(throwing: err)
                case .cancelled:
                    resumed = true
                    cont.resume(throwing: NSError(domain: "Wallpaper", code: -2, userInfo: [NSLocalizedDescriptionKey: "连接已取消"]))
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
        defer { conn.cancel() }

        let md5Hex = Insecure.MD5.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let infoDict: [String: Any] = [
            "action": "displayWallpaperSet",
            "wallpaperNum": wallpaperNum,
            "fileSize": zipData.count,
            "md5": md5Hex
        ]
        let infoJSON = try JSONSerialization.data(withJSONObject: infoDict, options: [])

        appendLog("等待仪表握手确认（wallpaperNum=\(wallpaperNum)）...")
        try await sendAll(packet(.info, payload: infoJSON), on: conn)
        _ = try await receiveFrame(on: conn)

        appendLog("分片发送 \(zipData.count) B (32 KiB chunks)...")
        var offset = 0
        while offset < zipData.count {
            let end = min(offset + chunkSize, zipData.count)
            let chunk = zipData.subdata(in: offset..<end)
            try await sendAll(packet(.slice, payload: chunk), on: conn)
            offset = end
        }

        appendLog("等待仪表校验 ZIP 与 MD5...")
        try await sendAll(packet(.complete), on: conn)

        // 读取 END_ACK / VERIFY
        for _ in 0..<4 {
            let (cmdRaw, payload) = try await receiveFrame(on: conn)
            if cmdRaw == Cmd.verify.rawValue {
                let flag0 = payload.first ?? 0
                appendLog("← VERIFY flag0=\(flag0)")
                try await sendAll(packet(.verify, payload: Data([flag0])), on: conn)
                appendLog("→ VERIFY_ACK (echo flag0=\(flag0))")
                return
            } else if cmdRaw == Cmd.complete.rawValue {
                let flag0 = payload.first ?? 0
                appendLog("← END_ACK (flag0=\(flag0))")
            }
        }
    }

    private func packet(_ cmd: Cmd, payload: Data = Data()) -> Data {
        var out = Data(capacity: headerSize + payload.count)
        out.append(0x00)
        out.append(0x00)
        var c = cmd.rawValue.bigEndian
        Swift.withUnsafeBytes(of: &c) { out.append(contentsOf: $0) }
        var len = UInt32(payload.count).bigEndian
        Swift.withUnsafeBytes(of: &len) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }

    private func sendAll(_ data: Data, on conn: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func receiveExact(_ count: Int, on conn: NWConnection) async throws -> Data {
        var buffer = Data()
        while buffer.count < count {
            let needed = count - buffer.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: needed) { data, _, isComplete, err in
                    if let err {
                        cont.resume(throwing: err)
                        return
                    }
                    if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(throwing: NSError(domain: "Wallpaper", code: -3, userInfo: [NSLocalizedDescriptionKey: "仪表连接已断开（EOF）"]))
                    } else {
                        cont.resume(throwing: NSError(domain: "Wallpaper", code: -4, userInfo: [NSLocalizedDescriptionKey: "读取仪表数据为空"]))
                    }
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }

    private func receiveFrame(on conn: NWConnection) async throws -> (UInt32, Data) {
        let head = Array(try await receiveExact(headerSize, on: conn))
        let cmd = (UInt32(head[2]) << 24) | (UInt32(head[3]) << 16) | (UInt32(head[4]) << 8) | UInt32(head[5])
        let len = Int((UInt32(head[6]) << 24) | (UInt32(head[7]) << 16) | (UInt32(head[8]) << 8) | UInt32(head[9]))
        guard len >= 0, len <= 1024 * 1024 else {
            throw NSError(domain: "Wallpaper", code: -5, userInfo: [NSLocalizedDescriptionKey: "仪表消息体长度异常（\(len)）"])
        }
        let payload = len > 0 ? try await receiveExact(len, on: conn) : Data()
        return (cmd, payload)
    }
}

// MARK: - 相册选择器封装

private struct WallpaperPhotoPicker: UIViewControllerRepresentable {
    let onPicked: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPicked: (UIImage) -> Void
        init(onPicked: @escaping (UIImage) -> Void) {
            self.onPicked = onPicked
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            provider.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
                guard let image = obj as? UIImage else { return }
                DispatchQueue.main.async {
                    self?.onPicked(image)
                }
            }
        }
    }
}

// MARK: - 仪表自定义壁纸与主题设置页

struct DashboardThemeWallpaperView: View {
    @ObservedObject private var store = DashboardThemeStore.shared
    @ObservedObject private var extensionStore = ThemeFeedStore.shared
    @StateObject private var pusher = LinkPhoneWallpaperPusher()

    @State private var showPrimaryPicker = false
    @State private var showSpeedCardPicker = false
    @State private var pushHost = "192.168.0.1"
    @State private var pushMode: WallpaperPushMode = .fullBackgroundAndClearCards
    @State private var speedCardImage: UIImage?
    @State private var rotate180 = false
    @State private var preflight = OTAPreflightSnapshot.capture()

    var body: some View {
        Form {
            Section {
                DashboardThemeLivePreview(store: store)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .listRowBackground(Color.clear)
            } header: {
                Text("投屏仪表实时预览（1024×600）")
            }

            Section {
                if extensionStore.installedThemes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("尚未安装扩展主题")
                            .font(.subheadline.weight(.semibold))
                        Text("在「主题扩展与库源」里从 ZEEWHO 官方主题源安装，或直接导入主题 ZIP 包。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        NavigationLink {
                            ThemeExtensionHubView()
                        } label: {
                            Label("前往主题扩展与库源", systemImage: "square.stack.3d.up")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    let columns = [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
                    ]
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(extensionStore.installedThemes) { item in
                            let fullID = ExternalThemeID.full(item.id)
                            let active = store.selectedClusterThemeID == fullID
                            Button {
                                extensionStore.activate(id: item.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        externalThemeThumbnailView(for: item)
                                            .aspectRatio(1024.0 / 600.0, contentMode: .fill)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        if active {
                                            Text("使用中")
                                                .font(.system(size: 10, weight: .bold))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(Color.accentColor)
                                                .foregroundColor(.white)
                                                .clipShape(Capsule())
                                                .padding(6)
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.subheadline.weight(active ? .bold : .semibold))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text("\(item.author) · v\(item.version) · 扩展主题")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 2)
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(active ? Color.accentColor.opacity(0.10) : Color(.secondarySystemGroupedBackground))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(active ? Color.accentColor : Color.secondary.opacity(0.16), lineWidth: active ? 2 : 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    NavigationLink {
                        ThemeExtensionHubView()
                    } label: {
                        Label("管理扩展主题与主题源", systemImage: "square.stack.3d.up")
                    }
                }
            } header: {
                Text("扩展主题（\(extensionStore.installedThemes.count) 套）")
            } footer: {
                Text("扩展主题点击后立即生效，投屏与预览均由内置 JS 主题运行时实时绘制；预览图取自主题包自带 preview.png。")
            }

            Section {
                let columns = [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ]
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(DashboardThemeCatalog.all) { spec in
                        let active = store.selectedClusterThemeID == spec.id
                        Button {
                            store.setClusterThemeID(spec.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    themeThumbnailView(for: spec)
                                        .aspectRatio(1024.0 / 600.0, contentMode: .fill)
                                        .frame(maxWidth: .infinity)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    if active {
                                        Text("使用中")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(Color(spec.accentPrimary))
                                            .foregroundColor(.black)
                                            .clipShape(Capsule())
                                            .padding(6)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(spec.name)
                                        .font(.subheadline.weight(active ? .bold : .semibold))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Text(spec.shortTag.isEmpty ? spec.subtitle : "\(spec.shortTag) · \(spec.subtitle)")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 2)
                            }
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(active ? Color(spec.accentPrimary).opacity(0.10) : Color(.secondarySystemGroupedBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(active ? Color(spec.accentPrimary) : Color.secondary.opacity(0.16), lineWidth: active ? 2 : 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("主题仪表主题库（\(DashboardThemeCatalog.all.count) 套）")
            } footer: {
                Text("内置极核经典 + 31 套 NinebotDash 风格主题（均已还原为 1:1 原生直绘），点击卡片立即切换并实时预览。")
            }

            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(DashboardThemePreset.allCases) { theme in
                            Button {
                                store.setTheme(theme)
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        Circle()
                                            .fill(theme.backdropColor)
                                            .frame(width: 44, height: 44)
                                        Circle()
                                            .strokeBorder(theme.accentColor, lineWidth: 3)
                                            .frame(width: 44, height: 44)
                                        if store.selectedTheme == theme {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundColor(theme.accentColor)
                                        }
                                    }
                                    Text(theme.title)
                                        .font(.caption2.weight(store.selectedTheme == theme ? .bold : .regular))
                                        .foregroundColor(store.selectedTheme == theme ? theme.accentColor : .secondary)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("投屏仪表主题配色")
            } footer: {
                Text("切换后立即作用于 CarPlay 全屏车机仪表与融合导航仪表的高亮色、光环与底色。")
            }

            Section {
                Button {
                    showPrimaryPicker = true
                } label: {
                    Label("从相册选择壁纸 (自动裁剪 1024×600)", systemImage: "photo.on.rectangle.angled")
                }

                if store.previewUIImage != nil {
                    Toggle("启用自定义投屏壁纸", isOn: Binding(
                        get: { store.wallpaperEnabled },
                        set: { store.setWallpaperEnabled($0) }
                    ))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("背景暗化遮罩")
                            Spacer()
                            Text("\(Int(store.wallpaperDim * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { store.wallpaperDim },
                                set: { store.setWallpaperDim($0) }
                            ),
                            in: 0.0...0.85,
                            step: 0.05
                        )
                    }

                    Button(role: .destructive) {
                        store.clearCustomWallpaper()
                    } label: {
                        Label("清除已选壁纸", systemImage: "trash")
                    }
                }
            } header: {
                Text("投屏仪表自定义壁纸")
            } footer: {
                Text("壁纸会以 Aspect Fill 裁剪为 1024×600 存储在本地；适当提高暗化遮罩可保证行车时车速与电量数字清晰可读。")
            }

            Section {
                HStack {
                    Text("车辆安全状态")
                    Spacer()
                    Text(preflight.obdConnected ? "\(preflight.gearText) · \(preflight.speedText)" : "OBD 未连接")
                        .font(.caption)
                        .foregroundColor(preflight.isParkOrStopped ? .green : .orange)
                }

                Picker("推送模式", selection: $pushMode) {
                    ForEach(WallpaperPushMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(pushMode.description)
                    .font(.caption)
                    .foregroundColor(.secondary)

                if pushMode == .homeAndCard {
                    Button {
                        showSpeedCardPicker = true
                    } label: {
                        HStack {
                            Label("选择速度卡图片 1_bot.png (可选)", systemImage: "rectangle.bottomthird.inset.filled")
                            Spacer()
                            Text(speedCardImage == nil ? "默认 α=3 透明" : "已选自定义")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Toggle("旋转 180°（倒装仪表适用）", isOn: $rotate180)

                HStack {
                    Text("车机 IP (:10950)")
                    Spacer()
                    TextField("192.168.0.1", text: $pushHost)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .foregroundColor(.secondary)
                }

                Text(pusher.probeSummary)
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button {
                    preflight = OTAPreflightSnapshot.capture()
                    pusher.probe10950(host: pushHost)
                } label: {
                    Label("检测 :10950 连接", systemImage: "antenna.radiowaves.left.and.right")
                }

                Button {
                    Task {
                        await pusher.push(
                            host: pushHost,
                            mode: pushMode,
                            primaryImage: store.previewUIImage,
                            speedCardImage: speedCardImage,
                            rotate180: rotate180
                        )
                    }
                } label: {
                    if pusher.isPushing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在推送壁纸到实车仪表...")
                        }
                    } else {
                        Label("推送壁纸到实车仪表 (:10950)", systemImage: "paperplane.fill")
                    }
                }
                .disabled(pusher.isPushing || (pushMode != .clearSpeedCardOnly && store.previewUIImage == nil))

                if !pusher.logs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(pusher.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("实车仪表壁纸直推（LinkPhone :10950）")
            } footer: {
                Text("需连接车机默认热点（192.168.0.x），保持 P 挡静止且电量 ≥ 20%。")
            }
        }
        .navigationTitle("仪表自定义壁纸与主题")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPrimaryPicker) {
            WallpaperPhotoPicker { img in
                store.saveCustomWallpaper(img)
            }
        }
        .sheet(isPresented: $showSpeedCardPicker) {
            WallpaperPhotoPicker { img in
                speedCardImage = img
            }
        }
        .onAppear {
            preflight = OTAPreflightSnapshot.capture()
        }
    }

    @ViewBuilder
    private func externalThemeThumbnailView(for item: InstalledExternalTheme) -> some View {
        if let uiImg = ExternalThemeRegistry.shared.previewImage(for: item) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFill()
        } else if let urlString = item.remotePreviewURL, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    externalThemePlaceholder
                }
            }
        } else {
            externalThemePlaceholder
        }
    }

    private var externalThemePlaceholder: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.10, blue: 0.13),
                                    Color(red: 0.02, green: 0.03, blue: 0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 4) {
                Image(systemName: "tv")
                    .font(.title3)
                Text("扩展主题")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundColor(.white.opacity(0.7))
        }
    }

    @ViewBuilder
    private func themeThumbnailView(for spec: DashboardClusterSpec) -> some View {
        if let uiImg = DashboardThemeThumbnailCache.shared.image(for: spec.id) {
            Image(uiImage: uiImg)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color(spec.bgColor)
                RadialGradient(
                    colors: [Color(spec.accentPrimary).opacity(0.45), .clear],
                    center: .center,
                    startRadius: 4,
                    endRadius: 80
                )
                VStack(spacing: 2) {
                    Text("88")
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .foregroundColor(spec.isDark ? .white : .black)
                    Text("km/h")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color(spec.accentPrimary))
                }
            }
        }
    }
}

// MARK: - 主题缩略图内存缓存（避免滚动/刷新时反复从磁盘解码）

private final class DashboardThemeThumbnailCache {
    static let shared = DashboardThemeThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(for specID: String) -> UIImage? {
        let key = specID as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let path = Bundle.main.path(forResource: specID, ofType: "jpg", inDirectory: "ThemeAssets/previews")
            ?? Bundle.main.path(forResource: specID, ofType: "jpg"),
              let image = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - 投屏仪表实时预览（独立视图刷新，避免 0.5s 刷新整页主题列表）

private struct DashboardThemeLivePreview: View {
    @ObservedObject var store: DashboardThemeStore
    @State private var renderer = ZeehoUltraRenderer()
    @State private var previewImage: UIImage?
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let previewImage {
                Image(uiImage: previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1024.0 / 600.0, contentMode: .fit)
                    .background(store.selectedTheme.backdropColor)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(store.selectedTheme.accentColor.opacity(0.45), lineWidth: 1)
                    )
            } else {
                placeholderCard
            }
        }
        .onAppear { refresh() }
        .onChange(of: store.selectedClusterThemeID) { _ in refresh() }
        .onChange(of: store.selectedTheme) { _ in refresh() }
        .onChange(of: store.wallpaperEnabled) { _ in refresh() }
        .onChange(of: store.wallpaperDim) { _ in refresh() }
        .onChange(of: store.version) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .zeenoDashboardThemeDidChange)) { _ in
            refresh()
        }
        .onReceive(timer) { _ in
            guard ExternalThemeID.isExternal(store.selectedClusterThemeID) else { return }
            refresh()
        }
    }

    private func refresh() {
        previewImage = renderer.renderThemePreviewImage(clusterThemeID: store.selectedClusterThemeID)
    }

    private var placeholderCard: some View {
        let theme = store.selectedTheme
        return ZStack {
            theme.backdropColor
            if store.wallpaperEnabled, let img = store.previewUIImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                Color.black.opacity(store.wallpaperDim)
            } else {
                RadialGradient(
                    colors: [theme.accentColor.opacity(0.28), .clear],
                    center: .center,
                    startRadius: 10,
                    endRadius: 160
                )
            }

            VStack(spacing: 8) {
                HStack {
                    Text("P 挡 · READY")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.secondaryColor.opacity(0.22))
                        .foregroundColor(theme.secondaryColor)
                        .clipShape(Capsule())
                    Spacer()
                    Text(theme.title)
                        .font(.caption2.bold())
                        .foregroundColor(theme.accentColor)
                }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("88")
                        .font(.system(size: 46, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                    Text("km/h")
                        .font(.caption.bold())
                        .foregroundColor(theme.accentColor)
                }
                Spacer()
                HStack {
                    Text("SOC 86%")
                        .font(.caption.bold())
                        .foregroundColor(theme.secondaryColor)
                    Spacer()
                    Text("TRIP 42.6 km")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white.opacity(0.85))
                }
            }
            .padding(14)
        }
        .frame(height: 176)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(theme.accentColor.opacity(0.45), lineWidth: 1)
        )
    }
}
