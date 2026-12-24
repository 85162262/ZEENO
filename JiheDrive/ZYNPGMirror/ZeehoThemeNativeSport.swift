import UIKit

// MARK: - 1:1 原版直绘共享工具 + 运动 / 科技 / 赛博系主题（10 套）
// 包含：01-cyber, 02-track, 03-daylight, 04-motosport, 05-hyper,
//       07-blade, 08-kinetik, 10-navhud, 12-apex, 15-gearshift

extension ZeehoUltraRenderer {

    // MARK: - 共享工具（供 Sport / Styled / Artwork 三个文件复用）

    struct NativeThemeData {
        let W: CGFloat
        let H: CGFloat
        let speedReady: Bool
        let powerReady: Bool
        let motorFresh: Bool
        let batteryFresh: Bool
        let dashFresh: Bool
        let regen: Bool
        let speed: Double
        let speedInt: String
        let speedDec: String
        let powerW: Double
        let powerKwStr: String
        let powerWStr: String
        let socVal: Double?
        let socStr: String
        let voltStr: String
        let rangeKm: Double?
        let rangeStr: String
        let tripStr: String
        let odoStr: String
        let gear: String
        let modeText: String
        let frontBar: String
        let rearBar: String
        let frontTemp: String
        let rearTemp: String
        let ctrlTemp: String
        let motorTemp: String
        let batTemp: String
        let clock: String
        let ambientStr: String
    }

    func collectNativeThemeData(rect: CGRect,
                                telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval,
                                displaySpeed: Double,
                                displayPowerKw: Double) -> NativeThemeData {
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let regen = telemetry.isRegen(at: now)
        let spd = speedReady ? max(0, displaySpeed) : 0
        let spdInt = speedReady ? String(format: "%.0f", floor(spd)) : "--"
        let decDigit = Int((spd * 10.0).rounded()) % 10
        let spdDec = speedReady ? ".\(abs(decDigit))" : ".0"
        let pKw = powerReady ? displayPowerKw : 0
        let pW = pKw * 1000.0
        let socVal = batteryFresh ? telemetry.soc : nil
        let effRange = resolveOverlayPillRange(telemetry: telemetry, now: now)
        let tire = AppTireSnapshotStore.shared.snapshot
        let weather = AppWeatherService.shared.snapshot
        return NativeThemeData(
            W: rect.width,
            H: rect.height,
            speedReady: speedReady,
            powerReady: powerReady,
            motorFresh: motorFresh,
            batteryFresh: batteryFresh,
            dashFresh: dashFresh,
            regen: regen,
            speed: spd,
            speedInt: spdInt,
            speedDec: spdDec,
            powerW: pW,
            powerKwStr: powerReady ? String(format: "%.1f", pKw) : "--",
            powerWStr: powerReady ? String(format: "%.0f", abs(pW)) : "--",
            socVal: socVal,
            socStr: socVal.map { String(format: "%.0f%%", min(100, max(0, $0))) } ?? "--%",
            voltStr: (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--V" : "--V",
            rangeKm: effRange?.km,
            rangeStr: effRange.map { String(format: "%.1f km", max(0, $0.km)) } ?? "-- km",
            tripStr: dashFresh ? telemetry.tripKm.map { String(format: "%.1f", $0) } ?? "--" : "--",
            odoStr: dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.0f", $0) } ?? "--" : "--",
            gear: motorFresh ? (telemetry.driveGear ?? "S") : "-",
            modeText: motorFresh ? telemetry.driveMode.description : "待机",
            frontBar: tire.frontBar.map { String(format: "%.1f", $0) } ?? "--",
            rearBar: tire.rearBar.map { String(format: "%.1f", $0) } ?? "--",
            frontTemp: tire.frontTemp.map { String(format: "%.0f℃", $0) } ?? "--",
            rearTemp: tire.rearTemp.map { String(format: "%.0f℃", $0) } ?? "--",
            ctrlTemp: motorFresh ? telemetry.controllerTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--",
            motorTemp: motorFresh ? telemetry.motorTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--",
            batTemp: batteryFresh ? telemetry.batteryTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--",
            clock: Self.formattedClock(),
            ambientStr: weather.updatedAt.isEmpty ? "--℃" : "\(weather.temperature)℃"
        )
    }

    static func ntHex(_ value: String, alpha: CGFloat = 1.0) -> UIColor {
        let cleaned = value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var num: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&num)
        let r = CGFloat((num >> 16) & 0xFF) / 255.0
        let g = CGFloat((num >> 8) & 0xFF) / 255.0
        let b = CGFloat(num & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: alpha)
    }

    static func ntLinear(ctx: CGContext, rect: CGRect, colors: [UIColor],
                         locations: [CGFloat]? = nil,
                         start: CGPoint? = nil, end: CGPoint? = nil) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let cgColors = colors.map { $0.cgColor } as CFArray
        let grad: CGGradient?
        if let locs = locations {
            var mLocs = locs
            grad = CGGradient(colorsSpace: cs, colors: cgColors, locations: &mLocs)
        } else {
            grad = CGGradient(colorsSpace: cs, colors: cgColors, locations: nil)
        }
        guard let g = grad else { return }
        ctx.saveGState()
        ctx.addRect(rect)
        ctx.clip()
        let p0 = start ?? CGPoint(x: rect.minX, y: rect.minY)
        let p1 = end ?? CGPoint(x: rect.minX, y: rect.maxY)
        ctx.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    static func ntRadial(ctx: CGContext, center: CGPoint, radius: CGFloat,
                         colors: [UIColor], locations: [CGFloat]? = nil) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let cgColors = colors.map { $0.cgColor } as CFArray
        let grad: CGGradient?
        if let locs = locations {
            var mLocs = locs
            grad = CGGradient(colorsSpace: cs, colors: cgColors, locations: &mLocs)
        } else {
            grad = CGGradient(colorsSpace: cs, colors: cgColors, locations: nil)
        }
        guard let g = grad else { return }
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
    }

    static func ntText(_ text: String, x: CGFloat, yCenter: CGFloat,
                       font: UIFont, color: UIColor, anchor: Anchor = .left) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sz = (text as NSString).size(withAttributes: attrs)
        let dx: CGFloat = anchor == .center ? -sz.width * 0.5 : (anchor == .right ? -sz.width : 0)
        (text as NSString).draw(at: CGPoint(x: x + dx, y: yCenter - sz.height * 0.5), withAttributes: attrs)
    }

    static func ntSkewText(_ text: String, x: CGFloat, yCenter: CGFloat,
                           font: UIFont, color: UIColor, skew: CGFloat = -0.18,
                           anchor: Anchor = .left) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sz = (text as NSString).size(withAttributes: attrs)
        let dx: CGFloat = anchor == .center ? -sz.width * 0.5 : (anchor == .right ? -sz.width : 0)
        ctx.saveGState()
        ctx.translateBy(x: x + dx + sz.width * 0.5, y: yCenter)
        ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: skew, d: 1, tx: 0, ty: 0))
        (text as NSString).draw(at: CGPoint(x: -sz.width * 0.5, y: -sz.height * 0.5), withAttributes: attrs)
        ctx.restoreGState()
    }

    static func ntArc(ctx: CGContext, center: CGPoint, radius: CGFloat,
                      startDeg: CGFloat, endDeg: CGFloat, lineWidth: CGFloat,
                      color: UIColor, cap: CGLineCap = .butt) {
        guard abs(endDeg - startDeg) > 0.1 else { return }
        ctx.saveGState()
        ctx.addArc(center: center, radius: radius,
                   startAngle: startDeg * .pi / 180,
                   endAngle: endDeg * .pi / 180,
                   clockwise: endDeg < startDeg)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(cap)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func ntRoundRect(_ rect: CGRect, radius: CGFloat,
                            fill: UIColor?, stroke: UIColor? = nil, lineWidth: CGFloat = 1) {
        let p = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        if let fill {
            fill.setFill()
            p.fill()
        }
        if let stroke {
            stroke.setStroke()
            p.lineWidth = lineWidth
            p.stroke()
        }
    }

    static func ntSegBar(rect: CGRect, count: Int, fraction: CGFloat,
                         gap: CGFloat = 4, slant: CGFloat = 0,
                         colorAt: (Int, Int) -> UIColor,
                         offColor: UIColor = UIColor(white: 1, alpha: 0.10)) {
        guard let ctx = UIGraphicsGetCurrentContext(), count > 0 else { return }
        let sw = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let lit = Int((min(1, max(0, fraction)) * CGFloat(count)).rounded())
        for i in 0..<count {
            let x = rect.minX + CGFloat(i) * (sw + gap)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: x + slant, y: rect.minY))
            p.addLine(to: CGPoint(x: x + sw + slant, y: rect.minY))
            p.addLine(to: CGPoint(x: x + sw, y: rect.maxY))
            p.addLine(to: CGPoint(x: x, y: rect.maxY))
            p.close()
            ctx.saveGState()
            (i < lit ? colorAt(i, count) : offColor).setFill()
            p.fill()
            ctx.restoreGState()
        }
    }

    static func ntTpmsLine(_ d: NativeThemeData, x: CGFloat, y: CGFloat,
                           labelColor: UIColor, valueColor: UIColor, anchor: Anchor = .left) {
        let text = "F \(d.frontBar) bar \(d.frontTemp)   R \(d.rearBar) bar \(d.rearTemp)"
        Self.ntText(text, x: x, yCenter: y, font: Self.labelFont(12, weight: .bold), color: valueColor, anchor: anchor)
    }

    private static var ntAssetCacheLock = NSLock()
    private static var ntAssetCache: [String: UIImage] = [:]

    static func ntLoadAsset(folder: String, name: String) -> UIImage? {
        let key = "\(folder)/\(name)"
        ntAssetCacheLock.lock()
        if let hit = ntAssetCache[key] {
            ntAssetCacheLock.unlock()
            return hit
        }
        ntAssetCacheLock.unlock()
        let img: UIImage? = {
            if let path = Bundle.main.path(forResource: name, ofType: "png", inDirectory: "ThemeAssets/\(folder)"),
               let loaded = UIImage(contentsOfFile: path) {
                return loaded
            }
            return UIImage(named: "\(name).png") ?? UIImage(named: name)
        }()
        if let img {
            ntAssetCacheLock.lock()
            ntAssetCache[key] = img
            ntAssetCacheLock.unlock()
        }
        return img
    }

    static func ntDrawFit(image: UIImage, in rect: CGRect, alpha: CGFloat = 1.0) {
        let iw = image.size.width, ih = image.size.height
        guard iw > 1, ih > 1 else { return }
        let scale = min(rect.width / iw, rect.height / ih)
        let dw = iw * scale, dh = ih * scale
        let dst = CGRect(x: rect.midX - dw * 0.5, y: rect.midY - dh * 0.5, width: dw, height: dh)
        image.draw(in: dst, blendMode: .normal, alpha: alpha)
    }

    static func ntDrawFill(image: UIImage, in rect: CGRect, alpha: CGFloat = 1.0) {
        let iw = image.size.width, ih = image.size.height
        guard iw > 1, ih > 1 else { return }
        let scale = max(rect.width / iw, rect.height / ih)
        let dw = iw * scale, dh = ih * scale
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.addRect(rect)
        ctx.clip()
        image.draw(in: CGRect(x: rect.midX - dw * 0.5, y: rect.midY - dh * 0.5, width: dw, height: dh),
                   blendMode: .normal, alpha: alpha)
        ctx.restoreGState()
    }

    // MARK: - 01-cyber 运动霓虹

    func drawNativeCyberTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                              now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let cyan = Self.ntHex("#1AE6FF")
        let blue = Self.ntHex("#2D7BFF")
        let amber = Self.ntHex("#FFAE2B")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#03070D"), Self.ntHex("#0A1A2B"), Self.ntHex("#03080F")],
                      start: .zero, end: CGPoint(x: d.W, y: d.H))
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 540, y: 310), radius: 340,
                      colors: [cyan.withAlphaComponent(0.18), .clear])

        // 顶部状态
        Self.ntText("● 实时", x: 356, yCenter: 38, font: Self.labelFont(13, weight: .bold), color: cyan)
        Self.ntText(d.clock, x: 580, yCenter: 38, font: Self.digitFont(24), color: .white, anchor: .center)

        // 左侧功率圆盘
        let pCenter = CGPoint(x: 158, y: 175)
        Self.ntArc(ctx: ctx, center: pCenter, radius: 92, startDeg: 135, endDeg: 405,
                   lineWidth: 2, color: UIColor(white: 1, alpha: 0.20))
        Self.ntArc(ctx: ctx, center: pCenter, radius: 74, startDeg: 135, endDeg: 405,
                   lineWidth: 14, color: UIColor(white: 1, alpha: 0.10))
        let pFrac = CGFloat(min(1, abs(d.powerW) / 6000.0))
        Self.ntArc(ctx: ctx, center: pCenter, radius: 74, startDeg: 135, endDeg: 135 + 270 * pFrac,
                   lineWidth: 14, color: d.regen ? Self.kelp : amber)
        Self.ntText("电机功率", x: pCenter.x - 40, yCenter: 64, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#A9C2D8"), anchor: .center)
        Self.ntText(d.powerWStr, x: pCenter.x, yCenter: pCenter.y - 4, font: Self.digitFont(34), color: .white, anchor: .center)
        Self.ntText("W", x: pCenter.x, yCenter: pCenter.y + 24, font: Self.labelFont(13, weight: .bold), color: cyan, anchor: .center)

        // 中央速度巨环
        let sCenter = CGPoint(x: 540, y: 310)
        Self.ntArc(ctx: ctx, center: sCenter, radius: 205, startDeg: 140, endDeg: 400,
                   lineWidth: 26, color: UIColor(white: 1, alpha: 0.08))
        let sFrac = CGFloat(min(1, d.speed / 120.0))
        Self.ntArc(ctx: ctx, center: sCenter, radius: 205, startDeg: 140, endDeg: 140 + 260 * sFrac,
                   lineWidth: 26, color: cyan)
        Self.ntArc(ctx: ctx, center: sCenter, radius: 175, startDeg: 140, endDeg: 400,
                   lineWidth: 2, color: blue.withAlphaComponent(0.65))
        for i in 0...16 {
            let ang = (140 + CGFloat(i) * (260.0 / 16.0)) * .pi / 180
            let r0: CGFloat = i % 2 == 0 ? 156 : 163
            ctx.setStrokeColor((i % 4 == 0 ? cyan : UIColor(white: 1, alpha: 0.35)).cgColor)
            ctx.setLineWidth(i % 2 == 0 ? 2.5 : 1.2)
            ctx.move(to: CGPoint(x: sCenter.x + cos(ang) * r0, y: sCenter.y + sin(ang) * r0))
            ctx.addLine(to: CGPoint(x: sCenter.x + cos(ang) * 172, y: sCenter.y + sin(ang) * 172))
            ctx.strokePath()
        }
        Self.ntText(d.speedInt, x: sCenter.x, yCenter: sCenter.y - 6, font: Self.digitFont(122), color: .white, anchor: .center)
        Self.ntText("KM / H", x: sCenter.x, yCenter: sCenter.y + 68, font: Self.labelFont(17, weight: .bold), color: cyan, anchor: .center)

        // 左侧数据卡
        let lRows: [(String, String, UIColor)] = [
            ("本次骑行", d.socStr, Self.kelp),
            ("里程", "\(d.tripStr) km", .white),
            ("续航", d.rangeStr, cyan),
            ("电压", d.voltStr, cyan)
        ]
        for (idx, row) in lRows.enumerated() {
            let ry = 355 + CGFloat(idx) * 56
            Self.ntText(row.0, x: 36, yCenter: ry, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#89A3BC"))
            Self.ntText(row.1, x: 248, yCenter: ry, font: Self.digitFont(24), color: row.2, anchor: .right)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.08).cgColor)
            ctx.fill(CGRect(x: 36, y: ry + 22, width: 212, height: 1))
        }

        // 右侧数据
        Self.ntText("档位", x: 830, yCenter: 375, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#89A3BC"))
        Self.ntText(d.gear, x: 830, yCenter: 416, font: Self.digitFont(36), color: amber)
        Self.ntText("控温", x: 920, yCenter: 375, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#89A3BC"))
        Self.ntText(d.ctrlTemp, x: 920, yCenter: 416, font: Self.digitFont(28), color: Self.ntHex("#63E3FF"))
        Self.ntText("F  \(d.frontBar) bar", x: 830, yCenter: 510, font: Self.labelFont(14, weight: .bold), color: .white)
        Self.ntText(d.frontTemp, x: 984, yCenter: 510, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#89A3BC"), anchor: .right)
        Self.ntText("R  \(d.rearBar) bar", x: 830, yCenter: 540, font: Self.labelFont(14, weight: .bold), color: .white)
        Self.ntText(d.rearTemp, x: 984, yCenter: 540, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#89A3BC"), anchor: .right)
    }

    // MARK: - 02-track 赛道遥测

    func drawNativeTrackTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                              now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let green = Self.ntHex("#00E87B")
        let gold = Self.ntHex("#FFC82C")
        let red = Self.ntHex("#FF403A")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#090C11"), Self.ntHex("#111720"), Self.ntHex("#07090D")])

        // 顶部斜切速度/转速条
        Self.ntSegBar(rect: CGRect(x: 28, y: 24, width: 968, height: 34), count: 32,
                      fraction: CGFloat(min(1, d.speed / 120.0)), gap: 4, slant: 6,
                      colorAt: { i, n in
                          let f = CGFloat(i) / CGFloat(n)
                          return f < 0.55 ? green : (f < 0.80 ? gold : red)
                      },
                      offColor: UIColor(white: 1, alpha: 0.08))
        for mark in [0, 30, 60, 90, 120] {
            let mx = 34 + CGFloat(mark) / 120.0 * 950
            Self.ntText("\(mark)", x: mx, yCenter: 74, font: Self.digitFont(13), color: Self.ntHex("#8B95A5"), anchor: .center)
        }

        // 中央大速度（整数+小数）
        Self.ntText(d.clock, x: 760, yCenter: 132, font: Self.digitFont(24), color: .white, anchor: .right)
        Self.ntText("KM/H", x: 760, yCenter: 170, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#8B95A5"), anchor: .right)
        Self.ntSkewText(d.speedInt, x: 258, yCenter: 268, font: Self.digitFont(196), color: .white, skew: -0.10, anchor: .center)
        Self.ntSkewText(d.speedDec, x: 422, yCenter: 312, font: Self.digitFont(72), color: gold, skew: -0.10, anchor: .left)

        // 右侧电压/电量/功率条
        Self.ntText(d.voltStr, x: 640, yCenter: 312, font: Self.digitFont(26), color: Self.ntHex("#40D3FF"), anchor: .center)
        Self.ntText("电量 \(d.socStr)", x: 640, yCenter: 344, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#B8C2D0"), anchor: .center)
        Self.ntText("实时功率", x: 790, yCenter: 294, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#8B95A5"))
        Self.ntText("\(d.powerWStr) W", x: 988, yCenter: 294, font: Self.digitFont(32), color: .white, anchor: .right)
        Self.ntSegBar(rect: CGRect(x: 720, y: 340, width: 268, height: 22), count: 16,
                      fraction: CGFloat(min(1, abs(d.powerW) / 6000.0)), gap: 4,
                      colorAt: { _, _ in d.regen ? Self.kelp : green })

        // 底部四栏
        ctx.setFillColor(UIColor(white: 1, alpha: 0.12).cgColor)
        ctx.fill(CGRect(x: 28, y: 454, width: 968, height: 1))
        let cols: [(String, String, UIColor)] = [
            ("本次里程", "\(d.tripStr) km", .white),
            ("挡位模式", "\(d.gear) · \(d.modeText)", gold),
            ("续航预估", d.rangeStr, green),
            ("电机/控温", "\(d.motorTemp) / \(d.ctrlTemp)", .white)
        ]
        for (idx, c) in cols.enumerated() {
            let cx = 140 + CGFloat(idx) * 240
            Self.ntText(c.0, x: cx, yCenter: 486, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#8B95A5"), anchor: .center)
            Self.ntText(c.1, x: cx, yCenter: 526, font: Self.digitFont(28), color: c.2, anchor: .center)
        }
        Self.ntTpmsLine(d, x: 512, y: 568, labelColor: Self.ntHex("#8B95A5"), valueColor: Self.ntHex("#C5CED9"), anchor: .center)
    }

    // MARK: - 03-daylight 极简高亮

    func drawNativeDaylightTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                 now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let ink = Self.ntHex("#111926")
        let muted = Self.ntHex("#64748B")
        let blue = Self.ntHex("#1A73E8")
        let green = Self.ntHex("#0F9D58")
        let orange = Self.ntHex("#EA6A0A")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#F8FAFD"), Self.ntHex("#EEF3F9")])
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 280, height: 492))
        ctx.setFillColor(Self.ntHex("#D9E2EC").cgColor)
        ctx.fill(CGRect(x: 280, y: 0, width: 1, height: 492))
        ctx.fill(CGRect(x: 0, y: 492, width: d.W, height: 1))

        // 左列
        ctx.setFillColor(blue.cgColor)
        ctx.fill(CGRect(x: 34, y: 66, width: 4, height: 22))
        Self.ntText("本次里程", x: 48, yCenter: 77, font: Self.labelFont(17, weight: .bold), color: ink)
        Self.ntText(d.tripStr, x: 140, yCenter: 162, font: Self.digitFont(58), color: ink, anchor: .center)
        Self.ntText("km", x: 140, yCenter: 204, font: Self.labelFont(15, weight: .bold), color: blue, anchor: .center)

        ctx.setFillColor(green.cgColor)
        ctx.fill(CGRect(x: 34, y: 278, width: 4, height: 22))
        Self.ntText("续航预估", x: 48, yCenter: 289, font: Self.labelFont(17, weight: .bold), color: ink)
        Self.ntText(d.rangeKm.map { String(format: "%.0f", $0) } ?? "--", x: 140, yCenter: 374, font: Self.digitFont(58), color: ink, anchor: .center)
        Self.ntText("km", x: 140, yCenter: 416, font: Self.labelFont(15, weight: .bold), color: green, anchor: .center)

        // 中央速度
        Self.ntText(d.clock, x: 640, yCenter: 68, font: Self.digitFont(24), color: ink, anchor: .center)
        Self.ntText(d.speedInt, x: 548, yCenter: 228, font: Self.digitFont(168), color: ink, anchor: .center)
        Self.ntText("KM/H", x: 548, yCenter: 322, font: Self.labelFont(19, weight: .heavy), color: blue, anchor: .center)
        Self.ntRoundRect(CGRect(x: 368, y: 382, width: 356, height: 14), radius: 7, fill: Self.ntHex("#DCE4EE"))
        let sW = max(14, 356 * CGFloat(min(1, d.speed / 120.0)))
        Self.ntRoundRect(CGRect(x: 368, y: 382, width: sW, height: 14), radius: 7, fill: blue)
        for m in [0, 30, 60, 90, 120] {
            let mx = 368 + CGFloat(m) / 120.0 * 356
            Self.ntText("\(m)", x: mx, yCenter: 416, font: Self.digitFont(12), color: muted, anchor: .center)
        }

        // 右侧功率
        Self.ntText("挡位模式", x: 760, yCenter: 274, font: Self.labelFont(14, weight: .semibold), color: muted)
        Self.ntText("\(d.gear) · \(d.modeText)", x: 984, yCenter: 274, font: Self.labelFont(18, weight: .bold), color: orange, anchor: .right)
        Self.ntText("实时功率", x: 760, yCenter: 326, font: Self.labelFont(14, weight: .semibold), color: muted)
        Self.ntText("\(d.powerWStr) W", x: 984, yCenter: 326, font: Self.digitFont(28), color: ink, anchor: .right)
        Self.ntSegBar(rect: CGRect(x: 760, y: 374, width: 224, height: 22), count: 14,
                      fraction: CGFloat(min(1, abs(d.powerW) / 6000.0)), gap: 4,
                      colorAt: { _, _ in blue }, offColor: Self.ntHex("#DCE4EE"))

        // 底部栏
        Self.ntText("气温 \(d.ambientStr)  ·  控温 \(d.ctrlTemp)", x: 36, yCenter: 542, font: Self.labelFont(15, weight: .bold), color: ink)
        Self.ntTpmsLine(d, x: 512, y: 542, labelColor: muted, valueColor: ink, anchor: .center)
        Self.ntText("\(d.voltStr) · \(d.socStr)", x: 984, yCenter: 542, font: Self.digitFont(20), color: green, anchor: .right)
    }

    // MARK: - 04-motosport Moto Sport

    func drawNativeMotoSportTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                  now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let red = Self.ntHex("#E82E2E")
        let blue = Self.ntHex("#1E9BFF")
        let gold = Self.ntHex("#FFB82E")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#070B12"), Self.ntHex("#0D1828"), Self.ntHex("#060A10")])
        // 顶栏斜彩条
        let stripes: [UIColor] = [Self.ntHex("#00D17A"), gold, red]
        for (i, c) in stripes.enumerated() {
            let p = UIBezierPath()
            let sx = 32 + CGFloat(i) * 14
            p.move(to: CGPoint(x: sx + 8, y: 24))
            p.addLine(to: CGPoint(x: sx + 17, y: 24))
            p.addLine(to: CGPoint(x: sx + 9, y: 46))
            p.addLine(to: CGPoint(x: sx, y: 46))
            p.close()
            c.setFill()
            p.fill()
        }
        Self.ntText(d.clock, x: 92, yCenter: 35, font: Self.digitFont(26), color: .white)
        Self.ntText("里程  \(d.tripStr) km", x: 350, yCenter: 35, font: Self.digitFont(22), color: .white)
        Self.ntText("续航  \(d.rangeStr)", x: 740, yCenter: 35, font: Self.digitFont(22), color: Self.ntHex("#00E58B"))
        Self.ntText(d.voltStr, x: 984, yCenter: 35, font: Self.labelFont(14, weight: .bold), color: gold, anchor: .right)

        // 左侧垂直电量柱
        let segCount = 12
        let socFrac = CGFloat((d.socVal ?? 0) / 100.0)
        Self.ntText("电量 \(d.socStr)", x: 32, yCenter: 102, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#00E58B"))
        for i in 0..<segCount {
            let ry = 124 + CGFloat(segCount - 1 - i) * 18
            let lit = CGFloat(i) / CGFloat(segCount) < socFrac
            let col: UIColor = i < 3 ? red : (i < 7 ? gold : Self.ntHex("#00D98A"))
            Self.ntRoundRect(CGRect(x: 36, y: ry, width: 64, height: 13), radius: 2,
                             fill: lit ? col : UIColor(white: 1, alpha: 0.10))
        }

        // 中央速度 + 档位徽章
        Self.ntSkewText(d.speedInt, x: 330, yCenter: 220, font: Self.digitFont(168), color: .white, skew: -0.18, anchor: .center)
        Self.ntText("km/h", x: 500, yCenter: 274, font: Self.labelFont(24, weight: .bold), color: Self.ntHex("#9AB2CC"))
        Self.ntRoundRect(CGRect(x: 520, y: 120, width: 68, height: 64), radius: 10, fill: red)
        Self.ntSkewText(d.gear, x: 554, yCenter: 152, font: Self.digitFont(42), color: .white, skew: -0.12, anchor: .center)

        // 右侧功率圆盘
        let pc = CGPoint(x: 800, y: 215)
        Self.ntArc(ctx: ctx, center: pc, radius: 102, startDeg: 130, endDeg: 410, lineWidth: 16, color: UIColor(white: 1, alpha: 0.10))
        Self.ntArc(ctx: ctx, center: pc, radius: 102, startDeg: 130,
                   endDeg: 130 + 280 * CGFloat(min(1, abs(d.powerW) / 6000.0)), lineWidth: 16, color: d.regen ? Self.kelp : gold)
        Self.ntText(d.powerWStr, x: pc.x, yCenter: pc.y - 6, font: Self.digitFont(42), color: .white, anchor: .center)
        Self.ntText("功率 W", x: pc.x, yCenter: pc.y + 28, font: Self.labelFont(14, weight: .bold), color: gold, anchor: .center)

        // 横贯斜切速度尺
        let rulerY: CGFloat = 382
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 24, y: rulerY + 90))
        p.addLine(to: CGPoint(x: 1000, y: rulerY))
        p.addLine(to: CGPoint(x: 1000, y: rulerY + 52))
        p.addLine(to: CGPoint(x: 24, y: rulerY + 132))
        p.close()
        ctx.saveGState()
        UIColor(white: 1, alpha: 0.08).setFill()
        p.fill()
        p.addClip()
        let fillW = 976 * CGFloat(min(1, d.speed / 120.0))
        Self.ntLinear(ctx: ctx, rect: CGRect(x: 24, y: rulerY, width: fillW, height: 140),
                      colors: [blue, Self.ntHex("#00E58B"), gold, red],
                      start: CGPoint(x: 24, y: 0), end: CGPoint(x: 1000, y: 0))
        ctx.restoreGState()
        UIColor(white: 1, alpha: 0.65).setStroke()
        p.lineWidth = 2
        p.stroke()

        Self.ntTpmsLine(d, x: 32, y: 556, labelColor: Self.ntHex("#9AB2CC"), valueColor: .white)
        Self.ntText("控温 \(d.ctrlTemp)  电机 \(d.motorTemp)  气温 \(d.ambientStr)", x: 984, yCenter: 556,
                    font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#9AB2CC"), anchor: .right)
    }

    // MARK: - 05-hyper 超维引擎

    func drawNativeHyperTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                              now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let magenta = Self.ntHex("#E84CFF")
        let cyan = Self.ntHex("#2AE5FF")
        let purple = Self.ntHex("#7C3AED")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#09041A"), Self.ntHex("#12092E"), Self.ntHex("#070312")],
                      start: .zero, end: CGPoint(x: d.W, y: d.H))
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 280, y: 310), radius: 290,
                      colors: [purple.withAlphaComponent(0.32), .clear])

        Self.ntSkewText("HYPERDRIVE", x: 32, yCenter: 44, font: Self.labelFont(26, weight: .black), color: cyan, skew: -0.16)
        Self.ntText("\(d.clock)  ·  ● 实时", x: 984, yCenter: 44, font: Self.digitFont(22), color: .white, anchor: .right)

        // 左侧霓虹巨环
        let c = CGPoint(x: 280, y: 312)
        Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: 135, endDeg: 405, lineWidth: 22, color: UIColor(white: 1, alpha: 0.08))
        let sf = CGFloat(min(1, d.speed / 120.0))
        Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: 135, endDeg: 135 + 270 * min(0.55, sf), lineWidth: 22, color: cyan)
        if sf > 0.55 {
            Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: 135 + 270 * 0.55, endDeg: 135 + 270 * sf, lineWidth: 22, color: magenta)
        }
        Self.ntArc(ctx: ctx, center: c, radius: 162, startDeg: 135, endDeg: 405, lineWidth: 3, color: magenta.withAlphaComponent(0.55))
        Self.ntText("HYPER", x: c.x, yCenter: c.y - 72, font: Self.labelFont(14, weight: .heavy), color: magenta, anchor: .center)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 8, font: Self.digitFont(114), color: .white, anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: c.x, yCenter: c.y + 72, font: Self.digitFont(26), color: Self.ntHex("#5CE1FF"), anchor: .center)

        // 右侧数据矩阵
        let cards: [(String, String, UIColor)] = [
            ("里程 km", d.tripStr, .white),
            ("续航预估", d.rangeStr, cyan),
            ("挡位模式", "\(d.gear) · \(d.modeText)", magenta),
            ("控温 / 电机", "\(d.ctrlTemp) / \(d.motorTemp)", .white)
        ]
        for (i, item) in cards.enumerated() {
            let col = i % 2, row = i / 2
            let rx = 556 + CGFloat(col) * 218
            let ry = 236 + CGFloat(row) * 116
            Self.ntRoundRect(CGRect(x: rx, y: ry, width: 204, height: 96), radius: 14,
                             fill: UIColor(white: 1, alpha: 0.05), stroke: purple.withAlphaComponent(0.55), lineWidth: 1.2)
            Self.ntText(item.0, x: rx + 18, yCenter: ry + 26, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#A99AD1"))
            Self.ntText(item.1, x: rx + 18, yCenter: ry + 64, font: Self.digitFont(28), color: item.2)
        }

        // 底部电量与胎压
        Self.ntText("电量 \(d.socStr)   \(d.voltStr)", x: 32, yCenter: 516, font: Self.digitFont(26), color: Self.ntHex("#00E58B"))
        Self.ntSegBar(rect: CGRect(x: 32, y: 544, width: 320, height: 14), count: 16,
                      fraction: CGFloat((d.socVal ?? 0) / 100.0), gap: 4,
                      colorAt: { i, n in i < n / 2 ? cyan : magenta })
        Self.ntTpmsLine(d, x: 984, y: 536, labelColor: Self.ntHex("#A99AD1"), valueColor: .white, anchor: .right)
    }

    // MARK: - 07-blade 锋线竞速

    func drawNativeBladeTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                              now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let orange = Self.ntHex("#FF9E18")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#09090B"), Self.ntHex("#141418")])
        Self.ntText(d.clock, x: 34, yCenter: 44, font: Self.digitFont(28), color: .white)
        Self.ntText("里程  \(d.tripStr) km", x: 984, yCenter: 44, font: Self.digitFont(24), color: .white, anchor: .right)

        // 左上巨型速度
        Self.ntSkewText(d.speedInt, x: 240, yCenter: 170, font: Self.digitFont(168), color: .white, skew: -0.14, anchor: .center)
        Self.ntText("km/h", x: 382, yCenter: 222, font: Self.labelFont(20, weight: .bold), color: Self.ntHex("#9BA2AD"))

        // 右中功率
        Self.ntText("功率", x: 640, yCenter: 176, font: Self.labelFont(15, weight: .semibold), color: Self.ntHex("#9BA2AD"))
        Self.ntText("\(d.powerWStr) W", x: 860, yCenter: 176, font: Self.digitFont(40), color: .white, anchor: .right)
        Self.ntText("挡位", x: 640, yCenter: 230, font: Self.labelFont(15, weight: .semibold), color: Self.ntHex("#9BA2AD"))
        Self.ntText("\(d.gear) · \(d.modeText)", x: 860, yCenter: 230, font: Self.digitFont(32), color: orange, anchor: .right)

        // 锋线折带
        let band = UIBezierPath()
        band.move(to: CGPoint(x: 24, y: 450))
        band.addLine(to: CGPoint(x: 280, y: 450))
        band.addLine(to: CGPoint(x: 420, y: 310))
        band.addLine(to: CGPoint(x: 1000, y: 310))
        band.addLine(to: CGPoint(x: 1000, y: 358))
        band.addLine(to: CGPoint(x: 450, y: 358))
        band.addLine(to: CGPoint(x: 310, y: 498))
        band.addLine(to: CGPoint(x: 24, y: 498))
        band.close()
        ctx.saveGState()
        UIColor(white: 1, alpha: 0.12).setFill()
        band.fill()
        band.addClip()
        let fW = 976 * CGFloat(min(1, d.speed / 120.0))
        Self.ntLinear(ctx: ctx, rect: CGRect(x: 24, y: 310, width: fW, height: 190),
                      colors: [orange, Self.ntHex("#FF5E1A")], start: CGPoint(x: 24, y: 450), end: CGPoint(x: 1000, y: 320))
        ctx.restoreGState()
        UIColor(white: 1, alpha: 0.45).setStroke()
        band.lineWidth = 1.5
        band.stroke()

        // 右下大电量
        Self.ntText(d.socStr, x: 966, yCenter: 424, font: Self.digitFont(58), color: .white, anchor: .right)
        Self.ntText("电量", x: 816, yCenter: 424, font: Self.labelFont(16, weight: .bold), color: Self.ntHex("#9BA2AD"), anchor: .right)

        Self.ntTpmsLine(d, x: 34, y: 316, labelColor: Self.ntHex("#9BA2AD"), valueColor: .white)
        Self.ntText("续航  \(d.rangeStr)", x: 390, yCenter: 552, font: Self.digitFont(24), color: .white)
        Self.ntText("电压  \(d.voltStr)", x: 640, yCenter: 552, font: Self.digitFont(24), color: .white)
        Self.ntText("气温  \(d.ambientStr)", x: 984, yCenter: 552, font: Self.digitFont(22), color: Self.ntHex("#9BA2AD"), anchor: .right)
    }

    // MARK: - 08-kinetik 动能竞速

    func drawNativeKinetikTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let red = Self.ntHex("#F2434F")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#141518"), Self.ntHex("#1B1D22")])
        Self.ntRoundRect(CGRect(x: 24, y: 24, width: 976, height: 552), radius: 18,
                         fill: Self.ntHex("#0E0F12"), stroke: UIColor(white: 1, alpha: 0.14), lineWidth: 1.5)

        Self.ntText("KINETIK.", x: 512, yCenter: 64, font: Self.labelFont(20, weight: .heavy), color: Self.ntHex("#9EA6B2"), anchor: .center)

        // 中央极简白环
        let c = CGPoint(x: 512, y: 266)
        Self.ntArc(ctx: ctx, center: c, radius: 146, startDeg: 135, endDeg: 405, lineWidth: 12, color: UIColor(white: 1, alpha: 0.12))
        Self.ntArc(ctx: ctx, center: c, radius: 146, startDeg: 135,
                   endDeg: 135 + 270 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 12, color: .white)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 4, font: Self.digitFont(120), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 62, font: Self.labelFont(16, weight: .semibold), color: Self.ntHex("#8E97A4"), anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: c.x, yCenter: 422, font: Self.digitFont(32), color: .white, anchor: .center)

        // 左列
        Self.ntText("挡位  \(d.gear)", x: 56, yCenter: 136, font: Self.digitFont(38), color: .white)
        Self.ntText("里程  \(d.tripStr) km", x: 56, yCenter: 224, font: Self.digitFont(24), color: Self.ntHex("#C8CFD9"))
        Self.ntText("控温  \(d.ctrlTemp)", x: 56, yCenter: 280, font: Self.digitFont(22), color: Self.ntHex("#C8CFD9"))
        Self.ntTpmsLine(d, x: 56, y: 372, labelColor: Self.ntHex("#8E97A4"), valueColor: .white)

        // 右侧暗红功率卡
        Self.ntRoundRect(CGRect(x: 720, y: 298, width: 256, height: 220), radius: 14,
                         fill: red.withAlphaComponent(0.16), stroke: red.withAlphaComponent(0.55), lineWidth: 1.5)
        Self.ntText(d.clock, x: 744, yCenter: 344, font: Self.digitFont(36), color: .white)
        Self.ntText("实时功率", x: 744, yCenter: 400, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#F4A4A9"))
        Self.ntText("\(d.powerWStr) W", x: 744, yCenter: 446, font: Self.digitFont(38), color: red)

        // 底部续航条
        Self.ntText("电量 \(d.socStr)   \(d.voltStr)", x: 56, yCenter: 500, font: Self.digitFont(22), color: .white)
        Self.ntRoundRect(CGRect(x: 56, y: 530, width: 620, height: 10), radius: 5, fill: UIColor(white: 1, alpha: 0.12))
        Self.ntRoundRect(CGRect(x: 56, y: 530, width: max(12, 620 * CGFloat((d.socVal ?? 0) / 100.0)), height: 10), radius: 5, fill: red)
        Self.ntText("续航 \(d.rangeStr)", x: 960, yCenter: 536, font: Self.digitFont(22), color: red, anchor: .right)
    }

    // MARK: - 10-navhud 战机导航

    func drawNativeNavHudTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                               now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let hud = Self.ntHex("#37E7FF")
        let green = Self.ntHex("#2EF29B")
        let gold = Self.ntHex("#FFC845")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#03080D"), Self.ntHex("#061822"), Self.ntHex("#02060A")])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 512, y: 310), radius: 340, colors: [hud.withAlphaComponent(0.14), .clear])

        // 左侧雷达/指南针
        let rc = CGPoint(x: 136, y: 205)
        Self.ntArc(ctx: ctx, center: rc, radius: 74, startDeg: 0, endDeg: 360, lineWidth: 1.5, color: hud.withAlphaComponent(0.32))
        Self.ntArc(ctx: ctx, center: rc, radius: 44, startDeg: 0, endDeg: 360, lineWidth: 1.0, color: hud.withAlphaComponent(0.24))
        Self.ntText("HUD", x: 136, yCenter: 104, font: Self.labelFont(18, weight: .black), color: hud, anchor: .center)
        Self.ntText("气温 \(d.ambientStr)", x: 136, yCenter: 312, font: Self.labelFont(14, weight: .bold), color: gold, anchor: .center)

        // 中央 HUD 标尺 + 巨型速度
        Self.ntText(d.clock, x: 512, yCenter: 42, font: Self.digitFont(24), color: .white, anchor: .center)
        for i in 0...8 {
            let ty = 110 + CGFloat(i) * 26
            ctx.setFillColor(hud.withAlphaComponent(i % 2 == 0 ? 0.85 : 0.45).cgColor)
            ctx.fill(CGRect(x: 310, y: ty, width: i % 2 == 0 ? 18 : 10, height: 2.5))
            ctx.fill(CGRect(x: 700, y: ty, width: i % 2 == 0 ? 18 : 10, height: 2.5))
        }
        Self.ntText(d.speedInt, x: 512, yCenter: 212, font: Self.digitFont(156), color: .white, anchor: .center)
        Self.ntText("KM / H", x: 512, yCenter: 292, font: Self.labelFont(16, weight: .bold), color: hud, anchor: .center)

        // 弧形地平线
        Self.ntArc(ctx: ctx, center: CGPoint(x: 512, y: 1200), radius: 870, startDeg: 242, endDeg: 298, lineWidth: 6, color: hud)
        Self.ntText("\(d.powerWStr) W", x: 512, yCenter: 404, font: Self.digitFont(46), color: .white, anchor: .center)

        // 底部 HUD 数据栏
        let items: [(String, String, UIColor)] = [
            ("里程", "\(d.tripStr) km", .white),
            ("挡位", "\(d.gear) · \(d.modeText)", gold),
            ("电量", d.socStr, green),
            ("续航", d.rangeStr, hud)
        ]
        for (i, it) in items.enumerated() {
            let x = 132 + CGFloat(i) * 252
            Self.ntText(it.0, x: x, yCenter: 486, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#76B5C5"), anchor: .center)
            Self.ntText(it.1, x: x, yCenter: 524, font: Self.digitFont(28), color: it.2, anchor: .center)
        }
        Self.ntTpmsLine(d, x: 512, y: 568, labelColor: Self.ntHex("#76B5C5"), valueColor: .white, anchor: .center)
    }

    // MARK: - 12-apex 钛曜巨盘

    func drawNativeApexTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                             now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let red = Self.ntHex("#FF4A4A")
        let green = Self.ntHex("#2BE083")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#07090D"), Self.ntHex("#111722"), Self.ntHex("#06080B")])
        let c = CGPoint(x: 320, y: 318)
        Self.ntArc(ctx: ctx, center: c, radius: 244, startDeg: 135, endDeg: 405, lineWidth: 5, color: .white)
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 135, endDeg: 345, lineWidth: 16, color: UIColor(white: 1, alpha: 0.14))
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 345, endDeg: 405, lineWidth: 16, color: red.withAlphaComponent(0.75))
        let sf = CGFloat(min(1, d.speed / 120.0))
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 135, endDeg: 135 + 270 * sf, lineWidth: 16, color: sf > 0.78 ? red : .white)

        for i in 0...12 {
            let deg = 135 + CGFloat(i) * (270.0 / 12.0)
            let rad = deg * .pi / 180
            let isMajor = i % 2 == 0
            ctx.setStrokeColor((i >= 10 ? red : UIColor.white).cgColor)
            ctx.setLineWidth(isMajor ? 3 : 1.5)
            ctx.move(to: CGPoint(x: c.x + cos(rad) * (isMajor ? 186 : 196), y: c.y + sin(rad) * (isMajor ? 186 : 196)))
            ctx.addLine(to: CGPoint(x: c.x + cos(rad) * 212, y: c.y + sin(rad) * 212))
            ctx.strokePath()
        }
        Self.ntText("SPEED", x: c.x, yCenter: c.y - 84, font: Self.labelFont(15, weight: .bold), color: Self.ntHex("#8E9AA8"), anchor: .center)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 2, font: Self.digitFont(128), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 74, font: Self.labelFont(18, weight: .semibold), color: Self.ntHex("#8E9AA8"), anchor: .center)

        // 右侧数据区
        Self.ntText(d.clock, x: 650, yCenter: 298, font: Self.digitFont(36), color: .white)
        Self.ntText("● 实时", x: 984, yCenter: 298, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#38D4FF"), anchor: .right)
        Self.ntText("实时功率", x: 650, yCenter: 368, font: Self.labelFont(14, weight: .semibold), color: Self.ntHex("#8E9AA8"))
        Self.ntText("\(d.powerWStr) W", x: 984, yCenter: 382, font: Self.digitFont(46), color: .white, anchor: .right)
        Self.ntRoundRect(CGRect(x: 650, y: 424, width: 334, height: 14), radius: 7, fill: UIColor(white: 1, alpha: 0.10))
        Self.ntRoundRect(CGRect(x: 650, y: 424, width: max(12, 334 * CGFloat(min(1, abs(d.powerW) / 6000.0))), height: 14), radius: 7, fill: .white)
        Self.ntText("挡位 \(d.gear) · 控温 \(d.ctrlTemp)", x: 650, yCenter: 470, font: Self.labelFont(15, weight: .bold), color: Self.ntHex("#B8C4D4"))

        // 底部长条
        ctx.setFillColor(UIColor(white: 1, alpha: 0.12).cgColor)
        ctx.fill(CGRect(x: 24, y: 522, width: 976, height: 1))
        Self.ntTpmsLine(d, x: 32, y: 556, labelColor: Self.ntHex("#8E9AA8"), valueColor: .white)
        Self.ntText("电量 \(d.socStr)", x: 460, yCenter: 556, font: Self.digitFont(22), color: green)
        Self.ntRoundRect(CGRect(x: 590, y: 548, width: 150, height: 12), radius: 6, fill: UIColor(white: 1, alpha: 0.12))
        Self.ntRoundRect(CGRect(x: 590, y: 548, width: max(10, 150 * CGFloat((d.socVal ?? 0) / 100.0)), height: 12), radius: 6, fill: green)
        Self.ntText("续航 \(d.rangeStr)", x: 984, yCenter: 556, font: Self.digitFont(22), color: .white, anchor: .right)
    }

    // MARK: - 15-gearshift 脉冲档域

    func drawNativeGearshiftTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                  now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let ember = Self.ntHex("#FF6A2B")
        let gold = Self.ntHex("#FFAE42")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#1E0C05"), Self.ntHex("#461909"), Self.ntHex("#140904")])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 512, y: 205), radius: 280, colors: [ember.withAlphaComponent(0.32), .clear])

        // 顶部档位条
        let gears = ["P", "E", "D", "S", "X1", "X2"]
        for (i, g) in gears.enumerated() {
            let gx = 372 + CGFloat(i) * 56
            let active = (g == d.gear)
            Self.ntText(g, x: gx, yCenter: 48,
                        font: Self.labelFont(active ? 26 : 16, weight: active ? .black : .bold),
                        color: active ? .white : UIColor(white: 1, alpha: 0.32), anchor: .center)
        }

        // 中央速度 + 左右括号弧
        Self.ntArc(ctx: ctx, center: CGPoint(x: 512, y: 214), radius: 196, startDeg: 158, endDeg: 202, lineWidth: 5, color: ember)
        Self.ntArc(ctx: ctx, center: CGPoint(x: 512, y: 214), radius: 196, startDeg: -22, endDeg: 22, lineWidth: 5, color: ember)
        Self.ntText(d.speedInt, x: 512, yCenter: 204, font: Self.digitFont(168), color: .white, anchor: .center)
        Self.ntText("km/h", x: 512, yCenter: 288, font: Self.labelFont(17, weight: .bold), color: gold, anchor: .center)

        // 中部脉冲功率条
        Self.ntText("\(d.powerWStr) W", x: 36, yCenter: 376, font: Self.digitFont(36), color: .white)
        Self.ntText("控温 \(d.ctrlTemp) · 电机 \(d.motorTemp)", x: 984, yCenter: 376,
                    font: Self.labelFont(15, weight: .bold), color: Self.ntHex("#F2BE9C"), anchor: .right)
        Self.ntSegBar(rect: CGRect(x: 36, y: 422, width: 952, height: 18), count: 32,
                      fraction: CGFloat(min(1, abs(d.powerW) / 6000.0)), gap: 4,
                      colorAt: { i, n in i < n / 2 ? gold : ember })

        // 底部栏
        Self.ntText("\(d.clock)   里程 \(d.tripStr) km", x: 36, yCenter: 492, font: Self.digitFont(22), color: .white)
        Self.ntText("电量 \(d.socStr)", x: 512, yCenter: 492, font: Self.digitFont(22), color: Self.kelp, anchor: .center)
        Self.ntText("\(d.voltStr) · 续航 \(d.rangeStr)", x: 984, yCenter: 492, font: Self.digitFont(22), color: .white, anchor: .right)
        Self.ntTpmsLine(d, x: 36, y: 546, labelColor: Self.ntHex("#F2BE9C"), valueColor: .white)
    }
}
