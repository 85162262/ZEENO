import SwiftUI

extension Notification.Name {
    static let openMirrorTab = Notification.Name("jihe.openMirrorTab")
}

/// 车辆设置（几何面板 / ZEEHO web panel 完整移植版）
struct VehicleSettingsView: View {
    let vehicle: Vehicle

    @Environment(\.dismiss) private var dismiss
    @StateObject private var store: VehicleSettingsStore
    @State private var showCustomAudio = false
    @State private var showWallpaper = false
    @State private var showFirmware = false
    @State private var showShare = false
    @State private var showTireBand = false
    @State private var showNominalCap = false
    @State private var choiceRow: VehicleSettingRow?
    @State private var paletteRow: VehicleSettingRow?

    init(vehicle: Vehicle) {
        self.vehicle = vehicle
        _store = StateObject(wrappedValue: VehicleSettingsStore(vehicle: vehicle))
    }

    var body: some View {
        SheetShell(
            title: "车辆设置",
            subtitle: vehicle.name,
            onClose: { dismiss() },
            trailing: {
                Button {
                    Task { await store.load(showSpinner: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
                .disabled(store.loading || store.refreshing)
                .accessibilityLabel("刷新")
            }
        ) {
            ZStack {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        if let error = store.error, store.groups.isEmpty {
                            SoftBanner(text: error, tone: Theme.orange)
                        }
                        ForEach(store.groups) { group in
                            groupSection(group)
                        }
                        if !store.groups.isEmpty {
                            Text("设置会直接下发到车机，写入后自动回读确认。\n不同车型能力不同，未开放的设置项不会显示。")
                                .font(Theme.footnote)
                                .foregroundStyle(Theme.tertiary)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                                .padding(.horizontal, 12)
                        }
                    }
                    .padding(.horizontal, Theme.page)
                    .padding(.top, 8)
                    .padding(.bottom, 42)
                }

                if store.loading && store.groups.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.15)
                        Text("正在读取车辆设置…")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.groupedBackground.opacity(0.86))
                }

                if let busy = store.busyKey {
                    VStack(spacing: 12) {
                        ProgressView().scaleEffect(1.15)
                        Text("正在下发设置，请稍候…")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.label)
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toast {
                    ToastView(text: toast)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { store.clearToast() }
                }
            }
            .animation(Motion.spring, value: store.toast)
        }
        .task { await store.load() }
        .sheet(item: $choiceRow) { row in
            SettingChoiceSheet(store: store, row: row)
                .sheetChrome(detents: [.large, .medium])
        }
        .sheet(item: $paletteRow) { row in
            SettingPaletteSheet(store: store, row: row)
                .sheetChrome(detents: [.large, .medium])
        }
        .fullScreenCover(isPresented: $showCustomAudio) {
            CustomAudioView(vehicle: vehicle)
        }
        .sheet(isPresented: $showWallpaper) {
            DashboardWallpaperSheet(vehicle: vehicle)
                .sheetChrome(detents: [.large])
        }
        .sheet(isPresented: $showFirmware) {
            FirmwareDownloadView()
                .sheetChrome(detents: [.large])
        }
        .sheet(isPresented: $showShare) {
            VehicleShareSheet(vehicle: vehicle)
                .sheetChrome(detents: [.large, .medium])
        }
        .sheet(isPresented: $showTireBand) {
            TireBandSheet(vehicle: vehicle)
                .sheetChrome(detents: [.large, .medium])
        }
        .sheet(isPresented: $showNominalCap) {
            BatterySpecSheet(vehicle: vehicle)
                .sheetChrome(detents: [.large, .medium])
        }
    }

    // MARK: Sections

    private func groupSection(_ group: VehicleSettingGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconName(group.icon))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Text(group.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
            }
            .padding(.leading, 4)

            VStack(spacing: 0) {
                ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                    rowView(row)
                    if index < group.rows.count - 1 {
                        Rectangle()
                            .fill(Theme.separator.opacity(0.55))
                            .frame(height: 0.5)
                            .padding(.leading, 14)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5)
            )
        }
    }

    private func iconName(_ raw: String) -> String {
        switch raw {
        case "key": return "key.fill"
        case "speed": return "speedometer"
        case "radar": return "wave.3.right.circle"
        case "shield": return "shield.lefthalf.filled"
        case "seat": return "figure.seated.side"
        case "gauge": return "gauge.with.dots.needle.33percent"
        case "volume": return "speaker.wave.2.fill"
        case "bulb": return "lightbulb.fill"
        case "battery": return "battery.75"
        case "bt": return "dot.radiowaves.left.and.right"
        case "flash": return "bolt.circle.fill"
        case "camera": return "video.fill"
        default: return raw
        }
    }

    @ViewBuilder
    private func rowView(_ row: VehicleSettingRow) -> some View {
        let isBusy = store.busyKey == row.code
        switch row.kind {
        case .toggle:
            HStack(alignment: .center, spacing: 12) {
                rowText(row)
                Spacer(minLength: 8)
                if row.isWritable && !isBusy {
                    Toggle("", isOn: Binding(
                        get: { row.switchOn },
                        set: { _ in Task { await store.toggle(row) } }
                    ))
                    .labelsHidden()
                    .tint(Theme.green)
                } else {
                    Text(row.display)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .onTapGesture {
                handleTap(row)
            }

        default:
            Button {
                handleTap(row)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    rowText(row)
                    Spacer(minLength: 8)
                    trailingView(row)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
    }

    private func rowText(_ row: VehicleSettingRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(row.unsupported ? Theme.tertiary : Theme.label)
                .multilineTextAlignment(.leading)
            if !row.desc.isEmpty {
                Text(row.desc)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !row.subs.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(row.subs) { sub in
                        Text("\(sub.title)：\(sub.value)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                    }
                }
            }
            if !row.state.isEmpty {
                Text(row.state)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.orange)
            }
        }
    }

    @ViewBuilder
    private func trailingView(_ row: VehicleSettingRow) -> some View {
        HStack(spacing: 6) {
            if row.kind == .select || row.kind == .value || row.kind == .version || row.kind == .palette || row.kind == .band {
                Text(row.kind == .band ? "设置" : row.display)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(canOpen(row) ? Theme.secondary : Theme.tertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            if canOpen(row) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiary.opacity(0.8))
            }
        }
    }

    private func canOpen(_ row: VehicleSettingRow) -> Bool {
        if row.unsupported { return false }
        if row.code == "CUSTOM_AUDIO" || row.code == "SHARE" || row.isWritable { return true }
        if ["local_cast", "local_carplay", "local_wallpaper", "local_firmware", "local_nominal_cap", "local_tire_band"].contains(row.code) { return true }
        return false
    }

    private func handleTap(_ row: VehicleSettingRow) {
        if row.unsupported { return }
        if !row.isWritable, row.kind != .toggle {
            switch row.code {
            case "CUSTOM_AUDIO":
                showCustomAudio = true
                return
            case "SHARE":
                showShare = true
                return
            case "local_cast", "local_carplay":
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    NotificationCenter.default.post(name: .openMirrorTab, object: nil)
                }
                return
            case "local_wallpaper":
                showWallpaper = true
                return
            case "local_firmware":
                showFirmware = true
                return
            case "local_nominal_cap":
                showNominalCap = true
                return
            case "local_tire_band":
                showTireBand = true
                return
            case "local_ck_mode":
                store.toast = "按键模式：在「自定义按键」里分别设置左右键或组合键"
                return
            default:
                if row.kind == .action {
                    store.toast = row.desc.isEmpty ? "该功能暂未开放" : row.desc
                } else if !row.options.isEmpty {
                    choiceRow = row
                } else if !row.choices.isEmpty {
                    choiceRow = row
                } else {
                    store.toast = "未适配：云端指令码还没实测到"
                }
                return
            }
        }
        if row.unsupported || row.code == "ASSIST_DRIVING" {
            store.toast = "当前车型或版本未开放这项设置"
            return
        }
        switch row.kind {
        case .select:
            if !row.options.isEmpty { choiceRow = row }
            else { store.toast = "没有可选档位" }
        case .value:
            if !row.choices.isEmpty { choiceRow = row }
        case .palette:
            paletteRow = row
        case .band:
            showTireBand = true
        case .action:
            if row.code == "CUSTOM_AUDIO" { showCustomAudio = true }
            else if row.code == "SHARE" { showShare = true }
            else if row.code == "local_wallpaper" { showWallpaper = true }
            else if row.code == "local_firmware" { showFirmware = true }
            else if ["local_cast", "local_carplay"].contains(row.code) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    NotificationCenter.default.post(name: .openMirrorTab, object: nil)
                }
            }
            else if !row.desc.isEmpty { store.toast = row.desc }
        default:
            break
        }
    }
}

// MARK: - Choice sheet

private struct SettingChoiceSheet: View {
    @ObservedObject var store: VehicleSettingsStore
    let row: VehicleSettingRow
    @Environment(\.dismiss) private var dismiss

    private var choices: [VehicleSettingOption] {
        if row.kind == .select { return row.options }
        return row.choices.isEmpty ? row.options : row.choices
    }

    private var current: String {
        if let idx = row.rawValue as? NSNumber { return String(idx.intValue) }
        return jsString(row.rawValue)
    }

    var body: some View {
        SheetShell(title: row.title, subtitle: row.desc, onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    if !row.state.isEmpty {
                        SoftBanner(text: row.state, tone: Theme.orange)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, option in
                            Button {
                                guard row.isWritable else { return }
                                dismiss()
                                Task { await store.choose(row, value: option.value) }
                            } label: {
                                HStack(spacing: 12) {
                                    Text(option.label)
                                        .font(.system(size: 15, weight: option.value == current ? .semibold : .regular))
                                        .foregroundStyle(Theme.label)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    if option.value == current {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Theme.brand)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < choices.count - 1 {
                                Rectangle().fill(Theme.separator.opacity(0.55)).frame(height: 0.5).padding(.leading, 14)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface))

                    if !row.isWritable {
                        Text("这项设置暂未适配写入指令，仅展示当前车机值。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .padding(.top, 4)
                    }
                    if !row.tip.isEmpty {
                        Text(row.tip)
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    if !row.stateMore.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(row.stateMore, id: \.self) { line in
                                Text(line).font(Theme.footnote).foregroundStyle(Theme.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
    }
}

// MARK: - Palette sheet

private struct SettingPaletteSheet: View {
    @ObservedObject var store: VehicleSettingsStore
    let row: VehicleSettingRow
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 64), spacing: 12)]

    var body: some View {
        SheetShell(title: row.title, subtitle: row.desc, onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(colorFromHex(row.color?.hex ?? ""))
                            .frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前颜色").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                            Text(row.color?.name.isEmpty == false ? "\(row.color?.name ?? "")（色号 \(row.color?.id ?? 0)）" : (row.color?.label ?? "—"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.label)
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(row.palette) { color in
                            Button {
                                guard row.isWritable else { return }
                                dismiss()
                                Task { await store.choose(row, value: String(color.id)) }
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(colorFromHex(color.hex))
                                        .frame(width: 44, height: 44)
                                        .overlay(
                                            Circle().strokeBorder(
                                                row.color?.id == color.id ? Theme.brand : Theme.separator.opacity(0.5),
                                                lineWidth: row.color?.id == color.id ? 3 : 0.5
                                            )
                                        )
                                    Text(color.name)
                                        .font(.system(size: 12, weight: row.color?.id == color.id ? .semibold : .regular))
                                        .foregroundStyle(Theme.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !row.isWritable {
                        Text("当前版本暂不支持写入这一项颜色。")
                            .font(Theme.footnote)
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
    }

    private func colorFromHex(_ hex: String) -> Color {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = Int(text, radix: 16) else {
            return Theme.surfaceAlt
        }
        let r = Double((value >> 16) & 0xff) / 255
        let g = Double((value >> 8) & 0xff) / 255
        let b = Double(value & 0xff) / 255
        return Color(red: r, green: g, blue: b)
    }
}