import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 仪表 Wi-Fi OTA（AE5I · 5 寸 Sunplus Gemini）。
///
/// 协议实现见 `ZYNPGMirror/ZeehoMeterOTA.swift`，与极核官方 App 逐字节一致：
/// TCP `192.168.0.1:10086`、10 字节大端帧（`00 00 | cmd | len`）、
/// 开始帧 JSON `{size,md5,name,type:"gemini"}`、4096 字节分块、MD5 校验。
///
/// 这一页顶掉原来的「Key OTA 推包」（AE5I-OTA-Tool 那套 `KeyOTAPushView`）。
struct MeterOTAView: View {
    @State private var package: MeterOTAPackage?
    @State private var running = false
    @State private var progress: Double = 0
    @State private var lines: [String] = []
    @State private var showPicker = false
    @State private var confirmPush = false
    @State private var version: String? = MeterOTAClient.shared.deviceVersion

    private var client: MeterOTAClient { .shared }

    private var packageSizeText: String {
        guard let package else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(package.byteSize), countStyle: .file)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("仪表地址", value: "192.168.0.1:10086")
                LabeledContent("热点", value: "ZEEHO-xxxx")
                LabeledContent("热点密码", value: "00A0400022")
                LabeledContent("适用仪表", value: "AE5I · 5 寸 Gemini")
                LabeledContent("仪表版本", value: version ?? "未查询")
            } header: {
                Text("适用与前置")
            } footer: {
                Text("推送时手机必须连着仪表热点。中途锁屏、切走或掉热点都会中断；刷写失败可能让仪表起不来，确认固件与机型匹配后再点。")
            }

            Section {
                LabeledContent("固件", value: package?.name ?? "未选择")
                LabeledContent("大小", value: packageSizeText)
                LabeledContent("MD5", value: package?.md5Hex ?? "—")
            } header: {
                Text("固件")
            } footer: {
                Text("MD5 在本地算好后随开始帧一起下发，仪表会用同一份摘要校验收到的字节。")
            }

            Section("操作") {
                Button {
                    query()
                } label: {
                    Label("查询仪表版本", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(running)

                Button {
                    showPicker = true
                } label: {
                    Label("选择固件（.bin）", systemImage: "doc.badge.plus")
                }
                .disabled(running)

                Button {
                    confirmPush = true
                } label: {
                    Label(running ? "正在推送…" : "开始推送", systemImage: "arrow.up.circle.fill")
                }
                .disabled(running || package == nil)

                Button(role: .destructive) {
                    abort()
                } label: {
                    Label("中断推送", systemImage: "stop.circle.fill")
                }
                .disabled(!running)
            }

            if running || progress > 0 {
                Section("进度") {
                    ProgressView(value: progress)
                    Text(running ? "推送中 \(Int(progress * 100))%" : "已完成 \(Int(progress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("运行日志") {
                if lines.isEmpty {
                    Text("暂无记录。先「查询仪表版本」确认手机连的是仪表热点。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(lines.suffix(8).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("仪表 Wi-Fi OTA")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            handlePicker(result)
        }
        .alert("开始推送固件", isPresented: $confirmPush) {
            Button("取消", role: .cancel) {}
            Button("开始推送", role: .destructive) { start() }
        } message: {
            Text("""
            固件：\(package?.name ?? "-")
            大小：\(packageSizeText)
            MD5：\(package?.md5Hex ?? "-")

            推送开始后这条连接会被独占，中途锁屏或掉热点都会断开。刷写失败可能导致仪表无法启动，确认继续？
            """)
        }
    }

    // MARK: - 动作

    private func query() {
        append("查询仪表版本…")
        client.queryVersion { result in
            switch result {
            case let .success(text):
                version = text
                append("仪表版本：\(text)")
            case let .failure(error):
                append("查询失败：\(error.localizedDescription)")
            }
        }
    }

    private func handlePicker(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }

            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("meter-ota-\(UUID().uuidString)-\(url.lastPathComponent)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: url, to: dest)

            let made = try MeterOTAPackage.make(from: dest)
            // name 要按用户在「文件」里看到的原名下发给仪表
            package = MeterOTAPackage(url: dest, name: url.lastPathComponent, byteSize: made.byteSize, md5Hex: made.md5Hex)
            progress = 0
            append("已选固件 \(url.lastPathComponent)（\(made.byteSize) 字节）")
        } catch {
            package = nil
            append("固件不可用：\(error.localizedDescription)")
        }
    }

    private func start() {
        guard let package else { return }
        running = true
        progress = 0
        append("开始推送 \(package.name)…")
        UIApplication.shared.isIdleTimerDisabled = true

        client.push(package: package, progress: { value in
            progress = value
            let percent = Int(value * 100)
            if percent > 0 && percent % 10 == 0 {
                append("已发送 \(percent)%")
            }
        }, completion: { result in
            UIApplication.shared.isIdleTimerDisabled = false
            running = false
            switch result {
            case let .success(text):
                progress = 1
                append("仪表回执：\(text)")
            case let .failure(error):
                if case MeterOTAError.cancelled = error {
                    append("推送已中断")
                } else {
                    append("推送失败：\(error.localizedDescription)")
                }
            }
            version = client.deviceVersion
        })
    }

    private func abort() {
        guard running else { return }
        client.cancel()
        running = false
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = false
        append("已请求中断，连接已断开")
    }

    private func append(_ line: String) {
        let stamp = Self.clock.string(from: Date())
        lines.append("[\(stamp)] \(line)")
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}