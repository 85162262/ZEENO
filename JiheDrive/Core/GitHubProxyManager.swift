import Foundation
import Combine

/// GitHub 加速代理配置：改善国内网络检查 App 更新与下载固件时的速度与成功率。
final class GitHubProxyManager: ObservableObject {
    static let shared = GitHubProxyManager()

    enum Preset: String, CaseIterable, Codable, Identifiable {
        case direct
        case ghfast
        case ghproxy
        case custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .direct: return "直连"
            case .ghfast: return "ghfast.top"
            case .ghproxy: return "gh-proxy.com"
            case .custom: return "自定义"
            }
        }

        var prefix: String {
            switch self {
            case .direct: return ""
            case .ghfast: return "https://ghfast.top/"
            case .ghproxy: return "https://gh-proxy.com/"
            case .custom: return ""
            }
        }
    }

    private enum Keys {
        static let preset = "zeeno.githubProxy.preset"
        static let customPrefix = "zeeno.githubProxy.customPrefix"
        static let concurrency = "zeeno.downloader.concurrency"
    }

    @Published var preset: Preset {
        didSet { UserDefaults.standard.set(preset.rawValue, forKey: Keys.preset) }
    }

    @Published var customPrefix: String {
        didSet { UserDefaults.standard.set(customPrefix, forKey: Keys.customPrefix) }
    }

    @Published var downloadConcurrency: Int {
        didSet {
            let clamped = max(1, min(6, downloadConcurrency))
            if clamped != downloadConcurrency { downloadConcurrency = clamped }
            UserDefaults.standard.set(clamped, forKey: Keys.concurrency)
        }
    }

    private init() {
        self.preset = UserDefaults.standard.string(forKey: Keys.preset).flatMap(Preset.init(rawValue:)) ?? .direct
        self.customPrefix = UserDefaults.standard.string(forKey: Keys.customPrefix) ?? ""
        let savedConc = UserDefaults.standard.integer(forKey: Keys.concurrency)
        self.downloadConcurrency = (1...6).contains(savedConc) ? savedConc : 3
    }

    var activePrefix: String {
        switch preset {
        case .direct:
            return ""
        case .custom:
            let cleaned = customPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return "" }
            return cleaned.hasSuffix("/") ? cleaned : cleaned + "/"
        default:
            return preset.prefix
        }
    }

    /// 仅对 github.com 与 raw.githubusercontent.com 应用代理前缀，避免重复拼接。
    func rewrittenURL(from url: URL) -> URL {
        let prefix = activePrefix
        guard !prefix.isEmpty else { return url }
        let raw = url.absoluteString
        if raw.hasPrefix(prefix) { return url }
        guard let host = url.host?.lowercased(),
              host == "github.com" || host == "raw.githubusercontent.com" else {
            return url
        }
        return URL(string: prefix + raw) ?? url
    }
}

/// 并发分片下载器：对支持 HTTP Range 的大文件（如固件包）自动分片并行下载，
/// 不支持 Range 时自动回退到单流下载。
final class ConcurrentPackageDownloader {
    enum DownloadError: LocalizedError {
        case invalidResponse(Int)
        case emptyContent

        var errorDescription: String? {
            switch self {
            case .invalidResponse(let code): return "下载失败（HTTP \(code)）"
            case .emptyContent: return "下载内容为空"
            }
        }
    }

    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: cfg)
    }

    func download(
        from originalURL: URL,
        to destinationURL: URL,
        concurrency: Int = GitHubProxyManager.shared.downloadConcurrency,
        progress: @escaping (Double) -> Void
    ) async throws -> URL {
        let targetURL = GitHubProxyManager.shared.rewrittenURL(from: originalURL)
        let probe = try await probeRangeSupport(url: targetURL)
        let workers = max(1, min(6, concurrency))

        guard probe.supportsRange, probe.contentLength > 512 * 1024, workers > 1 else {
            return try await downloadSingleStream(from: targetURL, to: destinationURL, progress: progress)
        }

        let total = probe.contentLength
        let chunkSize = (total + Int64(workers) - 1) / Int64(workers)
        var ranges: [(Int, Int64, Int64)] = []
        var offset: Int64 = 0
        var idx = 0
        while offset < total {
            let end = min(total - 1, offset + chunkSize - 1)
            ranges.append((idx, offset, end))
            offset = end + 1
            idx += 1
        }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("zeeno-dl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let lock = NSLock()
        var completedBytes: Int64 = 0

        let partURLs: [Int: URL] = try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            for (partIdx, start, end) in ranges {
                group.addTask { [session] in
                    var req = URLRequest(url: targetURL)
                    req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                    let (data, resp) = try await session.data(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 206 || code == 200 else {
                        throw DownloadError.invalidResponse(code)
                    }
                    let partFile = tempDir.appendingPathComponent("part-\(partIdx)")
                    try data.write(to: partFile, options: .atomic)
                    lock.lock()
                    completedBytes += Int64(data.count)
                    let ratio = min(1.0, Double(completedBytes) / Double(total))
                    lock.unlock()
                    DispatchQueue.main.async { progress(ratio) }
                    return (partIdx, partFile)
                }
            }
            var map: [Int: URL] = [:]
            for try await (partIdx, url) in group {
                map[partIdx] = url
            }
            return map
        }

        // 按顺序合并分片
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }
        for partIdx in 0..<ranges.count {
            guard let partURL = partURLs[partIdx] else { throw DownloadError.emptyContent }
            let data = try Data(contentsOf: partURL)
            try handle.write(contentsOf: data)
        }
        DispatchQueue.main.async { progress(1.0) }
        return destinationURL
    }

    private func probeRangeSupport(url: URL) async throws -> (supportsRange: Bool, contentLength: Int64) {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return (false, 0)
        }
        let acceptRanges = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() ?? ""
        let len = http.expectedContentLength > 0 ? http.expectedContentLength : 0
        return (acceptRanges.contains("bytes"), len)
    }

    private func downloadSingleStream(from url: URL, to destinationURL: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        let (tmp, resp) = try await session.download(from: url)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw DownloadError.invalidResponse(code)
        }
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.moveItem(at: tmp, to: destinationURL)
        DispatchQueue.main.async { progress(1.0) }
        return destinationURL
    }
}
