import Combine
import Foundation
import SwiftUI

/// 首页卡片顺序与显隐。默认顺序与旧版发行一致；拖动/隐藏后持久化到本机。
@MainActor
final class HomeLayoutStore: ObservableObject {
    enum Row: String, CaseIterable, Codable, Identifiable {
        case status, actions, data, duo, riding, range

        var id: String { rawValue }

        var title: String {
            switch self {
            case .status: return "车辆状态卡"
            case .actions: return "寻车 / 开锁 / 设置"
            case .data: return "车辆数据入口"
            case .duo: return "电池与胎压"
            case .riding: return "今日骑行"
            case .range: return "真实续航"
            }
        }

        var subtitle: String {
            switch self {
            case .status: return "电量、续航、位置与充电入口"
            case .actions: return "常用车控与车辆设置快捷入口"
            case .data: return "OBD、控制器与 BMS 实时数据"
            case .duo: return "电量趋势、胎压与充电中心"
            case .riding: return "今日里程、时长与骑行统计"
            case .range: return "续航学习与真实续航估算"
            }
        }

        var icon: String {
            switch self {
            case .status: return "gauge.with.dots.needle.50percent"
            case .actions: return "button.horizontal.top.press"
            case .data: return "waveform.path.ecg"
            case .duo: return "bolt.batteryblock.fill"
            case .riding: return "bicycle"
            case .range: return "road.lanes"
            }
        }
    }

    static let shared = HomeLayoutStore()

    private let defaults = UserDefaults.standard
    private let orderKey = "zeeno.home.layout.order.v2"
    private let hiddenKey = "zeeno.home.layout.hidden.v2"

    @Published var rows: [Row] {
        didSet { save() }
    }
    @Published var hidden: Set<Row> {
        didSet { save() }
    }

    private init() {
        let saved = defaults.stringArray(forKey: orderKey) ?? []
        var order = saved.compactMap(Row.init(rawValue:))
        for row in Row.allCases where !order.contains(row) { order.append(row) }
        rows = order.isEmpty ? Row.allCases : order
        hidden = Set((defaults.stringArray(forKey: hiddenKey) ?? []).compactMap(Row.init(rawValue:)))
    }

    var visibleRows: [Row] {
        rows.filter { !hidden.contains($0) }
    }

    func move(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        var next = rows.enumerated().compactMap { source.contains($0.offset) ? nil : $0.element }
        let adjusted = destination - source.filter { $0 < destination }.count
        next.insert(contentsOf: moving, at: max(0, min(next.count, adjusted)))
        rows = next
    }

    func setHidden(_ row: Row, _ isHidden: Bool) {
        if isHidden { hidden.insert(row) } else { hidden.remove(row) }
    }

    func reset() {
        rows = Row.allCases
        hidden = []
    }

    private func save() {
        defaults.set(rows.map(\.rawValue), forKey: orderKey)
        defaults.set(hidden.map(\.rawValue), forKey: hiddenKey)
    }
}
