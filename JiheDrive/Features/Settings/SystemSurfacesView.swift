import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

/// 「我的 → 系统展示」：复刻几何面板的小组件/实时活动配置页。
struct SystemSurfacesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var prefs = WidgetPreferencesStore.load()
    @State private var segment = 0
    @State private var editingSlot: StatEditSlot?
    @State private var refreshing = false
    @State private var refreshMessage: String?

    private var currentSlot: WidgetStatSize { segment == 0 ? .medium : .large }

    private var appGroupAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.suiteName) != nil
    }

    private var liveStatus: String {
        let authorized: Bool
        if #available(iOS 16.1, *) {
            authorized = ActivityAuthorizationInfo().areActivitiesEnabled
        } else {
            authorized = false
        }
        if !authorized { return "未授权" }
        if !prefs.liveVehicle && !prefs.liveCharging { return "已关闭" }
        if #available(iOS 16.2, *) {
            let count = Activity<SystemActivityAttributes>.activities.count
            return count > 0 ? "运行中（\(count)）" : "已开启 · 待触发"
        }
        return "已开启"
    }

    private var snapshotStatus: String {
        guard let snap = WidgetSnapshot.read(), WidgetSnapshot.hasVehicleData(snap) else {
            return "暂无快照"
        }
        let name = snap.name.isEmpty ? "已同步" : snap.name
        return "\(name) · \(snap.soc)% · \(snap.rangeKm) km"
    }

    var body: some View {
        NavigationStack {
            Form {
                statusSection
                liveSection
                appearanceSection
                statsModeSection
                statsSlotsSection
                compactSection
                actionSection
            }
            .navigationTitle("系统展示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: prefs) { newValue in
                apply(newValue)
            }
            .sheet(item: $editingSlot) { slot in
                StatFieldPickerView(prefs: $prefs, slot: slot)
            }
            .onAppear {
                prefs = WidgetPreferencesStore.load()
            }
        }
    }

    // MARK: - 状态

    private var statusSection: some View {
        Section("状态") {
            statusRow("当前车辆", model.selectedVehicle?.name ?? "未选择车辆")
            statusRow("桌面小组件共享", appGroupAvailable ? "可用" : "未授权（签名需含 App Group）", warn: !appGroupAvailable)
            statusRow("当前快照", snapshotStatus)
            statusRow("实时活动", liveStatus, warn: liveStatus == "未授权")
        }
    }

    private func statusRow(_ title: String, _ value: String, warn: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(warn ? Color.orange : Color.secondary)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 14))
        }
    }

    // MARK: - 实时活动

    private var liveSection: some View {
        Section {
            Toggle("车况实时活动", isOn: $prefs.liveVehicle)
            Toggle("充电实时活动", isOn: $prefs.liveCharging)
        } header: {
            Text("实时活动（锁屏 / 灵动岛）")
        } footer: {
            Text("开启后，锁屏与灵动岛显示车况或充电进度；充电中优先显示充电活动。灵动岛紧凑态左右数值在下方配置。")
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        Section("小组件外观") {
            Toggle("显示车辆名称", isOn: $prefs.showName)
            Toggle("显示更新时间", isOn: $prefs.showTime)
            Picker("主题", selection: $prefs.darkMode) {
                Text("跟随系统").tag(-1)
                Text("浅色").tag(0)
                Text("深色").tag(1)
            }
        }
    }

    // MARK: - 统计模式

    private var statsModeSection: some View {
        Section {
            Picker("统计模式", selection: $segment) {
                Text("日常").tag(0)
                Text("充电").tag(1)
            }
            .pickerStyle(.segmented)
            Toggle("隐藏统计块（中号 / 大号）", isOn: $prefs.statsHidden)
        } footer: {
            Text("日常与充电态各自保存一套统计顺序；默认顺序为总里程、前后胎压、电压、积分、续航。")
        }
    }

    // MARK: - 统计槽位

    private var statsSlotsSection: some View {
        Group {
            let charging = segment == 1
            let medium = prefs.resolvedStats(size: .medium, charging: charging)
            Section("中号组件 · 2 格") {
                ForEach(0..<2, id: \.self) { index in
                    slotRow(title: "第 \(index + 1) 格", field: medium.indices.contains(index) ? medium[index] : .total) {
                        editingSlot = StatEditSlot(size: .medium, index: index, charging: charging)
                    }
                }
            }
            let large = prefs.resolvedStats(size: .large, charging: charging)
            Section("大号组件 · 6 格") {
                ForEach(0..<6, id: \.self) { index in
                    slotRow(title: Self.largeSlotTitles[index], field: large.indices.contains(index) ? large[index] : .total) {
                        editingSlot = StatEditSlot(size: .large, index: index, charging: charging)
                    }
                }
            }
        }
    }

    private static let largeSlotTitles = ["左上", "中上", "右上", "左下", "中下", "右下"]

    private func slotRow(title: String, field: WidgetStatField, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 12)
                Text(field.title)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 灵动岛紧凑态

    private var compactSection: some View {
        Section("灵动岛紧凑态左右指标") {
            Picker("左侧", selection: $prefs.compactLeading) {
                ForEach(WidgetStatField.allCases) { field in
                    Text(field.title).tag(field)
                }
            }
            Picker("右侧", selection: $prefs.compactTrailing) {
                ForEach(WidgetStatField.allCases) { field in
                    Text(field.title).tag(field)
                }
            }
        }
    }

    // MARK: - 操作

    private var actionSection: some View {
        Section {
            Button {
                refreshNow()
            } label: {
                HStack {
                    Text(refreshing ? "正在刷新…" : "刷新小组件数据")
                    Spacer()
                    if refreshing { ProgressView() }
                }
            }
            .disabled(refreshing)

            Button("立即同步实时活动") {
                if #available(iOS 16.2, *) {
                    ChargeLiveActivityController.syncFromLatest(preferences: prefs)
                }
                refreshMessage = "已请求同步实时活动"
            }

            Button("恢复默认统计顺序", role: .destructive) {
                prefs.stats = []
                prefs.mediumStats = []
                prefs.chargingStats = []
                prefs.mediumChargingStats = []
                prefs.statsHidden = false
            }
        } footer: {
            if let refreshMessage {
                Text(refreshMessage)
            } else if !appGroupAvailable {
                Text("当前签名未提供 App Group 共享容器，桌面小组件可能显示「车况暂无数据」；锁屏/灵动岛实时活动不受影响。")
            }
        }
    }

    private func refreshNow() {
        refreshing = true
        refreshMessage = nil
        Task {
            _ = await WidgetLiveSync.refresh()
            WidgetPreferencesStore.save(prefs)
            WidgetCenter.shared.reloadAllTimelines()
            if #available(iOS 16.2, *) {
                ChargeLiveActivityController.syncFromLatest(preferences: prefs)
            }
            await MainActor.run {
                refreshing = false
                refreshMessage = "已刷新：\(snapshotStatus)"
            }
        }
    }

    private func apply(_ value: WidgetPreferences) {
        WidgetPreferencesStore.save(value)
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 16.2, *) {
            ChargeLiveActivityController.syncFromLatest(preferences: value)
        }
    }
}

private struct StatEditSlot: Identifiable {
    let id = UUID()
    let size: WidgetStatSize
    let index: Int
    let charging: Bool
}

private struct StatFieldPickerView: View {
    @Binding var prefs: WidgetPreferences
    let slot: StatEditSlot
    @Environment(\.dismiss) private var dismiss

    private var current: WidgetStatField {
        let list = prefs.resolvedStats(size: slot.size, charging: slot.charging)
        return list.indices.contains(slot.index) ? list[slot.index] : .total
    }

    private let groups = ["骑行", "电池与充电", "胎压与温度", "账号"]

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(WidgetStatField.allCases.filter { $0.groupTitle == group }) { field in
                            Button {
                                prefs.setField(field, size: slot.size, index: slot.index, charging: slot.charging)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(field.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if current == field {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择指标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}