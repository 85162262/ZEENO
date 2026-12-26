import SwiftUI
import UIKit

/// 固件下载页：打开即展示固件版本介绍，并可从 GitHub 下载到本机固件库。
struct FirmwareDownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var library = FirmwareLibrary.shared

    let info: FirmwareReleaseInfo
    let onOpenOTA: (() -> Void)?
    private let blocks: [FirmwareIntroBlock]

    @State private var downloading = false
    @State private var received: Int64 = 0
    @State private var total: Int64 = 0
    @State private var progress: Double = 0
    @State private var statusNote: String?
    @State private var errorText: String?
    @State private var downloadToken = UUID()

    init(info: FirmwareReleaseInfo = FirmwareCatalog.ae5iV299,
         onOpenOTA: (() -> Void)? = nil) {
        self.info = info
        self.onOpenOTA = onOpenOTA
        self.blocks = FirmwareIntroParser.parse(info.intro)
        _total = State(initialValue: Int64(info.sizeBytes))
    }

    private var localItem: FirmwareLibrary.Item? {
        library.items.first { $0.name == info.fileName && $0.size == info.sizeBytes }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroCard
                    downloadCard
                    SectionHeader("这个版本有什么")
                    introCard
                    githubCard
                    footerNote
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 6)
                .padding(.bottom, 44)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("固件下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - 版本头图

    private var heroCard: some View {
        AppleCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.brand.opacity(0.12))
                            .frame(width: 52, height: 52)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(info.title)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Theme.label)
                            Text(info.badge)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.brand)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Theme.brand.opacity(0.12)))
                        }
                        Text(info.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Text(info.fileName)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.label)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceAlt))

                HStack(spacing: 8) {
                    infoChip("大小 \(info.sizeText)")
                    infoChip("发布于 \(info.releaseDate)")
                }
            }
        }
    }

    private func infoChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.surfaceAlt))
    }

    // MARK: - 下载

    private var downloadCard: some View {
        VStack(spacing: 14) {
            if let localItem {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已下载到本机固件库")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label)
                        Text("\(localItem.name) · \(localItem.sizeText)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.green.opacity(0.10)))
            }

            if downloading {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(progress >= 1 ? "下载完成，正在校验 SHA-256…" : "正在从 GitHub 下载…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.label)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.brand)
                    }
                    ProgressView(value: min(max(progress, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(Theme.brand)
                    Text("\(byteText(received)) / \(byteText(total))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
            }

            if let statusNote, !downloading {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(Theme.green)
                    Text(statusNote)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let errorText {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.orange)
                    Text(errorText)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.orange.opacity(0.12)))
            }

            Button {
                startDownload()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: localItem == nil ? "arrow.down.circle.fill" : "arrow.clockwise.circle.fill")
                    Text(downloading ? "正在下载…" : (localItem == nil ? "下载固件到本机固件库" : "重新下载固件"))
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.brand.opacity(downloading ? 0.55 : 1)))
            }
            .buttonStyle(.plain)
            .disabled(downloading)

            if downloading {
                Button("取消下载") {
                    downloadToken = UUID()
                    FirmwareLibrary.shared.cancelFirmwareDownload()
                    downloading = false
                    progress = 0
                    received = 0
                    statusNote = "已取消下载"
                    errorText = nil
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.secondary)
            } else if localItem != nil, let openOTA = onOpenOTA {
                Button {
                    let action = openOTA
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        action()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("用这个固件去 OTA 升级")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.green))
                }
                .buttonStyle(.plain)
            }

            Text("下载后自动校验文件大小和 SHA-256，校验通过才写入本机固件库；之后可在「OTA升级」里直接选择此固件。刷写前请确认仪表电量充足，推送过程不要断电。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 16)
    }

    // MARK: - GitHub 链接

    private var githubCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("GitHub 仓库")
            AppleCard(padding: EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16)) {
                VStack(spacing: 0) {
                    githubRow(icon: "folder.fill", title: "ZEENO 固件目录", detail: "85162262/ZEENO/firmware", url: info.githubDirectoryURL)
                    HairLine(inset: 30)
                    githubRow(icon: "shippingbox.fill", title: "固件 Release 下载页", detail: info.githubReleaseURL?.lastPathComponent ?? "GitHub", url: info.githubReleaseURL)
                    HairLine(inset: 30)
                    githubRow(icon: "doc.text.fill", title: "功能介绍原文", detail: "GitHub 查看", url: info.githubIntroURL)
                }
            }
        }
    }

    private func githubRow(icon: String, title: String, detail: String, url: URL?) -> some View {
        Button {
            if let url { openURL(url) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 8)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 版本介绍

    private var introCard: some View {
        AppleCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case .callout:
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.brand)
                                .padding(.top, 2)
                            Text(block.text)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.label)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.brand.opacity(0.09)))

                    case .section:
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Theme.brand)
                                .frame(width: 4, height: 16)
                            Text(block.text)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Theme.label)
                        }
                        .padding(.top, 4)

                    case .item:
                        Text(block.text)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)

                    case .body:
                        Text(block.text)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.label.opacity(0.86))
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HairLine()
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text("文件校验")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                    hashLine("MD5", info.md5)
                    hashLine("SHA-256", info.sha256)
                }
            }
        }
    }

    private func hashLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.secondary)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.label)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footerNote: some View {
        Text("固件与介绍托管在 GitHub：github.com/85162262/ZEENO。固件仅适用于 AE5i 系列仪表，刷写风险请自行确认。")
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondary)
            .lineSpacing(2)
            .padding(.horizontal, 4)
            .padding(.top, 18)
    }

    // MARK: - 下载动作

    private func startDownload() {
        guard !downloading else { return }
        let token = UUID()
        downloadToken = token
        errorText = nil
        statusNote = nil
        received = 0
        total = Int64(info.sizeBytes)
        progress = 0
        downloading = true

        FirmwareLibrary.shared.downloadFirmware(info, progress: { written, expected in
            DispatchQueue.main.async {
                guard self.downloadToken == token, self.downloading else { return }
                self.received = written
                if expected > 0 { self.total = expected }
                let denom = Double(max(self.total, 1))
                self.progress = min(max(Double(written) / denom, 0), 1)
            }
        }, completion: { result in
            guard self.downloadToken == token else { return }
            self.downloading = false
            switch result {
            case .success(let item):
                self.progress = 1
                self.received = Int64(item.size)
                self.total = Int64(item.size)
                self.statusNote = "已下载并校验通过，保存为 \(item.name)"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .failure(let error):
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    self.statusNote = "已取消下载"
                } else {
                    self.errorText = "下载失败：\(error.localizedDescription)"
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        })
    }

    private func byteText(_ bytes: Int64) -> String {
        if bytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
        }
        if bytes >= 1024 {
            return String(format: "%.0f KB", Double(bytes) / 1024.0)
        }
        return "\(bytes) B"
    }
}

// MARK: - 功能介绍解析

private struct FirmwareIntroBlock: Identifiable {
    enum Kind {
        case callout
        case section
        case item
        case body
    }

    let id: Int
    let kind: Kind
    let text: String
}

private enum FirmwareIntroParser {
    static func parse(_ raw: String) -> [FirmwareIntroBlock] {
        var blocks: [FirmwareIntroBlock] = []
        var buffer: [String] = []

        func flushBody() {
            guard !buffer.isEmpty else { return }
            blocks.append(FirmwareIntroBlock(id: blocks.count, kind: .body, text: buffer.joined(separator: "\n")))
            buffer.removeAll()
        }

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.allSatisfy({ $0 == "=" }) { continue }
            if line.hasPrefix("AE5i 仪表固件") && line.contains("功能介绍") { continue }
            if line.hasPrefix("适用固件：") || line.hasPrefix("日期：") { continue }

            if line.hasPrefix("本版包含：") {
                flushBody()
                blocks.append(FirmwareIntroBlock(id: blocks.count, kind: .callout, text: line))
            } else if line == "核心功能" || isSection(line) {
                flushBody()
                blocks.append(FirmwareIntroBlock(id: blocks.count, kind: .section, text: line))
            } else if isNumberedItem(line) {
                flushBody()
                blocks.append(FirmwareIntroBlock(id: blocks.count, kind: .item, text: line))
            } else {
                buffer.append(line)
            }
        }
        flushBody()
        return blocks
    }

    private static func isSection(_ line: String) -> Bool {
        guard let first = line.first, "一二三四五六七八九十".contains(first) else { return false }
        return line.contains("、")
    }

    private static func isNumberedItem(_ line: String) -> Bool {
        let parts = line.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy({ $0.isNumber }) else { return false }
        return true
    }
}
