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

private enum OTAPalette {
    static let background = Color(hex: 0x080D14)
    static let card = Color(hex: 0x101722)
    static let stroke = Color(hex: 0x1F2937)
    static let field = Color(hex: 0x171F2B)
    static let track = Color(hex: 0x222C3B)
    static let primary = Color(hex: 0xF2F5FA)
    static let secondary = Color(hex: 0x8B96A8)
    static let tertiary = Color(hex: 0x5B6675)
    static let greenFill = Color(hex: 0x173D2B)
    static let greenText = Color(hex: 0x5BC08D)
    static let whiteButton = Color(hex: 0xF3F5F9)
    static let ink = Color(hex: 0x0A0F16)
    static let progress = Color(hex: 0x47B881)
}

struct KeyOTAPushView: View {
    @StateObject private var engine = KeyOTAEngine()
    @ObservedObject private var log = DiagnosticsLog.shared
    @ObservedObject private var inbox = OTAImportInbox.shared
    @ObservedObject private var library = FirmwareLibrary.shared

    @State private var showPicker = false
    @State private var showLibrary = false
    @State private var showDownload = false
    @State private var downloadLink = ""
    @State private var downloading = false
    @State private var pickedURL: URL?
    @State private var pickedName = ""
    @State private var pickedSize = 0
    @State private var analysis: FirmwareAnalysis?
    @State private var preparing = false
    @State private var errorText: String?
    @State private var host = OTAWire.defaultHost
    @State private var triggerFlash = true
    @State private var showConfirm = false
    @State private var probing = false
    @State private var probeText: String?
    @State private var probeOK = false
    @State private var copiedLog = false

    private var cardTitle: String {
        if preparing { return "正在解压 / 校验固件包…" }
        switch engine.phase {
        case .idle:
            return pickedURL == nil ? "等待选择升级包" : "已选择 \(pickedName)"
        case .success:
            return "推送成功"
        case .failed:
            return "推送失败"
        case .cancelled:
            return "已取消"
        default:
            return engine.phase.text
        }
    }

    private var percentText: String {
        "\(Int(engine.progress * 100))%"
    }

    private var sizeText: String {
        if engine.totalBytes > 0 {
            return String(format: "%.1f / %.1f MB", Double(engine.sentBytes) / 1_048_576, Double(engine.totalBytes) / 1_048_576)
        }
        return String(format: "%.1f MB", Double(pickedSize) / 1_048_576)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                progressCard
                controlCard
                if let analysis { packageCard(analysis) }
                logCard
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(hex: 0xF07178))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .background(OTAPalette.background.ignoresSafeArea())
        .navigationTitle("Key OTA 推包")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(OTAPalette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .preferredColorScheme(.dark)
        // 不用 SwiftUI 的 fileImporter：它固定按「导入副本」模式打开，Chrome 等
        // File Provider 里的大 .BIN 会被灰掉选不了。改成 UIKit 选择器的原地打开模式，
        // 选完我们自己复制进沙盒。
        .sheet(isPresented: $showPicker) {
            OTAFilePicker(
                onPick: { url in
                    showPicker = false
                    importFile(url)
                },
                onCancel: { showPicker = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showLibrary) {
            FirmwareLibraryView(
                onPick: { item in
                    showLibrary = false
                    preparePickedURL(item.url, displayName: item.name)
                },
                onClose: { showLibrary = false }
            )
        }
        .alert("从链接下载固件", isPresented: $showDownload) {
            TextField("https://…/GEMINI_PACK.BIN", text: $downloadLink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button {
                downloadFirmware()
            } label: {
                Text(downloading ? "下载中…" : "下载")
            }
            .disabled(downloading)
        } message: {
            Text("下载到本机固件库，完成后自动选中；适合把 BIN 放在网盘/直链的场景。")
        }
        .alert("推送升级包到仪表？", isPresented: $showConfirm) {
            Button("取消", role: .cancel) {}
            Button("开始推送", role: .destructive) { startPush() }
        } message: {
            Text(triggerFlash
                 ? "将通过 WiFi 把 \(pickedName)（\(DiagFormat.size(pickedSize))）写入仪表，传完立即校验并刷写。"
                 : "只推送不触发刷写：\(pickedName)（\(DiagFormat.size(pickedSize))）会传到仪表暂存，不会自动校验。")
        }
        .onAppear {
            consumeInbox()
        }
        .onChange(of: inbox.pendingURL) { _ in
            consumeInbox()
        }
        .onDisappear {
            if engine.phase.isBusy { engine.cancel() }
        }
    }

    // MARK: 卡片

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(cardTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(OTAPalette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 6)
                Text(percentText)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OTAPalette.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(OTAPalette.track))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(OTAPalette.track)
                        .frame(height: 5)
                    Capsule(style: .continuous)
                        .fill(OTAPalette.progress)
                        .frame(width: max(0, min(1, engine.progress)) * geo.size.width, height: 5)
                }
            }
            .frame(height: 5)

            Text(sizeText)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(OTAPalette.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                showPicker = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "folder")
                        .font(.system(size: 15, weight: .semibold))
                    Text("选择升级包（ZIP / BIN）")
                        .font(.system(size: 16, weight: .semibold))
                }
                .foregroundStyle(OTAPalette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(OTAPalette.whiteButton)
                )
            }
            .buttonStyle(.plain)
            .disabled(engine.phase.isBusy || preparing)
            .opacity(engine.phase.isBusy || preparing ? 0.5 : 1)

            HStack(spacing: 10) {
                Button {
                    library.refresh()
                    showLibrary = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 13, weight: .semibold))
                        Text("本机固件库（\(library.items.count)）")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(OTAPalette.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(OTAPalette.field)
                    )
                }
                .buttonStyle(.plain)
                .disabled(engine.phase.isBusy)

                Button {
                    showDownload = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 13, weight: .semibold))
                        Text(downloading ? "下载中" : "从链接下载")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(OTAPalette.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(OTAPalette.field)
                    )
                }
                .buttonStyle(.plain)
                .disabled(engine.phase.isBusy || downloading)
            }

            Text("Chrome 里 .BIN 被灰选？压成 ZIP 再选（App 自动解出 GEMINI_PACK.BIN，ZEEWHO 同款通道）；或把包拷进「文件 → 我的 iPhone → ZYNPJ 极核智行 → OTA」，直接从固件库选。")
                .font(.system(size: 11))
                .foregroundStyle(OTAPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !pickedName.isEmpty {
                HStack(spacing: 6) {
                    Text(pickedName)
                        .lineLimit(1)
                    Text("·")
                    Text(DiagFormat.size(pickedSize))
                    if let analysis {
                        Text("·")
                        Text(analysis.kindText)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(OTAPalette.tertiary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("仪表地址（端口 10086）")
                    .font(.system(size: 13))
                    .foregroundStyle(OTAPalette.secondary)

                TextField("192.168.0.1", text: $host)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(OTAPalette.primary)
                    .tint(OTAPalette.greenText)
                    .padding(.horizontal, 14)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(OTAPalette.field)
                    )
                    .disabled(engine.phase.isBusy)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.numbersAndPunctuation)

                if let probeText {
                    Text(probeText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(probeOK ? OTAPalette.greenText : Color(hex: 0xE0A458))
                }

                HStack(spacing: 8) {
                    hostPreset("ZEEHO 192.168.0.1", value: OTAWire.defaultHost)
                    hostPreset("KeyOTA 192.168.49.1", value: OTAWire.keyOTAHost)
                    Spacer(minLength: 0)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(OTAPalette.track)
                        .frame(width: 36, height: 36)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(triggerFlash ? OTAPalette.greenText : OTAPalette.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("传完后发送 OTA 触发刷写")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(OTAPalette.primary)
                    Text("关闭时只把升级包落盘，不触发刷写")
                        .font(.system(size: 12))
                        .foregroundStyle(OTAPalette.secondary)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: $triggerFlash)
                    .labelsHidden()
                    .tint(OTAPalette.greenText)
                    .disabled(engine.phase.isBusy)
            }

            HStack(spacing: 12) {
                Button {
                    probePort()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 14, weight: .semibold))
                        Text(probing ? "探测中" : "探测端口")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(OTAPalette.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(OTAPalette.whiteButton)
                    )
                }
                .buttonStyle(.plain)
                .disabled(probing || engine.phase.isBusy)
                .opacity(probing ? 0.55 : 1)

                Button {
                    if engine.phase.isBusy {
                        engine.cancel()
                    } else {
                        showConfirm = true
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: engine.phase.isBusy ? "stop.fill" : "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                        Text(engine.phase.isBusy ? "取消推送" : "开始推送")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(engine.phase.isBusy ? Color(hex: 0xE0716F) : OTAPalette.greenText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(engine.phase.isBusy ? Color(hex: 0x3A1D22) : OTAPalette.greenFill)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!engine.phase.isBusy && (pickedURL == nil || preparing))
                .opacity(!engine.phase.isBusy && (pickedURL == nil || preparing) ? 0.45 : 1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func hostPreset(_ title: String, value: String) -> some View {
        Button {
            host = value
            probeText = nil
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(host == value ? OTAPalette.greenText : OTAPalette.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(host == value ? OTAPalette.greenFill : OTAPalette.track)
                )
        }
        .buttonStyle(.plain)
        .disabled(engine.phase.isBusy)
    }

    private func packageCard(_ analysis: FirmwareAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("固件包结构")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OTAPalette.primary)
                Text(analysis.kindText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(OTAPalette.tertiary)
                Spacer(minLength: 6)
                Text(analysis.canPush ? "可推送" : "需确认")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(analysis.canPush ? OTAPalette.greenText : Color(hex: 0xE0A458))
            }

            ForEach(Array(analysis.findings.prefix(5))) { finding in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: finding.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(finding.ok ? OTAPalette.greenText : Color(hex: 0xE0A458))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(finding.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(OTAPalette.primary)
                        Text(finding.detail)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(OTAPalette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Text("整包 MD5 \(String(analysis.md5.prefix(16)))… · SHA-256 \(String(analysis.sha256.prefix(16)))…")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(OTAPalette.tertiary)
                .textSelection(.enabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var otaEntries: [DiagnosticsLog.Entry] {
        log.recent("ota", limit: 200)
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("刷机日志")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OTAPalette.primary)

                Text("\(otaEntries.count) 条")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(OTAPalette.tertiary)

                Spacer(minLength: 6)

                Button {
                    copyLog()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedLog ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(copiedLog ? "已复制" : "复制日志")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(copiedLog ? OTAPalette.greenText : OTAPalette.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(copiedLog ? OTAPalette.greenFill : OTAPalette.track)
                    )
                }
                .buttonStyle(.plain)
                .disabled(otaEntries.isEmpty)
                .opacity(otaEntries.isEmpty ? 0.45 : 1)
            }

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        if otaEntries.isEmpty {
                            Text("暂无日志：选包后先做包解析，推送时逐条记录协议收发。")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(OTAPalette.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ForEach(otaEntries) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(DiagFormat.time(entry.date))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(OTAPalette.tertiary)
                                        .frame(width: 86, alignment: .leading)
                                    Text(entry.text)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(entry.tone == 3 ? Color(hex: 0xE0716F) : (entry.tone == 1 ? OTAPalette.greenText : OTAPalette.secondary))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .id(entry.id)
                            }
                        }
                    }
                    .padding(10)
                }
                .frame(height: 240)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(OTAPalette.field)
                )
                .onChange(of: otaEntries.count) { _ in
                    guard let last = otaEntries.last else { return }
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
                .onAppear {
                    guard let last = otaEntries.last else { return }
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(OTAPalette.card)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(OTAPalette.stroke, lineWidth: 1)
            )
    }

    // MARK: 动作

    private func consumeInbox() {
        guard let url = inbox.pendingURL else { return }
        _ = inbox.consume()
        if let stored = FirmwareLibrary.shared.ingest(url) {
            preparePickedURL(stored, displayName: stored.lastPathComponent)
        } else {
            preparePickedURL(url, displayName: url.lastPathComponent)
        }
    }

    private func importFile(_ url: URL) {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        // 先存进本机固件库：下次不用再碰系统选择器（Chrome 里的 .BIN 会被灰选）。
        guard let stored = FirmwareLibrary.shared.ingest(url) else {
            errorText = "读取失败：无法写入本机固件库"
            return
        }
        preparePickedURL(stored, displayName: stored.lastPathComponent)
    }

    private func downloadFirmware() {
        guard !downloadLink.isEmpty else { return }
        downloading = true
        FirmwareLibrary.shared.download(from: downloadLink) { result in
            downloading = false
            switch result {
            case .success(let item):
                errorText = nil
                preparePickedURL(item.url, displayName: item.name)
            case .failure(let error):
                errorText = "下载失败：\(error.localizedDescription)"
                DiagnosticsLog.shared.append("ota", "下载失败：\(error.localizedDescription)", tone: 3)
            }
        }
    }

    private func preparePickedURL(_ url: URL, displayName: String) {
        preparing = true
        errorText = nil
        // 128 MB 的包要算 MD5/SHA-256，ZIP 还要解压，全部放到后台，避免卡死主线程。
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard !data.isEmpty else {
                    DispatchQueue.main.async {
                        self.preparing = false
                        self.errorText = "固件包是空的"
                    }
                    return
                }

                var effectiveData = data
                var effectiveURL = url
                var effectiveName = displayName

                // ZIP 通道：ZEEWHO 同样接受「含 GEMINI_PACK.BIN 的 ZIP」。
                // 这条路绕开了 .BIN 在 Files/Chrome 里被系统灰选的问题（.zip 永远可选）。
                if MiniZip.isZip(data) {
                    let names = MiniZip.entries(data)?.map { $0.name } ?? []
                    if let bin = MiniZip.geminiPackage(in: data) {
                        let temp = FileManager.default.temporaryDirectory
                            .appendingPathComponent("GEMINI_PACK.BIN")
                        try? FileManager.default.removeItem(at: temp)
                        try bin.write(to: temp, options: .atomic)
                        effectiveData = bin
                        effectiveURL = temp
                        effectiveName = "GEMINI_PACK.BIN（来自 \(displayName)）"
                        DiagnosticsLog.shared.append("ota", "ZIP 通道：已从 \(displayName) 解出 GEMINI_PACK.BIN · \(DiagFormat.size(bin.count))", tone: 1)
                    } else if names.contains(where: { $0.uppercased().contains("GEMINI_PACK.BIN") }) {
                        DispatchQueue.main.async {
                            self.preparing = false
                            self.errorText = "ZIP 里找到了 GEMINI_PACK.BIN，但解压失败（可能是 ZIP64 或加密包）"
                        }
                        DiagnosticsLog.shared.append("ota", "ZIP 解压失败：\(displayName)", tone: 3)
                        return
                    } else {
                        DiagnosticsLog.shared.append("ota", "ZIP 里没有 GEMINI_PACK.BIN，按音频/资源包继续检查", tone: 2)
                    }
                }

                let result = FirmwareAnalyzer.analyze(data: effectiveData, fileName: effectiveName)
                DispatchQueue.main.async {
                    self.preparing = false
                    self.analysis = result
                    self.pickedName = effectiveName
                    self.pickedSize = effectiveData.count
                    self.pickedURL = effectiveURL
                    self.errorText = result.canPush ? nil : result.verdict
                    self.engine.reset()
                    DiagnosticsLog.shared.append("ota", "载入 \(effectiveName) · \(result.verdict)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.preparing = false
                    self.errorText = "读取失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func probePort() {
        probing = true
        probeText = nil
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        TCPProbe.probe(host: target, port: OTAWire.defaultPort) { ok, ms, message in
            probing = false
            probeOK = ok
            probeText = ok ? String(format: "10086 可连通 · %.0f ms", ms) : "10086 不可达 · \(message)"
            DiagnosticsLog.shared.append("ota", "探测 \(target):10086 \(ok ? "可连通" : "不可达") · \(message)", tone: ok ? 1 : 2)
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
        let flash = triggerFlash
        Task { await engine.push(fileURL: url, host: target, port: OTAWire.defaultPort, triggerFlash: flash) }
    }

    private func copyLog() {
        let entries = otaEntries
        guard !entries.isEmpty else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        var lines: [String] = []
        lines.append("ZYNPJ \(version) · Key OTA 推包日志")
        lines.append("仪表 \(host):\(OTAWire.defaultPort) · \(triggerFlash ? "推完触发刷写" : "只落盘不刷写")")
        if !pickedName.isEmpty {
            lines.append("文件 \(pickedName) · \(DiagFormat.size(pickedSize))")
        }
        if let analysis {
            lines.append("包类型 \(analysis.kindText) · \(analysis.verdict)")
        }
        lines.append("状态 \(engine.phase.text) · \(Int(engine.progress * 100))%")
        lines.append(String(repeating: "-", count: 36))
        for entry in entries {
            lines.append("\(DiagFormat.time(entry.date)) \(entry.text)")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        copiedLog = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            copiedLog = false
        }
    }
}

// MARK: - 文件选择（原地打开，兼容 Chrome 等 File Provider 里的 .BIN）
//
// SwiftUI 的 fileImporter 走「导入副本」模式，Chrome 下载目录里的 .BIN 会被系统灰掉；
// UIDocumentPickerViewController 用 asCopy:false 只申请安全作用域访问，
// 选完由调用方自己复制进沙盒，所以系统不会再按「能不能导入」把文件禁掉。

struct OTAFilePicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    /// `.bin` 在 iOS 里被系统登记成 MacBinary 归档（com.apple.macbinary-archive），
    /// 它不继承 public.data，所以只传 public.data / public.item 时系统会把 .bin 灰掉。
    /// Apple 开发者论坛的结论：把 public.archive 一起要上就能选（.bin 属于归档类）。
    static var allowedTypes: [UTType] {
        var types: [UTType] = [.item, .data, .content, .archive, .diskImage]
        for identifier in ["com.apple.macbinary-archive", "com.apple.disk-image", "public.executable"] {
            if let type = UTType(identifier) {
                types.append(type)
            }
        }
        return types
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.allowedTypes, asCopy: false)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: OTAFilePicker

        init(_ parent: OTAFilePicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                parent.onCancel()
                return
            }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
// MARK: - 本机固件库（不经过系统选择器，永远不会灰选）
struct FirmwareLibraryView: View {
    let onPick: (FirmwareLibrary.Item) -> Void
    let onClose: () -> Void

    @ObservedObject private var library = FirmwareLibrary.shared

    private var dateFormatter: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 30, weight: .regular))
                            .foregroundStyle(OTAPalette.secondary)
                        Text("固件库是空的")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(OTAPalette.primary)
                        Text("把 GEMINI_PACK.BIN / .zip 拷进\n「文件 → 我的 iPhone → ZYNPJ 极核智行 → OTA」，\n回来点右上角刷新即可。")
                            .font(.system(size: 12))
                            .foregroundStyle(OTAPalette.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            ForEach(library.items) { item in
                                Button {
                                    onPick(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.name.lowercased().hasSuffix(".zip") ? "doc.zipper" : "memorychip")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(OTAPalette.greenText)
                                            .frame(width: 26)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(OTAPalette.primary)
                                                .lineLimit(1)
                                            Text("\(item.sizeText) · \(dateFormatter.string(from: item.date))")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(OTAPalette.tertiary)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(OTAPalette.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(OTAPalette.card)
                                .swipeActions {
                                    Button("删除", role: .destructive) {
                                        library.delete(item)
                                    }
                                }
                            }
                        } footer: {
                            Text("路径：文件 App → 我的 iPhone → ZYNPJ 极核智行 → OTA。放进来的 .BIN 不会经过系统文件选择器，所以不存在灰选。")
                                .font(.system(size: 10))
                                .foregroundStyle(OTAPalette.tertiary)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(OTAPalette.background.ignoresSafeArea())
            .navigationTitle("本机固件库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(OTAPalette.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭", action: onClose)
                        .foregroundStyle(OTAPalette.secondary)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        library.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .foregroundStyle(OTAPalette.greenText)
                }
            }
            .preferredColorScheme(.dark)
        }
        .onAppear { library.refresh() }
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
