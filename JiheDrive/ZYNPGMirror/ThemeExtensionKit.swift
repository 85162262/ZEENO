import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - 外部主题库源与扩展包管理

struct ThemeFeedSource: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var urlString: String
    var enabled: Bool
    var lastFetchedAt: Date?
    var themeCount: Int
    var lastError: String?

    static let defaultZeewhoURL = "https://raw.githubusercontent.com/zeewho-labs/themes/main/feed.json"

    static func defaultSources() -> [ThemeFeedSource] {
        [
            ThemeFeedSource(
                id: UUID(),
                name: "Zeewho Labs 主题源",
                urlString: defaultZeewhoURL,
                enabled: true,
                lastFetchedAt: nil,
                themeCount: 0,
                lastError: nil
            )
        ]
    }
}

struct RemoteThemeEntry: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let author: String
    let version: String
    let summary: String
    let previewURL: String?
    let downloadURL: String?
    let sourceName: String
}

struct InstalledExternalTheme: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let author: String
    let version: String
    let localPath: String
    let installedAt: Date
    let originURL: String?
    let packageDirectory: String?
    let remotePreviewURL: String?

    init(id: String, name: String, author: String, version: String,
         localPath: String, installedAt: Date, originURL: String?,
         packageDirectory: String? = nil, remotePreviewURL: String? = nil) {
        self.id = id
        self.name = name
        self.author = author
        self.version = version
        self.localPath = localPath
        self.installedAt = installedAt
        self.originURL = originURL
        self.packageDirectory = packageDirectory
        self.remotePreviewURL = remotePreviewURL
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, author, version, localPath, installedAt, originURL
        case packageDirectory, remotePreviewURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        author = try c.decode(String.self, forKey: .author)
        version = try c.decode(String.self, forKey: .version)
        localPath = try c.decode(String.self, forKey: .localPath)
        installedAt = try c.decode(Date.self, forKey: .installedAt)
        originURL = try c.decodeIfPresent(String.self, forKey: .originURL)
        packageDirectory = try c.decodeIfPresent(String.self, forKey: .packageDirectory)
        remotePreviewURL = try c.decodeIfPresent(String.self, forKey: .remotePreviewURL)
    }
}

final class ThemeFeedStore: ObservableObject {
    static let shared = ThemeFeedStore()

    private enum Keys {
        static let sources = "zeeno.themeExt.sources"
        static let installed = "zeeno.themeExt.installed"
        static let activeThemeID = "zeeno.themeExt.activeID"
    }

    @Published var sources: [ThemeFeedSource] = [] {
        didSet { saveSources() }
    }
    @Published private(set) var remoteThemes: [RemoteThemeEntry] = []
    @Published private(set) var installedThemes: [InstalledExternalTheme] = [] {
        didSet { saveInstalled() }
    }
    @Published var activeExternalThemeID: String? {
        didSet { UserDefaults.standard.set(activeExternalThemeID, forKey: Keys.activeThemeID) }
    }
    @Published private(set) var isRefreshing = false

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    private init() {
        load()
    }

    var themesDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("ZEENOThemes", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func addSource(name: String, urlString: String) -> String? {
        let cleanedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleanedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return "请输入有效的 http/https 主题源链接"
        }
        if sources.contains(where: { $0.urlString.caseInsensitiveCompare(cleanedURL) == .orderedSame }) {
            return "该主题源已存在"
        }
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (url.host ?? "自定义主题源")
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        sources.append(ThemeFeedSource(
            id: UUID(),
            name: displayName,
            urlString: cleanedURL,
            enabled: true,
            lastFetchedAt: nil,
            themeCount: 0,
            lastError: nil
        ))
        return nil
    }

    func removeSources(at offsets: IndexSet) {
        for idx in offsets.sorted(by: >) where sources.indices.contains(idx) {
            sources.remove(at: idx)
        }
    }

    func toggleSource(id: UUID) {
        guard let idx = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[idx].enabled.toggle()
    }

    @MainActor
    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var aggregated: [RemoteThemeEntry] = []
        var updatedSources = sources

        for idx in updatedSources.indices {
            guard updatedSources[idx].enabled else { continue }
            guard let rawURL = URL(string: updatedSources[idx].urlString) else {
                updatedSources[idx].lastError = "URL 无效"
                continue
            }
            let fetchURL = GitHubProxyManager.shared.rewrittenURL(from: rawURL)
            do {
                let (data, resp) = try await session.data(from: fetchURL)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    updatedSources[idx].lastError = "HTTP \(code)"
                    continue
                }
                let parsed = Self.parseFeed(data: data, sourceName: updatedSources[idx].name, baseURL: rawURL)
                updatedSources[idx].themeCount = parsed.count
                updatedSources[idx].lastFetchedAt = Date()
                updatedSources[idx].lastError = nil
                aggregated.append(contentsOf: parsed)
            } catch {
                updatedSources[idx].lastError = error.localizedDescription
            }
        }

        var seen = Set<String>()
        remoteThemes = aggregated.filter { seen.insert($0.id).inserted }
        sources = updatedSources
    }

    func downloadAndInstall(_ entry: RemoteThemeEntry) async throws -> InstalledExternalTheme {
        guard let rawStr = entry.downloadURL, let rawURL = URL(string: rawStr) else {
            throw NSError(domain: "ThemeFeedStore", code: -1, userInfo: [NSLocalizedDescriptionKey: "该主题未提供下载地址"])
        }
        let targetURL = GitHubProxyManager.shared.rewrittenURL(from: rawURL)
        let (tmpURL, resp) = try await session.download(from: targetURL)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw NSError(domain: "ThemeFeedStore", code: code, userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(code)）"])
        }
        let ext = rawURL.pathExtension.isEmpty ? "zip" : rawURL.pathExtension
        let safeID = entry.id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let destURL = themesDirectory.appendingPathComponent("\(safeID).\(ext)")
        let fm = FileManager.default
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.moveItem(at: tmpURL, to: destURL)

        let pkgDir = themesDirectory.appendingPathComponent("\(safeID)_pkg", isDirectory: true)
        var extractedRoot: URL?
        if ext.lowercased() == "zip" {
            extractedRoot = try ThemePackageExtractor.extract(zipURL: destURL, to: pkgDir)
        }
        var manifestName: String?
        var manifestVersion: String?
        var manifestAuthor: String?
        if let root = extractedRoot,
           let loaded = ThemeManifestLoader.load(from: root, fallbackID: entry.id, fallbackName: entry.name) {
            manifestName = loaded.name
            manifestVersion = loaded.version
            manifestAuthor = loaded.author
        }
        ExternalThemeRegistry.shared.reload()
        let installed = InstalledExternalTheme(
            id: entry.id,
            name: manifestName ?? entry.name,
            author: manifestAuthor ?? entry.author,
            version: manifestVersion ?? entry.version,
            localPath: destURL.path,
            installedAt: Date(),
            originURL: rawStr,
            packageDirectory: extractedRoot?.path,
            remotePreviewURL: entry.previewURL
        )
        await MainActor.run {
            self.installedThemes.removeAll { $0.id == installed.id }
            self.installedThemes.insert(installed, at: 0)
            self.activeExternalThemeID = installed.id
            DashboardThemeStore.shared.setClusterThemeID(ExternalThemeID.full(installed.id))
        }
        return installed
    }

    func importLocalFile(from url: URL) throws -> InstalledExternalTheme {
        let fm = FileManager.default
        let ext = url.pathExtension.lowercased().isEmpty ? "zip" : url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent
        let id = "local-\(UUID().uuidString.prefix(8))"
        let destURL = themesDirectory.appendingPathComponent("\(id).\(ext)")
        try fm.copyItem(at: url, to: destURL)

        guard ext == "zip" else {
            try? fm.removeItem(at: destURL)
            throw NSError(domain: "ThemeFeedStore", code: -2, userInfo: [NSLocalizedDescriptionKey: "请导入包含 manifest.json 与 theme.js 的主题 ZIP 包"])
        }
        let pkgDir = themesDirectory.appendingPathComponent("\(id)_pkg", isDirectory: true)
        let root = try ThemePackageExtractor.extract(zipURL: destURL, to: pkgDir)
        let loaded = ThemeManifestLoader.load(from: root, fallbackID: id, fallbackName: baseName)
        ExternalThemeRegistry.shared.reload()
        let installed = InstalledExternalTheme(
            id: loaded?.id ?? id,
            name: loaded?.name ?? baseName,
            author: loaded?.author ?? "本地导入",
            version: loaded?.version ?? "1.0",
            localPath: destURL.path,
            installedAt: Date(),
            originURL: nil,
            packageDirectory: root.path,
            remotePreviewURL: nil
        )
        installedThemes.insert(installed, at: 0)
        activeExternalThemeID = installed.id
        let fullID = ExternalThemeID.full(installed.id)
        Task { @MainActor in
            DashboardThemeStore.shared.setClusterThemeID(fullID)
        }
        return installed
    }

    func uninstall(id: String) {
        let fullID = ExternalThemeID.full(id)
        if let idx = installedThemes.firstIndex(where: { $0.id == id }) {
            let record = installedThemes[idx]
            try? FileManager.default.removeItem(atPath: record.localPath)
            if let pkgDir = record.packageDirectory {
                try? FileManager.default.removeItem(atPath: pkgDir)
            }
            let safeID = id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            let legacyDir = themesDirectory.appendingPathComponent("\(safeID)_pkg", isDirectory: true)
            try? FileManager.default.removeItem(at: legacyDir)
            let legacyZip = themesDirectory.appendingPathComponent("\(safeID).zip")
            try? FileManager.default.removeItem(at: legacyZip)
            if let files = try? FileManager.default.contentsOfDirectory(at: themesDirectory, includingPropertiesForKeys: nil) {
                for file in files where file.pathExtension.lowercased() == "zip" {
                    let stem = file.deletingPathExtension().lastPathComponent
                    if stem == safeID || stem == id {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            }
            installedThemes.remove(at: idx)
        }
        ExternalThemeRegistry.shared.reload()
        if activeExternalThemeID == id {
            activeExternalThemeID = nil
        }
        if DashboardThemeStore.shared.selectedClusterThemeID == fullID {
            Task { @MainActor in
                DashboardThemeStore.shared.setClusterThemeID("classic")
            }
        }
    }

    @MainActor
    func activate(id: String) {
        guard installedThemes.contains(where: { $0.id == id }) else { return }
        activeExternalThemeID = id
        DashboardThemeStore.shared.setClusterThemeID(ExternalThemeID.full(id))
    }

    /// 容错解析不同结构的主题 feed.json（支持顶层数组或 themes / items / packages / list 键）。
    static func parseFeed(data: Data, sourceName: String, baseURL: URL) -> [RemoteThemeEntry] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rawList: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            rawList = arr
        } else if let dict = json as? [String: Any] {
            rawList = (dict["themes"] as? [[String: Any]])
                ?? (dict["items"] as? [[String: Any]])
                ?? (dict["packages"] as? [[String: Any]])
                ?? (dict["list"] as? [[String: Any]])
                ?? []
        } else {
            return []
        }

        return rawList.compactMap { item in
            let name = firstString(item, keys: ["name", "title", "displayName"]) ?? ""
            guard !name.isEmpty else { return nil }
            let id = firstString(item, keys: ["id", "slug", "identifier"]) ?? "\(sourceName)-\(name)"
            let author = firstString(item, keys: ["author", "creator", "maintainer"]) ?? "社区作者"
            let version = firstString(item, keys: ["version", "ver", "tag"]) ?? "1.0"
            let summary = firstString(item, keys: ["description", "summary", "subtitle", "note"]) ?? ""
            let previewRaw = firstString(item, keys: ["preview", "previewUrl", "preview_url", "thumbnail", "cover", "image"])
            let downloadRaw = firstString(item, keys: ["downloadUrl", "download_url", "url", "zipUrl", "zip_url", "package", "packageUrl", "file"])
            return RemoteThemeEntry(
                id: id,
                name: name,
                author: author,
                version: version,
                summary: summary,
                previewURL: resolveURLString(previewRaw, relativeTo: baseURL),
                downloadURL: resolveURLString(downloadRaw, relativeTo: baseURL),
                sourceName: sourceName
            )
        }
    }

    private static func firstString(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = dict[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
        }
        return nil
    }

    private static func resolveURLString(_ raw: String?, relativeTo baseURL: URL) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return raw
        }
        return URL(string: raw, relativeTo: baseURL)?.absoluteString
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Keys.sources),
           let decoded = try? JSONDecoder().decode([ThemeFeedSource].self, from: data),
           !decoded.isEmpty {
            sources = decoded
        } else {
            sources = ThemeFeedSource.defaultSources()
        }
        if let data = UserDefaults.standard.data(forKey: Keys.installed),
           let decoded = try? JSONDecoder().decode([InstalledExternalTheme].self, from: data) {
            let normalized = decoded.map { normalizeInstalledRecord($0) }
            installedThemes = normalized
            if normalized != decoded {
                saveInstalled()
            }
        }
        activeExternalThemeID = UserDefaults.standard.string(forKey: Keys.activeThemeID)
    }

    /// iOS 更新/重装后数据容器 UUID 可能变化，旧记录里的绝对路径会失效。
    /// 这里按主题 ID 在当前容器 ZEENOThemes 目录重新定位已解压目录和 ZIP，避免升级后扩展主题全部加载失败。
    private func normalizeInstalledRecord(_ record: InstalledExternalTheme) -> InstalledExternalTheme {
        let fm = FileManager.default
        let dir = themesDirectory
        let safeID = record.id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let currentPkg = dir.appendingPathComponent("\(safeID)_pkg", isDirectory: true)
        let currentZip = dir.appendingPathComponent("\(safeID).zip")

        func hasManifest(_ path: String) -> Bool {
            fm.fileExists(atPath: URL(fileURLWithPath: path).appendingPathComponent("manifest.json").path)
        }

        var localPath = record.localPath
        if !fm.fileExists(atPath: localPath) {
            if fm.fileExists(atPath: currentZip.path) {
                localPath = currentZip.path
            } else if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
                      let match = files.first(where: {
                          $0.pathExtension.lowercased() == "zip"
                              && ($0.deletingPathExtension().lastPathComponent == safeID
                                  || $0.deletingPathExtension().lastPathComponent == record.id)
                      }) {
                localPath = match.path
            }
        }

        var packageDirectory = record.packageDirectory
        if let dirPath = packageDirectory, !hasManifest(dirPath) {
            packageDirectory = hasManifest(currentPkg.path) ? currentPkg.path : nil
        }
        if packageDirectory == nil, hasManifest(currentPkg.path) {
            packageDirectory = currentPkg.path
        }

        if localPath == record.localPath, packageDirectory == record.packageDirectory {
            return record
        }
        return InstalledExternalTheme(
            id: record.id,
            name: record.name,
            author: record.author,
            version: record.version,
            localPath: localPath,
            installedAt: record.installedAt,
            originURL: record.originURL,
            packageDirectory: packageDirectory,
            remotePreviewURL: record.remotePreviewURL
        )
    }

    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: Keys.sources)
        }
    }

    private func saveInstalled() {
        if let data = try? JSONEncoder().encode(installedThemes) {
            UserDefaults.standard.set(data, forKey: Keys.installed)
        }
    }
}

// MARK: - 可视化自定义 HUD 布局模型与渲染

enum CustomHUDWidgetKind: String, CaseIterable, Codable, Identifiable, Hashable {
    case speed
    case soc
    case power
    case voltage
    case range
    case clock
    case temp
    case tire

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speed: return "车速"
        case .soc: return "电量"
        case .power: return "功率"
        case .voltage: return "电压"
        case .range: return "续航"
        case .clock: return "时间"
        case .temp: return "温度"
        case .tire: return "胎压"
        }
    }

    var sampleText: String {
        switch self {
        case .speed: return "48 km/h"
        case .soc: return "86%"
        case .power: return "1.4 kW"
        case .voltage: return "79.8 V"
        case .range: return "92 km"
        case .clock: return "18:24"
        case .temp: return "26°C"
        case .tire: return "2.4 / 2.6"
        }
    }
}

struct CustomHUDWidgetConfig: Codable, Identifiable, Equatable {
    var kind: CustomHUDWidgetKind
    var xRatio: Double   // 0...1 相对画布宽度
    var yRatio: Double   // 0...1 相对画布高度
    var scale: Double    // 0.6...1.8
    var visible: Bool
    var accentHex: String

    var id: String { kind.rawValue }
}

final class CustomHUDLayoutStore: ObservableObject {
    static let shared = CustomHUDLayoutStore()

    private enum Keys {
        static let enabled = "zeeno.customHUD.enabled"
        static let widgets = "zeeno.customHUD.widgets"
    }

    @Published var overlayEnabled: Bool {
        didSet { UserDefaults.standard.set(overlayEnabled, forKey: Keys.enabled) }
    }
    @Published var widgets: [CustomHUDWidgetConfig] = [] {
        didSet { save() }
    }

    private init() {
        self.overlayEnabled = UserDefaults.standard.bool(forKey: Keys.enabled)
        if let data = UserDefaults.standard.data(forKey: Keys.widgets),
           let decoded = try? JSONDecoder().decode([CustomHUDWidgetConfig].self, from: data),
           !decoded.isEmpty {
            self.widgets = decoded
        } else {
            self.widgets = Self.defaultWidgets()
        }
    }

    static func defaultWidgets() -> [CustomHUDWidgetConfig] {
        [
            CustomHUDWidgetConfig(kind: .speed, xRatio: 0.50, yRatio: 0.45, scale: 1.5, visible: true, accentHex: "#FFFFFF"),
            CustomHUDWidgetConfig(kind: .soc, xRatio: 0.82, yRatio: 0.25, scale: 1.1, visible: true, accentHex: "#34C759"),
            CustomHUDWidgetConfig(kind: .power, xRatio: 0.18, yRatio: 0.25, scale: 1.0, visible: true, accentHex: "#38BDF8"),
            CustomHUDWidgetConfig(kind: .voltage, xRatio: 0.18, yRatio: 0.55, scale: 0.9, visible: true, accentHex: "#F59E0B"),
            CustomHUDWidgetConfig(kind: .range, xRatio: 0.82, yRatio: 0.55, scale: 1.0, visible: true, accentHex: "#34C759"),
            CustomHUDWidgetConfig(kind: .clock, xRatio: 0.50, yRatio: 0.12, scale: 0.9, visible: true, accentHex: "#E5E7EB"),
            CustomHUDWidgetConfig(kind: .temp, xRatio: 0.22, yRatio: 0.84, scale: 0.9, visible: false, accentHex: "#FB7185"),
            CustomHUDWidgetConfig(kind: .tire, xRatio: 0.78, yRatio: 0.84, scale: 0.9, visible: false, accentHex: "#A78BFA"),
        ]
    }

    func resetDefaults() {
        widgets = Self.defaultWidgets()
    }

    func updatePosition(kind: CustomHUDWidgetKind, xRatio: Double, yRatio: Double) {
        guard let idx = widgets.firstIndex(where: { $0.kind == kind }) else { return }
        widgets[idx].xRatio = max(0.08, min(0.92, xRatio))
        widgets[idx].yRatio = max(0.08, min(0.92, yRatio))
    }

    /// 供 CoreGraphics 仪表渲染器直接叠加自定义 HUD 组件。
    func drawOverlay(in ctx: CGContext, canvasSize: CGSize, values: [CustomHUDWidgetKind: String]) {
        guard overlayEnabled else { return }
        UIGraphicsPushContext(ctx)
        for w in widgets where w.visible {
            let text = values[w.kind] ?? w.kind.sampleText
            let fontSize = CGFloat(22 * w.scale)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: Self.colorFromHex(w.accentHex),
            ]
            let size = (text as NSString).size(withAttributes: attrs)
            let cx = CGFloat(w.xRatio) * canvasSize.width
            let cy = CGFloat(w.yRatio) * canvasSize.height
            let drawRect = CGRect(x: cx - size.width / 2, y: cy - size.height / 2, width: size.width, height: size.height)
            (text as NSString).draw(in: drawRect, withAttributes: attrs)
        }
        UIGraphicsPopContext()
    }

    static func colorFromHex(_ hex: String) -> UIColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(widgets) {
            UserDefaults.standard.set(data, forKey: Keys.widgets)
        }
    }
}
