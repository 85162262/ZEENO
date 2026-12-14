import Combine
import Foundation

/// 本机固件库：App 沙盒里的 Documents/OTA。
/// 这条路不经过系统文件选择器，所以 .BIN 永远不会被灰选：
/// 用户在「文件」App 里把包拷进「我的 iPhone → ZYNPJ 极核智行 → OTA」即可。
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

    private var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var rootURL: URL {
        documentsURL.appendingPathComponent("OTA", isDirectory: true)
    }

    private init() {}

    func bootstrap() {
        try? fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        refresh()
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
}
