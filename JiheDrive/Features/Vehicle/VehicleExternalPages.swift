import Combine
import SwiftUI
import UIKit

// MARK: - 独立控制器蓝牙页面（移植自 NinebotDash 外接控制器遥测模块）

struct ControllerTelemetrySectionView: View {
    @ObservedObject var manager = ExternalControllerManager.shared
    @State private var showConfigSheet = false
    @State private var showScannerSheet = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private let pageBG = Color(uiColor: .systemBackground)
    private let tileBG = Color(uiColor: .secondarySystemBackground)

    private var isBlueStone: Bool { manager.config.kind == .bst }

    private var t: ExternalControllerTelemetry { manager.telemetry }

    private var isConnected: Bool { manager.state.isConnected }

    private var statusColor: Color {
        switch manager.state {
        case .connected: return Theme.green
        case .scanning, .connecting, .reconnecting: return Color(hex: 0xC77700)
        case .error: return Theme.red
        case .disconnected: return Theme.tertiary
        }
    }

    private var heroTitle: String {
        if !manager.config.deviceNameHint.isEmpty {
            return manager.config.deviceNameHint
        }
        return manager.config.kind.displayName
    }

    private var ageText: String {
        guard let last = t.lastUpdatedAt else { return "暂无数据" }
        let age = max(0, now.timeIntervalSince(last))
        if age < 2 { return "刚刚" }
        if age < 60 { return "\(Int(age)) 秒前" }
        return "\(Int(age / 60)) 分钟前"
    }

    var body: some View {
        VStack(spacing: 16) {
            // 设备头图与连接控制
            VStack(spacing: 12) {
                VStack(spacing: 5) {
                    Text(heroTitle)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(manager.config.kind.displayName) · \(manager.state.statusText)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isConnected ? Theme.green : Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 6)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(colors: [Theme.indigo.opacity(0.12), Theme.indigo.opacity(0.02)],
                                           center: .center, startRadius: 8, endRadius: 120)
                        )
                        .frame(width: 210, height: 210)
                    Circle()
                        .strokeBorder(statusColor.opacity(isConnected ? 0.55 : 0.30), lineWidth: 1)
                        .frame(width: 200, height: 200)

                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0x3C4450), Color(hex: 0x1B2028)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 136, height: 104)
                        .overlay(
                            VStack(spacing: 6) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 34, weight: .semibold))
                                    .foregroundStyle(isConnected ? Color(hex: 0x8BE28B) : Color.white.opacity(0.75))
                                Text(manager.config.kind.shortLabel)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
                }

                HStack(spacing: 10) {
                    Button {
                        if !manager.config.isDeviceConfigured && !manager.isActive {
                            showScannerSheet = true
                        } else {
                            manager.toggleConnection()
                        }
                    } label: {
                        Text(manager.isActive ? "断开控制器" : (manager.config.isDeviceConfigured ? "连接控制器" : "扫描附近控制器"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(manager.isActive ? Color(hex: 0xC0392B) : Theme.brand,
                                        in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showConfigSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 14, weight: .semibold))
                            Text("品牌与设置")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(tileBG, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Circle()
                    .fill(isConnected ? Theme.green : Theme.tertiary)
                    .frame(width: 6, height: 6)
                Text("独立控制器蓝牙 · \(manager.config.kind.displayName) · \(ageText)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }

            // 核心遥测
            section("核心遥测", [
                Field(label: "实时车速", value: t.freshSpeedKmh(at: ProcessInfo.processInfo.systemUptime, now: now).map { String(format: "%.1f", $0) } ?? "--", unit: "km/h"),
                Field(label: "电机转速", value: t.motorRpm.map { String(format: "%.0f", $0) } ?? "--", unit: "rpm"),
                Field(label: "实时功率", value: t.powerWatts.map { String(format: "%.0f", $0) } ?? "--", unit: "W",
                      tint: (t.powerWatts ?? 0) < -1 ? Theme.green : Theme.label),
                Field(label: "峰值功率", value: t.peakPowerWatts > 0 ? String(format: "%.0f", t.peakPowerWatts) : "--", unit: "W")
            ])

            if isBlueStone {
                section("电气参数", [
                    Field(label: "母线电压", value: t.packVoltageVolts.map { String(format: "%.1f", $0) } ?? "--", unit: "V"),
                    Field(label: "母线电流", value: t.lineCurrentAmps.map { String(format: "%.1f", $0) } ?? "--", unit: "A"),
                    Field(label: "相电流", value: t.phaseACurrentAmps.map { String(format: "%.1f", $0) } ?? "--", unit: "A")
                ])
                section("温度与状态", [
                    Field(label: "控制器温度", value: t.controllerTempC.map { "\($0)" } ?? "--", unit: "°C",
                          tint: tempTint(t.controllerTempC.map(Double.init)))
                ])
                Text("蓝石(BST)协议仅上报：车速、转速、功率、母线电压/电流、单路相电流和控制器温度；电机温度、电池电量、档位、刹车及故障标志控制器不上报。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                section("电气参数", [
                    Field(label: "母线电压", value: t.packVoltageVolts.map { String(format: "%.1f", $0) } ?? "--", unit: "V"),
                    Field(label: "母线电流", value: t.lineCurrentAmps.map { String(format: "%.1f", $0) } ?? "--", unit: "A"),
                    Field(label: "A 相电流", value: t.phaseACurrentAmps.map { String(format: "%.1f", $0) } ?? "--", unit: "A"),
                    Field(label: "C 相电流", value: t.phaseCCurrentAmps.map { String(format: "%.1f", $0) } ?? "--", unit: "A"),
                    Field(label: "电控电量", value: t.batteryPercent.map { "\($0)" } ?? "--", unit: "%")
                ])

                section("温度与状态", [
                    Field(label: "控制器温度", value: t.controllerTempC.map { "\($0)" } ?? "--", unit: "°C",
                          tint: tempTint(t.controllerTempC.map(Double.init))),
                    Field(label: "电机温度", value: t.motorTempC.map { "\($0)" } ?? "--", unit: "°C",
                          tint: tempTint(t.motorTempC.map(Double.init))),
                    Field(label: "电控档位", value: t.gear.map { "\($0)" } ?? "--"),
                    Field(label: "刹车状态", value: t.brakeActive.map { $0 ? "制动中" : "松开" } ?? "--",
                          tint: (t.brakeActive ?? false) ? Theme.red : Theme.label),
                    Field(label: "故障标志", value: t.faultFlags.map { $0 == 0 ? "正常" : String(format: "0x%04X", $0) } ?? "--",
                          tint: (t.faultFlags ?? 0) != 0 ? Theme.red : Theme.label)
                ])
            }

            section("本次行程", [
                Field(label: "行程里程", value: t.tripDistanceKm > 0 ? String(format: "%.2f", t.tripDistanceKm) : "--", unit: "km"),
                Field(label: "最高车速", value: t.tripMaxSpeedKmh > 0 ? String(format: "%.1f", t.tripMaxSpeedKmh) : "--", unit: "km/h"),
                Field(label: "平均车速", value: t.tripAvgSpeedKmh > 0 ? String(format: "%.1f", t.tripAvgSpeedKmh) : "--", unit: "km/h"),
                Field(label: "峰值回充", value: t.peakRegenWatts > 0 ? String(format: "%.0f", t.peakRegenWatts) : "--", unit: "W", tint: Theme.green)
            ])

            if let summary = manager.config.lastAutoSyncedSummary, !summary.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.green)
                    Text("自动同步参数：\(summary)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.green)
                    Spacer(minLength: 0)
                }
            }

            if !manager.config.isDeviceConfigured {
                Text("支持远驱、凌博、速牛、SPD、AUSI、APT、雁鑫等外接控制器直连蓝牙遥测。点击上方「扫描附近控制器」或「品牌与设置」绑定设备。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onReceive(timer) { _ in now = Date() }
        .sheet(isPresented: $showScannerSheet) {
            ExternalControllerScannerSheet(manager: manager)
        }
        .sheet(isPresented: $showConfigSheet) {
            ExternalControllerConfigSheet(manager: manager)
        }
    }

    private struct Field: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var unit: String? = nil
        var tint: Color = Theme.label
    }

    private func section(_ title: String, _ items: [Field]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.label)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(item.value)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(item.tint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                            if let unit = item.unit {
                                Text(unit)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tileBG))
                }
            }
        }
    }

    private func tempTint(_ value: Double?) -> Color {
        guard let value else { return Theme.label }
        if value >= 80 { return Theme.red }
        if value >= 65 { return Theme.orange }
        return Theme.label
    }
}

private extension ExternalControllerKind {
    var shortLabel: String {
        switch self {
        case .fardriver: return "FARDRIVER"
        case .lingbo: return "LINGBO"
        case .suniu: return "SUNIU"
        case .spd: return "SPD"
        case .bst: return "BST"
        case .ausi: return "AUSI"
        case .aptAuto, .aptLegacy, .aptA8, .aptAusi: return "APT"
        case .yanxin: return "YANXIN"
        }
    }
}

// MARK: - 外接控制器扫描弹窗

struct ExternalControllerScannerSheet: View {
    @ObservedObject var manager: ExternalControllerManager
    @Environment(\.dismiss) private var dismiss
    @State private var showAllDevices = false

    private var visibleDevices: [BLEDiscoveredDevice] {
        let sorted = manager.discoveredDevices.sorted { lhs, rhs in
            let lMatch = ExternalControllerRegistry.matchedKind(for: lhs) != nil
            let rMatch = ExternalControllerRegistry.matchedKind(for: rhs) != nil
            if lMatch != rMatch { return lMatch }
            return lhs.rssi > rhs.rssi
        }
        if showAllDevices { return sorted }
        return sorted.filter { ExternalControllerRegistry.matchedKind(for: $0) != nil }
    }

    var body: some View {
        NavigationStack {
            List {
                Toggle("显示未识别的蓝牙设备", isOn: $showAllDevices)

                if visibleDevices.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(manager.discoveredDevices.isEmpty
                             ? "正在扫描附近控制器…（请确保车辆已通电，并关闭官方控制器 App）"
                             : "尚未识别到已知品牌控制器，可打开上方开关查看所有设备。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 10)
                } else {
                    ForEach(visibleDevices) { device in
                        let badge = ExternalControllerRegistry.scannerBadgeText(for: device)
                        Button {
                            manager.selectDevice(device)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(device.name)
                                            .font(.subheadline.weight(.bold).monospaced())
                                            .foregroundStyle(.primary)
                                        if let badge {
                                            Text(badge)
                                                .font(.caption2.weight(.bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Theme.brand.opacity(0.12))
                                                .foregroundStyle(Theme.brand)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text(device.id)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(device.rssi == 0 ? "系统已连" : "\(device.rssi) dBm")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("扫描附近控制器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear { manager.startScan() }
            .onDisappear { manager.stopScan() }
        }
    }
}

// MARK: - 外接控制器品牌与参数设置弹窗

struct ExternalControllerConfigSheet: View {
    @ObservedObject var manager: ExternalControllerManager
    @Environment(\.dismiss) private var dismiss

    @State private var showScanner = false
    @State private var deviceNameDraft = ""
    @State private var lingboPinDraft = ""
    @State private var yanxinPinDraft = ""
    @State private var wheelCircText = "1.42"
    @State private var polePairsText = "20"
    @State private var gearRatioText = "1.00"
    @State private var calibrationPercent: Double = 100
    @State private var feedback: String?

    private var cfg: ExternalControllerConfig { manager.config }

    var body: some View {
        NavigationStack {
            Form {
                Section("品牌与连接") {
                    Picker("控制器品牌", selection: Binding(
                        get: { cfg.kind },
                        set: { kind in
                            var next = cfg
                            next.kind = kind
                            manager.updateConfig(next)
                        }
                    )) {
                        ForEach(ExternalControllerKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }

                    Text(cfg.kind.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if cfg.kind == .lingbo {
                        HStack {
                            Text("凌博配对密码（可选 6 位）")
                            Spacer()
                            TextField("6位数字", text: $lingboPinDraft)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                                .font(.body.monospaced())
                        }
                        Button("保存凌博密码") {
                            let trimmed = lingboPinDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            var next = cfg
                            next.lingboBondPassword = trimmed
                            manager.updateConfig(next)
                            feedback = trimmed.isEmpty ? "已清除凌博密码" : "已保存凌博密码"
                        }
                    }

                    if cfg.kind == .yanxin {
                        HStack {
                            Text("雁鑫握手密码（可选 4 位）")
                            Spacer()
                            TextField("4位字符", text: $yanxinPinDraft)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                                .font(.body.monospaced())
                        }
                        Button("保存雁鑫密码") {
                            let trimmed = yanxinPinDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            var next = cfg
                            next.yanxinPassword = trimmed
                            manager.updateConfig(next)
                            feedback = trimmed.isEmpty ? "已清除雁鑫密码" : "已保存雁鑫密码"
                        }
                    }

                    Toggle("启动 App 时自动重连控制器", isOn: Binding(
                        get: { cfg.autoConnectOnStream },
                        set: { v in
                            var next = cfg
                            next.autoConnectOnStream = v
                            manager.updateConfig(next)
                        }
                    ))
                }

                Section("目标设备") {
                    HStack {
                        Text("设备名称")
                        Spacer()
                        TextField("扫描自动填入或手动输入", text: $deviceNameDraft)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                    }

                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描附近控制器并绑定", systemImage: "dot.radiowaves.left.and.right")
                    }

                    HStack {
                        Button("保存名称并连接") {
                            let trimmed = deviceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else {
                                feedback = "请输入或扫描选择控制器名称"
                                return
                            }
                            var next = cfg
                            next.enabled = true
                            if next.deviceNameHint.caseInsensitiveCompare(trimmed) != .orderedSame {
                                next.preferredDeviceID = nil
                            }
                            next.deviceNameHint = trimmed
                            manager.updateConfig(next)
                            manager.connect()
                            feedback = "已保存设备：\(trimmed)"
                        }
                        Spacer()
                        if cfg.isDeviceConfigured {
                            Button("清除绑定", role: .destructive) {
                                manager.clearDevice()
                                deviceNameDraft = ""
                                feedback = "已清除控制器绑定"
                            }
                        }
                    }
                }

                Section("轮径与车速换算") {
                    if cfg.kind.supportsAutoReadParams {
                        Toggle("连接后自动读取控制器参数", isOn: Binding(
                            get: { cfg.autoSyncParamsOnConnect },
                            set: { v in
                                var next = cfg
                                next.autoSyncParamsOnConnect = v
                                manager.updateConfig(next)
                            }
                        ))
                        if manager.state.isConnected {
                            Button("立即重新读取控制器参数") {
                                manager.requestReSyncParams()
                                feedback = "已请求重新读取控制器参数"
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(ExternalControllerWheelPreset.allCases) { preset in
                            Button(preset.displayName) {
                                wheelCircText = String(format: "%.2f", preset.circumferenceMeters)
                                var next = cfg
                                next.wheelCircumferenceMeters = preset.circumferenceMeters
                                next.manualOverrideWheelCircumference = true
                                manager.updateConfig(next)
                                feedback = "已选择 \(preset.displayName)"
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                    }

                    HStack {
                        Text("轮胎周长（米）")
                        Spacer()
                        TextField("1.42", text: $wheelCircText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }

                    if cfg.kind.usesPolePairsForSpeed {
                        HStack {
                            Text("电机极对数")
                            Spacer()
                            TextField("20", text: $polePairsText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                        }
                    }

                    HStack {
                        Text("传动比")
                        Spacer()
                        TextField("1.00", text: $gearRatioText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("车速微调比例")
                            Spacer()
                            Text("\(Int(calibrationPercent.rounded()))%")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $calibrationPercent, in: 70...130, step: 1)
                    }

                    Button("保存换算参数") {
                        guard let circ = Double(wheelCircText), (0.50...3.00).contains(circ) else {
                            feedback = "轮胎周长需在 0.50 ~ 3.00 米之间"
                            return
                        }
                        let poles = Int(polePairsText) ?? cfg.motorPolePairs
                        guard (1...64).contains(poles) else {
                            feedback = "极对数需在 1 ~ 64 之间"
                            return
                        }
                        guard let ratio = Double(gearRatioText), (0.2...20.0).contains(ratio) else {
                            feedback = "传动比需在 0.2 ~ 20.0 之间"
                            return
                        }
                        var next = cfg
                        next.wheelCircumferenceMeters = circ
                        next.motorPolePairs = poles
                        next.gearRatio = ratio
                        next.speedCalibrationFactor = calibrationPercent / 100.0
                        next.manualOverrideWheelCircumference = true
                        next.manualOverridePolePairs = true
                        next.manualOverrideGearRatio = true
                        manager.updateConfig(next)
                        feedback = "车速换算参数已保存"
                    }
                }

                if let feedback {
                    Section {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(Theme.green)
                    }
                }

                if !manager.logs.isEmpty {
                    Section {
                        Button {
                            let export = manager.logs.reversed().joined(separator: "\n")
                            UIPasteboard.general.string = export
                            feedback = "已复制 \(manager.logs.count) 条日志到剪贴板"
                        } label: {
                            Label("一键复制全部日志（\(manager.logs.count) 条）", systemImage: "doc.on.doc")
                        }
                        .accessibilityIdentifier("copyAllControllerLogs")

                        ForEach(manager.logs.suffix(12).reversed(), id: \.self) { line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("近期连接日志")
                    }
                }
            }
            .navigationTitle("控制器蓝牙设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                deviceNameDraft = cfg.deviceNameHint
                lingboPinDraft = cfg.lingboBondPassword
                yanxinPinDraft = cfg.yanxinPassword
                wheelCircText = String(format: "%.2f", cfg.wheelCircumferenceMeters)
                polePairsText = "\(cfg.motorPolePairs)"
                gearRatioText = String(format: "%.2f", cfg.gearRatio)
                calibrationPercent = (cfg.speedCalibrationFactor * 100.0).rounded()
            }
            .sheet(isPresented: $showScanner) {
                ExternalControllerScannerSheet(manager: manager)
            }
        }
    }
}

// MARK: - 独立 BMS 保护板蓝牙监测页面（直接接入软件原有 ANTBMSClient + BMSLiveStore）

struct BMSTelemetrySectionView: View {
    @ObservedObject var bmsLive = BMSLiveStore.shared

    @State private var enabled = UserDefaults.standard.bool(forKey: "antBMSEnabled")
    @State private var presentation = ANTBMSClient.shared.presentation
    @State private var reading: ANTBMSReading? = ANTBMSClient.shared.displayReading ?? BMSLiveStore.shared.latest
    @State private var selectedName = ANTBMSClient.shared.selectedName
    @State private var selectedFamily = ANTBMSClient.shared.selectedFamily
    @State private var selectedID = ANTBMSClient.shared.selectedID
    @State private var showScannerSheet = false
    @State private var showConfigSheet = false

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private let tileBG = Color(uiColor: .secondarySystemBackground)

    private var isReceiving: Bool {
        ANTBMSClient.shared.phase == .receiving || (bmsLive.fresh && reading != nil)
    }

    private var isBusy: Bool {
        switch ANTBMSClient.shared.phase {
        case .scanning, .connecting, .discovering, .subscribing, .waitingForData, .reconnecting:
            return true
        default:
            return false
        }
    }

    private var ageText: String {
        guard let updated = bmsLive.updatedAt else { return "暂无数据" }
        let age = max(0.0, Date().timeIntervalSince(updated))
        if age < 2 { return "刚刚" }
        if age < 60 { return "\(Int(age)) 秒前" }
        return "\(Int(age / 60)) 分钟前"
    }

    var body: some View {
        VStack(spacing: 16) {
            // 保护板头图
            VStack(spacing: 12) {
                VStack(spacing: 5) {
                    Text(selectedID == nil ? "未选择保护板" : selectedName)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(selectedFamily.title) · \(presentation.detail)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isReceiving ? Theme.green : Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 6)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(colors: [Theme.green.opacity(0.10), Theme.green.opacity(0.02)],
                                           center: .center, startRadius: 8, endRadius: 120)
                        )
                        .frame(width: 210, height: 210)
                    Circle()
                        .strokeBorder(Theme.green.opacity(isReceiving ? 0.55 : 0.30), lineWidth: 1)
                        .frame(width: 200, height: 200)

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0x3C4450), Color(hex: 0x1B2028)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: 150, height: 94)
                        .overlay(
                            VStack(spacing: 5) {
                                Image(systemName: "battery.100.bolt")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(isReceiving ? Color(hex: 0x8BE28B) : Color.white.opacity(0.75))
                                Text("\(selectedFamily.shortName) · 只读")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
                }

                HStack(spacing: 10) {
                    Button {
                        if !enabled {
                            setBMSEnabled(true)
                            if ANTBMSClient.shared.selectedID == nil {
                                showScannerSheet = true
                            }
                        } else if selectedID == nil {
                            showScannerSheet = true
                        } else if isBusy || isReceiving {
                            ANTBMSClient.shared.cancelConnection()
                        } else {
                            ANTBMSClient.shared.retry()
                        }
                        syncState()
                    } label: {
                        Text(primaryButtonTitle)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background((isBusy || isReceiving) && enabled ? Color(hex: 0xC0392B) : Theme.brand,
                                        in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showConfigSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 14, weight: .semibold))
                            Text("板型与设备")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(tileBG, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Circle()
                    .fill(isReceiving ? Theme.green : Theme.tertiary)
                    .frame(width: 6, height: 6)
                Text("独立保护板蓝牙 · \(selectedFamily.protocolDescription) · \(ageText)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                Spacer(minLength: 0)
            }

            // 电池包实时数据
            section("电池包", [
                Field(label: "电量 SOC", value: reading.map { "\($0.stateOfCharge)" } ?? "--", unit: "%"),
                Field(label: "总电压", value: reading.map { String(format: "%.2f", $0.voltage) } ?? "--", unit: "V"),
                Field(label: "实时电流", value: reading.map { String(format: "%+.1f", $0.current) } ?? "--", unit: "A",
                      tint: (reading?.current ?? 0) < -0.2 ? Theme.green : Theme.label),
                Field(label: "实时功率", value: reading.map { "\($0.power)" } ?? "--", unit: "W"),
                Field(label: "剩余容量", value: reading.map { String(format: "%.1f", $0.remainingAh) } ?? "--", unit: "Ah"),
                Field(label: "额定容量", value: reading.map { String(format: "%.1f", $0.capacityAh) } ?? "--", unit: "Ah"),
                Field(label: "健康度 SOH", value: reading?.stateOfHealth.map { "\($0)" } ?? "--", unit: "%"),
                Field(label: "MOS 温度", value: reading?.mosTemperature.map { String(format: "%.0f", $0) } ?? "--", unit: "°C",
                      tint: tempTint(reading?.mosTemperature)),
                Field(label: "最高电芯温", value: reading?.maximumTemperature.map { String(format: "%.0f", $0) } ?? "--", unit: "°C",
                      tint: tempTint(reading?.maximumTemperature))
            ])

            // 单体压差与状态
            let cellValues = reading?.cells.compactMap { $0 } ?? []
            let minCell = cellValues.min()
            let maxCell = cellValues.max()
            section("电芯与诊断", [
                Field(label: "单体压差", value: reading?.cellDelta.map { String(format: "%.0f", $0 * 1000) } ?? "--", unit: "mV",
                      tint: ((reading?.cellDelta ?? 0) * 1000 >= 80) ? Theme.orange : Theme.label),
                Field(label: "最高单体", value: maxCell.map { String(format: "%.3f", $0) } ?? "--", unit: "V"),
                Field(label: "最低单体", value: minCell.map { String(format: "%.3f", $0) } ?? "--", unit: "V"),
                Field(label: "有效串数", value: cellValues.isEmpty ? "--" : "\(cellValues.count)", unit: "串"),
                Field(label: "告警状态", value: reading.map { $0.hasAlarm ? "告警" : "正常" } ?? "--",
                      tint: (reading?.hasAlarm ?? false) ? Theme.red : Theme.green),
                Field(label: "保护位", value: reading.map { $0.protectionBits == 0 ? "0" : String(format: "0x%llX", $0.protectionBits) } ?? "--",
                      tint: (reading?.protectionBits ?? 0) != 0 ? Theme.red : Theme.label)
            ])

            if !cellValues.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("单体电压明细")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(Array((reading?.cells ?? []).enumerated()), id: \.offset) { idx, val in
                            let isMax = (val != nil && maxCell != nil && abs(val! - maxCell!) < 0.0005 && cellValues.count > 1)
                            let isMin = (val != nil && minCell != nil && abs(val! - minCell!) < 0.0005 && cellValues.count > 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Theme.secondary)
                                Text(val.map { String(format: "%.3fV", $0) } ?? "--")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isMax ? Theme.orange : (isMin ? Theme.brand : Theme.label))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tileBG))
                        }
                    }
                }
            }

            if reading == nil {
                Text("直接连接蚂蚁、彦阳、极空、蓝宝、陆行、嘉佰达等保护板/电量计的独立蓝牙，不经过 OBD 透传。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { syncState() }
        .onReceive(timer) { _ in syncState() }
        .sheet(isPresented: $showScannerSheet) {
            BMSScannerSheet(onSelected: { syncState() })
        }
        .sheet(isPresented: $showConfigSheet) {
            BMSConfigSheet(onChanged: { syncState() })
        }
    }

    private var primaryButtonTitle: String {
        if !enabled { return "开启保护板蓝牙监测" }
        if selectedID == nil { return "扫描并选择保护板" }
        if isBusy || isReceiving { return "暂停连接" }
        return "重新连接保护板"
    }

    private func setBMSEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: "antBMSEnabled")
        BMSUIManager.shared.enabledSwitch.isOn = on
        if on {
            ANTBMSClient.shared.start()
        } else {
            ANTBMSClient.shared.stop()
            BMSLiveStore.shared.clear()
        }
    }

    private func syncState() {
        enabled = UserDefaults.standard.bool(forKey: "antBMSEnabled")
        presentation = ANTBMSClient.shared.presentation
        reading = ANTBMSClient.shared.displayReading ?? bmsLive.latest
        selectedName = ANTBMSClient.shared.selectedName
        selectedFamily = ANTBMSClient.shared.selectedFamily
        selectedID = ANTBMSClient.shared.selectedID
    }

    private struct Field: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var unit: String? = nil
        var tint: Color = Theme.label
    }

    private func section(_ title: String, _ items: [Field]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.label)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(item.value)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(item.tint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                            if let unit = item.unit {
                                Text(unit)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tileBG))
                }
            }
        }
    }

    private func tempTint(_ value: Double?) -> Color {
        guard let value else { return Theme.label }
        if value >= 65 { return Theme.red }
        if value >= 50 { return Theme.orange }
        return Theme.label
    }
}

// MARK: - 保护板扫描与绑定弹窗

struct BMSScannerSheet: View {
    var onSelected: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var devices: [ANTBMSClient.Device] = []
    @State private var status = ANTBMSClient.shared.status
    @State private var pendingDevice: ANTBMSClient.Device?
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        if !UserDefaults.standard.bool(forKey: "antBMSEnabled") {
                            UserDefaults.standard.set(true, forKey: "antBMSEnabled")
                            BMSUIManager.shared.enabledSwitch.isOn = true
                            ANTBMSClient.shared.start()
                        }
                        ANTBMSClient.shared.scan()
                    } label: {
                        Label("重新扫描附近保护板", systemImage: "arrow.clockwise")
                    }
                }

                Section("发现的设备") {
                    if devices.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在扫描蚂蚁、彦阳、极空、蓝宝、陆行、嘉佰达等蓝牙保护板…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        ForEach(devices, id: \.id) { dev in
                            Button {
                                pendingDevice = dev
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(dev.name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.primary)
                                            if let fam = dev.family {
                                                Text(fam.shortName)
                                                    .font(.caption2.weight(.bold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Theme.green.opacity(0.14))
                                                    .foregroundStyle(Theme.green)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text(dev.id.uuidString)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("\(dev.rssi) dBm")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择保护板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if !UserDefaults.standard.bool(forKey: "antBMSEnabled") {
                    UserDefaults.standard.set(true, forKey: "antBMSEnabled")
                    BMSUIManager.shared.enabledSwitch.isOn = true
                    ANTBMSClient.shared.start()
                }
                ANTBMSClient.shared.scan()
                devices = ANTBMSClient.shared.devices
                status = ANTBMSClient.shared.status
            }
            .onReceive(timer) { _ in
                devices = ANTBMSClient.shared.devices
                status = ANTBMSClient.shared.status
            }
            .confirmationDialog("确认保护板型号", isPresented: Binding(
                get: { pendingDevice != nil },
                set: { if !$0 { pendingDevice = nil } }
            ), titleVisibility: .visible) {
                if let dev = pendingDevice {
                    let ordered = BMSFamily.allCases.sorted { l, r in
                        if l == dev.family { return true }
                        if r == dev.family { return false }
                        return l.title < r.title
                    }
                    ForEach(ordered, id: \.rawValue) { fam in
                        Button(fam.title + (fam == dev.family ? "（推荐）" : "")) {
                            _ = ANTBMSClient.shared.select(dev.id, family: fam)
                            pendingDevice = nil
                            onSelected()
                            dismiss()
                        }
                    }
                    Button("取消", role: .cancel) { pendingDevice = nil }
                }
            } message: {
                Text("请按实际保护板型号选择连接协议")
            }
        }
    }
}

// MARK: - 保护板板型与安全设置弹窗

struct BMSConfigSheet: View {
    var onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var enabled = UserDefaults.standard.bool(forKey: "antBMSEnabled")
    @State private var selectedFamily = ANTBMSClient.shared.selectedFamily
    @State private var selectedName = ANTBMSClient.shared.selectedName
    @State private var selectedID = ANTBMSClient.shared.selectedID
    @State private var passwordDraft = ""
    @State private var macDraft = ""
    @State private var feedback: String?
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            Form {
                Section("保护板监测开关") {
                    Toggle("启用独立保护板蓝牙", isOn: $enabled)
                        .onChange(of: enabled) { on in
                            UserDefaults.standard.set(on, forKey: "antBMSEnabled")
                            BMSUIManager.shared.enabledSwitch.isOn = on
                            if on {
                                ANTBMSClient.shared.start()
                            } else {
                                ANTBMSClient.shared.stop()
                                BMSLiveStore.shared.clear()
                            }
                            onChanged()
                        }
                }

                Section("当前绑定设备") {
                    HStack {
                        Text("设备名称")
                        Spacer()
                        Text(selectedID == nil ? "未选择" : selectedName)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描并更换保护板", systemImage: "dot.radiowaves.left.and.right")
                    }

                    if selectedID != nil {
                        Picker("保护板型号", selection: $selectedFamily) {
                            ForEach(BMSFamily.allCases, id: \.rawValue) { fam in
                                Text(fam.title).tag(fam)
                            }
                        }
                        .onChange(of: selectedFamily) { fam in
                            ANTBMSClient.shared.setFamily(fam)
                            onChanged()
                        }

                        Text(selectedFamily.supportDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button("忘记当前保护板", role: .destructive) {
                            ANTBMSClient.shared.forget()
                            selectedID = nil
                            selectedName = "未选择"
                            feedback = "已清除保护板绑定"
                            onChanged()
                        }
                    }
                }

                if selectedID != nil && (selectedFamily == .jbd || selectedFamily == .lanbao) {
                    Section("认证与 MAC（可选）") {
                        TextField(selectedFamily == .jbd ? "JBD 登录密码（6位字符）" : "蓝宝匹配码（6位数字/12位Hex）", text: $passwordDraft)
                            .autocorrectionDisabled()
                        TextField("真实 MAC（如 AA:BB:CC:DD:EE:FF）", text: $macDraft)
                            .autocorrectionDisabled()
                        Button("保存认证信息") {
                            do {
                                try ANTBMSClient.shared.saveAccess(password: passwordDraft, mac: macDraft)
                                feedback = "已保存并按新认证重连"
                                onChanged()
                            } catch {
                                feedback = error.localizedDescription
                            }
                        }
                    }
                }

                if let feedback {
                    Section {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("保护板设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                enabled = UserDefaults.standard.bool(forKey: "antBMSEnabled")
                selectedFamily = ANTBMSClient.shared.selectedFamily
                selectedName = ANTBMSClient.shared.selectedName
                selectedID = ANTBMSClient.shared.selectedID
                if let id = selectedID, let saved = try? BMSAccessStore.load(id) {
                    passwordDraft = saved.password
                    macDraft = saved.mac
                }
            }
            .sheet(isPresented: $showScanner) {
                BMSScannerSheet {
                    selectedFamily = ANTBMSClient.shared.selectedFamily
                    selectedName = ANTBMSClient.shared.selectedName
                    selectedID = ANTBMSClient.shared.selectedID
                    onChanged()
                }
            }
        }
    }
}
