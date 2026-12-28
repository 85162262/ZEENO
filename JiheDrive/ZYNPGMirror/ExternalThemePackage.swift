import Foundation
import UIKit

// MARK: - 扩展主题标识

enum ExternalThemeID {
    static let prefix = "external::"

    static func full(_ rawID: String) -> String {
        rawID.hasPrefix(prefix) ? rawID : prefix + rawID
    }

    static func raw(from themeID: String) -> String? {
        guard themeID.hasPrefix(prefix) else { return nil }
        let value = String(themeID.dropFirst(prefix.count))
        return value.isEmpty ? nil : value
    }

    static func isExternal(_ themeID: String) -> Bool {
        themeID.hasPrefix(prefix)
    }
}

// MARK: - 扩展主题包（解压后的 manifest + theme.js + assets）

struct ExternalThemePackage {
    let id: String
    let name: String
    let shortTag: String
    let author: String
    let version: String
    let summary: String
    let appearance: String
    let entryFile: String
    let script: String
    let rootURL: URL
    let previewURL: URL?
    let settingsDefaults: [String: Any]
    let preferredFPS: Double
    let referenceWidth: Double
    let referenceHeight: Double

    var previewImage: UIImage? {
        guard let previewURL else { return nil }
        return UIImage(contentsOfFile: previewURL.path)
    }

    var previewCGImage: CGImage? {
        previewImage?.cgImage
    }

    func payload(revision: Int = 1) -> [String: Any] {
        let settingsData = (try? JSONSerialization.data(withJSONObject: settingsDefaults, options: [])) ?? Data("{}".utf8)
        let settingsJSON = String(data: settingsData, encoding: .utf8) ?? "{}"
        return [
            "themeId": id,
            "runtimeKey": id,
            "revision": revision,
            "script": script,
            "frameworkJs": "",
            "settingsJson": settingsJSON,
            "width": referenceWidth,
            "height": referenceHeight,
            "pixelWidth": referenceWidth,
            "pixelHeight": referenceHeight,
            "screenId": "carplay",
            "isPreview": false,
            "showScreenInfo": false,
            "overlayHandledByHost": true
        ]
    }
}

// MARK: - 主题包解压与清单解析

enum ThemePackageError: LocalizedError {
    case emptyZip
    case missingManifest
    case missingScript
    case invalidPath
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .emptyZip: return "主题包为空或不是有效的 ZIP"
        case .missingManifest: return "主题包缺少 manifest.json"
        case .missingScript: return "主题包缺少 theme.js 入口脚本"
        case .invalidPath: return "主题包包含非法路径"
        case .tooLarge: return "主题包解压后体积过大，已拦截"
        }
    }
}

enum ThemePackageExtractor {
    private static let maxTotalBytes = 180 * 1024 * 1024
    private static let maxEntries = 2_500

    /// 解压 ZIP 到指定目录，自动去掉统一的外层文件夹，返回包含 manifest.json 的根目录。
    @discardableResult
    static func extract(zipURL: URL, to destination: URL) throws -> URL {
        let data = try Data(contentsOf: zipURL)
        guard let entries = MiniZip.entries(data), !entries.isEmpty else {
            throw ThemePackageError.emptyZip
        }
        guard entries.count <= maxEntries else {
            throw ThemePackageError.tooLarge
        }

        let normalized = entries.map { entry -> (MiniZip.Entry, String) in
            let cleaned = entry.name
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return (entry, cleaned)
        }

        // 检测统一外层目录：若 manifest.json 不在根部，则按含 manifest.json 的最短路径剥离第一层。
        var stripPrefix = ""
        let hasRootManifest = normalized.contains { $0.1 == "manifest.json" }
        if !hasRootManifest {
            let manifestPaths = normalized
                .map(\.1)
                .filter { $0.hasSuffix("/manifest.json") }
                .sorted { $0.count < $1.count }
            if let firstPath = manifestPaths.first {
                let parts = firstPath.split(separator: "/")
                if parts.count >= 2 {
                    let prefix = parts[0] + "/"
                    let allUnderPrefix = normalized.allSatisfy { item in
                        let path = item.1
                        return path.isEmpty || path.hasPrefix(prefix) || path.hasPrefix("__MACOSX/") || path.hasSuffix(".DS_Store")
                    }
                    if allUnderPrefix {
                        stripPrefix = String(prefix)
                    }
                }
            }
        }

        let fm = FileManager.default
        let destPath = destination.standardizedFileURL.path
        if fm.fileExists(atPath: destPath) {
            try fm.removeItem(at: destination)
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        var totalBytes = 0
        for (entry, originalName) in normalized {
            var name = originalName
            if !stripPrefix.isEmpty, name.hasPrefix(stripPrefix) {
                name = String(name.dropFirst(stripPrefix.count))
            }
            if name.isEmpty || name.hasPrefix("__MACOSX/") || name.hasSuffix(".DS_Store") {
                continue
            }
            guard !name.hasPrefix("/"), !name.contains("../"), !name.contains("/../"), name != ".." else {
                throw ThemePackageError.invalidPath
            }
            if entry.uncompressedSize > maxTotalBytes {
                throw ThemePackageError.tooLarge
            }
            totalBytes += entry.uncompressedSize
            guard totalBytes <= maxTotalBytes else {
                throw ThemePackageError.tooLarge
            }

            let targetURL = destination.appendingPathComponent(name).standardizedFileURL
            guard targetURL.path == destPath || targetURL.path.hasPrefix(destPath + "/") else {
                throw ThemePackageError.invalidPath
            }
            if entry.name.hasSuffix("/") || name.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }
            guard let payload = MiniZip.extract(entry, from: data) else {
                throw ThemePackageError.emptyZip
            }
            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: targetURL, options: .atomic)
        }

        if fm.fileExists(atPath: destination.appendingPathComponent("manifest.json").path) {
            return destination
        }
        if let nested = findManifestDirectory(in: destination, depth: 0) {
            return nested
        }
        throw ThemePackageError.missingManifest
    }

    private static func findManifestDirectory(in dir: URL, depth: Int) -> URL? {
        guard depth <= 2 else { return nil }
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) {
            return dir
        }
        let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir, let found = findManifestDirectory(in: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}

enum ThemeManifestLoader {
    static func load(from rootURL: URL, fallbackID: String, fallbackName: String) -> ExternalThemePackage? {
        let manifestURL = rootURL.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        let id = (json["id"] as? String)?.trimmedNonEmpty ?? fallbackID
        let name = (json["name"] as? String)?.trimmedNonEmpty ?? fallbackName
        let shortTag = (json["shortTag"] as? String)?.trimmedNonEmpty ?? name
        let author = (json["author"] as? String)?.trimmedNonEmpty ?? "未知作者"
        let version = (json["version"] as? String)?.trimmedNonEmpty ?? "1.0"
        let summary = (json["description"] as? String)?.trimmedNonEmpty ?? ""
        let appearance = (json["appearance"] as? String)?.trimmedNonEmpty ?? "dark"

        let candidateEntries: [String] = {
            var list: [String] = []
            if let entry = (json["entry"] as? String)?.trimmedNonEmpty {
                list.append(entry)
            }
            list.append(contentsOf: ["theme.js", "index.js", "main.js"])
            return list
        }()
        let fm = FileManager.default
        var entryFile: String?
        var script: String?
        for candidate in candidateEntries {
            let url = rootURL.appendingPathComponent(candidate)
            if fm.fileExists(atPath: url.path), let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                entryFile = candidate
                script = text
                break
            }
        }
        guard let entryFile, let script else { return nil }

        let previewName = (json["preview"] as? String)?.trimmedNonEmpty ?? "preview.png"
        var previewURL: URL?
        let previewCandidate = rootURL.appendingPathComponent(previewName)
        if fm.fileExists(atPath: previewCandidate.path) {
            previewURL = previewCandidate
        } else if let legacy = ["preview.png", "preview.jpg", "preview.jpeg"].map({ rootURL.appendingPathComponent($0) }).first(where: { fm.fileExists(atPath: $0.path) }) {
            previewURL = legacy
        }

        let capabilities = json["capabilities"] as? [String: Any]
        let preferredFPS = (capabilities?["preferredFps"] as? NSNumber)?.doubleValue ?? 30
        let reference = json["referenceSize"] as? [String: Any]
        let refW = (reference?["width"] as? NSNumber)?.doubleValue ?? 1024
        let refH = (reference?["height"] as? NSNumber)?.doubleValue ?? 600

        var settings: [String: Any] = [:]
        if let rawSettings = json["settings"] as? [[String: Any]] {
            for item in rawSettings {
                guard let key = item["key"] as? String, !key.isEmpty else { continue }
                if let value = jsonSafeValue(item["default"]) {
                    settings[key] = value
                    continue
                }
                switch (item["type"] as? String)?.lowercased() ?? "" {
                case "bool": settings[key] = false
                case "number": settings[key] = (item["min"] as? NSNumber)?.doubleValue ?? 0
                case "color": settings[key] = "#FFFFFF"
                case "select": settings[key] = (item["options"] as? [Any])?.first.flatMap(jsonSafeValue) ?? ""
                default: settings[key] = ""
                }
            }
        }

        return ExternalThemePackage(
            id: id,
            name: name,
            shortTag: shortTag,
            author: author,
            version: version,
            summary: summary,
            appearance: appearance,
            entryFile: entryFile,
            script: script,
            rootURL: rootURL.standardizedFileURL,
            previewURL: previewURL,
            settingsDefaults: settings,
            preferredFPS: preferredFPS,
            referenceWidth: max(320, refW),
            referenceHeight: max(200, refH)
        )
    }

    private static func jsonSafeValue(_ value: Any?) -> Any? {
        switch value {
        case let v as String: return v
        case let v as NSNumber: return v
        case let v as Bool: return v
        case let v as Int: return v
        case let v as Double: return v
        default: return nil
        }
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// MARK: - 已安装扩展主题包仓库（线程安全，供 CarPlay 渲染线程读取）

final class ExternalThemeRegistry {
    static let shared = ExternalThemeRegistry()

    private let lock = NSLock()
    private let loadLock = NSLock()
    private var cache: [String: ExternalThemePackage] = [:]
    private let previewCache = NSCache<NSString, UIImage>()
    private let installedKey = "zeeno.themeExt.installed"

    private init() {}

    func reload() {
        loadLock.lock()
        lock.lock()
        cache.removeAll()
        lock.unlock()
        previewCache.removeAllObjects()
        loadLock.unlock()
    }

    func package(for themeID: String) -> ExternalThemePackage? {
        guard let rawID = ExternalThemeID.raw(from: themeID) else { return nil }
        return package(rawID: rawID)
    }

    func package(rawID: String) -> ExternalThemePackage? {
        lock.lock()
        if let cached = cache[rawID] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // 单飞加载：避免主线程缩略图加载与后台投屏渲染同时解压同一主题包，
        // 互相删除/重建同一个 _pkg 目录导致 manifest 读取失败。
        loadLock.lock()
        defer { loadLock.unlock() }

        lock.lock()
        if let cached = cache[rawID] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let record = installedRecord(rawID: rawID) else { return nil }
        guard let root = ensurePackageDirectory(for: record),
              let pkg = ThemeManifestLoader.load(from: root, fallbackID: record.id, fallbackName: record.name) else {
            return nil
        }
        lock.lock()
        cache[rawID] = pkg
        lock.unlock()
        return pkg
    }

    func previewImage(forThemeID themeID: String) -> UIImage? {
        guard let rawID = ExternalThemeID.raw(from: themeID),
              let record = installedRecord(rawID: rawID) else { return nil }
        return previewImage(for: record)
    }

    func previewImage(for record: InstalledExternalTheme) -> UIImage? {
        let key = record.id as NSString
        if let cached = previewCache.object(forKey: key) {
            return cached
        }
        var loaded: UIImage?
        if let pkg = package(rawID: record.id), let image = pkg.previewImage {
            loaded = image
        } else if let root = ensurePackageDirectory(for: record) {
            loaded = UIImage(contentsOfFile: root.appendingPathComponent("preview.png").path)
                ?? UIImage(contentsOfFile: root.appendingPathComponent("preview.jpg").path)
        }
        if let loaded {
            previewCache.setObject(loaded, forKey: key)
        }
        return loaded
    }

    private func installedRecord(rawID: String) -> InstalledExternalTheme? {
        guard let data = UserDefaults.standard.data(forKey: installedKey),
              let decoded = try? JSONDecoder().decode([InstalledExternalTheme].self, from: data) else {
            return nil
        }
        return decoded.first(where: { $0.id == rawID })
    }

    private var themesRootDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("ZEENOThemes", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func safeThemeID(_ rawID: String) -> String {
        rawID.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    /// 解析主题包目录：优先使用当前容器内的 `ZEENOThemes/<id>_pkg`，并兼容旧版本记录里的绝对路径。
    /// 若应用升级/重装后容器路径变化，旧记录里的绝对路径会失效；此时用当前容器根目录按主题 ID 重新定位。
    private func ensurePackageDirectory(for record: InstalledExternalTheme) -> URL? {
        let fm = FileManager.default
        let safeID = safeThemeID(record.id)
        let root = themesRootDirectory
        let currentPkgDir = root.appendingPathComponent("\(safeID)_pkg", isDirectory: true)

        func hasManifest(_ dir: URL) -> Bool {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: dir.path, isDirectory: &isDir)
                && isDir.boolValue
                && fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path)
        }

        var directoryCandidates: [URL] = []
        if let dir = record.packageDirectory {
            directoryCandidates.append(URL(fileURLWithPath: dir, isDirectory: true))
        }
        directoryCandidates.append(currentPkgDir)
        let localURL = URL(fileURLWithPath: record.localPath)
        directoryCandidates.append(localURL)
        for dir in directoryCandidates where hasManifest(dir) {
            return dir
        }

        var zipCandidates: [URL] = [
            root.appendingPathComponent("\(safeID).zip"),
            localURL
        ]
        // 兼容旧记录曾以不同扩展名或原名保存的 ZIP。
        if let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "zip" {
                let stem = file.deletingPathExtension().lastPathComponent
                if stem == safeID || stem == record.id {
                    zipCandidates.append(file)
                }
            }
        }
        var seen = Set<String>()
        for zip in zipCandidates where seen.insert(zip.path).inserted {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: zip.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            if let extracted = try? ThemePackageExtractor.extract(zipURL: zip, to: currentPkgDir) {
                return extracted
            }
        }
        return nil
    }
}