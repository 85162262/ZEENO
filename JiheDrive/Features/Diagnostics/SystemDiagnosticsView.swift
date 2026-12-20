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
            IdleTimerManager.setActive(value, owner: "diagnostics.keepAwake")
        }
        .onAppear {
            IdleTimerManager.setActive(keepAwake, owner: "diagnostics.keepAwake")
        }
    }

    private func checkUpdate() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        updateText = "检查中…"

        Task {
            let result = await AppUpdatePrompt.shared.checkManually()
            await MainActor.run {
                checkingUpdate = false
                switch result {
                case .newer(let text), .upToDate(let text), .failed(let text):
                    updateText = text
                }
            }
        }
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
                Text("拒绝本地网络权限时，HTTP 固件服务会停在「系统未放行本地网络」，仪表无法拉包；去 设置 → ZEENO 里打开即可。")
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
    @State private var host = "192.168.0.1"
    @State private var results: [BackupPortResult] = []
    @State private var probing = false
    @State private var hasProbed = false

    private var verdict: String {
        guard hasProbed else {
            return "AE5 使用 Raw NAND + UBI。检测到端口仅代表存在候选入口；必须进一步确认认证和 root 权限，才会开放真实 Dump。"
        }
        return BackupProbeEngine.verdict(from: results)
    }

    private var verdictTone: Color {
        guard hasProbed else { return Theme.secondary }
        return results.contains { $0.ok && ($0.port == 23 || $0.port == 5555) } ? Theme.orange : Theme.secondary
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "externaldrive.badge.questionmark")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(verdictTone)
                        .frame(width: 34, height: 34)
                        .background(verdictTone.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(hasProbed ? "检测结论" : "能力边界")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                        Text(verdict)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(hasProbed ? Theme.label : Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("固件备份")
            } footer: {
                Text("本页只做入口探测与权限判定；不具备 root 时不会输出任何 Dump，也不提供伪造的备份文件。")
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(":\(String(item.port)) · \(item.service)")
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            Text(item.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(item.ok ? String(format: "%.0f ms", item.latency) : "无响应")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(item.ok ? Theme.green : Theme.secondary)
                    }
                }
            } header: {
                Text("候选入口")
            } footer: {
                Text("23 = Telnet，5555 = 无线 ADB。10086/8080/80 只能说明车机有服务，与能否读 NAND 无关。")
            }

            Section {
                Text("发现 Telnet 入口，但仍需有效账号及 root 权限后才能读取 NAND。")
                Text("发现无线 ADB，但仍需验证授权与 root 权限后才能读取 NAND。")
                Text("未发现无线 shell；现有 App 协议不能读取 Raw NAND/UBI，暂不可直接备份。")
            } header: {
                Text("原厂判定口径")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("如果无法通过触摸屏进入后门页，可通过 ADB 触发：")
                        .font(.system(size: 14, weight: .medium))
                    Text("1. 用 USB 线连接仪表调试口")
                    Text("2. adb shell")
                    Text("3. 确认文件就位后执行: cf_emctl restart cf_upgrade")
                        .font(.system(size: 13, design: .monospaced))
                }
                .font(.system(size: 14))
                .foregroundStyle(Theme.label)
                .padding(.vertical, 2)
            } header: {
                Text("ADB 触发路径")
            } footer: {
                Text("后门页提供 p2pUpdate / exportLog / resetFactory / wifiInf 四个功能；普通 App 协议无法替代。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("车机固件备份检测")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { DiagnosticsLog.shared.append("backup", "打开固件备份检测") }
    }

    private func runProbe() {
        probing = true
        hasProbed = true
        results = []
        var collected: [BackupPortResult] = []
        let group = DispatchGroup()
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)

        for item in BackupProbeEngine.ports {
            group.enter()
            TCPProbe.probe(host: target, port: item.0) { ok, ms, message in
                collected.append(BackupPortResult(
                    port: item.0,
                    service: item.1,
                    ok: ok,
                    latency: ms,
                    detail: ok ? message : message.isEmpty ? "端口关闭或无响应" : message
                ))
                DiagnosticsLog.shared.append("backup", "\(target):\(item.0)（\(item.1)）\(ok ? "响应" : "无响应") · \(message)", tone: ok ? 1 : 2)
                group.leave()
            }
        }

        group.notify(queue: .main) {
            results = collected.sorted { $0.port < $1.port }
            probing = false
            DiagnosticsLog.shared.append("backup", "探测完成：\(verdict)", tone: 1)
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
    @State private var showFolderPicker = false
    @State private var showFolderList = false
    @State private var folderFiles: [URL] = []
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
    @State private var preflight = OTAPreflightSnapshot.capture()
    @State private var guideModel = 0 // 0: AE5, 1: AE4
    @State private var holdSecondsLeft = 0
    @State private var holdTimer: Timer?
    @State private var showStagedConfirm = false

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

    /// 8 条 AE5 出包标准任一不通过就锁死推送按钮；选中非 AE5 包时不受影响。
    private var complianceLocked: Bool {
        analysis?.compliance?.passed == false
    }

    private var pushDisabled: Bool {
        pickedURL == nil || preparing
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                progressCard
                preflightCard
                guideCard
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
        .sheet(isPresented: $showFolderPicker) {
            FirmwareFolderPicker(
                onPick: { files in
                    showFolderPicker = false
                    if files.count == 1 {
                        importFile(files[0])
                    } else if files.isEmpty {
                        FirmwareFolderAccess.shared.release()
                        errorText = "这个文件夹里没有 BIN / ZIP / IMG 固件包"
                    } else {
                        folderFiles = files
                        showFolderList = true
                    }
                },
                onCancel: {
                    showFolderPicker = false
                    FirmwareFolderAccess.shared.release()
                }
            )
        }
        .sheet(isPresented: $showFolderList) {
            FolderFirmwareListSheet(
                files: folderFiles,
                onPick: { url in
                    showFolderList = false
                    importFile(url)
                },
                onCancel: {
                    showFolderList = false
                    FirmwareFolderAccess.shared.release()
                }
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

            Button {
                showFolderPicker = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 13, weight: .semibold))
                    Text("BIN 灰选时：按文件夹导入")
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
            .disabled(engine.phase.isBusy || preparing)

            Text("Chrome 里 .BIN 被灰选？压成 ZIP 再选（App 自动解出 GEMINI_PACK.BIN，ZEEWHO 同款通道）；或把包拷进「文件 → 我的 iPhone → ZEENO → OTA」，直接从固件库选。")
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
                .disabled(!engine.phase.isBusy && pushDisabled)
                .opacity(!engine.phase.isBusy && pushDisabled ? 0.45 : 1)
            }

            if engine.phase == .staged {
                Button {
                    showStagedConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bolt.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                        Text("发送独立触发命令（开始刷写）")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(OTAPalette.greenText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(OTAPalette.greenFill)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .alert("确认发送独立 OTA 触发命令？", isPresented: $showStagedConfirm) {
            Button("确认触发刷写", role: .destructive) {
                triggerStaged()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("升级包已落盘至仪表。点击后将直接向 \(host):\(OTAWire.defaultPort) 发送 OTA_END 与校验指令，仪表将立即开始刷写并重启，期间请勿断电。")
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
                Text(analysis.canPush ? "可推送" : (analysis.compliance != nil ? "已锁定" : "需确认"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(analysis.canPush ? OTAPalette.greenText : Color(hex: 0xE0A458))
            }

            HStack(spacing: 6) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(OTAPalette.greenText)
                Text("推送名")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(OTAPalette.secondary)
                Text(OTAWire.pushName)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(OTAPalette.primary)
                Spacer(minLength: 0)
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

            if let compliance = analysis.compliance {
                Rectangle()
                    .fill(OTAPalette.stroke)
                    .frame(height: 1)
                    .padding(.vertical, 3)

                HStack(spacing: 8) {
                    Text("AE5 出包标准")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(OTAPalette.primary)
                    Spacer(minLength: 4)
                    Text(compliance.summary)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(compliance.passed ? OTAPalette.greenText : Color(hex: 0xE0716F))
                }

                ForEach(compliance.rules) { rule in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(rule.id)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(OTAPalette.tertiary)
                            .frame(width: 14, alignment: .trailing)
                        Image(systemName: rule.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(rule.passed ? OTAPalette.greenText : Color(hex: 0xE0716F))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(OTAPalette.primary)
                            Text(rule.detail)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(OTAPalette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if !compliance.passed {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("8 条标准未全过，推送按钮已锁定。请回到出包工具重新生成，不要绕过门禁刷写。")
                            .font(.system(size: 10))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Color(hex: 0xE0716F))
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(hex: 0x2A1519))
                    )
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
        preparing = true
        FirmwareLibrary.shared.ingestAsync(url) { stored in
            if let stored {
                preparePickedURL(stored, displayName: stored.lastPathComponent)
            } else {
                preparePickedURL(url, displayName: url.lastPathComponent)
            }
        }
    }

    private func importFile(_ url: URL) {
        preparing = true
        errorText = nil
        DiagnosticsLog.shared.append("ota", "开始导入 \(url.lastPathComponent)", tone: 1)
        FirmwareLibrary.shared.ingestAsync(url) { stored in
            FirmwareFolderAccess.shared.release()
            guard let stored else {
                preparing = false
                errorText = "读取失败：无法写入本机固件库"
                return
            }
            preparePickedURL(stored, displayName: stored.lastPathComponent)
        }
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

    private var preflightCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("整车安全预检", systemImage: preflight.allPassed ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(preflight.allPassed ? OTAPalette.greenText : Color(hex: 0xE0A458))
                Spacer()
                Button("刷新") {
                    preflight = OTAPreflightSnapshot.capture()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(OTAPalette.secondary)
            }
            Text(preflight.summaryText)
                .font(.system(size: 12))
                .foregroundStyle(OTAPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                preflightPill("档位 \(preflight.gearText)", ok: preflight.obdConnected && preflight.isParkOrStopped)
                preflightPill("电量 \(preflight.socPercent.map { String(format: "%.0f%%", $0) } ?? "--")", ok: preflight.obdConnected && preflight.hasEnoughSoc)
                preflightPill(preflight.obdConnected ? "总线在线" : "OBD 离线", ok: preflight.obdConnected)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OTAPalette.card)
        )
        .onAppear { preflight = OTAPreflightSnapshot.capture() }
    }

    private func preflightPill(_ title: String, ok: Bool) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(ok ? OTAPalette.greenText : Color(hex: 0xE0A458))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(ok ? OTAPalette.greenFill.opacity(0.65) : Color(hex: 0x2A2319))
            )
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("进 OTA 引导与 10 秒计时器", systemImage: "hand.tap.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OTAPalette.primary)
                Spacer()
                Picker("", selection: $guideModel) {
                    Text("AE5").tag(0)
                    Text("AE4").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }

            Text(guideModel == 0
                 ? "AE5：主界面先按住「下 (Down)」，再按住「SET」满 10 秒直至出现 OTA Update…（按反会误入 BT960，单按下超 30 秒卡键）。"
                 : "AE4：主界面手把两侧两个摇杆同时往下按住（右边先快一点、左边慢一点）满 10 秒直至出现 OTA Update…（锁车/密码页会被拦截）。")
                .font(.system(size: 12))
                .foregroundStyle(OTAPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                startHoldTimer()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: holdSecondsLeft > 0 ? "timer" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(holdSecondsLeft > 0 ? "长按保持中：剩余 \(holdSecondsLeft) 秒（满 10 秒松开）" : "开始 10 秒长按计时")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(holdSecondsLeft > 0 ? Color(hex: 0xE0A458) : OTAPalette.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(OTAPalette.field)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OTAPalette.card)
        )
        .onDisappear {
            holdTimer?.invalidate()
            holdTimer = nil
        }
    }

    private func startHoldTimer() {
        holdTimer?.invalidate()
        holdSecondsLeft = 10
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
            if holdSecondsLeft > 1 {
                holdSecondsLeft -= 1
            } else {
                holdSecondsLeft = 0
                timer.invalidate()
                holdTimer = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                DiagnosticsLog.shared.append("ota", "10 秒长按计时结束，请松开按键并确认仪表出现 OTA Update…", tone: 1)
            }
        }
        holdTimer = t
    }

    private func triggerStaged() {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            errorText = "仪表地址不能为空"
            return
        }
        errorText = nil
        IdleTimerManager.setActive(true, owner: "ota.stagedFlash")
        Task {
            await engine.triggerStagedFlash(host: target, port: OTAWire.defaultPort)
            await MainActor.run {
                IdleTimerManager.setActive(false, owner: "ota.stagedFlash")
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
            probeText = ok ? String(format: "10086 可连通 · %.0f ms", ms) : "10086 不可达（\(message)）：请核对组合键/SW.1.01.15 0x137B4/TIME_WAIT 或改连 ZEEHO- 热点"
            DiagnosticsLog.shared.append("ota", "探测 \(target):10086 \(ok ? "可连通" : "不可达") · \(message)", tone: ok ? 1 : 2)
        }
    }

    private func startPush() {
        preflight = OTAPreflightSnapshot.capture()
        if !preflight.allPassed {
            DiagnosticsLog.shared.append("ota", "预检提示：\(preflight.summaryText)", tone: 2)
        }
        guard let url = pickedURL else { return }
        if let compliance = analysis?.compliance, !compliance.passed {
            DiagnosticsLog.shared.append("ota", "警告：AE5 出包标准未完全通过（\(compliance.summary)），用户确认继续推送", tone: 2)
        }
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            errorText = "仪表地址不能为空"
            return
        }
        errorText = nil
        let flash = triggerFlash
        IdleTimerManager.setActive(true, owner: "ota.push")
        Task {
            await engine.push(fileURL: url, host: target, port: OTAWire.defaultPort, triggerFlash: flash)
            await MainActor.run {
                IdleTimerManager.setActive(false, owner: "ota.push")
            }
        }
    }

    private func copyLog() {
        let entries = otaEntries
        guard !entries.isEmpty else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        var lines: [String] = []
        lines.append("ZEENO \(version) · Key OTA 推包日志")
        lines.append("仪表 \(host):\(OTAWire.defaultPort) · \(triggerFlash ? "推完触发刷写" : "只落盘不刷写")")
        if !pickedName.isEmpty {
            lines.append("文件 \(pickedName) · \(DiagFormat.size(pickedSize))")
        }
        if let analysis {
            lines.append("包类型 \(analysis.kindText) · \(analysis.verdict)")
        }
        lines.append("推送名 \(OTAWire.pushName)")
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

    /// ZEEWHO 的 iOS 端是 Flutter `file_picker_darwin`，它用的是 import 模式：
    /// `UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)`。
    /// import 模式下系统先把文件复制进 App 的 tmp 再交给我们，File Provider 是否支持
    /// 原地打开、文件首选 UTI 是否匹配都不再参与过滤，所以 Chrome 根目录的 BIN 也能点。
    /// 我们之前用 `asCopy: false`（open-in-place），系统要向 Chrome 的 File Provider 申请
    /// 安全作用域 URL，拿不到就直接灰选——这就是“同一个文件 ZEEWHO 能开、我们不能”的原因。
    static var allowedTypes: [UTType] { [.item] }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.allowedTypes, asCopy: true)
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
// MARK: - 文件夹导入（单个 .BIN 仍被系统灰选时的必通路径）

final class FirmwareFolderAccess {
    static let shared = FirmwareFolderAccess()
    private var folder: URL?
    private var accessing = false
    private init() {}

    func hold(_ url: URL) {
        release()
        folder = url
        accessing = url.startAccessingSecurityScopedResource()
        DiagnosticsLog.shared.append("ota", "已取得文件夹安全作用域：\(url.lastPathComponent)（\(accessing ? "可读" : "系统未授权")）", tone: accessing ? 1 : 2)
    }

    func release() {
        if accessing { folder?.stopAccessingSecurityScopedResource() }
        folder = nil
        accessing = false
    }
}

struct FirmwareFolderPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: FirmwareFolderPicker
        init(_ parent: FirmwareFolderPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let folder = urls.first else {
                parent.onCancel()
                return
            }
            FirmwareFolderAccess.shared.hold(folder)
            let keys: [URLResourceKey] = [.nameKey, .fileSizeKey, .isDirectoryKey]
            let list = (try? FileManager.default.contentsOfDirectory(at: folder,
                                                                     includingPropertiesForKeys: keys,
                                                                     options: [.skipsHiddenFiles])) ?? []
            let allowed = Set(["bin", "zip", "img", "hex", "pac", "rom", "fw"])
            let files = list.filter { url in
                guard allowed.contains(url.pathExtension.lowercased()) else { return false }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                return values?.isDirectory != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            parent.onPick(files)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct FolderFirmwareListSheet: View {
    let files: [URL]
    let onPick: (URL) -> Void
    let onCancel: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(files, id: \.self) { url in
                        Button {
                            onPick(url)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(Theme.brand)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(url.lastPathComponent)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.label)
                                        .lineLimit(2)
                                    Text(sizeText(url))
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundStyle(Theme.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.tertiary)
                            }
                        }
                    }
                } footer: {
                    Text("文件夹的安全作用域会保持到导入完成；选一个包后自动写入本机固件库并开始解析。")
                }
            }
            .navigationTitle("选择固件包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        onCancel()
                        dismiss()
                    }
                }
            }
        }
    }

    private func sizeText(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let size = values?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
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
                        Text("把 GEMINI_PACK.BIN / .zip 拷进\n「文件 → 我的 iPhone → ZEENO → OTA」，\n回来点右上角刷新即可。")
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
                            Text("路径：文件 App → 我的 iPhone → ZEENO → OTA。放进来的 .BIN 不会经过系统文件选择器，所以不存在灰选。")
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
    @ObservedObject private var hub = MirrorDebugHub.shared
    @ObservedObject private var log = DiagnosticsLog.shared
    @State private var commandHex = "20430"
    @State private var payloadHex = ""
    @State private var sendHint: String?
    @State private var sendTone: Int = 1

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Circle()
                        .fill(hub.attached ? Theme.green : Theme.secondary.opacity(0.4))
                        .frame(width: 9, height: 9)
                    Text(hub.attached ? "反向控制通道已建立" : "反向控制通道未建立")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    Text("\(hub.frames.count) 帧")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                }
                if let error = hub.lastError {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.red)
                }
                if !hub.attached {
                    Text("先在首页开始投屏，等仪表回连控制端口后再回来；否则发送会直接失败。")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                }
            } header: {
                Text("通道状态")
            } footer: {
                Text("ZEEWHO 的 `_MirrorControlDebugPage` 观察同一组 P2C 帧：0x20590 mirrorControl、0x20430 圆屏位置。")
            }

            Section {
                Button {
                    let ok = hub.sendJSON(command: 0x20590, object: ["control": 1])
                    sendHint = ok ? "已发送 0x20590 control=1" : hub.lastError
                    sendTone = ok ? 1 : 3
                } label: {
                    DiagRow(icon: "play.fill", title: "发送 mirrorControl 启动", detail: "0x20590 · {\"control\":1}", tone: Theme.green)
                }
                Button {
                    let ok = hub.sendJSON(command: 0x20590, object: ["control": 0])
                    sendHint = ok ? "已发送 0x20590 control=0" : hub.lastError
                    sendTone = ok ? 1 : 3
                } label: {
                    DiagRow(icon: "stop.fill", title: "发送 mirrorControl 停止", detail: "0x20590 · {\"control\":0}", tone: Theme.red)
                }
                Button {
                    UIPasteboard.general.string = "{\"control\":1}"
                    sendHint = "启动负载已复制"
                    sendTone = 1
                } label: {
                    DiagRow(icon: "doc.on.doc", title: "复制启动负载", detail: "{\"control\":1}")
                }
                Button {
                    hub.clear()
                    sendHint = "帧记录已清空"
                    sendTone = 1
                } label: {
                    DiagRow(icon: "trash", title: "清空帧记录", detail: "只清调试页，不动日志")
                }
            } header: {
                Text("快捷操作")
            } footer: {
                Text("启动 identifier = 6；停止 identifier = UInt32.max。这两条与首页投屏使用的是同一套命令。")
            }

            Section {
                HStack {
                    Text("命令")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    TextField("20430", text: $commandHex)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                }
                HStack {
                    Text("负载 HEX")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    TextField("可空，如 01 02 FF", text: $payloadHex)
                        .font(.system(size: 14, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                }
                Button {
                    sendRaw()
                } label: {
                    Text("发送原始 P2C 帧")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
                if let sendHint {
                    Text(sendHint)
                        .font(.system(size: 13))
                        .foregroundStyle(sendTone == 3 ? Theme.red : Theme.secondary)
                }
            } header: {
                Text("原始发送")
            } footer: {
                Text("identifier 固定为 0。负载按空格拆十六进制；0x20430 的负载结构未在 Dart AOT 中保留，按实车抓包逐字节对照。")
            }

            Section {
                if hub.frames.isEmpty {
                    DiagEmptyHint(text: "还没有帧。开始投屏后，0x20590 / 0x20430 / 0x10010 / 保活都会实时出现在这里。")
                } else {
                    ForEach(Array(hub.frames.suffix(40).reversed())) { frame in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(frame.direction)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(frame.direction == "RX" ? Theme.indigo : Theme.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background((frame.direction == "RX" ? Theme.indigo : Theme.orange).opacity(0.12), in: Capsule())
                                Text(frame.commandText)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                Text(DiagFormat.time(frame.date))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.tertiary)
                                Spacer(minLength: 0)
                                Text("\(frame.payload.count) B")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.secondary)
                            }
                            Text(frame.payloadText)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.secondary)
                                .textSelection(.enabled)
                                .lineLimit(3)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                HStack {
                    Text("实时帧")
                    Spacer()
                    Text("最近 40 帧")
                        .font(.caption)
                        .foregroundStyle(Theme.secondary)
                }
            }

            Section {
                NavigationLink {
                    DiagnosticsLogListView()
                } label: {
                    DiagRow(icon: "text.alignleft", title: "全部协议日志", detail: "\(log.entries.count) 条")
                }
                if let last = log.last("mirror") {
                    Text(last.text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .textSelection(.enabled)
                }
            } header: {
                Text("事件")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("镜像通道调试")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { DiagnosticsLog.shared.append("mirror", "打开镜像通道调试") }
    }

    private func sendRaw() {
        let trimmed = commandHex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard let command = UInt32(trimmed, radix: 16) else {
            sendHint = "命令不是合法 HEX（示例：20430）"
            sendTone = 3
            return
        }
        let payload = Self.parseHex(payloadHex)
        if !payloadHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, payload == nil {
            sendHint = "负载 HEX 解析失败：只允许 0-9 A-F 与空格"
            sendTone = 3
            return
        }
        let ok = hub.send(command: command, payload: payload ?? Data())
        sendHint = ok
            ? String(format: "已发送 0x%08X（%d 字节）", command, payload?.count ?? 0)
            : hub.lastError
        sendTone = ok ? 1 : 3
    }

    private static func parseHex(_ text: String) -> Data? {
        let cleaned = text
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let tokens = cleaned.split(separator: " ").flatMap { token -> [String] in
            if token.count > 2 {
                return stride(from: 0, to: token.count, by: 2).map {
                    let start = token.index(token.startIndex, offsetBy: $0)
                    let end = token.index(start, offsetBy: min(2, token.count - $0))
                    return String(token[start..<end])
                }
            }
            return [String(token)]
        }
        guard !tokens.isEmpty else { return Data() }
        var data = Data()
        for token in tokens {
            guard token.count == 2, let byte = UInt8(token, radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }
}

// MARK: - 4. P2P 固件升级

struct P2PFirmwareView: View {
    @ObservedObject private var network = DiagNetworkMonitor.shared
    @ObservedObject private var server = FirmwareHTTPServer.shared
    @ObservedObject private var hub = MirrorDebugHub.shared
    @State private var host = "192.168.0.1"
    @State private var portText = "8080"
    @State private var reachable: Bool?
    @State private var detail = ""
    @State private var checking = false
    @State private var copied = false
    @State private var showPicker = false
    @State private var showLibrary = false
    @State private var pickedURL: URL?
    @State private var pickedName = ""
    @State private var pickedSize = 0
    @State private var compliance: FirmwareComplianceResult?
    @State private var checkingCompliance = false
    @State private var startError: String?
    @State private var picking = false
    @State private var notifyCommand = "10690"
    @State private var notifyHint: String?

    private let steps = [
        "选择固件包并启动本机文件服务器（/mmi_upgrade_files.txt 自动生成）",
        "手机连车机热点或 P2P 直连，打开 http://本机IP:端口 自检",
        "仪表后门页点 P2P Update（或 ADB: cf_emctl restart cf_upgrade）",
        "观察「仪表请求」列表：车机拉清单、拉包即代表链路通",
        "仪表 VerifyChecksum 后底层刷写，全程接通电源、勿断 Wi-Fi"
    ]

    private var complianceLocked: Bool {
        compliance?.passed == false
    }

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
            } footer: {
                Text("P2P 直连没有路由器时手机没有外网，属正常现象；刷写完成后再切回正常 Wi-Fi。")
            }

            Section {
                Button {
                    showPicker = true
                } label: {
                    DiagRow(icon: "folder.badge.plus", title: "选择升级包",
                            detail: pickedName.isEmpty ? "BIN / ZIP / GEMINI_PACK" : pickedName)
                }
                Button {
                    showLibrary = true
                } label: {
                    DiagRow(icon: "internaldrive", title: "从本机固件库选择",
                            detail: "\(FirmwareLibrary.shared.items.count) 个")
                }
                if pickedSize > 0 {
                    DiagRow(icon: "doc", title: "已选文件",
                            detail: "\(pickedName) · \(ByteCountFormatter.string(fromByteCount: Int64(pickedSize), countStyle: .file))",
                            tone: Theme.green)
                }
                if picking {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text("正在导入并写入本机固件库…")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    }
                }
                if checkingCompliance {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text("正在校验 AE5 出包标准 8 条…")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    }
                }
                if let compliance {
                    DiagRow(icon: compliance.passed ? "checkmark.seal.fill" : "xmark.octagon.fill",
                            title: "AE5 出包标准",
                            detail: compliance.summary,
                            tone: compliance.passed ? Theme.green : Theme.red)
                    ForEach(compliance.rules) { rule in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(rule.id)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.secondary)
                                .frame(width: 18, alignment: .trailing)
                            Image(systemName: rule.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(rule.passed ? Theme.green : Theme.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.title)
                                    .font(.system(size: 13, weight: .semibold))
                                Text(rule.detail)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if let startError {
                    Text(startError)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.red)
                }
            } header: {
                Text("固件包")
            } footer: {
                Text("ZEEWHO 的 FirmwareFileServer 就提供这一份清单；车机按 /mmi_upgrade_files.txt 里的文件名回拉。")
            }

            Section {
                HStack {
                    Text("监听端口")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.secondary)
                    TextField("8080", text: $portText)
                        .font(.system(size: 15, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                if server.running {
                    DiagRow(icon: "checkmark.circle.fill", title: "文件服务器运行中",
                            detail: "\(server.port) · \(server.fileName)", tone: Theme.green)
                    if !server.manifestURL.isEmpty {
                        Text(server.manifestURL)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                            .textSelection(.enabled)
                    }
                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = server.manifestURL
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                        } label: {
                            Label(copied ? "已复制" : "复制清单地址", systemImage: "doc.on.doc")
                                .font(.system(size: 14, weight: .medium))
                        }
                        if let url = URL(string: server.manifestURL) {
                            Link(destination: url) {
                                Label("浏览器自检", systemImage: "safari")
                                    .font(.system(size: 14, weight: .medium))
                            }
                        }
                    }
                    Button(role: .destructive) {
                        server.stop()
                        DiagnosticsLog.shared.append("p2p", "文件服务器已停止", tone: 2)
                    } label: {
                        Text("停止文件服务器")
                            .font(.system(size: 15, weight: .semibold))
                    }
                } else {
                    Button {
                        startServer()
                    } label: {
                        Text("启动文件服务器")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                    .disabled(pickedURL == nil || checkingCompliance || complianceLocked)
                    if pickedURL == nil {
                        Text("先选固件包。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    } else if checkingCompliance {
                        Text("AE5 标准校验中，暂不允许启动文件服务器。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                    } else if complianceLocked {
                        Text("AE5 出包标准未通过，已禁止对车机提供升级包。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.red)
                    }
                }
            } header: {
                Text("文件服务器")
            } footer: {
                Text("GET / 返回 <h1>Firmware Package</h1>；GET /mmi_upgrade_files.txt 返回文件名；GET /文件名 返回固件本体。")
            }

            if server.running || !server.requests.isEmpty {
                Section {
                    if server.requests.isEmpty {
                        DiagEmptyHint(text: "还没有车机请求。点开后门页 P2P Update 后，这里应出现 GET /mmi_upgrade_files.txt。")
                    } else {
                        ForEach(Array(server.requests.suffix(12).reversed()), id: \.self) { line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.secondary)
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    HStack {
                        Text("仪表请求")
                        Spacer()
                        Text("\(server.requests.count) 条")
                            .font(.caption)
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }

            Section {
                HStack {
                    Text("openFTPResult 命令")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondary)
                    TextField("10690", text: $notifyCommand)
                        .font(.system(size: 14, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                }
                Button {
                    notifyCar()
                } label: {
                    Text("通知车机：文件服务就绪")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(hub.attached ? Theme.brand : Theme.secondary)
                }
                .disabled(!hub.attached || checkingCompliance || complianceLocked)
                if let notifyHint {
                    Text(notifyHint)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                }
                DiagRow(icon: hub.attached ? "link.circle.fill" : "link.circle",
                        title: "P2C 控制通道",
                        detail: hub.attached ? "已建立" : "未建立（先开始投屏）",
                        tone: hub.attached ? Theme.green : Theme.secondary)
            } header: {
                Text("P2C 通知")
            } footer: {
                Text("ZEEWHO 用 openFTPResult(isOk) 告诉车机“文件服务已就绪”。它的数值命令码未保留在 Dart AOT 字符串里，默认 0x10690 是已确认的 FTP 簇命令；抓到真实帧后可直接改这里复验。负载固定 {\"isOk\":true}。")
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
                        Text(reachable ? "10086 可连通，可回 Key OTA 推包" : "10086 不可用：\(detail)")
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
                Text("备用通道")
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
                Text("后门页提供 p2pUpdate / exportLog / resetFactory / wifiInf 四个功能；升级期间请勿断开车机电源或 Wi-Fi 连接。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.groupedBackground)
        .navigationTitle("P2P 固件升级")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPicker) {
            OTAFilePicker { url in
                showPicker = false
                importFile(url)
            } onCancel: {
                showPicker = false
            }
        }
        .sheet(isPresented: $showLibrary) {
            FirmwareLibraryView { item in
                showLibrary = false
                pickedURL = item.url
                pickedName = item.name
                pickedSize = item.size
                startError = nil
                evaluateCompliance(item.url)
            } onClose: {
                showLibrary = false
            }
        }
    }

    private func importFile(_ url: URL) {
        startError = nil
        picking = true
        compliance = nil
        checkingCompliance = true
        pickedName = url.lastPathComponent
        FirmwareLibrary.shared.ingestAsync(url) { stored in
            picking = false
            guard let stored else {
                checkingCompliance = false
                startError = "读取失败：无法写入本机固件库"
                DiagnosticsLog.shared.append("p2p", "读取失败：无法写入本机固件库", tone: 3)
                return
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: stored.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
            pickedURL = stored
            pickedName = stored.lastPathComponent
            pickedSize = size
            startError = nil
            evaluateCompliance(stored)
            DiagnosticsLog.shared.append("p2p", "已导入固件 \(stored.lastPathComponent)（\(size) 字节）", tone: 1)
        }
    }

    private func evaluateCompliance(_ url: URL) {
        compliance = nil
        checkingCompliance = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let result = AE5FirmwareCompliance.isApplicable(data: data, fileName: url.lastPathComponent)
                    ? AE5FirmwareCompliance.validate(data: data, fileName: url.lastPathComponent)
                    : nil
                DispatchQueue.main.async {
                    guard pickedURL == url else { return }
                    compliance = result
                    checkingCompliance = false
                    if let result {
                        let message = result.passed
                            ? "AE5 出包标准 \(result.summary)"
                            : "AE5 出包标准 \(result.summary)：\(result.failedTitles.joined(separator: "、"))"
                        DiagnosticsLog.shared.append("p2p", message, tone: result.passed ? 1 : 3)
                    } else {
                        DiagnosticsLog.shared.append("p2p", "非 AE5 GEMINI_PACK，不套 8 条出包标准", tone: 2)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard pickedURL == url else { return }
                    checkingCompliance = false
                    compliance = nil
                    startError = "AE5 标准校验失败：\(error.localizedDescription)"
                    DiagnosticsLog.shared.append("p2p", "AE5 标准校验失败：\(error.localizedDescription)", tone: 3)
                }
            }
        }
    }

    private func startServer() {
        guard let pickedURL else { return }
        if checkingCompliance {
            startError = "AE5 标准校验中，请稍候再启动文件服务器"
            return
        }
        if let compliance, !compliance.passed {
            startError = "AE5 出包标准未通过（\(compliance.passedCount)/8）：\(compliance.failedTitles.joined(separator: "、"))；已禁止启动文件服务器"
            DiagnosticsLog.shared.append("p2p", "门禁拦截：AE5 出包标准 \(compliance.summary)", tone: 3)
            return
        }
        let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 8080
        do {
            try server.start(fileURL: pickedURL, port: port)
            startError = nil
        } catch {
            startError = "启动失败：\(error.localizedDescription)"
            DiagnosticsLog.shared.append("p2p", "文件服务器启动失败：\(error.localizedDescription)", tone: 3)
        }
    }

    private func notifyCar() {
        if checkingCompliance {
            notifyHint = "AE5 标准校验中，暂不通知车机"
            return
        }
        if let compliance, !compliance.passed {
            notifyHint = "AE5 出包标准未通过（\(compliance.passedCount)/8），已阻止通知车机"
            DiagnosticsLog.shared.append("p2p", "门禁拦截：AE5 出包标准 \(compliance.summary)", tone: 3)
            return
        }
        let trimmed = notifyCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard let command = UInt32(trimmed, radix: 16) else {
            notifyHint = "命令码不是合法 HEX"
            return
        }
        let ok = hub.sendJSON(command: command, object: ["isOk": true])
        notifyHint = ok
            ? String(format: "已发送 0x%08X {\"isOk\":true}", command)
            : hub.lastError
        if ok {
            DiagnosticsLog.shared.append("p2p", String(format: "P2C openFTPResult 0x%08X isOk=true", command), tone: 1)
        }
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
