import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 主题扩展与库源管理中心

struct ThemeExtensionHubView: View {
    @ObservedObject private var store = ThemeFeedStore.shared
    @ObservedObject private var dashStore = DashboardThemeStore.shared
    @State private var showAddSource = false
    @State private var showImporter = false
    @State private var alertMessage: String?
    @State private var installingID: String?

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    CustomHUDStudioView()
                } label: {
                    Label("可视化 HUD 编辑器", systemImage: "square.grid.3x3.topleft.filled")
                }
            } header: {
                Text("可视化编辑")
            }

            Section {
                ForEach(store.sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(source.name).font(.subheadline)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { source.enabled },
                                set: { _ in store.toggleSource(id: source.id) }
                            ))
                            .labelsHidden()
                        }
                        Text(source.urlString)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        if let err = source.lastError {
                            Text("拉取失败：\(err)").font(.caption2).foregroundColor(.orange)
                        } else if source.lastFetchedAt != nil {
                            Text("已获取 \(source.themeCount) 个主题").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                }
                .onDelete(perform: store.removeSources)

                Button {
                    showAddSource = true
                } label: {
                    Label("添加主题库源", systemImage: "plus.circle")
                }

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    HStack {
                        Label("刷新全部主题源", systemImage: "arrow.clockwise")
                        if store.isRefreshing {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(store.isRefreshing)
            } header: {
                Text("主题库源订阅（自动走 GitHub 加速代理）")
            }

            Section("远程主题列表（\(store.remoteThemes.count)）") {
                if store.remoteThemes.isEmpty {
                    Text("点击「刷新全部主题源」获取最新主题包列表。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(store.remoteThemes) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).font(.subheadline)
                                Text("\(entry.author) · v\(entry.version) · \(entry.sourceName)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                if !entry.summary.isEmpty {
                                    Text(entry.summary)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            if installingID == entry.id {
                                ProgressView()
                            } else {
                                Button(store.installedThemes.contains(where: { $0.id == entry.id }) ? "重装" : "安装") {
                                    install(entry)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(entry.downloadURL == nil)
                            }
                        }
                    }
                }
            }

            Section("已安装扩展主题（\(store.installedThemes.count)）") {
                Button {
                    showImporter = true
                } label: {
                    Label("从本地导入主题包（ZIP / JSON）", systemImage: "folder.badge.plus")
                }

                ForEach(store.installedThemes) { item in
                    let fullID = ExternalThemeID.full(item.id)
                    let active = dashStore.selectedClusterThemeID == fullID
                    HStack(spacing: 10) {
                        if let preview = ExternalThemeRegistry.shared.previewImage(for: item) {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(active ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: active ? 1.5 : 0.6)
                                )
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.black.opacity(0.7))
                                .frame(width: 64, height: 38)
                                .overlay(Image(systemName: "tv").font(.caption).foregroundColor(.secondary))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline)
                            Text("\(item.author) · v\(item.version)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if active {
                            Text("使用中")
                                .font(.caption2)
                                .foregroundColor(.accentColor)
                        } else {
                            Button("启用") {
                                store.activate(id: item.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .swipeActions {
                        Button("卸载", role: .destructive) {
                            store.uninstall(id: item.id)
                        }
                    }
                }
            }
        }
        .navigationTitle("主题扩展与库源")
        .sheet(isPresented: $showAddSource) {
            AddThemeFeedSourceSheet { name, url in
                if let err = store.addSource(name: name, urlString: url) {
                    alertMessage = err
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.zip, .json],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert("提示", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func install(_ entry: RemoteThemeEntry) {
        installingID = entry.id
        Task {
            do {
                let installed = try await store.downloadAndInstall(entry)
                await MainActor.run {
                    installingID = nil
                    alertMessage = "已安装「\(installed.name)」并已切换到该主题"
                }
            } catch {
                await MainActor.run {
                    installingID = nil
                    alertMessage = "安装失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertMessage = "导入失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let installed = try store.importLocalFile(from: url)
                alertMessage = "已导入「\(installed.name)」并已切换到该主题"
            } catch {
                alertMessage = "导入失败：\(error.localizedDescription)"
            }
        }
    }
}

private struct AddThemeFeedSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (String, String) -> Void

    @State private var name = ""
    @State private var url = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("源名称（可选）", text: $name)
                TextField("feed.json 地址（https://...）", text: $url)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                Text("示例：\(ThemeFeedSource.defaultZeewhoURL)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .navigationTitle("添加主题库源")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        onAdd(name, url)
                        dismiss()
                    }
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - 可视化 HUD 编辑器（1024×600 比例实时拖拽预览）

struct CustomHUDStudioView: View {
    @ObservedObject private var layout = CustomHUDLayoutStore.shared
    @State private var selectedKind: CustomHUDWidgetKind = .speed

    private let colorPresets = ["#FFFFFF", "#34C759", "#38BDF8", "#F59E0B", "#FB7185", "#A78BFA"]

    var body: some View {
        Form {
            Section("仪表叠加开关") {
                Toggle("在仪表上叠加自定义 HUD", isOn: $layout.overlayEnabled)
            }

            Section("拖拽预览（按 1024×600 比例）") {
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.black.opacity(0.92))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
                            )

                        ForEach($layout.widgets) { $widget in
                            if widget.visible {
                                Text(widget.kind.sampleText)
                                    .font(.system(size: CGFloat(13 * widget.scale), weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(uiColor: CustomHUDLayoutStore.colorFromHex(widget.accentHex)))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(selectedKind == widget.kind ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                    )
                                    .position(
                                        x: CGFloat(widget.xRatio) * geo.size.width,
                                        y: CGFloat(widget.yRatio) * geo.size.height
                                    )
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                selectedKind = widget.kind
                                                layout.updatePosition(
                                                    kind: widget.kind,
                                                    xRatio: Double(val.location.x / max(1, geo.size.width)),
                                                    yRatio: Double(val.location.y / max(1, geo.size.height))
                                                )
                                            }
                                    )
                                    .onTapGesture {
                                        selectedKind = widget.kind
                                    }
                            }
                        }
                    }
                }
                .aspectRatio(1024.0 / 600.0, contentMode: .fit)
                .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
            }

            if let idx = layout.widgets.firstIndex(where: { $0.kind == selectedKind }) {
                Section("当前组件：\(selectedKind.title)") {
                    Toggle("显示此组件", isOn: $layout.widgets[idx].visible)
                    HStack {
                        Text("字号缩放：\(String(format: "%.1f×", layout.widgets[idx].scale))")
                        Slider(value: $layout.widgets[idx].scale, in: 0.6...1.8, step: 0.1)
                    }
                    HStack {
                        Text("颜色")
                        Spacer()
                        ForEach(colorPresets, id: \.self) { hex in
                            Circle()
                                .fill(Color(uiColor: CustomHUDLayoutStore.colorFromHex(hex)))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .stroke(layout.widgets[idx].accentHex == hex ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: 2)
                                )
                                .onTapGesture {
                                    layout.widgets[idx].accentHex = hex
                                }
                        }
                    }
                }
            }

            Section("全部组件显隐") {
                ForEach($layout.widgets) { $widget in
                    Toggle(widget.kind.title, isOn: $widget.visible)
                        .onTapGesture { selectedKind = widget.kind }
                }
                Button("重置默认布局", role: .destructive) {
                    layout.resetDefaults()
                }
            }
        }
        .navigationTitle("可视化 HUD 编辑器")
        .navigationBarTitleDisplayMode(.inline)
    }
}
