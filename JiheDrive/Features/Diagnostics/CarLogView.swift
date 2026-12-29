import SwiftUI
import UIKit

/// 车机 18080 固件日志：从车机热点内的 zlink-logd 兼容服务读取日志，并可单独或合并导出。
struct CarLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var host: String = ""
    @State private var files: [CarLogFile] = []
    @State private var loading = false
    @State private var busy = false
    @State private var stage: String = ""
    @State private var errorText: String?
    @State private var shareURL: URL?
    @State private var downloaded: [String: Data] = [:]

    var body: some View {
        SheetShell(title: "车机固件日志", subtitle: "TCP 18080 · 只读拉取", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    hostCard
                    if let errorText {
                        SoftBanner(text: errorText, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                    }
                    if loading {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取车机日志列表…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else if !files.isEmpty {
                        listCard
                        exportButtons
                    } else {
                        emptyCard
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .overlay(alignment: .bottom) {
                if busy {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.8)
                        Text(stage.isEmpty ? "正在取回车机日志…" : stage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Color.black.opacity(0.80)))
                    .padding(.bottom, 24)
                }
            }
        }
        .sheetChrome(detents: [.large])
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                CarLogActivityView(activityItems: [shareURL])
            }
        }
        .onAppear {
            if host.isEmpty {
                host = CarLogClient.detectHost() ?? "192.168.0.1"
            }
        }
    }

    private var hostCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Theme.teal.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("车机地址")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Text("手机需连接车机热点，端口固定 \(CarLogClient.port)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                TextField("192.168.0.1", text: $host)
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.label)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 11)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surfaceAlt))
                Button {
                    if let detected = CarLogClient.detectHost() { host = detected }
                } label: {
                    Image(systemName: "wifi.and.exclamationmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.teal.opacity(0.12)))
                }
                .buttonStyle(PressableStyle(scale: 0.94, brightness: 0))
            }
            Button {
                Task { await reloadList() }
            } label: {
                HStack(spacing: 7) {
                    if loading { ProgressView().scaleEffect(0.75) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold)) }
                    Text(loading ? "读取中…" : "读取日志列表")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.teal))
            }
            .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
            .disabled(loading || busy)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.tertiary)
            Text("尚未读取到日志文件")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.label)
            Text("确认已连接车机热点，且车机固件包含 zlink-logd 日志服务；点上方「读取日志列表」重试。")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("可下载日志")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Text("\(files.count) 个文件")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            HairLine(inset: 14)
            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                if index > 0 { HairLine(inset: 14).opacity(0.55) }
                HStack(spacing: 10) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let size = file.size { Text(StorageManager.format(size)) }
                            if let mtime = file.mtime, !mtime.isEmpty { Text("· \(mtime)") }
                            Text("· \(file.id)")
                        }
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        Task { await exportSingle(file) }
                    } label: {
                        Image(systemName: downloaded[file.id] == nil ? "arrow.down.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(downloaded[file.id] == nil ? Theme.teal : Theme.green)
                    }
                    .buttonStyle(PressableStyle(scale: 0.92, brightness: 0))
                    .disabled(busy)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var exportButtons: some View {
        VStack(spacing: 8) {
            Button {
                Task { await exportAll(merged: false) }
            } label: {
                Label("取回全部并导出 ZIP", systemImage: "archivebox.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.teal))
            }
            .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))

            Button {
                Task { await exportAll(merged: true) }
            } label: {
                Label("合并到 ZEENO 联合诊断日志", systemImage: "square.stack.3d.up.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.brand.opacity(0.10)))
            }
            .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
        }
        .disabled(busy)
    }

    private func reloadList() async {
        await MainActor.run {
            loading = true
            errorText = nil
        }
        do {
            let list = try await CarLogClient.list(host: host)
            await MainActor.run {
                files = list
                loading = false
                if list.isEmpty { errorText = "车机上没有可下载的日志文件" }
            }
        } catch {
            await MainActor.run {
                files = []
                loading = false
                errorText = error.localizedDescription
            }
        }
    }

    private func fetch(_ file: CarLogFile) async throws -> Data {
        if let cached = downloaded[file.id] { return cached }
        let data = try await CarLogClient.download(host: host, id: file.id)
        await MainActor.run { downloaded[file.id] = data }
        return data
    }

    private func exportSingle(_ file: CarLogFile) async {
        await MainActor.run { busy = true; stage = "下载 \(file.name)…"; errorText = nil }
        do {
            let data = try await fetch(file)
            let url = try LogShareService.makeCarLogZip(files: [(name: file.name, data: data)])
            await MainActor.run {
                busy = false
                shareURL = url
            }
        } catch {
            await MainActor.run {
                busy = false
                errorText = error.localizedDescription
            }
        }
    }

    private func exportAll(merged: Bool) async {
        await MainActor.run { busy = true; stage = "正在取回车机日志…"; errorText = nil }
        var collected: [(name: String, data: Data)] = []
        var totalBytes = 0
        do {
            for file in files {
                await MainActor.run { stage = "下载 \(file.name)…" }
                let data = try await fetch(file)
                totalBytes += data.count
                if totalBytes > CarLogClient.maxTotalBytes {
                    throw CarLogError.invalidResponse("日志总量超过 24 MB 上限")
                }
                collected.append((name: file.name, data: data))
            }
            guard !collected.isEmpty else { throw CarLogError.noLogs }
            await MainActor.run { stage = "正在打包…" }
            let url: URL
            if merged {
                let entries = collected.enumerated().map { idx, file in
                    LogShareService.ArchiveEntry(
                        name: "firmware/\(String(format: "%02d", idx + 1))_\(file.name.replacingOccurrences(of: "/", with: "_"))",
                        data: file.data
                    )
                }
                url = try LogShareService.makeCombinedLogZip(extraEntries: entries)
            } else {
                url = try LogShareService.makeCarLogZip(files: collected)
            }
            await MainActor.run {
                busy = false
                shareURL = url
            }
        } catch {
            await MainActor.run {
                busy = false
                errorText = error.localizedDescription
            }
        }
    }
}

private struct CarLogActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
