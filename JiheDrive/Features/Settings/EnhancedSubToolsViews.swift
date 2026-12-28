import SwiftUI
import UIKit

// MARK: - 1. 多源遥测选源与总线标定

struct TelemetryFusionSettingsView: View {
    @ObservedObject private var prefs = TelemetrySourcePreferences.shared

    var body: some View {
        Form {
            Section {
                ForEach(TelemetryField.allCases) { field in
                    NavigationLink {
                        TelemetryFieldDetailView(field: field)
                    } label: {
                        HStack {
                            Text(field.title)
                            Spacer()
                            Text(prefs.priority(for: field).first?.title ?? "默认")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            } header: {
                Text("各字段主数据源")
            } footer: {
                Text("当同一指标同时来自 OBD、BMS、电控、GPS 或云端时，按主源优先、无效时依次回退。")
            }

            Section {
                Button("恢复全部默认选源与标定", role: .destructive) {
                    prefs.resetAll()
                }
            }
        }
        .navigationTitle("多源遥测融合")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TelemetryFieldDetailView: View {
    let field: TelemetryField
    @ObservedObject private var prefs = TelemetrySourcePreferences.shared
    @State private var scaleText: String = "1.0"
    @State private var offsetText: String = "0.0"

    var body: some View {
        Form {
            Section("主数据源（点选设为最高优先级）") {
                let currentPrimary = prefs.priority(for: field).first
                ForEach(TelemetrySourceKind.allCases) { src in
                    Button {
                        prefs.setPrimarySource(src, for: field)
                    } label: {
                        HStack {
                            Text(src.title)
                                .foregroundColor(.primary)
                            Spacer()
                            if src == currentPrimary {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.accentColor)
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Text("缩放系数 (scale)")
                    Spacer()
                    TextField("1.0", text: $scaleText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                HStack {
                    Text("零点偏移 (offset)")
                    Spacer()
                    TextField("0.0", text: $offsetText)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                Button("保存标定") {
                    let s = Double(scaleText) ?? 1.0
                    let o = Double(offsetText) ?? 0.0
                    prefs.setCalibration(FieldCalibration(scale: s, offset: o), for: field)
                }
            } header: {
                Text("总线标定（校正公式：raw × scale + offset）")
            }
        }
        .navigationTitle(field.title)
        .onAppear {
            let cal = prefs.calibration(for: field)
            scaleText = String(format: "%.3f", cal.scale)
            offsetText = String(format: "%.2f", cal.offset)
        }
    }
}

// MARK: - 2. 自动化规则与 IMU 监测

struct AutomationRulesView: View {
    @ObservedObject private var engine = AutomationRuleEngine.shared
    @ObservedObject private var imu = IMUTelemetryMonitor.shared
    @State private var showAddRule = false

    var body: some View {
        Form {
            Section {
                Toggle("开启手机 IMU 倾倒/冲击监测", isOn: Binding(
                    get: { imu.isRunning },
                    set: { on in on ? imu.start() : imu.stop() }
                ))
                if imu.isRunning {
                    HStack {
                        Text(String(format: "当前倾角：%.1f°", imu.tiltDegrees))
                        Spacer()
                        Text(String(format: "合成 G 值：%.2f G", imu.gForce))
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
            } header: {
                Text("传感器监测（CoreMotion）")
            }

            Section("规则列表（左滑可删除）") {
                ForEach(engine.rules) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.name).font(.subheadline)
                            Text("\(rule.metric.title) \(rule.op.rawValue) \(String(format: "%.1f", rule.threshold)) → \(rule.action.title)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { _ in engine.toggleRule(id: rule.id) }
                        ))
                        .labelsHidden()
                    }
                }
                .onDelete(perform: engine.removeRules)

                Button {
                    showAddRule = true
                } label: {
                    Label("新增规则", systemImage: "plus.circle")
                }
            }

            if !engine.triggerLogs.isEmpty {
                Section("最近触发记录") {
                    ForEach(engine.triggerLogs.prefix(15), id: \.self) { line in
                        Text(line).font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("自动化与安全告警")
        .sheet(isPresented: $showAddRule) {
            AddAutomationRuleSheet { newRule in
                engine.addRule(newRule)
            }
        }
    }
}

private struct AddAutomationRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (AutomationRule) -> Void

    @State private var name = "自定义提醒"
    @State private var metric: AutomationRule.Metric = .soc
    @State private var op: AutomationRule.Operator = .lte
    @State private var threshold = "20"
    @State private var action: AutomationRule.ActionKind = .localNotification
    @State private var message = "已触发预设阈值提醒"
    @State private var webhookURL = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("规则名称", text: $name)
                Picker("监测指标", selection: $metric) {
                    ForEach(AutomationRule.Metric.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                Picker("比较符", selection: $op) {
                    ForEach(AutomationRule.Operator.allCases) { o in
                        Text(o.rawValue).tag(o)
                    }
                }
                TextField("阈值", text: $threshold)
                    .keyboardType(.decimalPad)
                Picker("触发动作", selection: $action) {
                    ForEach(AutomationRule.ActionKind.allCases) { a in
                        Text(a.title).tag(a)
                    }
                }
                if action == .webhook {
                    TextField("Webhook URL (https://...)", text: $webhookURL)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                }
                TextField("提示文案", text: $message)
            }
            .navigationTitle("新增规则")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let rule = AutomationRule(
                            id: UUID(),
                            name: name.isEmpty ? "未命名规则" : name,
                            enabled: true,
                            metric: metric,
                            op: op,
                            threshold: Double(threshold) ?? 0,
                            cooldownSeconds: 120,
                            action: action,
                            webhookURL: webhookURL.isEmpty ? nil : webhookURL,
                            messageTemplate: message
                        )
                        onSave(rule)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 3. GitHub 加速代理与并发下载

struct GitHubProxySettingsView: View {
    @ObservedObject private var proxy = GitHubProxyManager.shared

    var body: some View {
        Form {
            Section {
                Picker("代理节点", selection: $proxy.preset) {
                    ForEach(GitHubProxyManager.Preset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                if proxy.preset == .custom {
                    TextField("自定义前缀，例如 https://your-proxy/", text: $proxy.customPrefix)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                }
                if !proxy.activePrefix.isEmpty {
                    Text("当前生效前缀：\(proxy.activePrefix)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } header: {
                Text("GitHub 加速镜像")
            } footer: {
                Text("自动作用于 App 更新检查与固件下载中的 github.com / raw.githubusercontent.com 链接。")
            }

            Section {
                Stepper("并发分片数：\(proxy.downloadConcurrency)", value: $proxy.downloadConcurrency, in: 1...6)
            } header: {
                Text("固件并发下载")
            } footer: {
                Text("服务器支持 HTTP Range 时自动按分片并发下载，否则平滑回退到单流下载。")
            }
        }
        .navigationTitle("更新代理与下载加速")
    }
}

// MARK: - 4. 仪表通知气泡 & 分享链接直发导航

struct HudBubbleAndNavView: View {
    @ObservedObject private var bubble = DashboardNotificationBubble.shared
    @State private var pasteInput = ""
    @State private var parsed: ResolvedDestination?
    @State private var parseMessage = ""

    var body: some View {
        Form {
            Section("仪表通知气泡") {
                Toggle("启用仪表通知气泡", isOn: $bubble.enabled)
                Picker("样式", selection: $bubble.defaultStyle) {
                    ForEach(DashboardNotificationStyle.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                Picker("显示位置", selection: $bubble.position) {
                    ForEach(DashboardNotificationPosition.allCases) { p in
                        Text(p.title).tag(p)
                    }
                }
                Stepper("停留时间：\(String(format: "%.1f", bubble.displayDuration)) 秒", value: $bubble.displayDuration, in: 2...12, step: 0.5)
                Button("发送一条测试气泡") {
                    bubble.enqueue(title: "ZEENO 提示", body: "这是一条仪表通知气泡测试消息")
                }
            }

            Section {
                TextField("粘贴高德/百度/苹果链接或 39.908,116.397", text: $pasteInput)
                HStack {
                    Button("从剪贴板识别") {
                        pasteInput = UIPasteboard.general.string ?? ""
                        resolveCurrent()
                    }
                    Spacer()
                    Button("解析") {
                        resolveCurrent()
                    }
                }
                if let dest = parsed {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dest.name).font(.subheadline)
                        Text(String(format: "纬度 %.5f · 经度 %.5f", dest.latitude, dest.longitude))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Button {
                        SharedDestinationResolver.launchAmapNavigation(to: dest)
                    } label: {
                        Label("直发导航（优先高德）", systemImage: "location.north.line.fill")
                    }
                } else if !parseMessage.isEmpty {
                    Text(parseMessage).font(.caption).foregroundColor(.orange)
                }
            } header: {
                Text("分享链接直发导航")
            }
        }
        .navigationTitle("通知气泡与直发导航")
    }

    private func resolveCurrent() {
        if let dest = SharedDestinationResolver.parse(from: pasteInput) {
            parsed = dest
            parseMessage = ""
        } else {
            parsed = nil
            parseMessage = "未识别到有效坐标或地图链接"
        }
    }
}

// MARK: - 5. 骑行导出 / 备注筛选 & App 内崩溃摘要面板

struct RideToolsAndCrashView: View {
    @ObservedObject private var metaStore = RideRecordMetaStore.shared
    @State private var selectedTag = "全部"
    @State private var crashes: [CrashSummary] = []
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var alertText: String?

    @State private var newRideID = ""
    @State private var newTag = "通勤"
    @State private var newNote = ""

    var body: some View {
        Form {
            Section("新增/编辑骑行备注") {
                TextField("骑行 ID（或日期标签）", text: $newRideID)
                Picker("分类标签", selection: $newTag) {
                    ForEach(RideRecordMetaStore.presetTags.filter { $0 != "全部" }, id: \.self) { t in
                        Text(t).tag(t)
                    }
                }
                TextField("备注内容", text: $newNote)
                Button("保存备注") {
                    guard !newRideID.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    metaStore.save(rideID: newRideID, note: newNote, tag: newTag)
                    newNote = ""
                }
            }

            Section("骑行备注筛选与 CSV 导出") {
                Picker("按标签筛选", selection: $selectedTag) {
                    ForEach(RideRecordMetaStore.presetTags, id: \.self) { t in
                        Text(t).tag(t)
                    }
                }
                let filtered = metaStore.allEntriesSorted().filter { selectedTag == "全部" || $0.meta.tag == selectedTag }
                if filtered.isEmpty {
                    Text("当前筛选下暂无备注记录").font(.caption).foregroundColor(.secondary)
                } else {
                    let visibleEntries = Array(filtered.prefix(20))
                    ForEach(visibleEntries.indices, id: \.self) { index in
                        let item = visibleEntries[index]
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(item.meta.tag)] \(item.id)").font(.subheadline)
                            if !item.meta.note.isEmpty {
                                Text(item.meta.note).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                Button {
                    do {
                        shareURL = try RideCSVExporter.exportMetaSummaryCSV()
                        showShare = true
                    } catch {
                        alertText = error.localizedDescription
                    }
                } label: {
                    Label("导出骑行记录汇总（CSV）", systemImage: "tablecells")
                }
            }

            Section("App 内崩溃摘要（.ips / .crash）") {
                if crashes.isEmpty {
                    Text("未在 App 沙盒日志目录中发现崩溃报告。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(crashes) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.fileName).font(.subheadline)
                            Text("\(item.appVersion) · \(item.exceptionType) · \(item.faultingThreadSummary)")
                                .font(.caption2)
                                .foregroundColor(.orange)
                            ForEach(item.topFrames.prefix(3), id: \.self) { frame in
                                Text(frame).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                Button("重新扫描崩溃日志") {
                    crashes = CrashMonitorService.scanRecentCrashes()
                }
            }
        }
        .navigationTitle("骑行导出与崩溃面板")
        .onAppear {
            crashes = CrashMonitorService.scanRecentCrashes()
        }
        .sheet(isPresented: $showShare) {
            if let url = shareURL {
                SubToolsActivityView(items: [url])
            }
        }
        .alert("提示", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertText ?? "")
        }
    }
}

private struct SubToolsActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
