import Foundation

/// App 内崩溃日志摘要解析器：自动扫描沙盒可见目录中的 `.ips` / `.crash` 文件，
/// 无需跳转系统设置即可快速查看最近崩溃时间、异常类型与崩溃线程栈顶。
struct CrashSummary: Identifiable {
    let id = UUID()
    let fileURL: URL
    let fileName: String
    let modifiedAt: Date
    let appVersion: String
    let osVersion: String
    let exceptionType: String
    let faultingThreadSummary: String
    let topFrames: [String]
}

enum CrashMonitorService {
    static func scanRecentCrashes(limit: Int = 10) -> [CrashSummary] {
        let fm = FileManager.default
        let roots = [
            fm.urls(for: .documentDirectory, in: .userDomainMask).first,
            fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        ].compactMap { $0 }

        var found: [(URL, Date)] = []
        for root in roots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard ext == "ips" || ext == "crash" else { continue }
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                found.append((url, mod))
            }
        }

        return found
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .compactMap { parse(url: $0.0, modifiedAt: $0.1) }
    }

    static func parse(url: URL, modifiedAt: Date = Date()) -> CrashSummary? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8), !raw.isEmpty else {
            return nil
        }
        let lines = raw.components(separatedBy: .newlines)
        // iOS `.ips` 格式：第 1 行为 JSON header，其余为 JSON body
        if url.pathExtension.lowercased() == "ips", lines.count >= 2,
           let hData = lines[0].data(using: .utf8),
           let header = try? JSONSerialization.jsonObject(with: hData) as? [String: Any],
           let bData = lines.dropFirst().joined(separator: "\n").data(using: .utf8),
           let body = try? JSONSerialization.jsonObject(with: bData) as? [String: Any] {
            let appVer = "\(header["app_version"] as? String ?? "?") (\(header["build_version"] as? String ?? "?"))"
            let osVer = header["os_version"] as? String ?? "?"
            let excDict = body["exception"] as? [String: Any]
            let excType = "\(excDict?["type"] as? String ?? "Unknown") / \(excDict?["signal"] as? String ?? "")"

            let images = (body["usedImages"] as? [[String: Any]]) ?? []
            let threads = (body["threads"] as? [[String: Any]]) ?? []
            let ftIdx = body["faultingThread"] as? Int ?? -1
            var threadSummary = "未知线程"
            var topFrames: [String] = []

            if ftIdx >= 0 && ftIdx < threads.count {
                let t = threads[ftIdx]
                let qName = t["queue"] as? String ?? t["name"] as? String ?? "Thread \(ftIdx)"
                threadSummary = "Thread \(ftIdx) (\(qName))"
                let frames = (t["frames"] as? [[String: Any]]) ?? []
                for f in frames.prefix(6) {
                    let imgIdx = f["imageIndex"] as? Int ?? -1
                    let imgName = (imgIdx >= 0 && imgIdx < images.count) ? (images[imgIdx]["name"] as? String ?? "?") : "?"
                    let sym = f["symbol"] as? String ?? "+0x\(String(f["imageOffset"] as? Int ?? 0, radix: 16))"
                    topFrames.append("\(imgName)  \(sym)")
                }
            }

            return CrashSummary(
                fileURL: url,
                fileName: url.lastPathComponent,
                modifiedAt: modifiedAt,
                appVersion: appVer,
                osVersion: osVer,
                exceptionType: excType,
                faultingThreadSummary: threadSummary,
                topFrames: topFrames
            )
        }

        // 传统纯文本 `.crash` 简要回退
        let snippet = lines.prefix(6).map { String($0.prefix(100)) }
        return CrashSummary(
            fileURL: url,
            fileName: url.lastPathComponent,
            modifiedAt: modifiedAt,
            appVersion: "文本报告",
            osVersion: "-",
            exceptionType: "Crash Log",
            faultingThreadSummary: url.lastPathComponent,
            topFrames: snippet
        )
    }
}
