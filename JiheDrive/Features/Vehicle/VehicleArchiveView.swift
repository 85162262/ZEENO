import SwiftUI
import UIKit

struct VehicleArchiveView: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss
    @State private var result: VehicleArchiveResult?
    @State private var loading = true
    @State private var query = ""
    @State private var toast: String?

    var body: some View {
        SheetShell(title: "车辆档案", subtitle: "\(vehicle.name) · 云端只读参数", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if loading && result == nil {
                        loadingView
                    } else if let result {
                        headerCard(result)
                        searchField
                        if filtered(result).isEmpty {
                            Text("没有匹配「\(query)」的参数")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.tertiary)
                                .padding(.vertical, 30)
                        } else {
                            ForEach(filtered(result)) { section in
                                sectionCard(section)
                            }
                        }
                        if !result.errors.isEmpty {
                            SoftBanner(text: "部分接口未返回：\n" + result.errors.joined(separator: "\n"), icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                        }
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    ToastView(text: toast)
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .sheetChrome(detents: [.large])
        .task { await load() }
        .refreshable { await load() }
        .animation(Motion.spring, value: toast)
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView().scaleEffect(1.1)
            Text("正在读取车辆档案…")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
    }

    private func headerCard(_ result: VehicleArchiveResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.brand.opacity(0.12))
                        .frame(width: 42, height: 42)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(vehicle.name)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text("共 \(result.sections.reduce(0) { $0 + $1.items.count }) 项只读参数")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    copyAll(result)
                } label: {
                    Label("复制全部", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.brand.opacity(0.10)))
                }
                .buttonStyle(PressableStyle(scale: 0.94, brightness: 0))
            }
            Text("VIN · \(result.vin)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.tertiary)
            Text("更新于 \(Self.timeFormatter.string(from: result.fetchedAt)) · 只读，不会修改车辆")
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.tertiary)
            TextField("搜索参数名或数值…", text: $query)
                .font(.system(size: 14))
                .foregroundStyle(Theme.label)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func filtered(_ result: VehicleArchiveResult) -> [VehicleArchiveSection] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return result.sections }
        return result.sections.compactMap { section in
            let items = section.items.filter {
                $0.title.lowercased().contains(q) || $0.value.lowercased().contains(q) || $0.rawKey.lowercased().contains(q)
            }
            return items.isEmpty ? nil : VehicleArchiveSection(id: section.id, title: section.title, icon: section.icon, items: items)
        }
    }

    private func sectionCard(_ section: VehicleArchiveSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                Text(section.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Text("\(section.items.count) 项")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            HairLine(inset: 14)
            VStack(spacing: 0) {
                ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { HairLine(inset: 14).opacity(0.55) }
                    Button {
                        UIPasteboard.general.string = "\(item.title) (\(item.rawKey)): \(item.value)"
                        showToast("已复制 · \(item.title)")
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.label)
                                Text(item.rawKey)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(item.value)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.secondary)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(3)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.tertiary)
                                .padding(.top, 2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func copyAll(_ result: VehicleArchiveResult) {
        var lines = ["ZEENO 车辆档案", "车辆：\(vehicle.name)", "VIN：\(result.vin)", "时间：\(Self.timeFormatter.string(from: result.fetchedAt))", ""]
        for section in result.sections {
            lines.append("【\(section.title)】")
            for item in section.items {
                lines.append("\(item.title) [\(item.rawKey)]: \(item.value)")
            }
            lines.append("")
        }
        UIPasteboard.general.string = lines.joined(separator: "\n")
        showToast("已复制全部档案")
    }

    private func showToast(_ text: String) {
        withAnimation(Motion.spring) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if toast == text { withAnimation(Motion.quick) { toast = nil } }
        }
    }

    private func load() async {
        if result == nil { loading = true }
        let fetched = await VehicleArchiveService.fetch(vin: vehicle.vinNo)
        await MainActor.run {
            result = fetched
            loading = false
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}
