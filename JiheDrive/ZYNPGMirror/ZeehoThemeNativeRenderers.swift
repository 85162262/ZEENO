import UIKit

/// 1:1 原版直绘主题渲染器（基于 NinebotDash 原版 Swift 几何、配色与素材移植至 CoreGraphics）
/// - 09-cockpit-超跑座舱 (`cockpit`)
/// - 31-sixstars-六星通缉 SIX STARS (`sixstars`)
extension ZeehoUltraRenderer {

    // MARK: - 共享缓存与状态

    private static var sixStarsImageCache: [String: UIImage] = [:]
    private static let sixStarsCacheLock = NSLock()
    private static var nativeCockpitMaxSpeedKmh: Double = 0
    private static var nativeCockpitPeakPowerW: Double = 0
    private static var nativeSixStarsMaxSpeedKmh: Double = 0
    private static let nativeStatsLock = NSLock()

    private static func loadSixStarsAsset(_ baseName: String) -> UIImage? {
        sixStarsCacheLock.lock()
        if let cached = sixStarsImageCache[baseName] {
            sixStarsCacheLock.unlock()
            return cached
        }
        sixStarsCacheLock.unlock()

        let img: UIImage? = {
            if let path = Bundle.main.path(forResource: baseName, ofType: "png", inDirectory: "ThemeAssets/sixstars"),
               let loaded = UIImage(contentsOfFile: path) {
                return loaded
            }
            return UIImage(named: "\(baseName).png") ?? UIImage(named: baseName)
        }()

        if let img {
            sixStarsCacheLock.lock()
            sixStarsImageCache[baseName] = img
            sixStarsCacheLock.unlock()
        }
        return img
    }

    private static func colorRGB(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> UIColor {
        UIColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
    }

    private static func mixUIColor(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        let clamped = max(0, min(1, t))
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * clamped,
                       green: g1 + (g2 - g1) * clamped,
                       blue: b1 + (b2 - b1) * clamped,
                       alpha: a1 + (a2 - a1) * clamped)
    }

    private static func drawRadialGradient(ctx: CGContext, center: CGPoint, radius: CGFloat,
                                           colors: [UIColor], locations: [CGFloat]) {
        guard radius > 0 else { return }
        let cfColors = colors.map { $0.cgColor } as CFArray
        var locs = locations
        guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                    colors: cfColors,
                                    locations: &locs) else { return }
        ctx.drawRadialGradient(grad,
                               startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius,
                               options: [.drawsAfterEndLocation])
    }

    private static func drawLinearGradient(ctx: CGContext, rect: CGRect,
                                           start: CGPoint, end: CGPoint,
                                           colors: [UIColor], locations: [CGFloat]) {
        ctx.saveGState()
        ctx.addRect(rect)
        ctx.clip()
        let cfColors = colors.map { $0.cgColor } as CFArray
        var locs = locations
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: cfColors,
                                 locations: &locs) {
            ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    private static func drawSkewedText(_ text: String, x: CGFloat, yCenter: CGFloat,
                                       font: UIFont, color: UIColor,
                                       skew: CGFloat = 0.0, anchor: Anchor = .left,
                                       glowColor: UIColor? = nil, glowBlur: CGFloat = 0) {
        guard !text.isEmpty, let ctx = UIGraphicsGetCurrentContext() else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attrs)
        let drawX: CGFloat
        switch anchor {
        case .left: drawX = x
        case .center: drawX = x - size.width * 0.5
        case .right: drawX = x - size.width
        }
        let drawY = yCenter - size.height * 0.5

        ctx.saveGState()
        if let glowColor, glowBlur > 0 {
            ctx.setShadow(offset: .zero, blur: glowBlur, color: glowColor.cgColor)
        }
        if abs(skew) > 0.001 {
            ctx.translateBy(x: drawX + size.width * 0.5, y: yCenter)
            ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: -skew, d: 1, tx: 0, ty: 0))
            (text as NSString).draw(at: CGPoint(x: -size.width * 0.5, y: -size.height * 0.5), withAttributes: attrs)
        } else {
            (text as NSString).draw(at: CGPoint(x: drawX, y: drawY), withAttributes: attrs)
        }
        ctx.restoreGState()
    }

    private static func drawGradientText(_ text: String, x: CGFloat, yCenter: CGFloat,
                                         font: UIFont, colors: [UIColor],
                                         glowColor: UIColor? = nil) {
        guard !text.isEmpty, let ctx = UIGraphicsGetCurrentContext() else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let rect = CGRect(x: x - size.width * 0.5, y: yCenter - size.height * 0.5,
                          width: size.width, height: size.height)

        if let glowColor {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 14, color: glowColor.cgColor)
            (text as NSString).draw(at: rect.origin, withAttributes: [.font: font, .foregroundColor: colors.last ?? .white])
            ctx.restoreGState()
        }

        // 用 CoreGraphics 文字蒙版填充垂直金属渐变
        let scale: CGFloat = 2.0
        let pw = max(2, Int(ceil(size.width * scale)) + 4)
        let ph = max(2, Int(ceil(size.height * scale)) + 4)
        guard let maskCtx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            (text as NSString).draw(at: rect.origin, withAttributes: [.font: font, .foregroundColor: colors.first ?? .white])
            return
        }
        maskCtx.translateBy(x: 0, y: CGFloat(ph))
        maskCtx.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(maskCtx)
        (text as NSString).draw(at: CGPoint(x: 1, y: 1), withAttributes: attrs)
        UIGraphicsPopContext()
        guard let maskImg = maskCtx.makeImage() else { return }

        ctx.saveGState()
        ctx.translateBy(x: rect.minX - 1, y: rect.minY + size.height + 1)
        ctx.scaleBy(x: 1, y: -1)
        ctx.clip(to: CGRect(x: 0, y: 0, width: size.width + 2, height: size.height + 2), mask: maskImg)
        let cfColors = colors.map { $0.cgColor } as CFArray
        var locs: [CGFloat] = [0.0, 0.52, 1.0]
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cfColors, locations: &locs) {
            ctx.drawLinearGradient(grad,
                                   start: CGPoint(x: 0, y: size.height + 1),
                                   end: CGPoint(x: 0, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }

    private static func strokeArcDeg(ctx: CGContext, center: CGPoint, radius: CGFloat,
                                     startDeg: CGFloat, endDeg: CGFloat,
                                     color: UIColor, width: CGFloat) {
        let p = UIBezierPath(arcCenter: center, radius: radius,
                             startAngle: startDeg * .pi / 180.0,
                             endAngle: endDeg * .pi / 180.0,
                             clockwise: true)
        p.lineWidth = width
        p.lineCapStyle = .butt
        color.setStroke()
        p.stroke()
    }

    private static func drawMachinedChromeBezel(ctx: CGContext, center: CGPoint,
                                                radius: CGFloat, outerWidth: CGFloat,
                                                withTopBloom: Bool) {
        strokeArcDeg(ctx: ctx, center: center, radius: radius + outerWidth * 0.65,
                     startDeg: 0, endDeg: 360,
                     color: colorRGB(24, 28, 36, 0.85), width: outerWidth * 0.7)

        let segs = 48
        let step: CGFloat = 360.0 / CGFloat(segs)
        let darkMetal = colorRGB(46, 52, 64, 0.96)
        let lightMetal = colorRGB(238, 244, 255, 0.99)
        for i in 0..<segs {
            let a0 = CGFloat(i) * step
            let a1 = a0 + step + 0.5
            let midRad = (a0 + step * 0.5) * .pi / 180.0
            let topF = max(0, -sin(midRad))
            let botF = max(0, sin(midRad))
            let sheen = max(0, min(1, 0.16 + 0.84 * (topF * topF * 0.55 + topF * 0.45) + 0.34 * botF * botF))
            strokeArcDeg(ctx: ctx, center: center, radius: radius,
                         startDeg: a0, endDeg: a1,
                         color: mixUIColor(darkMetal, lightMetal, sheen), width: outerWidth)
        }

        let crownSegs = 20
        let cStart: CGFloat = 215.0
        let cSpan: CGFloat = 110.0
        let cStep = cSpan / CGFloat(crownSegs)
        for i in 0..<crownSegs {
            let a0 = cStart + CGFloat(i) * cStep
            let a1 = a0 + cStep + 0.4
            let u = (CGFloat(i) + 0.5) / CGFloat(crownSegs)
            let bell = sin(u * .pi)
            strokeArcDeg(ctx: ctx, center: center, radius: radius + 0.4,
                         startDeg: a0, endDeg: a1,
                         color: UIColor(white: 1, alpha: 0.88 * bell * bell),
                         width: max(1.4, outerWidth * 0.44))
        }

        strokeArcDeg(ctx: ctx, center: center, radius: radius - outerWidth * 0.58,
                     startDeg: 0, endDeg: 360,
                     color: colorRGB(6, 8, 12, 0.96), width: max(1.4, outerWidth * 0.42))

        if withTopBloom {
            drawRadialGradient(ctx: ctx,
                               center: CGPoint(x: center.x, y: center.y - radius),
                               radius: outerWidth * 4.2,
                               colors: [colorRGB(245, 250, 255, 0.40),
                                        colorRGB(205, 220, 245, 0.12),
                                        colorRGB(205, 220, 245, 0.0)],
                               locations: [0.0, 0.45, 1.0])
        }
    }

    private static func annularWedgePath(center: CGPoint, innerR: CGFloat, outerR: CGFloat,
                                         startDeg: CGFloat, endDeg: CGFloat, steps: Int = 24) -> UIBezierPath {
        let p = UIBezierPath()
        let step = (endDeg - startDeg) / CGFloat(steps)
        for i in 0...steps {
            let ang = (startDeg + CGFloat(i) * step) * .pi / 180.0
            let pt = CGPoint(x: center.x + cos(ang) * outerR, y: center.y + sin(ang) * outerR)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let ang = (startDeg + CGFloat(i) * step) * .pi / 180.0
            p.addLine(to: CGPoint(x: center.x + cos(ang) * innerR, y: center.y + sin(ang) * innerR))
        }
        p.close()
        return p
    }

    private static func drawChromeDivider(ctx: CGContext, x1: CGFloat, x2: CGFloat, y: CGFloat) {
        guard x2 > x1 + 8 else { return }
        drawLinearGradient(ctx: ctx,
                           rect: CGRect(x: x1, y: y - 0.8, width: x2 - x1, height: 1.8),
                           start: CGPoint(x: x1, y: y),
                           end: CGPoint(x: x2, y: y),
                           colors: [colorRGB(160, 174, 198, 0.08),
                                    colorRGB(198, 210, 232, 0.36),
                                    colorRGB(160, 174, 198, 0.08)],
                           locations: [0.0, 0.5, 1.0])
    }

    // MARK: - 09-cockpit-超跑座舱 (1:1 原版直绘)

    func drawNativeCockpitTheme(rect: CGRect,
                                telemetry: ZeehoVehicleTelemetry,
                                connected: Bool,
                                boundName: String?,
                                now: TimeInterval,
                                displaySpeed: Double,
                                displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let W = rect.width
        let H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let speedKmh = speedReady ? max(0, displaySpeed) : 0
        let powerWatts = powerReady ? displayPowerKw * 1000.0 : 0

        Self.nativeStatsLock.lock()
        if speedReady && speedKmh > Self.nativeCockpitMaxSpeedKmh { Self.nativeCockpitMaxSpeedKmh = speedKmh }
        if powerReady && powerWatts > Self.nativeCockpitPeakPowerW { Self.nativeCockpitPeakPowerW = powerWatts }
        let maxSpeed = Self.nativeCockpitMaxSpeedKmh
        let peakPowerW = Self.nativeCockpitPeakPowerW
        Self.nativeStatsLock.unlock()

        // 1. 纯黑底 + 主表背后金属光晕
        UIColor.black.setFill()
        UIRectFill(rect)

        let footerH: CGFloat = 48
        let footerTop = H - footerH
        let mainCx = W * 0.50
        let mainCy = footerTop * 0.515
        let mainOuterR: CGFloat = min(236, footerTop * 0.455)

        Self.drawRadialGradient(ctx: ctx,
                                center: CGPoint(x: mainCx, y: mainCy),
                                radius: mainOuterR * 1.15,
                                colors: [Self.colorRGB(52, 64, 84, 0.28),
                                         Self.colorRGB(22, 28, 38, 0.14),
                                         .clear],
                                locations: [0.0, 0.72, 1.0])

        let txtPrimary = Self.colorRGB(248, 251, 255)
        let txtSecondary = Self.colorRGB(212, 222, 240)
        let txtMuted = Self.colorRGB(164, 176, 198)
        let rubyRed = Self.colorRGB(246, 28, 48)
        let dangerRed = Self.colorRGB(255, 38, 58)
        let regenGreen = Self.colorRGB(68, 240, 196)

        // 2. 左上角 3D 金属拉丝功率圆表
        let pCx: CGFloat = 148
        let pCy: CGFloat = 172
        let pOuterR: CGFloat = 114
        let pds = pOuterR / 95.0
        let pTickOuterR = 88.5 * pds
        let pArcR = 77.5 * pds
        let pArcW = max(4.0, 10.2 * pds)
        let pScaleW: CGFloat = max(3500, ceil(CGFloat(max(peakPowerW, abs(powerWatts))) / 1000.0) * 1000.0)
        let outFrac = powerReady && powerWatts > 0 ? max(0, min(1, CGFloat(powerWatts) / pScaleW)) : 0
        let regFrac = powerReady && powerWatts < 0 ? max(0, min(1, CGFloat(-powerWatts) / (pScaleW * 0.45))) : 0

        ctx.saveGState()
        UIBezierPath(ovalIn: CGRect(x: pCx - pOuterR, y: pCy - pOuterR, width: pOuterR * 2, height: pOuterR * 2)).addClip()
        Self.drawRadialGradient(ctx: ctx,
                                center: CGPoint(x: pCx, y: pCy),
                                radius: pOuterR,
                                colors: [Self.colorRGB(3, 4, 7),
                                         Self.colorRGB(11, 14, 20),
                                         Self.colorRGB(25, 31, 42),
                                         Self.colorRGB(12, 15, 22)],
                                locations: [0.0, 0.56, 0.87, 1.0])
        ctx.restoreGState()

        let zeroDeg: CGFloat = 162.0
        let outSweep: CGFloat = 238.0
        let regSweep: CGFloat = 40.0
        let totalSweep = outSweep + regSweep
        let tickCount = 36
        for i in 0...tickCount {
            let deg = (zeroDeg - regSweep) + CGFloat(i) * (totalSweep / CGFloat(tickCount))
            let rad = deg * .pi / 180.0
            let isMajor = (i % 6 == 0)
            let inRed = deg >= (zeroDeg + outSweep * 0.76)
            let inReg = deg < zeroDeg - 1.0
            let col: UIColor = inRed
                ? Self.colorRGB(255, 54, 72, isMajor ? 0.95 : 0.62)
                : (inReg ? Self.colorRGB(68, 238, 192, isMajor ? 0.85 : 0.45)
                         : Self.colorRGB(212, 222, 240, isMajor ? 0.85 : 0.36))
            let innerLen = (isMajor ? 7.2 : 4.0) * pds
            let line = UIBezierPath()
            line.move(to: CGPoint(x: pCx + cos(rad) * (pTickOuterR - innerLen), y: pCy + sin(rad) * (pTickOuterR - innerLen)))
            line.addLine(to: CGPoint(x: pCx + cos(rad) * pTickOuterR, y: pCy + sin(rad) * pTickOuterR))
            line.lineWidth = max(1.4, (isMajor ? 2.1 : 1.4) * pds)
            col.setStroke()
            line.stroke()
        }

        Self.strokeArcDeg(ctx: ctx, center: CGPoint(x: pCx, y: pCy), radius: pArcR,
                          startDeg: zeroDeg, endDeg: zeroDeg + outSweep,
                          color: UIColor(white: 1, alpha: 0.08), width: pArcW)

        if outFrac > 0.008 {
            let span = outFrac * outSweep
            let slices = max(6, min(48, Int(ceil(span / 4.5))))
            let step = span / CGFloat(slices)
            for i in 0..<slices {
                let a0 = zeroDeg + CGFloat(i) * step
                let a1 = a0 + step + 0.45
                let mid = (CGFloat(i) + 0.5) / CGFloat(slices) * outFrac
                let col: UIColor
                if mid < 0.60 {
                    col = Self.mixUIColor(Self.colorRGB(222, 232, 248), .white, mid / 0.60)
                } else if mid < 0.80 {
                    col = Self.mixUIColor(.white, Self.colorRGB(255, 108, 118), (mid - 0.60) / 0.20)
                } else {
                    col = Self.mixUIColor(Self.colorRGB(255, 108, 118), Self.colorRGB(250, 24, 44), (mid - 0.80) / 0.20)
                }
                Self.strokeArcDeg(ctx: ctx, center: CGPoint(x: pCx, y: pCy), radius: pArcR,
                                  startDeg: a0, endDeg: a1, color: col, width: pArcW)
            }
        }
        if regFrac > 0.008 {
            let regSpan = regFrac * (regSweep - 2.5)
            Self.strokeArcDeg(ctx: ctx, center: CGPoint(x: pCx, y: pCy), radius: pArcR,
                              startDeg: zeroDeg - 2.0 - regSpan, endDeg: zeroDeg - 2.0,
                              color: regenGreen, width: pArcW * 0.82)
        }

        let pHubR = 64.5 * pds
        Self.colorRGB(4, 5, 8).setFill()
        UIBezierPath(ovalIn: CGRect(x: pCx - pHubR, y: pCy - pHubR, width: pHubR * 2, height: pHubR * 2)).fill()
        Self.drawMachinedChromeBezel(ctx: ctx, center: CGPoint(x: pCx, y: pCy), radius: pHubR + 1.0 * pds,
                                     outerWidth: max(1.5, 2.2 * pds), withTopBloom: false)
        Self.drawMachinedChromeBezel(ctx: ctx, center: CGPoint(x: pCx, y: pCy), radius: pOuterR,
                                     outerWidth: max(2.2, 4.4 * pds), withTopBloom: true)

        let pTitle = (powerReady && powerWatts < -35) ? "动能回收" : "实时功率"
        let pValStr = powerReady ? "\(Int(powerWatts.rounded()))" : "--"
        let pValCol: UIColor = regen ? regenGreen : (outFrac >= 0.76 ? dangerRed : txtPrimary)
        Self.drawSkewedText(pTitle, x: pCx, yCenter: pCy - 36 * pds, font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .center)
        Self.drawSkewedText(pValStr, x: pCx, yCenter: pCy - 1 * pds, font: Self.digitFont(36 * pds), color: pValCol, anchor: .center, glowColor: pValCol.withAlphaComponent(0.24), glowBlur: 8)
        Self.drawSkewedText("W", x: pCx, yCenter: pCy + 28 * pds, font: Self.labelFont(14, weight: .bold), color: txtSecondary, anchor: .center)
        Self.drawSkewedText("\(Int(pScaleW)) W", x: pCx, yCenter: pCy + 46 * pds, font: Self.digitFont(12), color: txtMuted.withAlphaComponent(0.85), anchor: .center)

        // 3. 左右对称金属数据栈
        let lMinX: CGFloat = 34
        let lMaxX: CGFloat = mainCx - mainOuterR - 22
        let rMinX: CGFloat = mainCx + mainOuterR + 22
        let rMaxX: CGFloat = W - 34
        let stackTop: CGFloat = 330
        let stackBot = footerTop - 16
        let stackH = stackBot - stackTop
        let r1LblY = stackTop + stackH * 0.08
        let r1ValY = stackTop + stackH * 0.27
        let div1Y = stackTop + stackH * 0.43
        let r2Y = stackTop + stackH * 0.57
        let div2Y = stackTop + stackH * 0.71
        let r3Y = stackTop + stackH * 0.87

        // 左下：极速 / 均速 / 里程 / 胎压
        let avgSpeed = speedReady && maxSpeed > 0 ? Int((maxSpeed * 0.46).rounded()) : 0
        Self.drawSkewedText("极速", x: lMinX, yCenter: r1LblY, font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .left)
        Self.drawSkewedText(maxSpeed > 0 ? String(format: "%.0f", maxSpeed) : "--", x: lMinX, yCenter: r1ValY, font: Self.digitFont(28), color: txtPrimary, anchor: .left)
        Self.drawSkewedText("均速", x: lMaxX, yCenter: r1LblY, font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .right)
        Self.drawSkewedText(avgSpeed > 0 ? "\(avgSpeed)" : "--", x: lMaxX, yCenter: r1ValY, font: Self.digitFont(28), color: txtPrimary, anchor: .right)

        Self.drawChromeDivider(ctx: ctx, x1: lMinX, x2: lMaxX, y: div1Y)
        let odoStr = telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "-- km"
        Self.drawSkewedText("总里程", x: lMinX, yCenter: r2Y, font: Self.labelFont(14, weight: .bold), color: txtMuted, anchor: .left)
        Self.drawSkewedText(odoStr, x: lMaxX, yCenter: r2Y, font: Self.digitFont(20), color: txtPrimary, anchor: .right)

        Self.drawChromeDivider(ctx: ctx, x1: lMinX, x2: lMaxX, y: div2Y)
        let tireSnap = AppTireSnapshotStore.shared.snapshot
        let fBarStr = tireSnap.frontBar.map { String(format: "%.1f", $0) } ?? "--"
        let rBarStr = tireSnap.rearBar.map { String(format: "%.1f", $0) } ?? "--"
        let fTempStr = tireSnap.frontTemp.map { String(format: "%.0f℃", $0) } ?? "--"
        let rTempStr = tireSnap.rearTemp.map { String(format: "%.0f℃", $0) } ?? "--"
        let rowFY = div2Y + (stackBot - div2Y) * 0.34
        let rowRY = div2Y + (stackBot - div2Y) * 0.78
        Self.colorRGB(246, 54, 72).setFill()
        UIBezierPath(ovalIn: CGRect(x: lMinX, y: rowFY - 3, width: 6, height: 6)).fill()
        UIBezierPath(ovalIn: CGRect(x: lMinX, y: rowRY - 3, width: 6, height: 6)).fill()
        Self.drawSkewedText("F  \(fBarStr) bar", x: lMinX + 12, yCenter: rowFY, font: Self.digitFont(16), color: txtPrimary, anchor: .left)
        Self.drawSkewedText(fTempStr, x: lMaxX, yCenter: rowFY, font: Self.digitFont(15), color: txtSecondary, anchor: .right)
        Self.drawSkewedText("R  \(rBarStr) bar", x: lMinX + 12, yCenter: rowRY, font: Self.digitFont(16), color: txtPrimary, anchor: .left)
        Self.drawSkewedText(rTempStr, x: lMaxX, yCenter: rowRY, font: Self.digitFont(15), color: txtSecondary, anchor: .right)

        // 右下：电量 / 电压 / 续航（优先真实预估）/ 峰值功率
        let socStr = batteryFresh ? telemetry.soc.map { String(format: "%.0f%%", min(100, max(0, $0))) } ?? "--" : "--"
        let voltStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--" : "--"
        let lowBat = batteryFresh && (telemetry.soc ?? 100) <= 20
        Self.drawSkewedText("电量", x: rMinX, yCenter: r1LblY, font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .left)
        Self.drawSkewedText(socStr, x: rMinX, yCenter: r1ValY, font: Self.digitFont(28), color: lowBat ? dangerRed : txtPrimary, anchor: .left)
        Self.drawSkewedText("电压", x: rMaxX, yCenter: r1LblY, font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .right)
        Self.drawSkewedText(voltStr, x: rMaxX, yCenter: r1ValY, font: Self.digitFont(23), color: txtSecondary, anchor: .right)

        Self.drawChromeDivider(ctx: ctx, x1: rMinX, x2: rMaxX, y: div1Y)
        let effRange = resolveOverlayPillRange(telemetry: telemetry, now: now)
        let rangeText = effRange.map { String(format: "%.1f km", max(0, $0.km)) } ?? "--"
        Self.drawSkewedText("续航", x: rMinX, yCenter: r2Y, font: Self.labelFont(14, weight: .bold), color: Self.colorRGB(242, 104, 118), anchor: .left)
        Self.drawSkewedText(rangeText, x: rMaxX, yCenter: r2Y, font: Self.digitFont(21), color: Self.colorRGB(255, 96, 112), anchor: .right)

        Self.drawChromeDivider(ctx: ctx, x1: rMinX, x2: rMaxX, y: div2Y)
        Self.drawSkewedText("峰值", x: rMinX, yCenter: r3Y, font: Self.labelFont(14, weight: .bold), color: txtMuted, anchor: .left)
        Self.drawSkewedText("\(Int(peakPowerW.rounded())) W", x: rMaxX, yCenter: r3Y, font: Self.digitFont(21), color: Self.colorRGB(255, 76, 92), anchor: .right)

        // 4. 中央 3D 金属拉丝红针速度主表
        let ds = mainOuterR / 183.0
        let trackOuterR = 175.5 * ds
        let trackInnerR = 104.5 * ds
        let hubR = 101.0 * ds
        let startDeg: CGFloat = 140.0
        let sweepDeg: CGFloat = 260.0
        let endDeg = startDeg + sweepDeg
        let redStartFrac: CGFloat = 0.80
        let redStartDeg = startDeg + sweepDeg * redStartFrac
        let scaleKmh: CGFloat = max(80, maxSpeed >= 80 ? 120 : 80)
        let speedFrac = max(0, min(1, CGFloat(speedKmh) / scaleKmh))
        let redlineGlow = speedFrac >= redStartFrac ? min(1, (speedFrac - redStartFrac) / 0.2) : 0

        ctx.saveGState()
        UIBezierPath(ovalIn: CGRect(x: mainCx - mainOuterR, y: mainCy - mainOuterR, width: mainOuterR * 2, height: mainOuterR * 2)).addClip()
        Self.drawRadialGradient(ctx: ctx,
                                center: CGPoint(x: mainCx, y: mainCy),
                                radius: mainOuterR,
                                colors: [Self.colorRGB(3, 4, 7),
                                         Self.colorRGB(12, 15, 21),
                                         Self.colorRGB(26, 32, 42),
                                         Self.colorRGB(13, 16, 22)],
                                locations: [0.0, 0.56, 0.87, 1.0])
        ctx.restoreGState()

        // 红色警告扇区（径向渐变）
        let redWedge = Self.annularWedgePath(center: CGPoint(x: mainCx, y: mainCy),
                                             innerR: hubR + 2 * ds, outerR: trackOuterR,
                                             startDeg: redStartDeg, endDeg: endDeg)
        ctx.saveGState()
        redWedge.addClip()
        Self.drawRadialGradient(ctx: ctx,
                                center: CGPoint(x: mainCx, y: mainCy),
                                radius: trackOuterR + 1,
                                colors: [Self.colorRGB(60, 4, 10, 0.0),
                                         Self.colorRGB(124, 8, 20, 0.42 + redlineGlow * 0.25),
                                         Self.colorRGB(196, 14, 30, 0.74 + redlineGlow * 0.22),
                                         Self.colorRGB(246, 24, 42, 0.94)],
                                locations: [0.56, 0.68, 0.87, 1.0])
        ctx.restoreGState()

        Self.strokeArcDeg(ctx: ctx, center: CGPoint(x: mainCx, y: mainCy), radius: trackOuterR - 3.5 * ds,
                          startDeg: redStartDeg, endDeg: endDeg,
                          color: Self.colorRGB(255, 26, 46, 0.98), width: max(2.5, 7.0 * ds))

        let needleDeg = startDeg + speedFrac * sweepDeg
        if speedFrac > 0.008 {
            let trailCol = speedFrac >= redStartFrac ? Self.colorRGB(255, 46, 64, 0.62) : Self.colorRGB(226, 236, 255, 0.36)
            Self.strokeArcDeg(ctx: ctx, center: CGPoint(x: mainCx, y: mainCy), radius: trackOuterR - 1.5 * ds,
                              startDeg: startDeg, endDeg: needleDeg, color: trailCol, width: max(1.6, 3.2 * ds))
        }

        // 精密刻度与斜体背光数字
        let majorStep = scaleKmh >= 120 ? 20 : 10
        let majorCount = max(4, Int(scaleKmh) / majorStep)
        let subDivs = 5
        let totalTicks = majorCount * subDivs
        for idx in 0...totalTicks {
            let frac = CGFloat(idx) / CGFloat(totalTicks)
            let rad = (startDeg + frac * sweepDeg) * .pi / 180.0
            let cosA = cos(rad), sinA = sin(rad)
            let isMajor = (idx % subDivs == 0)
            let inRed = frac >= redStartFrac - 0.001
            let tick = UIBezierPath()
            if isMajor {
                tick.move(to: CGPoint(x: mainCx + cosA * 158 * ds, y: mainCy + sinA * 158 * ds))
                tick.addLine(to: CGPoint(x: mainCx + cosA * trackOuterR, y: mainCy + sinA * trackOuterR))
                tick.lineWidth = max(1.6, 2.8 * ds)
                Self.colorRGB(250, 252, 255).setStroke()
                tick.stroke()

                let numVal = (idx / subDivs) * majorStep
                let numR = 135.5 * ds
                let numSz = max(12, (majorCount >= 10 ? 19.5 : 23.0) * ds)
                Self.drawSkewedText("\(numVal)",
                                    x: mainCx + cosA * numR,
                                    yCenter: mainCy + sinA * numR,
                                    font: Self.digitFont(numSz),
                                    color: Self.colorRGB(244, 248, 255),
                                    skew: 0.14, anchor: .center)
            } else {
                tick.move(to: CGPoint(x: mainCx + cosA * 166.5 * ds, y: mainCy + sinA * 166.5 * ds))
                tick.addLine(to: CGPoint(x: mainCx + cosA * trackOuterR, y: mainCy + sinA * trackOuterR))
                tick.lineWidth = max(1.4, 1.5 * ds)
                (inRed ? Self.colorRGB(255, 128, 138, 0.82) : Self.colorRGB(186, 198, 218, 0.50)).setStroke()
                tick.stroke()
            }
        }

        Self.drawMachinedChromeBezel(ctx: ctx, center: CGPoint(x: mainCx, y: mainCy), radius: mainOuterR,
                                     outerWidth: max(2.4, 5.4 * ds), withTopBloom: true)

        // 外缘发光红色指针
        let nRad = needleDeg * .pi / 180.0
        let cosN = cos(nRad), sinN = sin(nRad)
        let px = -sinN, py = cosN
        let baseR = trackInnerR - 1.5 * ds
        let tipR = trackOuterR - 0.5 * ds
        let baseHW = max(1.8, 3.6 * ds)
        let tipHW = max(1.0, 1.4 * ds)
        let needle = UIBezierPath()
        needle.move(to: CGPoint(x: mainCx + cosN * baseR + px * baseHW, y: mainCy + sinN * baseR + py * baseHW))
        needle.addLine(to: CGPoint(x: mainCx + cosN * tipR + px * tipHW, y: mainCy + sinN * tipR + py * tipHW))
        needle.addLine(to: CGPoint(x: mainCx + cosN * tipR - px * tipHW, y: mainCy + sinN * tipR - py * tipHW))
        needle.addLine(to: CGPoint(x: mainCx + cosN * baseR - px * baseHW, y: mainCy + sinN * baseR - py * baseHW))
        needle.close()
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 12 * ds, color: Self.colorRGB(255, 20, 40, 0.95).cgColor)
        Self.colorRGB(255, 26, 44).setFill()
        needle.fill()
        ctx.restoreGState()

        // 内嵌中心金属表盘
        ctx.saveGState()
        UIBezierPath(ovalIn: CGRect(x: mainCx - hubR, y: mainCy - hubR, width: hubR * 2, height: hubR * 2)).addClip()
        Self.drawRadialGradient(ctx: ctx,
                                center: CGPoint(x: mainCx, y: mainCy),
                                radius: hubR,
                                colors: [Self.colorRGB(18, 23, 32, 0.65),
                                         Self.colorRGB(8, 10, 15, 0.94),
                                         Self.colorRGB(3, 4, 7)],
                                locations: [0.0, 0.66, 1.0])
        ctx.restoreGState()
        Self.drawMachinedChromeBezel(ctx: ctx, center: CGPoint(x: mainCx, y: mainCy), radius: hubR + 2 * ds,
                                     outerWidth: max(1.6, 3.0 * ds), withTopBloom: false)

        // 斜红标 + 品牌字样
        let badgeY = mainCy - 62 * ds
        let slash = UIBezierPath()
        slash.move(to: CGPoint(x: mainCx - 48 * ds, y: badgeY - 7 * ds))
        slash.addLine(to: CGPoint(x: mainCx - 36 * ds, y: badgeY - 7 * ds))
        slash.addLine(to: CGPoint(x: mainCx - 42 * ds, y: badgeY + 7 * ds))
        slash.addLine(to: CGPoint(x: mainCx - 54 * ds, y: badgeY + 7 * ds))
        slash.close()
        rubyRed.setFill()
        slash.fill()
        Self.drawSkewedText("Zeeho", x: mainCx - 28 * ds, yCenter: badgeY,
                            font: Self.labelFont(max(12, 15 * ds), weight: .heavy), color: txtPrimary, skew: 0.16, anchor: .left)
        Self.drawSkewedText("km/h", x: mainCx, yCenter: mainCy - 40 * ds,
                            font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .center)

        // 金属拉丝渐变大字速度
        let speedText = speedReady ? "\(Int(speedKmh.rounded()))" : "--"
        let speedFontSz = (speedText.count >= 3 ? 82 : 98) * ds
        Self.drawGradientText(speedText, x: mainCx, yCenter: mainCy + 8 * ds,
                              font: Self.digitFont(speedFontSz),
                              colors: [.white, Self.colorRGB(244, 248, 255), Self.colorRGB(196, 208, 226)],
                              glowColor: Self.colorRGB(210, 228, 255, 0.26))

        let modeText: String
        let modeCol: UIColor
        if regen {
            modeText = "动能回收"
            modeCol = regenGreen
        } else if redlineGlow > 0.30 {
            modeText = "全速爆发"
            modeCol = dangerRed
        } else if motorFresh && telemetry.isCruise {
            modeText = "巡航模式"
            modeCol = txtSecondary
        } else if speedKmh > 1.5 {
            modeText = motorFresh ? "\(telemetry.driveMode.description)模式" : "行驶中"
            modeCol = txtSecondary
        } else {
            modeText = "待命就绪"
            modeCol = txtMuted
        }
        Self.drawSkewedText(modeText, x: mainCx, yCenter: mainCy + 60 * ds,
                            font: Self.labelFont(15, weight: .heavy), color: modeCol, anchor: .center)

        // 5. 底部金属拉丝状态条
        let barRect = CGRect(x: 0, y: footerTop, width: W, height: footerH)
        Self.drawLinearGradient(ctx: ctx, rect: barRect,
                                start: CGPoint(x: W * 0.5, y: footerTop),
                                end: CGPoint(x: W * 0.5, y: H),
                                colors: [Self.colorRGB(22, 26, 35),
                                         Self.colorRGB(10, 12, 17),
                                         Self.colorRGB(3, 4, 6)],
                                locations: [0.0, 0.22, 1.0])
        Self.drawLinearGradient(ctx: ctx,
                                rect: CGRect(x: 24, y: footerTop - 1, width: W - 48, height: 2.4),
                                start: CGPoint(x: 24, y: footerTop),
                                end: CGPoint(x: W - 24, y: footerTop),
                                colors: [Self.colorRGB(86, 96, 114, 0.16),
                                         Self.colorRGB(196, 208, 228, 0.72),
                                         Self.colorRGB(250, 252, 255, 0.96),
                                         Self.colorRGB(196, 208, 228, 0.72),
                                         Self.colorRGB(86, 96, 114, 0.16)],
                                locations: [0.0, 0.24, 0.50, 0.76, 1.0])

        let barY = barRect.midY + 1
        let dotCol: UIColor = connected ? Self.kelp : (boundName != nil ? Self.amber : Self.ash)
        let statusLbl: String = connected ? (telemetry.hasFault ? "故障告警" : "OBD 实时数据") : (boundName != nil ? "连接中…" : "未连接 OBD")
        dotCol.setFill()
        UIBezierPath(ovalIn: CGRect(x: 34, y: barY - 4, width: 8, height: 8)).fill()
        Self.drawSkewedText(statusLbl, x: 48, yCenter: barY, font: Self.labelFont(14, weight: .bold), color: txtSecondary, anchor: .left)
        Self.drawSkewedText(Self.formattedClock(), x: W * 0.5, yCenter: barY,
                            font: Self.digitFont(24), color: txtPrimary, anchor: .center,
                            glowColor: Self.colorRGB(210, 226, 255, 0.18), glowBlur: 6)
        Self.drawSkewedText("Zeeho SPORT", x: W - 34, yCenter: barY,
                            font: Self.labelFont(13, weight: .bold), color: txtMuted, anchor: .right)
    }

    // MARK: - 31-sixstars-六星通缉 SIX STARS (1:1 原版直绘 + 内置双场景原画)

    func drawNativeSixStarsTheme(rect: CGRect,
                                 spec: DashboardClusterSpec,
                                 telemetry: ZeehoVehicleTelemetry,
                                 connected: Bool,
                                 boundName: String?,
                                 now: TimeInterval,
                                 displaySpeed: Double,
                                 displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let W = rect.width
        let H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let speedKmh = speedReady ? max(0, displaySpeed) : 0
        let powerW = powerReady ? displayPowerKw * 1000.0 : 0

        Self.nativeStatsLock.lock()
        if speedReady && speedKmh > Self.nativeSixStarsMaxSpeedKmh { Self.nativeSixStarsMaxSpeedKmh = speedKmh }
        let maxSpeed = Self.nativeSixStarsMaxSpeedKmh
        Self.nativeStatsLock.unlock()

        let hour = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: now))
        let isNight = (hour >= 19 || hour < 6)
        let scenePrefix = isNight ? "sixstars_midnight" : "sixstars_coast"
        let skyTop = isNight ? Self.colorRGB(24, 18, 62) : Self.colorRGB(127, 42, 107)
        let skyBot = isNight ? Self.colorRGB(15, 11, 34) : Self.colorRGB(37, 17, 44)
        let cream = Self.colorRGB(249, 237, 212)
        let darkPurple = Self.colorRGB(27, 13, 32)
        let emptyCell = Self.colorRGB(75, 32, 85)
        let hotPink = Self.colorRGB(255, 57, 121)

        // 1. 迈阿密落日 / 午夜海岸原画层（缩放适配 1024×600，保留原版 8/792 像素无缝搭接）
        let artRect = CGRect(x: 0, y: 0, width: W, height: 420)
        Self.drawLinearGradient(ctx: ctx, rect: artRect,
                                start: CGPoint(x: W * 0.5, y: 0),
                                end: CGPoint(x: W * 0.5, y: artRect.maxY),
                                colors: [skyTop, skyBot], locations: [0.0, 1.0])

        ctx.saveGState()
        ctx.addRect(artRect)
        ctx.clip()
        let artW = W * 1.075
        let artH = artW * (466.0 / 792.0)
        let artY = -artH * 0.19
        let tileW = artW * (400.0 / 792.0)
        let tileStep = artW * (392.0 / 792.0)
        if let leftImg = Self.loadSixStarsAsset("\(scenePrefix)_left") {
            leftImg.draw(in: CGRect(x: 0, y: artY, width: tileW, height: artH))
        }
        if let rightImg = Self.loadSixStarsAsset("\(scenePrefix)_right") {
            rightImg.draw(in: CGRect(x: tileStep, y: artY, width: tileW, height: artH))
        }
        // 顶部暗角压暗，保证六星通缉星标醒目
        Self.drawLinearGradient(ctx: ctx,
                                rect: CGRect(x: 0, y: 0, width: W, height: 74),
                                start: CGPoint(x: W * 0.5, y: 0),
                                end: CGPoint(x: W * 0.5, y: 74),
                                colors: [Self.colorRGB(22, 8, 25, 0.66), Self.colorRGB(22, 8, 25, 0.0)],
                                locations: [0.0, 1.0])
        ctx.restoreGState()

        // 2. 右上角六星通缉标识（随车速点亮 1~6 星）
        let litStars: Int = speedKmh < 2 ? 0 : min(6, max(1, Int(ceil(speedKmh / 16.0))))
        let starStartX = W - 248
        for i in 0..<6 {
            let sx = starStartX + CGFloat(i) * 38
            let sy: CGFloat = 18
            let starSize: CGFloat = 34
            Self.drawSixWantedStar(ctx: ctx, x: sx, y: sy, size: starSize, lit: i < litStars)
        }

        // 3. 原版六星通缉斜切紫黑仪表座舱 Deck (shape0)
        let deck = UIBezierPath()
        deck.move(to: CGPoint(x: 0, y: 331))
        deck.addLine(to: CGPoint(x: 228, y: 331))
        deck.addLine(to: CGPoint(x: 302, y: 265))
        deck.addQuadCurve(to: CGPoint(x: 314, y: 263), controlPoint: CGPoint(x: 306, y: 263))
        deck.addLine(to: CGPoint(x: 624, y: 263))
        deck.addLine(to: CGPoint(x: 643, y: 271))
        deck.addLine(to: CGPoint(x: 666, y: 298))
        deck.addLine(to: CGPoint(x: 666, y: 306))
        deck.addLine(to: CGPoint(x: 653, y: 340))
        deck.addLine(to: CGPoint(x: 752, y: 348))
        deck.addLine(to: CGPoint(x: 800, y: 404))
        deck.addLine(to: CGPoint(x: 1024, y: 404))
        deck.addLine(to: CGPoint(x: 1024, y: 600))
        deck.addLine(to: CGPoint(x: 0, y: 600))
        deck.close()
        darkPurple.setFill()
        deck.fill()

        // 4. 左侧「本次最高车速」
        Self.drawSkewedText("本次最高车速", x: 28, yCenter: 365, font: Self.labelFont(19, weight: .heavy), color: cream.withAlphaComponent(0.78), skew: 0.16, anchor: .left)
        let maxStr = maxSpeed > 0 ? String(format: "%.0f", maxSpeed) : "--"
        Self.drawSkewedText(maxStr, x: 28, yCenter: 408, font: Self.digitFont(46), color: cream, skew: 0.16, anchor: .left)
        Self.drawSkewedText("km/h", x: 28 + (maxStr.count >= 3 ? 100 : 72), yCenter: 414, font: Self.labelFont(19, weight: .heavy), color: cream, skew: 0.16, anchor: .left)

        // 5. 中央巨型斜体速度 + km/h + 三色竞速条
        let speedStr = speedReady ? "\(Int(speedKmh.rounded()))" : "--"
        let speedFontSz: CGFloat = speedStr.count >= 3 ? 132 : 162
        Self.drawSkewedText(speedStr, x: 446, yCenter: 356,
                            font: Self.digitFont(speedFontSz), color: cream, skew: 0.18, anchor: .center)
        Self.drawSkewedText("km/h", x: 646, yCenter: 374,
                            font: Self.labelFont(34, weight: .heavy), color: cream, skew: 0.18, anchor: .left)
        let stripeColors: [UIColor] = [hotPink, Self.colorRGB(255, 118, 56), Self.colorRGB(255, 206, 48)]
        for i in 0..<3 {
            let bx = 640 + CGFloat(i) * 32
            let by: CGFloat = 402
            Self.drawSixCell(x: bx, y: by, w: 24, h: 12, lean: 9, fraction: 1.0, ink: stripeColors[i], empty: emptyCell)
        }

        // 6. 中部电量格条（6 格） + 实时功率格条（7 格）
        let socVal = batteryFresh ? max(0, min(100, telemetry.soc ?? 0)) : 0
        let socText = batteryFresh ? telemetry.soc.map { String(format: "%.0f%%", min(100, max(0, $0))) } ?? "--" : "--"
        Self.drawSkewedText("⚡", x: 34, yCenter: 475, font: Self.labelFont(24, weight: .heavy), color: hotPink, anchor: .left)
        let batOutline = UIBezierPath()
        batOutline.move(to: CGPoint(x: 84, y: 460))
        batOutline.addLine(to: CGPoint(x: 235, y: 460))
        batOutline.addLine(to: CGPoint(x: 223, y: 492))
        batOutline.addLine(to: CGPoint(x: 72, y: 492))
        batOutline.close()
        batOutline.lineWidth = 2.6
        cream.setStroke()
        batOutline.stroke()
        for i in 0..<6 {
            let cellFrac = max(0, min(1, socVal * 0.06 - Double(i)))
            Self.drawSixCell(x: 84 + CGFloat(i) * 23, y: 466, w: 19, h: 20, lean: 10,
                             fraction: CGFloat(cellFrac), ink: Self.colorRGB(255, 56, 120), empty: emptyCell)
        }
        Self.drawSkewedText(socText, x: 254, yCenter: 476, font: Self.digitFont(36), color: cream, skew: 0.16, anchor: .left)

        // 斜线分隔
        Self.drawSixSlash(x: 392, y: 464, length: 28, cream: cream)

        // 功率值 + 7 格动态色块
        let pText = powerReady ? "\(Int(powerW.rounded())) W" : "-- W"
        let pTint = regen ? Self.colorRGB(191, 157, 255) : cream
        Self.drawSkewedText("⚡", x: 432, yCenter: 476, font: Self.labelFont(22, weight: .heavy), color: regen ? Self.colorRGB(191, 157, 255) : Self.colorRGB(56, 224, 210), anchor: .left)
        Self.drawSkewedText(pText, x: 468, yCenter: 476, font: Self.digitFont(34), color: pTint, skew: 0.16, anchor: .left)
        let pFrac = powerReady ? max(0, min(1, CGFloat(abs(powerW)) / 3500.0)) : 0
        let cellX: [CGFloat] = [648, 686, 723, 757, 789, 826, 864]
        let cellW: [CGFloat] = [34, 33, 32, 31, 33, 33, 34]
        let pTints: [UIColor] = [
            Self.colorRGB(255, 57, 121), Self.colorRGB(255, 57, 121), Self.colorRGB(255, 66, 123),
            Self.colorRGB(255, 84, 127), Self.colorRGB(255, 127, 142), Self.colorRGB(255, 156, 175), Self.colorRGB(255, 156, 175)
        ]
        for i in 0..<7 {
            let cf = max(0, min(1, pFrac * 7.0 - CGFloat(i)))
            Self.drawSixCell(x: cellX[i], y: 469, w: cellW[i], h: 22, lean: 12,
                             fraction: cf, ink: regen ? Self.colorRGB(191, 157, 255) : pTints[i], empty: emptyCell)
        }

        // 7. 底部 CREAM 细线 + 多指标 HUD 底栏
        let line = UIBezierPath()
        line.move(to: CGPoint(x: 17, y: 510.5))
        line.addLine(to: CGPoint(x: 990, y: 510.5))
        line.lineWidth = 1.8
        cream.setStroke()
        line.stroke()

        // 电压
        let voltStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--" : "--"
        Self.drawSkewedText(voltStr, x: 46, yCenter: 547, font: Self.digitFont(24), color: cream, skew: 0.16, anchor: .left)
        Self.drawSixSlash(x: 148, y: 531, length: 28, cream: cream)

        // 续航（优先手机端 BMS 真实续航预估）
        let effRange = resolveOverlayPillRange(telemetry: telemetry, now: now)
        let rangeStr = effRange.map { String(format: "%.1f km", max(0, $0.km)) } ?? "--"
        Self.drawSkewedText("续航", x: 186, yCenter: 531, font: Self.labelFont(14, weight: .heavy), color: cream.withAlphaComponent(0.85), skew: 0.16, anchor: .left)
        Self.drawSkewedText(rangeStr, x: 186, yCenter: 553, font: Self.digitFont(22), color: cream, skew: 0.16, anchor: .left)
        Self.drawSixSlash(x: 296, y: 531, length: 28, cream: cream)

        // 粉色斜切档位牌
        let gearBadge = UIBezierPath()
        gearBadge.move(to: CGPoint(x: 327, y: 533))
        gearBadge.addQuadCurve(to: CGPoint(x: 337, y: 528), controlPoint: CGPoint(x: 330, y: 528))
        gearBadge.addLine(to: CGPoint(x: 388, y: 528))
        gearBadge.addQuadCurve(to: CGPoint(x: 390, y: 534), controlPoint: CGPoint(x: 393, y: 528))
        gearBadge.addLine(to: CGPoint(x: 376, y: 559))
        gearBadge.addQuadCurve(to: CGPoint(x: 367, y: 565), controlPoint: CGPoint(x: 374, y: 565))
        gearBadge.addLine(to: CGPoint(x: 320, y: 565))
        gearBadge.addQuadCurve(to: CGPoint(x: 318, y: 559), controlPoint: CGPoint(x: 314, y: 565))
        gearBadge.close()
        Self.colorRGB(255, 87, 125).setFill()
        gearBadge.fill()

        let gearLabel: String = {
            if motorFresh, let g = telemetry.driveGear, !g.isEmpty { return g }
            return motorFresh ? String(telemetry.driveMode.description.prefix(1)) : "S"
        }()
        Self.drawSkewedText(gearLabel, x: 354, yCenter: 547, font: Self.digitFont(32), color: darkPurple, skew: 0.19, anchor: .center)
        Self.drawSixSlash(x: 406, y: 531, length: 28, cream: cream)

        // 前后胎压
        let tireSnap = AppTireSnapshotStore.shared.snapshot
        let fP = tireSnap.frontBar.map { String(format: "%.1f", $0) } ?? "--"
        let rP = tireSnap.rearBar.map { String(format: "%.1f", $0) } ?? "--"
        let fT = tireSnap.frontTemp.map { String(format: "%.0f℃", $0) } ?? "--"
        let rT = tireSnap.rearTemp.map { String(format: "%.0f℃", $0) } ?? "--"
        Self.drawSkewedText("F \(fP)", x: 432, yCenter: 546, font: Self.digitFont(20), color: cream, skew: 0.16, anchor: .left)
        Self.drawSkewedText(fT, x: 510, yCenter: 547, font: Self.digitFont(15), color: cream.withAlphaComponent(0.85), skew: 0.16, anchor: .left)
        Self.drawSixSlash(x: 574, y: 531, length: 28, cream: cream)
        Self.drawSkewedText("R \(rP)", x: 594, yCenter: 546, font: Self.digitFont(20), color: cream, skew: 0.16, anchor: .left)
        Self.drawSkewedText(rT, x: 656, yCenter: 547, font: Self.digitFont(15), color: cream.withAlphaComponent(0.85), skew: 0.16, anchor: .left)
        Self.drawSixSlash(x: 716, y: 531, length: 28, cream: cream)

        // 总里程
        let tripStr = telemetry.tripKm.map { String(format: "%.0f km", $0) } ?? "-- km"
        Self.drawSkewedText("里程", x: 744, yCenter: 531, font: Self.labelFont(14, weight: .heavy), color: cream.withAlphaComponent(0.85), skew: 0.16, anchor: .left)
        Self.drawSkewedText(tripStr, x: 744, yCenter: 553, font: Self.digitFont(21), color: cream, skew: 0.16, anchor: .left)
        Self.drawSixSlash(x: 862, y: 531, length: 28, cream: cream)

        // 时钟
        Self.drawSkewedText(Self.formattedClock(), x: 904, yCenter: 547, font: Self.digitFont(26), color: cream, skew: 0.16, anchor: .left)
    }

    // MARK: - Six Stars Helpers

    private static func drawSixCell(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat,
                                    lean: CGFloat, fraction: CGFloat,
                                    ink: UIColor, empty: UIColor) {
        let cell = UIBezierPath()
        cell.move(to: CGPoint(x: x + lean, y: y))
        cell.addLine(to: CGPoint(x: x + lean + w, y: y))
        cell.addLine(to: CGPoint(x: x + w, y: y + h))
        cell.addLine(to: CGPoint(x: x, y: y + h))
        cell.close()
        empty.setFill()
        cell.fill()

        if fraction > 0.001 {
            let f = max(0, min(1, fraction))
            let active = UIBezierPath()
            active.move(to: CGPoint(x: x + lean, y: y))
            active.addLine(to: CGPoint(x: x + lean + w * f, y: y))
            active.addLine(to: CGPoint(x: x + w * f, y: y + h))
            active.addLine(to: CGPoint(x: x, y: y + h))
            active.close()
            ink.setFill()
            active.fill()
        }
    }

    private static func drawSixSlash(x: CGFloat, y: CGFloat, length: CGFloat, cream: UIColor) {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: x + length * 0.38, y: y))
        p.addLine(to: CGPoint(x: x, y: y + length))
        p.lineWidth = 1.65
        cream.withAlphaComponent(0.64).setStroke()
        p.stroke()
    }

    private static func drawSixWantedStar(ctx: CGContext, x: CGFloat, y: CGFloat, size: CGFloat, lit: Bool) {
        let s = size / 64.0
        let pts: [(CGFloat, CGFloat)] = [
            (32, 5), (40, 24), (60, 25), (45, 39), (50, 58),
            (32, 47), (14, 58), (19, 39), (4, 25), (24, 24)
        ]
        let star = UIBezierPath()
        for (i, pt) in pts.enumerated() {
            let p = CGPoint(x: x + pt.0 * s, y: y + pt.1 * s)
            if i == 0 { star.move(to: p) } else { star.addLine(to: p) }
        }
        star.close()

        ctx.saveGState()
        if lit {
            drawRadialGradient(ctx: ctx,
                               center: CGPoint(x: x + 32 * s, y: y + 32 * s),
                               radius: 34 * s,
                               colors: [colorRGB(255, 57, 121, 0.35), colorRGB(255, 57, 121, 0.0)],
                               locations: [0.0, 1.0])
            colorRGB(232, 40, 66).setFill()
            star.fill()
            colorRGB(249, 237, 212).setStroke()
            star.lineWidth = 4.2 * s
        } else {
            colorRGB(159, 24, 34).setFill()
            star.fill()
            colorRGB(57, 52, 56).setStroke()
            star.lineWidth = 3.4 * s
        }
        star.lineJoinStyle = .round
        star.stroke()
        ctx.restoreGState()
    }
}
