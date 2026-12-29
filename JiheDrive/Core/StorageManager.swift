import Foundation

/// 存储/缓存统计与清理：只处理可重新下载或可重建的文件，
/// 永不触碰账号、设置、配对资料和 Keychain。
enum StorageManager {
    struct Category: Identifiable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let urls: [URL]
        let clearsURLCache: Bool
        let warning: String?

        func bytes() -> Int64 {
            urls.reduce(0) { $0 + StorageManager.size(of: $1) }
        }
    }

    static var categories: [Category] {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())

        return [
            Category(
                id: "http",
                title: "网络资源缓存",
                detail: "车型图片、接口响应、页面素材等可重新下载的 HTTP 缓存",
                icon: "globe.download.circle.fill",
                urls: [
                    ResourceCache.directory.appendingPathComponent("http", isDirectory: true),
                    ResourceCache.directory.appendingPathComponent("images", isDirectory: true)
                ],
                clearsURLCache: true,
                warning: nil
            ),
            Category(
                id: "models",
                title: "3D 模型缓存",
                detail: "首页 3D 车模与官方模型库缓存，清理后会按需重新下载",
                icon: "cube.transparent.fill",
                urls: [ResourceCache.directory.appendingPathComponent("models", isDirectory: true)],
                clearsURLCache: false,
                warning: "下次打开 3D 车模会重新下载"
            ),
            Category(
                id: "firmware",
                title: "固件下载包",
                detail: "已下载的 AE5i 固件与 OTA 传输残留",
                icon: "internaldrive.fill",
                urls: [docs.appendingPathComponent("OTA", isDirectory: true)],
                clearsURLCache: false,
                warning: "清理后需要重新下载固件才能刷写"
            ),
            Category(
                id: "logs",
                title: "日志与诊断文件",
                detail: "App 运行日志、崩溃摘要、诊断导出临时文件",
                icon: "doc.text.magnifyingglass",
                urls: [
                    caches.appendingPathComponent("Logs", isDirectory: true),
                    docs.appendingPathComponent("Logs", isDirectory: true),
                    support.appendingPathComponent("Logs", isDirectory: true)
                ],
                clearsURLCache: false,
                warning: nil
            ),
            Category(
                id: "temp",
                title: "临时文件与录音草稿",
                detail: "录音草稿、分享临时文件、过期导出文件",
                icon: "clock.arrow.circlepath",
                urls: [fm.temporaryDirectory],
                clearsURLCache: false,
                warning: nil
            ),
            Category(
                id: "themes",
                title: "主题下载缓存",
                detail: "远程主题包的临时解压目录与下载残留（不影响已安装主题）",
                icon: "paintpalette.fill",
                urls: [
                    support.appendingPathComponent("ZEENOThemes", isDirectory: true).appendingPathComponent(".downloads", isDirectory: true),
                    caches.appendingPathComponent("ZEENOThemeDownloads", isDirectory: true)
                ],
                clearsURLCache: false,
                warning: "不会删除已安装的主题与主题源配置"
            )
        ]
    }

    static func totalBytes() -> Int64 {
        categories.reduce(0) { $0 + $1.bytes() }
    }

    static func freeBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(size)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    static func clear(_ category: Category) {
        let fm = FileManager.default
        for url in category.urls {
            if url == fm.temporaryDirectory {
                clearTemporary(fm)
                continue
            }
            guard fm.fileExists(atPath: url.path) else { continue }
            // 只清理内容，保留目录本身，避免其他模块后续写入失败
            if let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                for child in children { try? fm.removeItem(at: child) }
            } else {
                try? fm.removeItem(at: url)
            }
        }
        if category.clearsURLCache {
            URLCache.shared.removeAllCachedResponses()
        }
        ResourceCache.bootstrap()
    }

    private static func clearTemporary(_ fm: FileManager) {
        guard let children = try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil) else { return }
        // 避免把当前正在分享/正在写入的压缩包删掉：只清理一天前或明显临时文件
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for child in children {
            let name = child.lastPathComponent.lowercased()
            let mod = (try? child.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            guard mod < cutoff || name.hasPrefix("zeeno-") || name.hasPrefix("zeeno_") || name.contains("recording") else { continue }
            try? fm.removeItem(at: child)
        }
    }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
