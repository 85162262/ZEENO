import Combine
import SwiftUI
import UIKit

/// 首页的「车辆数据」入口卡。自带 1.5 秒刷新，避免把整个车辆页卷进定时器。
struct VehicleDataEntryCard: View {
    var action: () -> Void

    @State private var snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    init(action: @escaping () -> Void) {
        self.action = action
    }

    private var connected: Bool { snapshot.connectionState == .connected }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Theme.brand.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "speedometer")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("车辆数据")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    Circle()
                        .fill(connected ? Theme.green : Theme.tertiary)
                        .frame(width: 6, height: 6)
                    Text(connected ? "实时" : (snapshot.boundName == nil ? "未绑定" : "未连接"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.separator.opacity(0.45), lineWidth: 0.5)
            )
            .shadow(color: Theme.cardShadow, radius: 10, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
        .onReceive(timer) { _ in
            snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
        }
        .accessibilityLabel("车辆数据，OBD 模块、控制器、保护板")
    }

    private var subtitle: String {
        if connected {
            return "OBD 模块 · 控制器 · 保护板 · 已收 \(snapshot.totalFrames) 帧"
        }
        if snapshot.boundName == nil {
            return "OBD 模块 · 控制器 · 保护板 · 尚未绑定模块"
        }
        return "OBD 模块 · 控制器 · 保护板 · 点开可重新连接"
    }
}

/// 车辆数据：OBD 模块 / 控制器 / 保护板 三页。
///
/// 版面照 ZEEWHO 的「车辆数据」页做：白底、浅灰字段块、三列网格、顶部胶囊分段。
/// 数据全部来自 `ZeehoOBDBleManager` 的 485 透传：
/// - `0x59` 控制器帧 → 控制器页
/// - `0x49` / `0x51` 电池帧 → 保护板页
/// - `0x81` 仪表帧 → 里程、锁状态、表显车速、[20] 原值
/// - `0x41` 续航帧 → 表显续航
struct VehicleDataView: View {
    enum DataTab: String, CaseIterable, Identifiable {
        case obd = "OBD模块"
        case controller = "控制器"
        case bms = "保护板"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss

    @State private var tab: DataTab = .obd
    @State private var snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
    @State private var state = ZeehoOBDBleManager.shared.currentVehicleState()
    @State private var showDataSource = false
    @State private var connectingSince: Date?
    @State private var now = Date()

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    /// 页面底：白（深色为黑）
    private let pageBG = Color(uiColor: .systemBackground)
    /// 字段块：浅灰 #F2F2F7（深色 #1C1C1E）
    private let tileBG = Color(uiColor: .secondarySystemBackground)

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    tabBar
                        .padding(.bottom, 2)
                    switch tab {
                    case .obd:
                        deviceHero
                            .padding(.top, 4)
                        connectionStageCard
                        obdPage
                    case .controller:
                        ControllerTelemetrySectionView()
                    case .bms:
                        BMSTelemetrySectionView()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(pageBG.ignoresSafeArea())
            .navigationTitle("车辆数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showDataSource = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 13, weight: .semibold))
                            Text("数据源")
                                .font(.system(size: 15, weight: .medium))
                        }
                    }
                }
            }
            .sheet(isPresented: $showDataSource) {
                VehicleDataSourceSheet()
            }
        }
        .onReceive(timer) { _ in
            now = Date()
            snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
            state = ZeehoOBDBleManager.shared.currentVehicleState()
        }
        .onChange(of: snapshot.connectionState) { newValue in
            if newValue == .connecting || newValue == .scanning {
                if connectingSince == nil { connectingSince = Date() }
            } else {
                connectingSince = nil
            }
        }
    }

    // MARK: - 顶部分段

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(DataTab.allCases) { item in
                let selected = tab == item
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { tab = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.label : Theme.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(pageBG)
                                    .shadow(color: Color.black.opacity(0.08), radius: 4, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tileBG)
        )
    }

    // MARK: - OBD 模块

    private var obdPage: some View {
        VStack(spacing: 18) {
            section("实时车况", [
                Field(label: "实速(0x59)", value: f1(state.motor?.speedRealKmh), unit: "km/h"),
                Field(label: "行驶档", value: state.motor?.driveGear ?? "--"),
                Field(label: "模式档", value: modeText),
                Field(label: "运行态", value: runStateText),
                Field(label: "控制器温度", value: f1(state.motor?.controllerTempC), unit: "°C"),
                Field(label: "母线功率", value: f0(state.motor?.busPowerW), unit: "W"),
                Field(label: "电机转速", value: state.motor?.rpm.map { "\($0)" } ?? "--", unit: "rpm"),
                Field(label: "转把开度", value: state.motor.map { "\($0.throttlePercent)" } ?? "--", unit: "%"),
                Field(label: "转把电压", value: f1(state.motor?.throttleVoltageV), unit: "V"),
                Field(label: "电机温度", value: f1(state.motor?.motorTempC), unit: "°C"),
                Field(label: "巡航设定", value: cruiseSetText, unit: cruiseUnit),
                Field(label: "能量回收", value: regenStateText),
                Field(label: "自动驻车", value: autoHoldText),
                Field(label: "刹车断电", value: boolStateText(state.motor?.brakeCutoffActive, on: "触发", off: "未触发")),
                Field(label: "陡坡缓降", value: boolStateText(state.motor?.hillDescentSet, on: "开启", off: "关闭"))
            ])
            section("电池组", [
                Field(label: "电池 SOC", value: f1(bms?.soc), unit: "%"),
                Field(label: "总压", value: f1(bms?.totalVoltage), unit: "V"),
                Field(label: "电流", value: currentText, tint: currentTint),
                Field(label: "电池温度", value: f1(bms?.batteryTemp), unit: "°C"),
                Field(label: "电芯高温", value: f1(lithium?.cellTempMaxC), unit: "°C", tint: tempTint(lithium?.cellTempMaxC)),
                Field(label: "电芯低温", value: f1(lithium?.cellTempMinC), unit: "°C"),
                Field(label: "计量器温", value: f1(bms?.meterTempC), unit: "°C"),
                Field(label: "充电状态", value: chargingText),
                Field(label: "可用 SOC", value: availableSocText, unit: "%", tint: availableSocTint),
                Field(label: "SoE", value: f1(bms?.soeWh), unit: "Wh"),
                Field(label: "循环次数", value: lithium?.cycles.map { "\($0)" } ?? "--", unit: "次"),
                Field(label: "允许充电", value: boolStateText(lithium?.allowCharge, on: "允许", off: "禁止")),
                Field(label: "电池禁用", value: boolStateText(lithium?.batteryInhibit, on: "禁用", off: "正常"))
            ])
            section("电芯单体电压", cellVoltageFields)
            section("三相电与驾驶辅助", [
                Field(label: "U相电压", value: f1(state.motor?.phaseVoltageU), unit: "V"),
                Field(label: "V相电压", value: f1(state.motor?.phaseVoltageV), unit: "V"),
                Field(label: "W相电压", value: f1(state.motor?.phaseVoltageW), unit: "V"),
                Field(label: "U相电流", value: f1(state.motor?.phaseCurrentU), unit: "A"),
                Field(label: "V相电流", value: f1(state.motor?.phaseCurrentV), unit: "A"),
                Field(label: "W相电流", value: f1(state.motor?.phaseCurrentW), unit: "A"),
                Field(label: "坐垫感应", value: boolStateText(state.dash?.seatSensorOccupied, on: "有人", off: "无人")),
                Field(label: "倒车/推车", value: reverseEasyGoText),
                Field(label: "保养剩余", value: state.tboxConfig?.maintenanceDays.map { "\($0)" } ?? "--", unit: "天"),
                Field(label: "后雷达模式", value: radarModeText),
                Field(label: "后雷达状态", value: radarStatusText),
                Field(label: "BSD 状态", value: radarFuncText(state.rearRadar?.bsdStatus)),
                Field(label: "RCW 状态", value: radarFuncText(state.rearRadar?.rcwStatus))
            ])
            section("里程与状态", [
                Field(label: "续航里程", value: rangeText, unit: "km"),
                Field(label: "总里程", value: f1(state.dash?.totalDistanceKm), unit: "km"),
                Field(label: "表显车速", value: f1(state.dash?.dashSpeedKmh), unit: "km/h"),
                Field(label: "表显保持", value: (state.dash?.speedHold ?? false) ? "保持上一帧" : "实时",
                      tint: (state.dash?.speedHold ?? false) ? Theme.orange : Theme.label),
                Field(label: "小计(原值)", value: state.dash.map { "\($0.tripRaw)" } ?? "--"),
                Field(label: "龙头锁", value: lockText(state.dash?.steeringLock)),
                Field(label: "整车锁", value: lockText(state.dash?.vehicleLock)),
                Field(label: "坐垫锁", value: lockText(state.dash?.seatLock)),
                Field(label: "巡航状态", value: (state.motor?.isCruise ?? false) ? "开启" : "关闭")
            ])
            section("故障与原始", [
                Field(label: "故障码", value: dtcText),
                Field(label: "[20]原值", value: state.dash.map { "\($0.rawByte20)" } ?? "--"),
                Field(label: "[28]原值", value: motorByte28Text),
                Field(label: "总帧数", value: "\(snapshot.totalFrames)"),
                Field(label: "校验失败", value: "\(snapshot.sumFailures)"),
                Field(label: "末帧地址", value: snapshot.lastAddr.map { String(format: "0x%02X", $0) } ?? "--"),
                Field(label: "故障等级", value: "\(state.motor?.sysFaultLevel ?? 0)")
            ])
            if let error = snapshot.lastError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - 设备头图 / 只读通道

    private var stage: Int {
        switch snapshot.connectionState {
        case .unbound, .disconnected:
            return 0
        case .scanning, .connecting:
            return 1
        case .connected:
            return dataFrameSeen ? 3 : 2
        }
    }

    private var dataFrameSeen: Bool {
        switch tab {
        case .obd:
            return snapshot.totalFrames > 0
        case .controller:
            return state.lastMotorAt > 0
        case .bms:
            return state.lastBms49At > 0 || state.lastBms51At > 0
        }
    }

    private var deviceTitle: String {
        if let name = snapshot.boundName, !name.isEmpty { return name }
        switch snapshot.connectionState {
        case .unbound: return "未绑定 OBD"
        case .disconnected: return "OBD 已断开"
        default: return "XLCX485 透传模块"
        }
    }

    private var channelNoun: String {
        switch tab {
        case .obd: return "整车透传"
        case .controller: return "电控遥测"
        case .bms: return "电池监测"
        }
    }

    private var channelDetail: String {
        switch stage {
        case 0:
            return "\(channelNoun) · 等待连接"
        case 1:
            switch tab {
            case .obd: return "整车透传 · 正在建立只读通道"
            case .controller: return "电控遥测 · 正在建立只读电控通道"
            case .bms: return "电池监测 · 正在建立只读保护板通道"
            }
        case 2:
            return "\(channelNoun) · 正在校验数据"
        default:
            return "\(channelNoun) · 只读通道已建立"
        }
    }

    private var slowWarning: Bool {
        guard stage == 1, let connectingSince else { return false }
        return now.timeIntervalSince(connectingSince) >= 8
    }

    private var deviceHero: some View {
        VStack(spacing: 12) {
            VStack(spacing: 5) {
                Text(deviceTitle)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(channelDetail)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(stage == 3 ? Theme.green : Theme.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 6)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(colors: [Theme.green.opacity(0.10), Theme.green.opacity(0.02)],
                                       center: .center, startRadius: 8, endRadius: 128)
                    )
                    .frame(width: 236, height: 236)
                Circle()
                    .strokeBorder(Theme.green.opacity(stage == 3 ? 0.55 : 0.30), lineWidth: 1)
                    .frame(width: 226, height: 226)

                deviceGlyph
                    .frame(width: 176, height: 132)

                Circle()
                    .fill(pageBG)
                    .frame(width: 54, height: 54)
                    .overlay(
                        Image(systemName: tab == .bms ? "battery.100.bolt" : tab == .controller ? "cpu" : "car.side.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Theme.label)
                    )
                    .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
                    .offset(x: 82, y: -72)
            }
            .padding(.vertical, 2)

            if stage == 0 {
                Button {
                    if snapshot.connectionState == .unbound {
                        ZeehoOBDBleManager.shared.startScan(showAll: false)
                    } else {
                        ZeehoOBDBleManager.shared.reconnectBound()
                    }
                } label: {
                    Text(snapshot.connectionState == .unbound ? "扫描并连接 OBD 模块" : "重新连接 OBD 模块")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 360)
                        .frame(height: 50)
                        .background(Theme.brand, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }

            if stage == 3 {
                HStack(spacing: 0) {
                    summary("车速", f1(state.motor?.speedRealKmh))
                    summary("电量", bms?.soc.map { String(format: "%.0f%%", $0) } ?? "--")
                    summary("档位", state.motor?.driveGear ?? "--")
                    summary("续航", rangeValue.map { String(format: "%.0f km", $0) } ?? "--")
                }
                .padding(.vertical, 10)
                .background(tileBG, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var deviceGlyph: some View {
        switch tab {
        case .obd:
            OBDDongleGlyph()
        case .controller:
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x3C4450), Color(hex: 0x1B2028)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 132, height: 104)
                .overlay(
                    VStack(spacing: 6) {
                        Image(systemName: "cpu")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x8BE28B))
                        Text("VCU")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
        case .bms:
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x3C4450), Color(hex: 0x1B2028)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 150, height: 92)
                .overlay(
                    VStack(spacing: 5) {
                        Image(systemName: "battery.100.bolt")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x8BE28B))
                        Text("BMS · 只读")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
        }
    }

    @ViewBuilder
    private var connectionStageCard: some View {
        if stage == 1 || stage == 2 {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("正在连接 \(deviceTitle)")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(stage) / 3")
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.green)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.separator.opacity(0.35))
                        Capsule()
                            .fill(Theme.green)
                            .frame(width: max(6, proxy.size.width * CGFloat(stage) / 3))
                    }
                }
                .frame(height: 6)

                HStack(spacing: 0) {
                    stageLabel("蓝牙链路", active: true)
                    stageLabel("发现服务", active: stage >= 2)
                    stageLabel("校验数据", active: stage >= 2)
                }

                if slowWarning {
                    Text("设备响应较慢，正在继续等待（若旧版 App 或其他手机正连着模块，请先断开）")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: 0xC77700))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    ZeehoOBDBleManager.shared.disconnectKeepingBinding()
                    connectingSince = nil
                    DiagnosticsLog.shared.append("obd", "用户取消连接 \(deviceTitle)", tone: 2)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                        Text("取消连接")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color(hex: 0xC0392B), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                NavigationLink {
                    DiagnosticsLogListView()
                } label: {
                    Text("连接日志")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: Theme.cardShadow, radius: 8, y: 2)
        }
    }

    private func stageLabel(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Theme.green : Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var deviceCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(uiColor: .darkGray))
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(snapshot.boundName ?? "XLCX485 透传模块")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Text(deviceSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button {
                    switch snapshot.connectionState {
                    case .connected: ZeehoOBDBleManager.shared.disconnectKeepingBinding()
                    case .unbound: ZeehoOBDBleManager.shared.startScan(showAll: false)
                    default: ZeehoOBDBleManager.shared.reconnectBound()
                    }
                } label: {
                    Text(deviceActionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(snapshot.connectionState == .connected ? Color(hex: 0xC0392B) : Theme.brand)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)

            Divider().overlay(Theme.separator.opacity(0.5))

            HStack(spacing: 0) {
                summary("车速", f1(state.motor?.speedRealKmh))
                summary("电量", bms?.soc.map { String(format: "%.0f%%", $0) } ?? "--")
                summary("档位", state.motor?.driveGear ?? "--")
                summary("续航", rangeValue.map { String(format: "%.0f km", $0) } ?? "--")
            }
            .padding(.vertical, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5)
        )
        .shadow(color: Theme.cardShadow, radius: 8, y: 2)
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Theme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 控制器

    private var controllerPage: some View {
        VStack(spacing: 18) {
            freshnessNote("控制器帧 0x59 · \(frameAgeText(state.lastMotorAt))",
                          online: state.isMotorOnline(at: Date().timeIntervalSince1970))
            section("母线", [
                Field(label: "母线电压", value: f1(state.motor?.busVoltage), unit: "V"),
                Field(label: "母线电流", value: f1(state.motor?.busCurrent), unit: "A"),
                Field(label: "母线功率", value: f0(state.motor?.busPowerW), unit: "W",
                      tint: (state.motor?.busPowerW ?? 0) < -1 ? Theme.green : Theme.label)
            ])
            section("温度与转速", [
                Field(label: "控制器温度", value: f1(state.motor?.controllerTempC), unit: "°C",
                      tint: tempTint(state.motor?.controllerTempC)),
                Field(label: "电机温度", value: f1(state.motor?.motorTempC), unit: "°C",
                      tint: tempTint(state.motor?.motorTempC)),
                Field(label: "电机转速", value: state.motor?.rpm.map { "\($0)" } ?? "--", unit: "rpm"),
                Field(label: "转把开度", value: state.motor.map { "\($0.throttlePercent)" } ?? "--", unit: "%"),
                Field(label: "估算扭矩", value: f1(state.motor?.torqueNm), unit: "N·m")
            ])
            section("挡位与开关", [
                Field(label: "行驶档", value: state.motor?.driveGear ?? "--"),
                Field(label: "模式档", value: modeText),
                Field(label: "运行态", value: runStateText),
                Field(label: "脚撑", value: (state.motor?.sideStandDown ?? false) ? "放下" : "收起"),
                Field(label: "巡航", value: (state.motor?.isCruise ?? false) ? "开启" : "关闭"),
                Field(label: "ETCS", value: (state.motor?.etcsActive ?? false) ? "介入" : "待机"),
                Field(label: "DAC", value: state.motor.map { $0.dacActive == 0 ? "关闭" : "开启(\($0.dacActive))" } ?? "--"),
                Field(label: "EasyGo", value: (state.motor?.easyGo ?? false) ? "开启" : "关闭"),
                Field(label: "解限速", value: (state.motor?.unlockSpdLim ?? false) ? "已解" : "未解")
            ])
            section("限速与版本", [
                Field(label: "限速反馈", value: state.motor?.speedLimitFeedbackKmh.map { "\($0)" } ?? "--", unit: "km/h"),
                Field(label: "巡航设定", value: cruiseSetText, unit: cruiseUnit),
                Field(label: "矩阵版本", value: state.motor.map { "\($0.matrixVers)" } ?? "--"),
                Field(label: "驾驶模式码", value: state.motor.map { "\($0.drivingMode3)" } ?? "--"),
                Field(label: "故障等级", value: "\(state.motor?.sysFaultLevel ?? 0)",
                      tint: (state.motor?.sysFaultLevel ?? 0) > 0 ? Theme.red : Theme.label)
            ])
            section("故障码", [
                Field(label: "DTC", value: dtcText,
                      tint: (state.motor?.hasFault ?? false) ? Theme.red : Theme.label),
                Field(label: "原始位", value: state.motor?.hasFault == true ? "0x59[60..63]" : "--")
            ])
        }
    }

    // MARK: - 保护板

    private var bmsPage: some View {
        VStack(spacing: 18) {
            freshnessNote("电池帧 0x49 / 0x51 · \(frameAgeText(state.lastBmsAt))",
                          online: state.isBatteryOnline(at: Date().timeIntervalSince1970))
            section("电池包", [
                Field(label: "SOC", value: f1(bms?.soc), unit: "%"),
                Field(label: "可用 SOC", value: availableSocText, unit: "%", tint: availableSocTint),
                Field(label: "总压", value: f1(bms?.totalVoltage), unit: "V"),
                Field(label: "电流", value: currentText, tint: currentTint),
                Field(label: "功率", value: f0(bms?.powerWh), unit: "W"),
                Field(label: "SoE", value: f1(bms?.soeWh), unit: "Wh"),
                Field(label: "电池温度", value: f1(bms?.batteryTemp), unit: "°C", tint: tempTint(bms?.batteryTemp)),
                Field(label: "充电状态", value: chargingText),
                Field(label: "来源帧", value: bms.map { String(format: "0x%02X", $0.sourceAddr) } ?? "--")
            ])
            section("电芯与健康", [
                Field(label: "SOH", value: lithium?.sohPercent.map { "\($0)" } ?? "--", unit: "%"),
                Field(label: "循环次数", value: lithium?.cycles.map { "\($0)" } ?? "--"),
                Field(label: "电芯温度高", value: f1(lithium?.cellTempMaxC), unit: "°C",
                      tint: tempTint(lithium?.cellTempMaxC)),
                Field(label: "电芯温度低", value: f1(lithium?.cellTempMinC), unit: "°C"),
                Field(label: "充电允许", value: (lithium?.allowCharge ?? false) ? "允许" : "禁止"),
                Field(label: "放电禁令", value: (lithium?.batteryInhibit ?? false) ? "禁止" : "正常"),
                Field(label: "充电状态码", value: lithium.map { "\($0.chargeState)" } ?? "--"),
                Field(label: "平台代码", value: bms.map { "\($0.platformFb)" } ?? "--"),
                Field(label: "容量代码", value: bms.map { "\($0.capacityFb)" } ?? "--")
            ])
            section("厂家与诊断", [
                Field(label: "厂家代码", value: bms.map { "\($0.mfrCode)" } ?? "--"),
                Field(label: "EBA", value: bms.map { "\($0.eba)" } ?? "--"),
                Field(label: "EAE", value: bms.map { "\($0.eae)" } ?? "--"),
                Field(label: "SK 状态", value: bms.map { "\($0.skSts)" } ?? "--"),
                Field(label: "BMS 故障", value: lithium?.dtcHex ?? "--")
            ])
            if bms == nil && lithium == nil {
                Text("还没有收到 0x49 / 0x51 帧。保护板走 485 透传，先在「投屏 CarPlay」页绑定 OBD 模块并连上。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - 组件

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
                ForEach(items) { item in tile(item) }
            }
        }
    }

    private func tile(_ item: Field) -> some View {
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
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tileBG)
        )
    }

    private func freshnessNote(_ text: String, online: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(online ? Theme.green : Theme.tertiary)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
        }
    }

    // MARK: - 取值与文案

    private var bms: ZeehoBmsState? { state.bms }
    private var lithium: ZeehoLithiumBmsState? { state.lithiumBms }

    /// 0x59[28] 是控制器的「巡航设定速度」（1 km/h），不是当前目标速度。
    /// 未激活巡航时它也常驻上报默认/记忆值（出厂与常见设定都是 10），
    /// 只有 0xFF 才表示无效 —— 所以停车时读到 10 是正常的，不该显示成车速。
    private var cruiseSetText: String {
        guard (state.motor?.isCruise ?? false),
              let value = state.motor?.cruiseTargetSpeedKmh else { return "--" }
        return "\(Int(value))"
    }

    private var cruiseUnit: String? {
        (state.motor?.isCruise ?? false) ? "km/h" : nil
    }

    private var motorByte28Text: String {
        guard let value = state.motor?.cruiseTargetSpeedKmh else { return "0xFF" }
        return "\(Int(value))"
    }

    private var modeText: String {
        guard let mode = state.motor?.driveMode else { return "--" }
        return mode.description
    }

    private var runStateText: String {
        if state.motor?.sideStandDown == true { return "脚撑放下" }
        switch state.motor?.runState {
        case 2: return "驻车"
        case 3: return "可行"
        case 5: return "就绪"
        default: return "待机"
        }
    }

    private var chargingText: String {
        guard let bms else { return "--" }
        if bms.isCharging { return "充电中" }
        if let current = bms.current, current < -0.2 { return "回充" }
        return "未充电"
    }

    /// 电流按 ZEEWHO 的写法：正值「放电 4.0 A」、负值「回充 4.0 A」。
    private var currentText: String {
        guard let current = bms?.current else { return "--" }
        let prefix = current < -0.2 ? "回充" : "放电"
        return String(format: "%@ %.1f A", prefix, abs(current))
    }

    private var currentTint: Color {
        guard let current = bms?.current else { return Theme.label }
        return current < -0.2 ? Theme.green : Theme.label
    }

    /// 0x49[6] 是可用 SOC，量纲 0.5%/LSB。解码层已按 100% 封顶，这里照解码值显示。
    private var availableSocText: String {
        guard let bms, let soc = bms.availableSoc else { return "--" }
        return String(format: "%.1f", soc)
    }

    private var availableSocTint: Color {
        Theme.label
    }

    private var rangeValue: Double? {
        state.toTelemetry().effectiveRange()?.km
    }

    private var rangeText: String {
        guard let value = rangeValue else { return "--" }
        return String(format: "%.1f", value)
    }

    private var dtcText: String {
        guard let hex = state.motor?.dtcHex, !hex.isEmpty else { return "--" }
        return hex
    }

    private func lockText(_ locked: Bool?) -> String {
        guard let locked else { return "--" }
        return locked ? "已上锁" : "已解锁"
    }

    private func boolStateText(_ value: Bool?, on: String, off: String) -> String {
        guard let value else { return "--" }
        return value ? on : off
    }

    private var regenStateText: String {
        guard let regen = state.motor?.regenState else { return "--" }
        switch regen {
        case 0: return "关闭"
        case 1: return "弱/低"
        case 2: return "强/高"
        default: return "保留(\(regen))"
        }
    }

    private var autoHoldText: String {
        guard let hold = state.motor?.autoHoldState else { return "--" }
        switch hold {
        case 0: return "关闭"
        case 1: return "开启"
        default: return "保留(\(hold))"
        }
    }

    private var reverseEasyGoText: String {
        guard let motor = state.motor else { return "--" }
        if motor.reverseCar { return "倒车中" }
        if motor.easyGo { return "推车辅助" }
        return "正常"
    }

    private var radarModeText: String {
        guard let r = state.rearRadar else { return "--" }
        switch r.mode {
        case 0: return "关闭"
        case 1: return "工作"
        case 2: return "测试"
        default: return "异常(\(r.mode))"
        }
    }

    private var radarStatusText: String {
        guard let r = state.rearRadar else { return "--" }
        switch r.status {
        case 0: return "正常"
        case 1: return "待机"
        case 2: return "故障"
        default: return "未知(\(r.status))"
        }
    }

    private func radarFuncText(_ code: UInt8?) -> String {
        guard let code else { return "--" }
        switch code {
        case 0: return "关闭"
        case 1: return "开启"
        case 2: return "报警"
        default: return "无效(\(code))"
        }
    }

    private var cellVoltageFields: [Field] {
        let maxMv = state.dash?.maxCellVoltageMv
        let minMv = state.dash?.minCellVoltageMv
        let deltaMv: Int? = {
            guard let maxMv, let minMv else { return nil }
            return max(0, maxMv - minMv)
        }()
        let maxLabel = state.dash?.maxCellIndex.map { "最高(#\($0))" } ?? "最高单体"
        let minLabel = state.dash?.minCellIndex.map { "最低(#\($0))" } ?? "最低单体"
        var fields: [Field] = [
            Field(label: maxLabel, value: maxMv.map { "\($0)" } ?? "--", unit: "mV"),
            Field(label: minLabel, value: minMv.map { "\($0)" } ?? "--", unit: "mV"),
            Field(label: "单体压差", value: deltaMv.map { "\($0)" } ?? "--", unit: "mV",
                  tint: (deltaMv ?? 0) >= 80 ? Theme.orange : Theme.label)
        ]
        let cells = state.dash?.cellVoltagesMv ?? []
        for idx in 0..<13 {
            let mv = idx < cells.count && cells[idx] > 0 ? "\(cells[idx])" : "--"
            fields.append(Field(label: "单体 #\(idx + 1)", value: mv, unit: "mV"))
        }
        return fields
    }

    private var deviceSubtitle: String {
        let link: String
        switch snapshot.connectionState {
        case .connected: link = "整车透传 · 实时通讯"
        case .scanning: link = "正在扫描附近的 OBD 模块"
        case .connecting: link = "正在建立链路"
        case .disconnected: link = "已断开，点右侧重新连接"
        case .unbound: link = "还没绑定，点右侧扫描"
        }
        return "\(link) · \(frameAgeText(state.lastMotorAt))"
    }

    private var deviceActionTitle: String {
        switch snapshot.connectionState {
        case .connected: "断开连接"
        case .unbound: "扫描连接"
        default: "重新连接"
        }
    }

    private func frameAgeText(_ timestamp: TimeInterval) -> String {
        guard timestamp > 0 else { return "暂无数据" }
        let age = Date().timeIntervalSince1970 - timestamp
        if age < 2 { return "刚刚" }
        if age < 60 { return "\(Int(age)) 秒前" }
        if age < 3600 { return "\(Int(age / 60)) 分钟前" }
        return "已离线"
    }

    private func tempTint(_ value: Double?) -> Color {
        guard let value else { return Theme.label }
        if value >= 80 { return Theme.red }
        if value >= 65 { return Theme.orange }
        return Theme.label
    }

    private func f0(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return String(format: "%.0f", value)
    }

    private func f1(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return String(format: "%.1f", value)
    }
}

// MARK: - OBD 模块插画（纯 SwiftUI，无外部资源）

struct OBDDongleGlyph: View {
    private let gold = Color(hex: 0xD8A94A)
    private let shellTop = Color(hex: 0x4A5058)
    private let shellBottom = Color(hex: 0x1E2228)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [shellTop, shellBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 146, height: 92)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.22), lineWidth: 1)
                        .padding(10)
                )
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(hex: 0x38E06A))
                            .frame(width: 7, height: 7)
                            .shadow(color: Color(hex: 0x38E06A).opacity(0.8), radius: 4)
                        Text("OBD II")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .padding(.trailing, 14)
                    .padding(.top, 12)
                }
                .shadow(color: .black.opacity(0.22), radius: 12, y: 6)

            HStack(spacing: 3) {
                VStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 2) {
                            ForEach(0..<8, id: \.self) { _ in
                                Capsule()
                                    .fill(gold)
                                    .frame(width: 2.4, height: 8)
                            }
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(hex: 0x14171C))
                )
                .offset(x: -80, y: 0)
                Spacer(minLength: 0)
            }
            .frame(width: 146)
        }
        .rotationEffect(.degrees(-8))
    }
}

// MARK: - 数据源面板

struct VehicleDataSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
    @ObservedObject private var extController = ExternalControllerManager.shared
    @ObservedObject private var bmsLive = BMSLiveStore.shared
    @State private var bmsPresentation = ANTBMSClient.shared.presentation
    @State private var bmsName = ANTBMSClient.shared.selectedName
    @State private var bmsFamily = ANTBMSClient.shared.selectedFamily
    @State private var note: String?

    private let timer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    sourceRow(icon: "antenna.radiowaves.left.and.right",
                              title: "OBD 蓝牙",
                              detail: snapshot.boundName ?? "XLCX485 透传模块",
                              status: snapshot.connectionState.title,
                              active: snapshot.connectionState == .connected,
                              tone: Theme.brand)
                    sourceRow(icon: "cpu",
                              title: "控制器蓝牙",
                              detail: extController.config.isDeviceConfigured
                                  ? "\(extController.config.kind.displayName) · \(extController.config.deviceNameHint)"
                                  : "\(extController.config.kind.displayName) · 未绑定设备",
                              status: extController.state.statusText,
                              active: extController.state.isConnected,
                              tone: Theme.indigo)
                    sourceRow(icon: "battery.100.bolt",
                              title: "保护板蓝牙",
                              detail: ANTBMSClient.shared.selectedID != nil
                                  ? "\(bmsFamily.title) · \(bmsName)"
                                  : "独立 BMS 蓝牙 · 未选择设备",
                              status: bmsPresentation.title,
                              active: ANTBMSClient.shared.phase == .receiving || (bmsLive.fresh && bmsLive.latest != nil),
                              tone: Theme.green)
                } header: {
                    Text("当前数据源（三条独立蓝牙通道）")
                } footer: {
                    Text("OBD 模块、外接控制器、电池保护板各自使用独立 CoreBluetooth 链路并行工作，互不抢占。")
                }

                Section {
                    Button {
                        ZeehoOBDBleManager.shared.startScan(showAll: false)
                        note = "已开始扫描附近的 OBD 模块"
                    } label: {
                        Label("重新扫描 OBD 模块", systemImage: "arrow.clockwise")
                            .font(.system(size: 15, weight: .medium))
                    }
                    Button {
                        ZeehoOBDBleManager.shared.reconnectBound()
                        if extController.config.isDeviceConfigured {
                            extController.connect()
                        }
                        if UserDefaults.standard.bool(forKey: "antBMSEnabled") && ANTBMSClient.shared.selectedID != nil {
                            ANTBMSClient.shared.retry()
                        }
                        note = "已触发已绑定蓝牙通道重连"
                    } label: {
                        Label("重连全部已绑定设备", systemImage: "link")
                            .font(.system(size: 15, weight: .medium))
                    }
                    Button(role: .destructive) {
                        ZeehoOBDBleManager.shared.disconnectKeepingBinding()
                        extController.disconnect()
                        ANTBMSClient.shared.cancelConnection()
                        note = "已断开当前所有蓝牙链路，绑定关系保留"
                    } label: {
                        Label("断开当前全部链路", systemImage: "bolt.slash")
                            .font(.system(size: 15, weight: .medium))
                    }
                } header: {
                    Text("操作")
                } footer: {
                    if let note {
                        Text(note)
                    } else {
                        Text("断开不会清除绑定；请在对应标签页中分别扫描或配置控制器与保护板。")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("数据源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onReceive(timer) { _ in
                snapshot = ZeehoOBDBleManager.shared.currentSnapshot()
                bmsPresentation = ANTBMSClient.shared.presentation
                bmsName = ANTBMSClient.shared.selectedName
                bmsFamily = ANTBMSClient.shared.selectedFamily
            }
        }
    }

    private func sourceRow(icon: String, title: String, detail: String,
                           status: String, active: Bool, tone: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: 34, height: 34)
                .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Circle()
                    .fill(active ? Theme.green : Theme.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                Text(status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? Theme.green : Theme.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
