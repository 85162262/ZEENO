import Combine
import Foundation

// MARK: - 外部导入固件的「收件箱」
//
// 从「文件」App / AirDrop / Chrome 下载进来的 .bin 先落到这里，
// 由仪表 OTA 页取出后自己复制进沙盒再算 MD5。
// 原来跟 OTAWire / KeyOTAEngine 放在同一个文件里；那套 AE5I-OTA-Tool 协议
// 已被 ZYNPGMirror/ZeehoMeterOTA.swift 的官方协议顶掉，这里只保留收件箱。

final class OTAImportInbox: ObservableObject {
    static let shared = OTAImportInbox()

    @Published private(set) var pendingURL: URL?
    @Published private(set) var pendingName: String?

    private init() {}

    func receive(_ url: URL) {
        let name = url.lastPathComponent
        DispatchQueue.main.async {
            self.pendingName = name
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }

            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("inbox-\(UUID().uuidString)-\(url.lastPathComponent)")
            var copyError: Error?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
                do {
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.copyItem(at: coordinated, to: dest)
                } catch {
                    copyError = error
                }
            }
            if let coordinationError { copyError = coordinationError }

            DispatchQueue.main.async {
                if let copyError {
                    self.pendingName = nil
                    DiagnosticsLog.shared.append("ota", "外部导入失败：\(copyError.localizedDescription)", tone: 3)
                    return
                }
                guard FileManager.default.fileExists(atPath: dest.path) else {
                    self.pendingName = nil
                    DiagnosticsLog.shared.append("ota", "外部导入失败：临时文件不存在", tone: 3)
                    return
                }
                self.pendingURL = dest
                self.pendingName = name
                let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
                let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                DiagnosticsLog.shared.append("ota", "外部导入固件 \(name) · \(DiagFormat.size(size))", tone: 1)
            }
        }
    }

    @discardableResult
    func consume() -> URL? {
        defer {
            pendingURL = nil
            pendingName = nil
        }
        return pendingURL
    }
}
