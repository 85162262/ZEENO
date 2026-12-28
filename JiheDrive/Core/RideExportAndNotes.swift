import Foundation
import Combine

/// 骑行记录备注与标签存储（按骑行 ID 关联）。
final class RideRecordMetaStore: ObservableObject {
    static let shared = RideRecordMetaStore()

    struct Meta: Codable, Equatable {
        var note: String
        var tag: String
        var updatedAt: Date
    }

    static let presetTags = ["全部", "通勤", "跑山", "夜骑", "长途", "测试"]

    private enum Keys {
        static let items = "zeeno.rideMeta.items"
    }

    @Published private(set) var items: [String: Meta] = [:]

    private init() {
        load()
    }

    func meta(for rideID: String) -> Meta {
        items[rideID] ?? Meta(note: "", tag: "通勤", updatedAt: Date())
    }

    func save(rideID: String, note: String, tag: String) {
        items[rideID] = Meta(note: note.trimmingCharacters(in: .whitespacesAndNewlines), tag: tag, updatedAt: Date())
        persist()
    }

    func allEntriesSorted() -> [(id: String, meta: Meta)] {
        items.map { ($0.key, $0.value) }.sorted { $0.meta.updatedAt > $1.meta.updatedAt }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Keys.items),
              let decoded = try? JSONDecoder().decode([String: Meta].self, from: data) else { return }
        items = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Keys.items)
    }
}

/// 骑行数据 CSV 导出器：输出带 UTF-8 BOM 的 CSV 文件，方便 Excel/Numbers 直接打开不乱码。
enum RideCSVExporter {
    struct Row {
        let rideID: String
        let dateText: String
        let distanceKm: Double
        let durationMinutes: Double
        let avgSpeedKmh: Double
        let maxSpeedKmh: Double
        let energyWh: Double?
        let tag: String
        let note: String
    }

    static func exportCSV(rows: [Row], filePrefix: String = "ZEENO-Rides") throws -> URL {
        var lines = ["\u{FEFF}骑行ID,日期,里程(km),时长(min),均速(km/h),极速(km/h),耗电(Wh),标签,备注"]
        for r in rows {
            let energy = r.energyWh.map { String(format: "%.1f", $0) } ?? ""
            let fields = [
                csvEscape(r.rideID),
                csvEscape(r.dateText),
                String(format: "%.2f", r.distanceKm),
                String(format: "%.1f", r.durationMinutes),
                String(format: "%.1f", r.avgSpeedKmh),
                String(format: "%.1f", r.maxSpeedKmh),
                energy,
                csvEscape(r.tag),
                csvEscape(r.note),
            ]
            lines.append(fields.joined(separator: ","))
        }

        let content = lines.joined(separator: "\n")
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(filePrefix)-\(fmt.string(from: Date())).csv")
        try content.write(to: outURL, atomically: true, encoding: .utf8)
        return outURL
    }

    /// 导出当前已保存的全部备注/标签汇总 CSV。
    static func exportMetaSummaryCSV() throws -> URL {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        let rows = RideRecordMetaStore.shared.allEntriesSorted().map { entry in
            Row(
                rideID: entry.id,
                dateText: fmt.string(from: entry.meta.updatedAt),
                distanceKm: 0,
                durationMinutes: 0,
                avgSpeedKmh: 0,
                maxSpeedKmh: 0,
                energyWh: nil,
                tag: entry.meta.tag,
                note: entry.meta.note
            )
        }
        return try exportCSV(rows: rows, filePrefix: "ZEENO-RideNotes")
    }

    private static func csvEscape(_ raw: String) -> String {
        let needsQuotes = raw.contains(",") || raw.contains("\"") || raw.contains("\n")
        guard needsQuotes else { return raw }
        return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
