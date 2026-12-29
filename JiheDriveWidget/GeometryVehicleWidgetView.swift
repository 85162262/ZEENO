import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// 几何面板同款小组件配色（浅色/深色由「系统展示」里的主题决定）。
private struct GeometryWidgetPalette {
    let bg: Color
    let text: Color
    let muted: Color
    let line: Color
    let accent: Color
    let softBg: Color
    let chipBg: Color

    init(dark: Bool) {
        if dark {
            bg = Color(hex: 0x101318)
            text = Color(hex: 0xF5F6F8)
            muted = Color(hex: 0x9AA0A6)
            line = Color(hex: 0x262C36)
            accent = Color(hex: 0x7FB0FF)
            softBg = Color(hex: 0x30363B)
            chipBg = Color(hex: 0x1B2028)
        } else {
            bg = Color(hex: 0xF7F9FD)
            text = Color(hex: 0x131720)
            muted = Color(hex: 0x5F6B7A)
            line = Color(hex: 0xE2E8F2)
            accent = Color(hex: 0x2F6FE0)
            softBg = Color(hex: 0xEDF0F3)
            chipBg = Color(hex: 0xFFFFFF)
        }
    }
}

/// 对应几何面板 `ZeehoVehicleWidgetView`：小号 2×2 / 中号 4×2 / 大号 4×4，
/// 支持自定义统计项、显示车名/更新时间、深浅色主题、小组件内车控与刷新。
struct GeometryVehicleWidgetView: View {
    var entry: WidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var prefs: WidgetPreferences { entry.prefs }
    private var snap: WidgetSnap { entry.snap }
    private var palette: GeometryWidgetPalette {
        GeometryWidgetPalette(dark: prefs.isDark(system: colorScheme == .dark))
    }

    private func contentPad(_ value: CGFloat) -> CGFloat {
        if #available(iOS 17.0, *) { return 0 }
        return value
    }

    var body: some View {
        Group {
            if !WidgetSnapshot.hasVehicleData(snap) {
                unavailable
            } else {
                switch family {
                case .systemMedium: medium
                case .systemLarge: large
                default: small
                }
            }
        }
        .widgetContainerBackgroundCompat { palette.bg }
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("极核", systemImage: "car.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.muted)
            Text("车况暂无数据")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(palette.text)
            Text(family == .systemSmall ? "打开 ZEENO 同步车况" : "打开 ZEENO 进入主页即可同步当前车辆；系统决定刷新时间。")
                .font(.system(size: 11))
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(contentPad(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 小号 2×2

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if prefs.showName {
                    Text(snap.name.isEmpty ? "极核" : snap.name)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if prefs.showTime {
                    Text(updatedText)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
            }
            .frame(height: 14)

            Spacer(minLength: 4)

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(snap.soc)")
                    .font(.system(size: 34, weight: .medium, design: .rounded))
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("%")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.muted)
                    .padding(.leading, 2)
                    .padding(.bottom, 3)
                if snap.voltage > 1 {
                    Text(String(format: "%.1fV", snap.voltage))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .padding(.leading, 3)
                        .padding(.bottom, 4)
                        .lineLimit(1)
                }
            }

            progressBar(height: 6)
                .padding(.top, 3)

            Spacer(minLength: 4)

            Text(chargeLine)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(snap.charging ? palette.accent : palette.muted)
                .lineLimit(1)
                .frame(height: 16)

            HStack(spacing: 4) {
                pill(lockText)
                if let seat = seatText { pill(seat) }
                Spacer(minLength: 0)
            }
            .frame(height: 22)
            .padding(.top, 3)
        }
        .padding(contentPad(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 中号 4×2

    private var medium: some View {
        let fields = prefs.resolvedStats(size: .medium, charging: snap.charging)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if prefs.showName {
                    Text(snap.name.isEmpty ? "极核" : snap.name)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .layoutPriority(2)
                }
                pill(lockText, fontSize: 9)
                if let seat = seatText { pill(seat, fontSize: 9) }
                Spacer(minLength: 2)
                if prefs.showTime {
                    Text(updatedText)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                refreshButton(width: 36, fontSize: 8)
            }
            .frame(height: 18)

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(snap.soc)")
                            .font(.system(size: 30, weight: .medium, design: .rounded))
                            .foregroundStyle(palette.text)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("%")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.muted)
                            .padding(.leading, 2)
                            .padding(.bottom, 3)
                    }
                    Text(chargeLine + (snap.voltage > 1 ? " · \(String(format: "%.1fV", snap.voltage))" : ""))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(snap.charging ? palette.accent : palette.muted)
                        .lineLimit(1)
                    progressBar(height: 6)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                if !prefs.statsHidden {
                    VStack(spacing: 4) {
                        Spacer(minLength: 0)
                        if fields.count > 0 {
                            statCell(fields[0], valueSize: 13, labelSize: 9, alignLeading: false)
                        }
                        if fields.count > 1 {
                            statCell(fields[1], valueSize: 13, labelSize: 9, alignLeading: false)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                vehicleArt
                    .frame(width: 104, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 2)

            controlRow(height: 36, fontSize: 10)
                .padding(.top, 4)
        }
        .padding(contentPad(12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 大号 4×4

    private var large: some View {
        let fields = prefs.resolvedStats(size: .large, charging: snap.charging)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if prefs.showName {
                    Text(snap.name.isEmpty ? "极核" : snap.name)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if prefs.showTime {
                    Text(updatedText)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                refreshButton(width: 36, fontSize: 8)
            }
            .frame(height: 18)

            HStack(spacing: 4) {
                pill(lockText, fontSize: 10)
                if let seat = seatText { pill(seat, fontSize: 10) }
                Spacer(minLength: 0)
                Circle()
                    .fill(snap.online ? Color(hex: 0x6FBF9A) : palette.muted.opacity(0.4))
                    .frame(width: 5, height: 5)
                    .padding(.trailing, 3)
                Text(snap.online ? "在线" : "离线")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.muted)
            }
            .frame(height: 18)
            .padding(.top, 2)

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("\(snap.soc)")
                            .font(.system(size: 40, weight: .medium, design: .rounded))
                            .foregroundStyle(palette.text)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text("%")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.muted)
                            .padding(.leading, 2)
                            .padding(.bottom, 4)
                    }
                    Text(chargeLine)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(snap.charging ? palette.accent : palette.muted)
                        .lineLimit(1)
                    progressBar(height: 4)
                        .padding(.top, 3)
                    if snap.voltage > 1 {
                        Text(String(format: "%.1f V", snap.voltage))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.muted)
                            .padding(.top, 3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                vehicleArt
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minHeight: 88, maxHeight: .infinity)
            .padding(.top, 2)

            if !prefs.statsHidden {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<3, id: \.self) { column in
                        VStack(alignment: .leading, spacing: 4) {
                            let top = column
                            let bottom = column + 3
                            if top < fields.count {
                                statCell(fields[top], valueSize: 13, labelSize: 9, alignLeading: true)
                            }
                            if bottom < fields.count {
                                statCell(fields[bottom], valueSize: 13, labelSize: 9, alignLeading: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, column == 0 ? 0 : 6)
                    }
                }
                .frame(minHeight: 72, alignment: .top)
                .padding(.top, 2)
            }

            controlRow(height: 44, fontSize: 11)
                .padding(.top, 2)
        }
        .padding(contentPad(14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 子元件

    private var chargeLine: String {
        if snap.charging {
            if snap.soc >= 100 { return "已充满" }
            if snap.powerW > 1 { return String(format: "充电中 · %.0fW", snap.powerW) }
            return "充电中"
        }
        return "未充电"
    }

    private var lockText: String {
        snap.locked ? "已锁车" : "已开锁"
    }

    private var seatText: String? {
        guard let open = snap.seatOpen else { return "坐垫未知" }
        return open ? "坐垫已开" : "坐垫已关"
    }

    private var updatedText: String {
        guard snap.updatedAt > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let base = formatter.string(from: Date(timeIntervalSince1970: snap.updatedAt)) + " 更新"
        let stale = Date().timeIntervalSince1970 - snap.updatedAt > 45 * 60
        return stale ? base + "·过期" : base
    }

    private func progressBar(height: CGFloat) -> some View {
        GeometryReader { geo in
            let ratio = min(max(Double(snap.soc), 0), 100) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(palette.line)
                Capsule()
                    .fill(palette.accent)
                    .frame(width: geo.size.width * CGFloat(ratio))
            }
        }
        .frame(height: height)
    }

    private func pill(_ text: String, fontSize: CGFloat = 10) -> some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(palette.text)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(palette.softBg))
    }

    private func statCell(_ field: WidgetStatField, valueSize: CGFloat, labelSize: CGFloat, alignLeading: Bool) -> some View {
        let value = WidgetStatResolver.resolve(field, snap: snap, date: entry.date)
        return VStack(alignment: alignLeading ? .leading : .center, spacing: 0) {
            Text(value.label)
                .font(.system(size: labelSize))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
                .frame(minHeight: 12, alignment: alignLeading ? .leading : .center)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.value)
                    .font(.system(size: valueSize, weight: .medium))
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !value.unit.isEmpty {
                    Text(value.unit)
                        .font(.system(size: labelSize - 1))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignLeading ? .leading : .center)
    }

    @ViewBuilder
    private var vehicleArt: some View {
        if let image = WidgetSnapshot.displayImage(vin: snap.vin.isEmpty ? nil : snap.vin) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
        }
    }

    @ViewBuilder
    private func refreshButton(width: CGFloat, fontSize: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: WidgetRefreshIntent()) {
                Text("刷新")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .frame(width: width, height: 18)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.chipBg))
            }
            .buttonStyle(.plain)
        } else {
            Text("刷新")
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(palette.muted)
                .frame(width: width, height: 18)
        }
    }

    @ViewBuilder
    private func controlRow(height: CGFloat, fontSize: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            HStack(spacing: 4) {
                if snap.locked {
                    controlButton(title: "解锁", symbol: "lock.open.fill",
                                  intent: WidgetUnlockIntent(vin: snap.vin), height: height, fontSize: fontSize)
                } else {
                    controlButton(title: "锁车", symbol: "lock.fill",
                                  intent: WidgetLockIntent(vin: snap.vin), height: height, fontSize: fontSize)
                }
                controlButton(title: "坐垫", symbol: "carseat.right.fill",
                              intent: WidgetCushionIntent(vin: snap.vin), height: height, fontSize: fontSize)
                controlButton(title: "寻车", symbol: "light.beacon.max.fill",
                              intent: WidgetFindIntent(vin: snap.vin), height: height, fontSize: fontSize)
                controlButton(title: "鸣笛", symbol: "speaker.wave.2.fill",
                              intent: WidgetHornIntent(vin: snap.vin), height: height, fontSize: fontSize)
            }
            .frame(height: height)
        }
    }

    @ViewBuilder
    private func controlButton<I: AppIntent>(title: String, symbol: String, intent: I, height: CGFloat, fontSize: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            Button(intent: intent) {
                HStack(spacing: 3) {
                    Image(systemName: symbol)
                        .font(.system(size: fontSize))
                    Text(title)
                        .font(.system(size: fontSize, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: min(14, height / 3), style: .continuous)
                        .fill(palette.softBg)
                )
            }
            .buttonStyle(.plain)
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
