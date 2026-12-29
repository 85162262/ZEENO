import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 实用工具与优化中心：集中管理投屏缓冲画像、主线程打点、联合日志打包分享、
/// 配置备份恢复、续航自学习、胎压趋势与快捷指令指引。
struct EnhancedToolsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var castProfile = CastBufferProfile.shared
    @ObservedObject private var rangeLearner = RangeLearner.shared
    @ObservedObject private var tireTrend = TireTrend.shared

    @State private var shareURL: URL?
    @State private var showShareSheet = false
    @State private var showCarLog = false
    @State private var showImportPicker = false
    @State private var statusAlert: AlertItem?

    @State private var chargeCurrentSOC = "45"
    @State private var chargeBatteryWh = "2400"
    @State private var chargeWatts = "700"
    @State private var mtStats = MainThreadMarks.shared.snapshot()

    private struct AlertItem: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var body: some View {
        NavigationStack {
            Form {
                advancedModulesSection
                castPerformanceSection
                backupAndLogsSection
                rangeSection
                tireSection
                shortcutsSection
            }
            .navigationTitle("实用工具与优化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                mtStats = MainThreadMarks.shared.snapshot()
            }
            .sheet(isPresented: $showShareSheet) {
                if let url = shareURL {
                    EnhancedActivityView(activityItems: [url])
                }
            }
            .sheet(isPresented: $showCarLog) {
                CarLogView()
            }
            .fileImporter(
                isPresented: $showImportPicker,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .alert(item: $statusAlert) { item in
                Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("好")))
            }
        }
    }

    // MARK: - 进阶扩展模块（v1.0.56）

    private var advancedModulesSection: some View {
        Section("进阶扩展（v1.0.56 新增）") {
            NavigationLink {
                TelemetryFusionSettingsView()
            } label: {
                Label("多源遥测融合与总线标定", systemImage: "point.3.connected.trianglepath.dotted")
            }
            NavigationLink {
                AutomationRulesView()
            } label: {
                Label("自动化规则与 IMU 监测", systemImage: "bolt.badge.a")
            }
            NavigationLink {
                GitHubProxySettingsView()
            } label: {
                Label("GitHub 代理与并发下载", systemImage: "arrow.down.circle.dotted")
            }
            NavigationLink {
                HudBubbleAndNavView()
            } label: {
                Label("仪表通知气泡与直发导航", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
            NavigationLink {
                RideToolsAndCrashView()
            } label: {
                Label("骑行导出 / 备注与崩溃面板", systemImage: "doc.text.magnifyingglass")
            }
            NavigationLink {
                ThemeExtensionHubView()
            } label: {
                Label("主题扩展与可视化编辑", systemImage: "paintbrush.pointed")
            }
        }
    }

    // MARK: - 投屏缓冲与性能

    private var castPerformanceSection: some View {
        Section {
            Picker("缓冲模式", selection: $castProfile.mode) {
                ForEach(CastBufferProfile.Mode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(castProfile.mode.detail)
                .font(.caption)
                .foregroundColor(.secondary)

            Toggle("弱网/高负载自动降档", isOn: $castProfile.autoAdapt)

            VStack(alignment: .leading, spacing: 4) {
                Text("实测帧率 \(castProfile.effectiveFPS) fps · 编码 \(String(format: "%.1f", castProfile.recentEncodeMs)) ms · 丢帧 \(String(format: "%.1f%%", castProfile.recentDropRate * 100))")
                    .font(.caption)
                Text("主线程采样 \(mtStats.count) · P95 \(String(format: "%.1f", mtStats.p95Ms)) ms · 卡顿 \(mtStats.jankCount) 次")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Button("刷新性能计数") {
                mtStats = MainThreadMarks.shared.snapshot()
            }
        } header: {
            Text("投屏性能与帧预算")
        }
    }

    // MARK: - 备份与日志

    private var backupAndLogsSection: some View {
        Section {
            Button {
                do {
                    shareURL = try ConfigTransfer.exportJSONURL()
                    showShareSheet = true
                } catch {
                    statusAlert = AlertItem(title: "导出失败", message: error.localizedDescription)
                }
            } label: {
                Label("导出配置备份（JSON）", systemImage: "square.and.arrow.up")
            }

            Button {
                showImportPicker = true
            } label: {
                Label("导入并恢复配置", systemImage: "square.and.arrow.down")
            }

            Button {
                do {
                    shareURL = try LogShareService.makeCombinedLogZip()
                    showShareSheet = true
                } catch {
                    statusAlert = AlertItem(title: "打包失败", message: error.localizedDescription)
                }
            } label: {
                Label("打包联合诊断日志（ZIP）", systemImage: "archivebox")
            }

            Button {
                showCarLog = true
            } label: {
                Label("车机固件日志（18080）", systemImage: "terminal.fill")
            }
        } header: {
            Text("配置迁移与诊断日志")
        } footer: {
            Text("配置备份仅包含非敏感偏好（主题、投屏模式、胎压与续航历史、抖音列表等），不会导出登录 Token、Cookie 或密码。")
        }
    }

    // MARK: - 续航自学习与充电估算

    private var rangeSection: some View {
        Section {
            Text(rangeLearner.summaryText())
                .font(.caption)

            if let est = rangeLearner.estimateRange(socPercent: Double(chargeCurrentSOC) ?? 0) {
                Text(String(format: "当前电量估算：保守 %.1f km · 标准 %.1f km · 激进 %.1f km", est.conservative, est.expected, est.optimistic))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            HStack {
                TextField("当前%", text: $chargeCurrentSOC)
                    .keyboardType(.decimalPad)
                TextField("电池Wh", text: $chargeBatteryWh)
                    .keyboardType(.decimalPad)
                TextField("充电W", text: $chargeWatts)
                    .keyboardType(.decimalPad)
            }
            .font(.subheadline)

            if let mins = RangeLearner.estimateChargeMinutes(
                currentSOC: Double(chargeCurrentSOC) ?? 0,
                batteryWh: Double(chargeBatteryWh) ?? 0,
                chargerWatts: Double(chargeWatts) ?? 0
            ) {
                let h = mins / 60
                let m = mins % 60
                Text("预计充满时间：\(h > 0 ? "\(h) 小时 " : "")\(m) 分钟（按 88% 效率估算）")
                    .font(.caption)
                    .foregroundColor(.accentColor)
            }

            if !rangeLearner.segments.isEmpty {
                Button("清空续航学习样本", role: .destructive) {
                    rangeLearner.reset()
                }
            }
        } header: {
            Text("续航自学习与充电估算")
        }
    }

    // MARK: - 胎压趋势

    private var tireSection: some View {
        Section {
            Text(tireTrend.summaryText())
                .font(.caption)

            if let warning = tireTrend.leakWarningText() {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            if !tireTrend.samples.isEmpty {
                Button("清空胎压趋势记录", role: .destructive) {
                    tireTrend.reset()
                }
            }
        } header: {
            Text("胎压趋势与慢漏气提醒")
        }
    }

    // MARK: - 快捷指令

    private var shortcutsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("已内置两个原生快捷指令：")
                    .font(.subheadline)
                Text("• 「开始 CarPlay 投屏」：一键打开 ZEENO 并触发投屏")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("• 「切换主题仪表」：一键打开 ZEENO 并切换到主题仪表")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text("可在 iOS「快捷指令」App 或 Siri 中直接调用，也能配合蓝牙连接自动化使用。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("Siri 与快捷指令")
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusAlert = AlertItem(title: "导入失败", message: error.localizedDescription)
        case .success(let urls):
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let count = try ConfigTransfer.apply(from: url)
                statusAlert = AlertItem(title: "恢复成功", message: "已导入 \(count) 项配置。建议重启 App 让全部设置生效。")
            } catch {
                statusAlert = AlertItem(title: "恢复失败", message: error.localizedDescription)
            }
        }
    }
}

private struct EnhancedActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
