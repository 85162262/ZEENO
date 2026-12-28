import Foundation
import CoreFoundation

/// 配置备份与迁移工具：导出/导入非敏感用户偏好（主题、投屏参数、胎压趋势、续航学习记录等）。
/// 出于安全考虑，自动跳过 Keychain 凭证、Cookie、Token 与 API Key。
enum ConfigTransfer {
    struct BackupDocument: Codable {
        let schemaVersion: Int
        let appVersion: String
        let exportedAt: Date
        let stringValues: [String: String]
        let doubleValues: [String: Double]
        let intValues: [String: Int]
        let boolValues: [String: Bool]
        let dataBase64Values: [String: String]
    }

    enum TransferError: LocalizedError {
        case invalidJSON
        case unsupportedVersion(Int)
        case emptyBackup

        var errorDescription: String? {
            switch self {
            case .invalidJSON: return "备份文件格式无效（不是有效的 JSON）"
            case .unsupportedVersion(let v): return "备份版本不兼容（v\(v)）"
            case .emptyBackup: return "备份文件不包含可恢复的配置项"
            }
        }
    }

    /// 明确允许备份的非敏感 UserDefaults 键（前缀匹配或精确键）。
    private static let exactKeys: Set<String> = [
        "zeenoCastBufferMode",
        "zeenoCastAutoAdapt",
        "zeenoTireTrendSamples",
        "zeenoRangeLearnerSegments",
        "douyinRestBaseURL",
        "douyinRestQueueItems",
        "hongguoCorePort",
        "douyinCorePort",
        "selectedClusterThemeID",
        "ultraDisplayMode",
    ]

    private static let allowedPrefixes: [String] = [
        "zeeno.",
        "zeeho.theme.",
        "zeeho.key.",
        "zynpg.",
        "carplay.",
        "dashboard.",
        "wifi.preset.",
        "bms.card.",
    ]

    private static let sensitiveSubstrings: [String] = [
        "token", "cookie", "password", "secret", "apikey", "api_key", "session", "credential", "auth"
    ]

    static func makeDocument(appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.55") -> BackupDocument {
        let dict = UserDefaults.standard.dictionaryRepresentation()
        var strings: [String: String] = [:]
        var doubles: [String: Double] = [:]
        var ints: [String: Int] = [:]
        var bools: [String: Bool] = [:]
        var datas: [String: String] = [:]

        for (key, value) in dict {
            guard shouldInclude(key: key) else { continue }
            if let b = value as? Bool {
                bools[key] = b
            } else if let n = value as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() {
                    bools[key] = n.boolValue
                } else if floor(n.doubleValue) == n.doubleValue && abs(n.doubleValue) < Double(Int.max / 2) {
                    ints[key] = n.intValue
                } else {
                    doubles[key] = n.doubleValue
                }
            } else if let s = value as? String {
                strings[key] = s
            } else if let d = value as? Data, d.count <= 256 * 1024 {
                datas[key] = d.base64EncodedString()
            }
        }

        return BackupDocument(
            schemaVersion: 1,
            appVersion: appVersion,
            exportedAt: Date(),
            stringValues: strings,
            doubleValues: doubles,
            intValues: ints,
            boolValues: bools,
            dataBase64Values: datas
        )
    }

    static func exportJSONURL() throws -> URL {
        let doc = makeDocument()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(doc)

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZEENO-Config-\(fmt.string(from: Date())).json")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    static func preview(from url: URL) throws -> (doc: BackupDocument, totalKeys: Int) {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(BackupDocument.self, from: data) else {
            throw TransferError.invalidJSON
        }
        guard doc.schemaVersion == 1 else {
            throw TransferError.unsupportedVersion(doc.schemaVersion)
        }
        let total = doc.stringValues.count + doc.doubleValues.count + doc.intValues.count + doc.boolValues.count + doc.dataBase64Values.count
        guard total > 0 else {
            throw TransferError.emptyBackup
        }
        return (doc, total)
    }

    @discardableResult
    static func apply(from url: URL) throws -> Int {
        let (doc, _) = try preview(from: url)
        let defaults = UserDefaults.standard
        var count = 0

        for (k, v) in doc.stringValues where shouldInclude(key: k) {
            defaults.set(v, forKey: k); count += 1
        }
        for (k, v) in doc.doubleValues where shouldInclude(key: k) {
            defaults.set(v, forKey: k); count += 1
        }
        for (k, v) in doc.intValues where shouldInclude(key: k) {
            defaults.set(v, forKey: k); count += 1
        }
        for (k, v) in doc.boolValues where shouldInclude(key: k) {
            defaults.set(v, forKey: k); count += 1
        }
        for (k, b64) in doc.dataBase64Values where shouldInclude(key: k) {
            if let data = Data(base64Encoded: b64) {
                defaults.set(data, forKey: k); count += 1
            }
        }
        return count
    }

    private static func shouldInclude(key: String) -> Bool {
        let lower = key.lowercased()
        if sensitiveSubstrings.contains(where: { lower.contains($0) }) {
            return false
        }
        if exactKeys.contains(key) {
            return true
        }
        return allowedPrefixes.contains(where: { lower.hasPrefix($0) })
    }
}
