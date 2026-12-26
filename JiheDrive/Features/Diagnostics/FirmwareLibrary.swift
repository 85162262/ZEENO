import Combine
import CryptoKit
import Foundation

enum FirmwareDownloadError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case sizeMismatch(expected: Int64, actual: Int64)
    case shaMismatch(expected: String, actual: String)
    case missingFile

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "下载链接格式不正确"
        case .httpStatus(let code):
            return "固件服务器返回 HTTP \(code)"
        case .sizeMismatch(let expected, let actual):
            return "固件大小不一致：应为 \(DiagFormat.size(Int(expected)))，实际 \(DiagFormat.size(Int(actual)))"
        case .shaMismatch(let expected, let actual):
            return "固件 SHA-256 校验失败：应为 \(expected.prefix(16))…，实际 \(actual.prefix(16))…"
        case .missingFile:
            return "下载没有返回有效固件文件"
        }
    }
}

/// 本机固件库：App 沙盒里的 Documents/OTA。
/// 这条路不经过系统文件选择器，所以 .BIN 永远不会被灰选：
/// 用户在「文件」App 里把包拷进「我的 iPhone → ZEENO → OTA」即可。
final class FirmwareLibrary: ObservableObject {
    static let shared = FirmwareLibrary()

    struct Item: Identifiable, Equatable {
        let url: URL
        let name: String
        let size: Int
        let date: Date

        var id: String { url.path }

        var sizeText: String { DiagFormat.size(size) }
    }

    @Published private(set) var items: [Item] = []

    private let fm = FileManager.default
    private var downloadSession: URLSession?
    private var downloadDelegate: FirmwareDownloadDelegate?
    private var downloadGeneration = 0

    private var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var rootURL: URL {
        documentsURL.appendingPathComponent("OTA", isDirectory: true)
    }

    private init() {}

    func bootstrap() {
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        removeLegacyDownloads()
        refresh()
    }

    /// 已下架的旧版 AE5i v5 固件：升级后从本机固件库清掉，避免和当前 V299 混淆。
    private func removeLegacyDownloads() {
        let legacyNames = ["GEMINI_PACK_AE5i_1.0.1_V299_po25_FULL_FIX_V5.BIN"]
        for name in legacyNames {
            let url = rootURL.appendingPathComponent(name)
            guard fm.fileExists(atPath: url.path) else { continue }
            try? fm.removeItem(at: url)
            DiagnosticsLog.shared.append("ota", "已移除旧版固件：\(name)", tone: 2)
        }
    }

    func refresh() {
        var found: [Item] = []
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        if let list = try? fm.contentsOfDirectory(at: rootURL,
                                                  includingPropertiesForKeys: keys,
                                                  options: [.skipsHiddenFiles]) {
            for url in list {
                let ext = url.pathExtension.lowercased()
                guard ext == "bin" || ext == "zip" else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true { continue }
                let size = values?.fileSize ?? ((try? Data(contentsOf: url, options: .mappedIfSafe).count) ?? 0)
                found.append(Item(url: url,
                                  name: url.lastPathComponent,
                                  size: size,
                                  date: values?.contentModificationDate ?? Date.distantPast))
            }
        }
        items = found.sorted { $0.date > $1.date }
    }

    /// 把外部（分享菜单 / 选择器）拿到的文件复制进固件库，返回库内地址。
    @discardableResult
    func ingest(_ url: URL) -> URL? {
        do {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
            var dest = rootURL.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                let base = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                dest = rootURL.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
            }
            try fm.copyItem(at: url, to: dest)
            refresh()
            DiagnosticsLog.shared.append("ota", "已存入本机固件库：\(dest.lastPathComponent)", tone: 1)
            return dest
        } catch {
            DiagnosticsLog.shared.append("ota", "存入固件库失败：\(error.localizedDescription)", tone: 3)
            return nil
        }
    }

    /// 128 MB 的包在主线程序列化复制会把界面卡死十几秒，看起来就像“点了没反应”。
    /// 这里把安全作用域、文件协调与复制全部放到后台，完成后回主线程刷新。
    func ingestAsync(_ url: URL, completion: @escaping (URL?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }

            let fm = FileManager.default
            var dest: URL?
            var copyError: Error?
            do {
                try fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
                var candidate = self.rootURL.appendingPathComponent(url.lastPathComponent)
                if fm.fileExists(atPath: candidate.path) {
                    let base = url.deletingPathExtension().lastPathComponent
                    let ext = url.pathExtension
                    candidate = self.rootURL.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
                }
                dest = candidate

                // asCopy:true 的 import 模式已经把文件复制进 App 容器（tmp/Inbox），
                // 同一个卷直接 move，省掉第二次 128 MB 复制；外部 File Provider 才走协调读。
                let isLocalCopy = url.path.hasPrefix(NSHomeDirectory())
                if isLocalCopy {
                    do {
                        try fm.moveItem(at: url, to: candidate)
                    } catch {
                        copyError = error
                    }
                } else {
                    var coordinationError: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
                        do {
                            try fm.copyItem(at: coordinated, to: candidate)
                        } catch {
                            copyError = error
                        }
                    }
                    if let coordinationError { copyError = coordinationError }
                }
            } catch {
                copyError = error
            }

            DispatchQueue.main.async {
                if let copyError {
                    DiagnosticsLog.shared.append("ota", "存入固件库失败：\(copyError.localizedDescription)", tone: 3)
                    completion(nil)
                    return
                }
                guard let dest, fm.fileExists(atPath: dest.path) else {
                    completion(nil)
                    return
                }
                self.refresh()
                DiagnosticsLog.shared.append("ota", "已存入本机固件库：\(dest.lastPathComponent)", tone: 1)
                completion(dest)
            }
        }
    }

    func save(data: Data, name: String) -> URL? {
        do {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
            let dest = rootURL.appendingPathComponent(name)
            try data.write(to: dest, options: .atomic)
            refresh()
            return dest
        } catch {
            DiagnosticsLog.shared.append("ota", "写入固件库失败：\(error.localizedDescription)", tone: 3)
            return nil
        }
    }

    func delete(_ item: Item) {
        try? fm.removeItem(at: item.url)
        refresh()
    }

    /// 从直链下载到固件库（ZEEWHO 官方是云端清单，这里给没有账号的场景留一条等价通道）。
    func download(from link: String, completion: @escaping (Result<Item, Error>) -> Void) {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            completion(.failure(NSError(domain: "FirmwareLibrary", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: "链接格式不正确"])))
            return
        }
        DiagnosticsLog.shared.append("ota", "开始下载 \(url.lastPathComponent)", tone: 0)
        let task = URLSession.shared.downloadTask(with: url) { [weak self] tmp, response, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let tmp else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "FirmwareLibrary", code: 2,
                                                userInfo: [NSLocalizedDescriptionKey: "下载没有返回文件"])))
                }
                return
            }
            var name = url.lastPathComponent
            if name.isEmpty || name == "/" { name = "firmware-\(Int(Date().timeIntervalSince1970)).bin" }
            do {
                try self.fm.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
                let dest = self.rootURL.appendingPathComponent(name)
                if self.fm.fileExists(atPath: dest.path) { try? self.fm.removeItem(at: dest) }
                try self.fm.moveItem(at: tmp, to: dest)
                self.refresh()
                let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let item = Item(url: dest, name: name, size: size,
                                date: (try? dest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
                DispatchQueue.main.async { completion(.success(item)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
        task.resume()
    }

    /// 官方固件下载：带进度、文件大小与 SHA-256 校验，校验通过后才原子写入固件库。
    func downloadFirmware(_ info: FirmwareReleaseInfo,
                          progress: @escaping (Int64, Int64) -> Void,
                          completion: @escaping (Result<Item, Error>) -> Void) {
        guard let url = info.downloadURL else {
            completion(.failure(FirmwareDownloadError.invalidURL))
            return
        }
        cancelFirmwareDownload()
        downloadGeneration += 1
        let generation = downloadGeneration
        let destination = rootURL.appendingPathComponent(info.fileName)
        let delegate = FirmwareDownloadDelegate(
            destinationURL: destination,
            expectedSize: Int64(info.sizeBytes),
            expectedSHA256: info.sha256,
            progressHandler: progress
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.downloadGeneration == generation else { return }
                self.downloadSession?.invalidateAndCancel()
                self.downloadSession = nil
                self.downloadDelegate = nil
                switch result {
                case .success(let savedURL):
                    self.refresh()
                    let values = try? savedURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let size = values?.fileSize ?? info.sizeBytes
                    let item = Item(url: savedURL, name: savedURL.lastPathComponent, size: size,
                                    date: values?.contentModificationDate ?? Date())
                    DiagnosticsLog.shared.append("ota", "固件下载完成：\(info.fileName) · \(DiagFormat.size(size)) · SHA-256 校验通过", tone: 1)
                    completion(.success(item))
                case .failure(let error):
                    DiagnosticsLog.shared.append("ota", "固件下载失败：\(error.localizedDescription)", tone: 3)
                    completion(.failure(error))
                }
            }
        }
        downloadDelegate = delegate
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "zeeno.firmware.download"
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: queue)
        downloadSession = session
        var request = URLRequest(url: url)
        request.timeoutInterval = 180
        request.setValue("ZEENO/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        DiagnosticsLog.shared.append("ota", "开始下载固件：\(info.fileName)（\(info.sizeText)）", tone: 0)
        session.downloadTask(with: request).resume()
    }

    func cancelFirmwareDownload() {
        downloadGeneration += 1
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
    }
}

private final class FirmwareDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let destinationURL: URL
    let expectedSize: Int64
    let expectedSHA256: String
    let progressHandler: (Int64, Int64) -> Void
    let completion: (Result<URL, Error>) -> Void

    private var completed = false
    private let stateLock = NSLock()

    init(destinationURL: URL,
         expectedSize: Int64,
         expectedSHA256: String,
         progressHandler: @escaping (Int64, Int64) -> Void,
         completion: @escaping (Result<URL, Error>) -> Void) {
        self.destinationURL = destinationURL
        self.expectedSize = expectedSize
        self.expectedSHA256 = expectedSHA256
        self.progressHandler = progressHandler
        self.completion = completion
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        progressHandler(totalBytesWritten, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        let total = expectedTotalBytes > 0 ? expectedTotalBytes : expectedSize
        progressHandler(fileOffset, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            finish(.failure(FirmwareDownloadError.httpStatus(http.statusCode)))
            return
        }
        do {
            let values = try location.resourceValues(forKeys: [.fileSizeKey])
            let actualSize = Int64(values.fileSize ?? 0)
            guard actualSize == expectedSize else {
                throw FirmwareDownloadError.sizeMismatch(expected: expectedSize, actual: actualSize)
            }
            let actualSHA = try Self.sha256Hex(of: location)
            guard actualSHA.lowercased() == expectedSHA256.lowercased() else {
                throw FirmwareDownloadError.shaMismatch(expected: expectedSHA256, actual: actualSHA)
            }
            let fm = FileManager.default
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(.success(destinationURL))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        } else {
            finish(.failure(FirmwareDownloadError.missingFile))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        stateLock.lock()
        if completed {
            stateLock.unlock()
            return
        }
        completed = true
        stateLock.unlock()
        completion(result)
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1_048_576) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
