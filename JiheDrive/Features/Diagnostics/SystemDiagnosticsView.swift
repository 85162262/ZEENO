import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - 行

private struct DiagRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var tone: Color = Theme.brand
    var detailColor: Color = Theme.secondary

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Theme.label)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(detailColor)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

private struct DiagStepRow: View {
    let index: String
    let text: String
    let state: Int   // 0 未执行 / 1 通过 / 2 失败 / 3 进行中

    private var tint: Color {
        switch state {
        case 1: return Theme.green
        case 2: return Theme.red
        case 3: return Theme.orange
        default: return Theme.secondary
        }
    }

    private var icon: String {
        switch state {
        case 1: return "checkmark.circle.fill"
        case 2: return "xmark.octagon.fill"
        case 3: return "clock.fill"
        default: return "circle"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .frame(width: 34, alignment: .leading)
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.label)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct OTAStepItem: Identifiable {
    let id: String
    let text: String
    let state: Int
}

private struct DiagServiceItem: Identifiable {
    let id: UInt16
    let name: String
    let note: String
}

private struct DiagPermissionItem: Identifiable {
    let id: String
    let detail: String
    let icon: String
    let tone: Color
}

private struct DiagEmptyHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }
}

// MARK: - 入口页

struct SystemDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = DiagnosticsLog.shared
    @AppStorage("diag.keepAwake") private var keepAwake = false

    @State private var updateText = "点按检查"
    @State private var checkingUpdate = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        PermissionGuideView()
                    } label: {
                        DiagRow(icon: "checkmark.shield.fill", title: "系统权限", detail: "本地网络 · 蓝牙 · 定位")
                    }

                    Toggle(isOn: $keepAwake) {
                        DiagRow(icon: "sun.max.fill", title: "保持屏幕常亮", tone: Theme.orange)
                    }
                    .tint(Theme.green)

                    NavigationLink {
                        PortsStatusView()
                    } label: {
                        DiagRow(icon: "antenna.radiowaves.left.and.right", title: "核心端口服务", detail: "5 项")
                    }

                    NavigationLink {
                        DiagnosticsLogListView()
                    } label: {
                        DiagRow(icon: "text.alignleft", title: "协议交互日志", detail: "\(log.entries.count) 条")
                    }

                    Button {
                        checkUpdate()
                    } label: {
                        DiagRow(
                            icon: "arrow.triangle.2.circlepath",
                            title: "软件更新",
                            detail: checkingUpdate ? "检查中…" : updateText,
                            tone: Theme.indigo,
                            detailColor: updateText.hasPrefix("有新版本") ? Theme.green : Theme.secondary
                        )
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("服务与权限")
                }

                Section {
                    NavigationLink {
                        FirmwareBackupProbeView()
                    } label: {
                        DiagRow(icon: "externaldrive.badge.checkmark", title: "车机固件备份检测",
                                detail: "Gemini 结构 · MD5 · 端口", tone: Theme.teal)
                    }

                    NavigationLink {
                        KeyOTAPushView()
                    } label: {
                        DiagRow(icon: "arrow.up.circle.fill", title: "Key OTA 推包",
                                detail: "10086 · OTA_START", tone: Theme.brand)
                    }

                    NavigationLink {
                        MirrorChannelDebugView()
                    } label: {
                        DiagRow(icon: "rectangle.on.rectangle", title: "镜像通道调试",
                                detail: "0x20590", tone: Theme.indigo)
                    }

                    NavigationLink {
                        P2PFirmwareView()
                    } label: {
                        DiagRow(icon: "wifi.router.fill", title: "P2P 固件升级",
                                detail: "直连 · 组网检查", tone: Theme.orange)
                    }
                } header: {
                    Text("高级工具")
                } footer: {
                    Text("四个工具直接对接车机 10086 端口与 0x20590 镜像控制，不写入车辆 485 总线。刷写阶段由仪表自身完成，推送中断电有变砖风险。")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.groupedBackground)
            .navigationTitle("系统诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onChange(of: keepAwake) { value in
            UIApplication.shared.isIdleTimerDisabled = value
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    private func checkUpdate() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        updateText = "检查中…"

        Task {
            do {
                var request = URLRequest(url: URL(string: "https://api.github.com/repos/85162262/ZYNPJ-Jihe-Zhixing/releases/latest")!)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.timeoutInterval = 12
                let (data, _) = try await URLSession.shared.data(for: request)
                struct Release: Decodable { let tag_name: String }
                let release = try JSONDecoder().decode(Release.self, from: data)
                let latest = release.tag_name.replacingOccurrences(of: "v", with: "")
                let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
                let newer = compareVersion(latest, current)
                await MainActor.run {
                    checkingUpdate = false
                    updateText = newer ? "有新版本 v\(latest)" : "已是最新 \(current)"
                    DiagnosticsLog.shared.append("update", "检查更新：本地 \(current)，远端 \(latest)", tone: newer ? 2 : 1)
                }
            } catch {
                await MainActor.run {
                    checkingUpdate = false
                    updateText = "检查失败"
                    DiagnosticsLog.shared.append("update", "检查更新失败：\(error.localizedDescription)", tone: 3)
                }
            }
        }
    }

    private func compareVersion(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.split(separator: ".").compactMap { Int($0) }
        let b = rhs.split(separator: ".").compactMap { Int($0) }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }
}

// MARK: - 系统权限

private struct PermissionGuideView: View {
    private let items: [DiagPermissionItem] = [
        DiagPermissionItem(id: "本地网络", detail: "连接车机热点、把固件推到 10086 需要它。首次连接时系统会弹窗，务必允许。", icon: "wifi", tone: Theme.brand),
        DiagPermissionItem(id: "蓝牙", detail: "连接 OBD 模块 / 控制器 / 保护板，读取 0x59、0x81 等帧。", icon: "dot.radiowaves.left.and.right", tone: Theme.teal),
        DiagPermissionItem(id: "定位", detail: "iOS 要求蓝牙扫描必须带定位授权，仅用于车辆连接。", icon: "location.fill", tone: Theme.indigo),
        DiagPermissionItem(id: "通知", detail: "后台保活与升级结果提醒。", icon: "bell.badge.fill", tone: Theme.orange)
    ]

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(item.tone)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.id)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.label)
                            Text(item.detail)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("授权清单")
            } footer: {
                Text("拒绝本地网络权限时，HTTP 固件服务会停在「系统未放行本地网络」，仪表无法拉包；去 设置 → 极核智行 里打开即可。")
            }

            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    DiagRow(icon: "gearshape.fill", title: "打开系统设置")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("系统权限")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 端口

private struct PortsStatusView: View {
    @ObservedObject private var network = DiagNetworkMonitor.shared
    @State private var host = "192.168.0.1"
    @State private var results: [PortProbeResult] = []
    @State private var probing = false

    private let services: [DiagServiceItem] = [
        DiagServiceItem(id: 10950, name: "AE3 备用口", note: "T507 平台，不适用本车"),
        DiagServiceItem(id: 10086, name: "车机 Key OTA", note: "0x5A48 帧头 / Gemini 刷写入口"),
        DiagServiceItem(id: 8080, name: "车机后台", note: "后门页与调试接口"),
        DiagServiceItem(id: 5555, name: "ADB", note: "cf_emctl 等命令通道"),
        DiagServiceItem(id: 8022, name: "SSH", note: "root 调试（需车机放行）")
    ]

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: network.wifiReady ? "wifi" : "wifi.slash")
                        .foregroundStyle(network.wifiReady ? Theme.green : Theme.orange)
                    Text(network.summary)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                }
            } header: {
                Text("本机网络")
            }

            Section {
                ForEach(services) { service in
                    HStack(spacing: 12) {
                        Text(":\(service.id)")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.label)
                            .frame(width: 62, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.label)
                            Text(service.note)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("端口表")
            } footer: {
                Text("端口只是候选入口；AE5 使用 Raw NAND + UBI，能不能 dump 还要看认证与 root 权限。")
            }

            Section {
                HStack {
                    Text("目标")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    TextField("192.168.0.1", text: $host)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Button {
                    runProbe()
                } label: {
                    HStack {
                        if probing {
                            ProgressView().scaleEffect(0.8)
                        }
                        Text(probing ? "探测中…" : "探测全部端口")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                }
                .disabled(probing)

                ForEach(results) { item in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(item.ok ? Theme.green : Theme.red.opacity(0.7))
                            .frame(width: 8, height: 8)
                        Text(":\(String(item.port))")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        Text(item.ok ? "开放" : "关闭")
                            .font(.system(size: 14))
                            .foregroundStyle(item.ok ? Theme.label : Theme.secondary)
                        Spacer(minLength: 0)
                        Text(item.detail)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            } header: {
                Text("连通性")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("核心端口服务")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runProbe() {
        probing = true
        results = []
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var collected: [PortProbeResult] = []
        let group = DispatchGroup()

        for service in services {
            group.enter()
            TCPProbe.probe(host: target, port: service.id) { ok, ms, message in
                collected.append(PortProbeResult(port: service.id, ok: ok, detail: ok ? String(format: "%.0f ms", ms) : message))
                DiagnosticsLog.shared.append("ports", "\(target):\(service.id) \(ok ? "开放" : "不可用") · \(message)", tone: ok ? 1 : 2)
                group.leave()
            }
        }

        group.notify(queue: .main) {
            results = collected.sorted { $0.port < $1.port }
            probing = false
        }
    }
}

private struct PortProbeResult: Identifiable {
    let id = UUID()
    let port: UInt16
    let ok: Bool
    let detail: String
}

// MARK: - 日志

struct DiagnosticsLogListView: View {
    @ObservedObject private var log = DiagnosticsLog.shared

    var body: some View {
        List {
            if log.entries.isEmpty {
                Section {
                    DiagEmptyHint(text: "还没有记录。打开任一高级工具或连接车辆后自动写入。")
                }
            } else {
                Section {
                    ForEach(log.entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(DiagFormat.time(entry.date))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.tertiary)
                                Text(entry.channel)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(toneColor(entry.tone).opacity(0.9))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(toneColor(entry.tone).opacity(0.12))
                                    )
                                Spacer(minLength: 0)
                            }
                            Text(entry.text)
                                .font(.system(size: 13))
                                .foregroundStyle(entry.tone == 3 ? Theme.red : Theme.label)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("协议交互日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("清空") { log.clear() }
            }
        }
        .overlay(alignment: .bottom) {
            Text("共 \(log.entries.count) 条")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .padding(.bottom, 6)
        }
    }

    private func toneColor(_ tone: Int) -> Color {
        switch tone {
        case 1: return Theme.green
        case 2: return Theme.orange
        case 3: return Theme.red
        default: return Theme.brand
        }
    }
}

// MARK: - 固件分析公共块

private struct FirmwareAnalysisSections: View {
    let analysis: FirmwareAnalysis

    var body: some View {
        Section {
            DiagRow(icon: "doc.fill", title: "文件", detail: analysis.fileName)
            DiagRow(icon: "internaldrive", title: "大小", detail: DiagFormat.size(analysis.byteSize))
            DiagRow(icon: "tag.fill", title: "类型", detail: analysis.kindText,
                    tone: analysis.canPush ? Theme.green : Theme.orange)
            if let version = analysis.geminiVersion {
                DiagRow(icon: "number", title: "GEMINI 版本", detail: version, tone: Theme.indigo)
            }
            Text(analysis.verdict)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(analysis.canPush ? Theme.green : Theme.red)
        } header: {
            Text("包概览")
        }

        Section {
            ForEach(analysis.findings) { finding in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: finding.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(finding.ok ? Theme.green : Theme.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(finding.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.label)
                        Text(finding.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("结构与校验")
        }

        Section {
            DiagRow(icon: "number.square", title: "SHA-256", detail: String(analysis.sha256.prefix(16)) + "…")
            DiagRow(icon: "number.square.fill", title: "MD5", detail: analysis.md5)
            if let declared = analysis.md5Declared {
                DiagRow(icon: "checkmark.seal", title: "包头 MD5SUM", detail: declared,
                        tone: analysis.md5Matches == true ? Theme.green : Theme.red)
            }
            if !analysis.partitionNames.isEmpty {
                Text(analysis.partitionNames.joined(separator: " · "))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.secondary)
            }
            if !analysis.zipEntries.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ZIP 条目 \(analysis.zipEntries.count)")
                        .font(.system(size: 13, weight: .semibold))
                    ForEach(analysis.zipEntries.prefix(8), id: \.self) { name in
                        Text(name)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }
        } header: {
            Text("摘要")
        }
    }
}

// MARK: - 1. 固件备份检测

struct FirmwareBackupProbeView: View {
    @State private var showPicker = false
    @State private var analysis: FirmwareAnalysis?
    @State private var errorText: String?
    @State private var host = "192.168.0.1"
    @State private var results: [PortProbeResult] = []
    @State private var probing = false

    private let backupPorts: [(UInt16, String)] = [
        (10086, "Key OTA"), (8080, "车机后台"), (80, "HTTP"), (5555, "ADB"), (8022, "SSH")
    ]

    var body: some View {
        List {
            Section {
                Button {
                    showPicker = true
                } label: {
                    DiagRow(icon: "folder.badge.plus", title: "选择固件包", detail: "ISP_UPDT.BIN / ZIP")
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.red)
                }
            } header: {
                Text("固件包")
            } footer: {
                Text("AE5 使用 Raw NAND + UBI。检测到端口仅代表存在候选入口；必须进一步确认认证和 root 权限，才会开放真实 Dump。")
            }

            if let analysis {
                FirmwareAnalysisSections(analysis: analysis)
            }

            Section {
                HStack {
                    Text("目标")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    TextField("192.168.0.1", text: $host)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Button {
                    runProbe()
                } label: {
                    HStack {
                        if probing { ProgressView().scaleEffect(0.8) }
                        Text(probing ? "探测中…" : "探测候选入口")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                }
                .disabled(probing)

                ForEach(results) { item in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(item.ok ? Theme.green : Theme.secondary.opacity(0.35))
                            .frame(width: 8, height: 8)
                        Text(":\(String(item.port))")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        Text(item.ok ? "响应" : "无响应")
                            .font(.system(size: 13))
                            .foregroundStyle(item.ok ? Theme.label : Theme.secondary)
                        Spacer(minLength: 0)
                        Text(item.detail)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            } header: {
                Text("候选入口")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("车机固件备份检测")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.data, .zip, .item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                load(url)
            case .failure(let error):
                errorText = "选取失败：\(error.localizedDescription)"
            }
        }
    }

    private func load(_ url: URL) {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let result = FirmwareAnalyzer.analyze(data: data, fileName: url.lastPathComponent)
            analysis = result
            errorText = nil
            DiagnosticsLog.shared.append("firmware", "解析 \(url.lastPathComponent)：\(result.verdict)", tone: result.canPush ? 1 : 2)
        } catch {
            errorText = "读取失败：\(error.localizedDescription)"
            DiagnosticsLog.shared.append("firmware", "读取失败：\(error.localizedDescription)", tone: 3)
        }
    }

    private func runProbe() {
        probing = true
        results = []
        var collected: [PortProbeResult] = []
        let group = DispatchGroup()
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)

        for item in backupPorts {
            group.enter()
            TCPProbe.probe(host: target, port: item.0) { ok, ms, message in
                collected.append(PortProbeResult(port: item.0, ok: ok, detail: ok ? String(format: "%.0f ms", ms) : "关闭"))
                DiagnosticsLog.shared.append("backup", "\(target):\(item.0)（\(item.1)）\(ok ? "响应" : "无响应") · \(message)", tone: ok ? 1 : 2)
                group.leave()
            }
        }

        group.notify(queue: .main) {
            results = collected.sorted { $0.port < $1.port }
            probing = false
        }
    }
}

// MARK: - 2. Key OTA 推包（AE5I-OTA-Tool 协议）

struct KeyOTAPushView: View {
    @StateObject private var engine = KeyOTAEngine()
    @ObservedObject private var log = DiagnosticsLog.shared

    @State private var showPicker = false
    @State private var pickedURL: URL?
    @State private var pickedSize = 0
    @State private var analysis: FirmwareAnalysis?
    @State private var md5 = "—"
    @State private var errorText: String?
    @State private var host = OTAWire.defaultHost
    @State private var showConfirm = false

    private var phaseColor: Color {
        switch engine.phase {
        case .success: return Theme.green
        case .failed: return Theme.red
        case .cancelled: return Theme.orange
        case .idle: return Theme.secondary
        default: return Theme.brand
        }
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "wifi")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                    Text("先把 iPhone 连到仪表热点：SSID 以 ZEEHO- 开头，密码 00A0400022 或 12345678；仪表地址 \(OTAWire.defaultHost):\(OTAWire.defaultPort)。")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("连接仪表")
            }

            Section {
                Button {
                    showPicker = true
                } label: {
                    DiagRow(icon: "folder.badge.plus", title: "选择固件包",
                            detail: pickedURL == nil ? "未选择" : DiagFormat.size(pickedSize))
                }

                if let analysis {
                    DiagRow(icon: "doc.fill", title: "文件名", detail: analysis.fileName)
                    DiagRow(icon: "tag.fill", title: "类型", detail: analysis.kindText,
                            tone: analysis.kind == .gemini ? Theme.green : Theme.orange)
                    DiagRow(icon: "number.square.fill", title: "MD5", detail: md5)
                    Text(analysis.verdict)
                        .font(.system(size: 13))
                        .foregroundStyle(analysis.canPush ? Theme.green : Theme.orange)
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.red)
                }
            } header: {
                Text("固件包")
            } footer: {
                Text("支持 Gemini ISP 镜像与音频资源包。包结构只作提示、不阻止推送，最终由仪表 VerifyChecksum 决定。")
            }

            Section {
                HStack {
                    Text("仪表地址")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    TextField("192.168.0.1", text: $host)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                DiagRow(icon: "number", title: "端口", detail: String(OTAWire.defaultPort))
                DiagRow(icon: "info.circle", title: "仪表版本", detail: engine.instrumentVersion)
            } header: {
                Text("仪表")
            }

            Section {
                HStack(spacing: 8) {
                    Circle()
                        .fill(phaseColor)
                        .frame(width: 8, height: 8)
                    Text(engine.phase.text)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(engine.phase.isBusy ? Theme.label : phaseColor)
                    Spacer(minLength: 0)
                }

                if engine.totalBytes > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: engine.progress)
                            .tint(engine.phase == .success ? Theme.green : Theme.brand)
                        HStack {
                            Text("\(Int(engine.progress * 100))%")
                            Spacer(minLength: 8)
                            Text("\(DiagFormat.size(engine.sentBytes)) / \(DiagFormat.size(engine.totalBytes))")
                        }
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                    }
                    .padding(.vertical, 2)
                }

                if engine.phase.isBusy {
                    Button {
                        engine.cancel()
                    } label: {
                        Text("取消推送")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.red)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    Button {
                        showConfirm = true
                    } label: {
                        Text("开始推送")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(pickedURL == nil ? Theme.secondary : Theme.green)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(pickedURL == nil)
                }
            } header: {
                Text("推送进度")
            } footer: {
                Text("流程：VERSION → OTA_START(size/md5/name/type) → OTA_PREPARE → 4KB 分片 → OTA_END → OTA_VERIFY。")
            }

            Section {
                DiagRow(icon: "checkmark.seal", title: "校验响应", detail: engine.verifyResponse)
            } header: {
                Text("仪表响应")
            }

            Section {
                if log.recent("ota", limit: 1).isEmpty {
                    DiagEmptyHint(text: "还没有 OTA 记录。")
                }
                ForEach(log.recent("ota", limit: 10).reversed()) { entry in
                    HStack(spacing: 8) {
                        Text(DiagFormat.time(entry.date))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.tertiary)
                        Text(entry.text)
                            .font(.system(size: 12))
                            .foregroundStyle(entry.tone == 3 ? Theme.red : Theme.secondary)
                        Spacer(minLength: 0)
                    }
                }
            } header: {
                Text("推送日志")
            }

            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.orange)
                    Text("传完会立即触发刷写；刷写中断电或断网可能导致仪表无法启动。请保持亮屏、接通电源。")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("Key OTA 推包")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item, .data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { load(url) }
            case .failure(let error):
                errorText = "选取失败：\(error.localizedDescription)"
            }
        }
        .alert("推送升级包到仪表？", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("开始推送", role: .destructive) { startPush() }
        } message: {
            Text("将通过 WiFi 把 \(analysis?.fileName ?? "固件")（\(DiagFormat.size(pickedSize))）写入仪表。传输中断电或断网可能导致仪表无法启动。")
        }
        .onDisappear {
            if engine.phase.isBusy { engine.cancel() }
        }
    }

    private func load(_ url: URL) {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        do {
            // 安全作用域在 defer 里释放，之后引擎读不到原地址，先复制进沙盒。
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("ota-\(UUID().uuidString)-\(url.lastPathComponent)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: url, to: dest)

            let data = try Data(contentsOf: dest, options: .mappedIfSafe)
            guard !data.isEmpty else {
                errorText = "固件包是空的"
                return
            }

            let result = FirmwareAnalyzer.analyze(data: data, fileName: url.lastPathComponent)
            analysis = result
            md5 = result.md5
            pickedSize = data.count
            pickedURL = dest
            errorText = nil
            engine.reset()
            DiagnosticsLog.shared.append("ota", "载入 \(url.lastPathComponent) · \(result.verdict)")
        } catch {
            errorText = "读取失败：\(error.localizedDescription)"
            DiagnosticsLog.shared.append("ota", "读取失败：\(error.localizedDescription)", tone: 3)
        }
    }

    private func startPush() {
        guard let url = pickedURL else { return }
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            errorText = "仪表地址不能为空"
            return
        }
        errorText = nil
        Task { await engine.push(fileURL: url, host: target, port: OTAWire.defaultPort) }
    }
}

// MARK: - 3. 镜像通道调试

struct MirrorChannelDebugView: View {
    @ObservedObject private var log = DiagnosticsLog.shared
    @State private var copied = false

    var body: some View {
        List {
            Section {
                DiagRow(icon: "arrow.left.arrow.right", title: "控制命令", detail: "0x00020590", tone: Theme.indigo)
                DiagRow(icon: "number", title: "启动", detail: "control = 1")
                DiagRow(icon: "stop.fill", title: "停止", detail: "control = 0")
                DiagRow(icon: "person.badge.key", title: "identifier", detail: "6 · 停止时 UInt32.max")
                DiagRow(icon: "heart.fill", title: "保活", detail: "0x70000000 / 2 s", tone: Theme.orange)
            } header: {
                Text("通道常量")
            } footer: {
                Text("与 ZEEWHO 的「镜像控制 0x00020590」一致：R2A 启动负载、HUID 鉴权前置、P2C 优雅停止（control=0）。")
            }

            Section {
                Button {
                    UIPasteboard.general.string = "{\"control\":1}"
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    DiagRow(icon: "doc.on.doc", title: copied ? "已复制" : "复制启动负载", detail: "{\"control\":1}")
                }

                NavigationLink {
                    DiagnosticsLogListView()
                } label: {
                    DiagRow(icon: "text.alignleft", title: "全部日志", detail: "\(log.entries.count) 条")
                }
            } header: {
                Text("操作")
            }

            Section {
                if let last = log.last("mirror") {
                    DiagRow(icon: "clock", title: "最近一次", detail: DiagFormat.time(last.date))
                    Text(last.text)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .textSelection(.enabled)
                } else {
                    DiagEmptyHint(text: "还没有镜像控制记录。在首页开始投屏 / 关闭投屏后，这里会写入 control=1 / control=0。")
                }

                ForEach(log.recent("mirror", limit: 12).reversed()) { entry in
                    HStack(spacing: 8) {
                        Text(DiagFormat.time(entry.date))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.tertiary)
                        Text(entry.text)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                        Spacer(minLength: 0)
                    }
                }
            } header: {
                Text("镜像事件")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("镜像通道调试")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. P2P 固件升级

struct P2PFirmwareView: View {
    @ObservedObject private var network = DiagNetworkMonitor.shared
    @State private var host = "192.168.0.1"
    @State private var reachable: Bool?
    @State private var detail = ""
    @State private var checking = false
    @State private var copied = false

    private let steps = [
        "仪表进入后门页，点 P2P Update（或 ADB: cf_emctl restart cf_upgrade）",
        "手机连上车机热点，或保持 Wi-Fi Direct (P2P) 直连",
        "确认 :10086 可连通，再回「Key OTA 推包」选固件开始推送",
        "仪表拉包 → VerifyChecksum → 底层刷写，全程接通电源"
    ]

    var body: some View {
        List {
            Section {
                DiagRow(icon: network.wifiReady ? "wifi" : "wifi.slash", title: "组网状态",
                        detail: network.wifiReady ? "Wi-Fi 就绪" : "未连接",
                        tone: network.wifiReady ? Theme.green : Theme.orange)
                Text(network.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
            } header: {
                Text("本机网络")
            }

            Section {
                HStack {
                    Text("仪表")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    TextField("192.168.0.1", text: $host)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Button {
                    check()
                } label: {
                    HStack {
                        if checking { ProgressView().scaleEffect(0.8) }
                        Text(checking ? "检查中…" : "检查 10086")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                }
                .disabled(checking)

                if let reachable {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(reachable ? Theme.green : Theme.red)
                            .frame(width: 8, height: 8)
                        Text(reachable ? "10086 可连通，可以开始推包" : "10086 不可用：\(detail)")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                NavigationLink {
                    KeyOTAPushView()
                } label: {
                    DiagRow(icon: "arrow.up.circle.fill", title: "去 Key OTA 推包", tone: Theme.brand)
                }
            } header: {
                Text("直连检查")
            }

            Section {
                ForEach(steps.indices, id: \.self) { index in
                    DiagStepRow(index: "\(index + 1)", text: steps[index], state: 0)
                }
            } header: {
                Text("升级步骤")
            }

            Section {
                Button {
                    UIPasteboard.general.string = "adb shell cf_emctl restart cf_upgrade"
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    DiagRow(icon: "terminal.fill", title: copied ? "已复制" : "复制 ADB 命令",
                            detail: "cf_emctl restart cf_upgrade", tone: Theme.teal)
                }
            } header: {
                Text("仪表侧")
            } footer: {
                Text("P2P 直连没有路由器时，手机会失去外网，属正常现象；刷写完成后再切回正常 Wi-Fi。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("P2P 固件升级")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func check() {
        checking = true
        reachable = nil
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        TCPProbe.probe(host: target, port: 10086) { ok, ms, message in
            checking = false
            reachable = ok
            detail = ok ? String(format: "%.0f ms", ms) : message
            DiagnosticsLog.shared.append("p2p", "\(target):10086 \(ok ? "可连通" : "不可用") · \(message)", tone: ok ? 1 : 2)
        }
    }
}
