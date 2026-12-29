import Foundation
import UIKit

/// 联合日志打包分享服务：一键将 App 诊断摘要、性能打点、胎压/续航统计与本地日志
/// 打成单个标准 `.zip` 文件（纯 Swift Stored ZIP，无第三方依赖）。
enum LogShareService {
    struct ArchiveEntry {
        let name: String
        let data: Data
    }

    static func makeCombinedLogZip(extraEntries: [ArchiveEntry] = []) throws -> URL {
        var entries: [ArchiveEntry] = []

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let sys = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"

        let overview = """
        === ZEENO 联合诊断摘要 ===
        生成时间: \(ISO8601DateFormatter().string(from: Date()))
        App 版本: \(appVersion) (\(build))
        系统版本: \(sys)
        设备型号: \(UIDevice.current.model)
        投屏性能: \(CastBufferProfile.shared.summaryText())
        帧预算: accepted=\(NaviFrameBudget.shared.acceptedFrames), skipped=\(NaviFrameBudget.shared.skippedFrames)
        续航学习: \(RangeLearner.shared.summaryText())
        胎压趋势: \(TireTrend.shared.summaryText())
        """
        if let d = overview.data(using: .utf8) {
            entries.append(ArchiveEntry(name: "summary.txt", data: d))
        }

        if let mt = MainThreadMarks.shared.exportText().data(using: .utf8) {
            entries.append(ArchiveEntry(name: "main_thread_marks.txt", data: mt))
        }

        // 收集 App Support / Caches / Documents 下最近修改的日志文件（最多 10 个，单个不超过 2MB）
        let fm = FileManager.default
        let searchRoots = [
            fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
            fm.urls(for: .documentDirectory, in: .userDomainMask).first,
            fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        ].compactMap { $0 }

        var logFiles: [(url: URL, modDate: Date)] = []
        for root in searchRoots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard ["log", "txt", "ips"].contains(ext) else { continue }
                guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      vals.isRegularFile == true,
                      (vals.fileSize ?? 0) > 0,
                      (vals.fileSize ?? 0) <= 2 * 1024 * 1024 else { continue }
                logFiles.append((url, vals.contentModificationDate ?? .distantPast))
            }
        }

        let sortedLogs = logFiles.sorted { $0.modDate > $1.modDate }.prefix(10)
        for (idx, item) in sortedLogs.enumerated() {
            if let data = try? Data(contentsOf: item.url) {
                let safeName = item.url.lastPathComponent.replacingOccurrences(of: "/", with: "_")
                entries.append(ArchiveEntry(name: "logs/\(idx + 1)_\(safeName)", data: data))
            }
        }

        entries.append(contentsOf: extraEntries)

        let zipData = buildStoredZip(entries: entries)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let outURL = fm.temporaryDirectory.appendingPathComponent("ZEENO-Logs-\(fmt.string(from: Date())).zip")
        try zipData.write(to: outURL, options: .atomic)
        return outURL
    }

    /// 仅车机 18080 固件日志压缩包（firmware/…）。
    static func makeCarLogZip(files: [(name: String, data: Data)]) throws -> URL {
        var entries: [ArchiveEntry] = []
        for (index, file) in files.enumerated() {
            let safe = file.name.replacingOccurrences(of: "/", with: "_")
            entries.append(ArchiveEntry(name: "firmware/\(String(format: "%02d", index + 1))_\(safe)", data: file.data))
        }
        let zipData = buildStoredZip(entries: entries)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("ZEENO-CarLog-\(fmt.string(from: Date())).zip")
        try zipData.write(to: outURL, options: .atomic)
        return outURL
    }

    // MARK: - Stored ZIP Builder (method 0, CRC32)

    private static func buildStoredZip(entries: [ArchiveEntry]) -> Data {
        var out = Data()
        var central = Data()
        var offset: UInt32 = 0

        for entry in entries {
            let nameData = entry.name.data(using: .utf8) ?? Data()
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            // Local file header
            out.appendU32(0x04034b50)
            out.appendU16(20) // version needed
            out.appendU16(0x0800) // UTF-8
            out.appendU16(0) // stored
            out.appendU16(0) // mod time
            out.appendU16(0) // mod date
            out.appendU32(crc)
            out.appendU32(size)
            out.appendU32(size)
            out.appendU16(UInt16(nameData.count))
            out.appendU16(0) // extra len
            out.append(nameData)
            out.append(entry.data)

            // Central directory header
            central.appendU32(0x02014b50)
            central.appendU16(20) // version made by
            central.appendU16(20) // version needed
            central.appendU16(0x0800) // UTF-8
            central.appendU16(0) // stored
            central.appendU16(0) // mod time
            central.appendU16(0) // mod date
            central.appendU32(crc)
            central.appendU32(size)
            central.appendU32(size)
            central.appendU16(UInt16(nameData.count))
            central.appendU16(0) // extra len
            central.appendU16(0) // comment len
            central.appendU16(0) // disk number
            central.appendU16(0) // internal attrs
            central.appendU32(0) // external attrs
            central.appendU32(offset)
            central.append(nameData)

            offset = UInt32(out.count)
        }

        let centralOffset = UInt32(out.count)
        out.append(central)

        // End of central directory
        out.appendU32(0x06054b50)
        out.appendU16(0)
        out.appendU16(0)
        out.appendU16(UInt16(entries.count))
        out.appendU16(UInt16(entries.count))
        out.appendU32(UInt32(central.count))
        out.appendU32(centralOffset)
        out.appendU16(0)
        return out
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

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
    mutating func appendU16(_ v: UInt16) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendU32(_ v: UInt32) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
