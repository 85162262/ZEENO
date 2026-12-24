import UIKit

// MARK: - 1:1 原版直绘：风格 / 复古 / 超跑 / 极简系主题（14 套）
// 包含：11-warp, 13-aurorachord, 14-puremap, 17-windline, 18-orbitalpost,
//       19-moon, 20-lightdots, 21-pocketarcade, 22-coinop, 23-chromaflux,
//       24-studio4580012345, 25-asuka, 29-papaya720, 30-outproud

extension ZeehoUltraRenderer {

    // MARK: - 11-warp 曲速穿梭

    func drawNativeWarpTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                             now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let cyan = Self.ntHex("#38D8FF")
        let purple = Self.ntHex("#A855F7")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#030816"), Self.ntHex("#071834"), Self.ntHex("#040814")])
        let center = CGPoint(x: 512, y: 215)
        // 六边形超空间隧道
        for layer in 0..<5 {
            let r: CGFloat = 110 + CGFloat(layer) * 90
            let p = UIBezierPath()
            for k in 0..<6 {
                let ang = CGFloat(k) * .pi / 3.0 + .pi / 6.0
                let pt = CGPoint(x: center.x + cos(ang) * r * 1.45, y: center.y + sin(ang) * r * 0.88)
                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.close()
            cyan.withAlphaComponent(0.10 + CGFloat(layer) * 0.04).setStroke()
            p.lineWidth = 1.5
            p.stroke()
        }
        Self.ntRadial(ctx: ctx, center: center, radius: 220, colors: [cyan.withAlphaComponent(0.24), .clear])
        Self.ntText(d.clock, x: 512, yCenter: 42, font: Self.digitFont(22), color: .white, anchor: .center)
        Self.ntText("● 实时", x: 34, yCenter: 42, font: Self.labelFont(13, weight: .bold), color: cyan)

        Self.ntArc(ctx: ctx, center: center, radius: 138, startDeg: 140, endDeg: 400, lineWidth: 10, color: cyan.withAlphaComponent(0.25))
        Self.ntArc(ctx: ctx, center: center, radius: 138, startDeg: 140,
                   endDeg: 140 + 260 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 10, color: cyan)
        Self.ntText(d.speedInt, x: center.x, yCenter: center.y - 6, font: Self.digitFont(118), color: .white, anchor: .center)
        Self.ntText("KM / H", x: center.x, yCenter: center.y + 58, font: Self.labelFont(15, weight: .bold), color: cyan, anchor: .center)

        // 中部渐变功率条
        Self.ntSegBar(rect: CGRect(x: 42, y: 340, width: 940, height: 34), count: 36,
                      fraction: CGFloat(min(1, abs(d.powerW) / 6000.0)), gap: 4,
                      colorAt: { i, n in
                          let f = CGFloat(i) / CGFloat(n)
                          return f < 0.5 ? cyan : purple
                      })

        // 底部四项
        let items: [(String, String, UIColor)] = [
            ("本次里程", "\(d.tripStr) km", .white),
            ("实时功率", "\(d.powerWStr) W", cyan),
            ("电量", d.socStr, Self.kelp),
            ("续航预估", d.rangeStr, .white)
        ]
        for (i, it) in items.enumerated() {
            let x = 148 + CGFloat(i) * 242
            Self.ntText(it.0, x: x, yCenter: 426, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#86A8C9"), anchor: .center)
            Self.ntText(it.1, x: x, yCenter: 468, font: Self.digitFont(30), color: it.2, anchor: .center)
        }
        Self.ntTpmsLine(d, x: 34, y: 548, labelColor: Self.ntHex("#86A8C9"), valueColor: .white)
        Self.ntText("挡位 \(d.gear) · 控温 \(d.ctrlTemp)", x: 984, yCenter: 548,
                    font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#86A8C9"), anchor: .right)
    }

    // MARK: - 13-aurorachord 极光弦澜

    func drawNativeAuroraChordTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                    now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let aqua = Self.ntHex("#4FE3FF")
        let mint = Self.ntHex("#38F2B0")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#030A14"), Self.ntHex("#0B2A3C"), Self.ntHex("#05121F")])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 420, y: 180), radius: 340, colors: [aqua.withAlphaComponent(0.22), .clear])

        // 流动弦波
        let phase = CGFloat(now.truncatingRemainder(dividingBy: 6.283))
        for layer in 0..<4 {
            let p = UIBezierPath()
            let baseY = 300 + CGFloat(layer) * 28
            for x in stride(from: 0, through: Int(d.W), by: 8) {
                let fx = CGFloat(x)
                let y = baseY + sin(fx * 0.006 + phase + CGFloat(layer) * 0.9) * (34 - CGFloat(layer) * 5)
                if x == 0 { p.move(to: CGPoint(x: fx, y: y)) } else { p.addLine(to: CGPoint(x: fx, y: y)) }
            }
            (layer % 2 == 0 ? aqua : mint).withAlphaComponent(0.45 - CGFloat(layer) * 0.08).setStroke()
            p.lineWidth = layer == 0 ? 3.5 : 2.0
            p.stroke()
        }

        Self.ntText("● 实时", x: 34, yCenter: 42, font: Self.labelFont(14, weight: .bold), color: mint)
        Self.ntText(d.clock, x: 790, yCenter: 42, font: Self.digitFont(24), color: .white, anchor: .center)

        Self.ntText(d.speedInt, x: 420, yCenter: 184, font: Self.digitFont(168), color: .white, anchor: .center)
        Self.ntText("km/h", x: 420, yCenter: 266, font: Self.labelFont(20, weight: .semibold), color: Self.ntHex("#BCEEFF"), anchor: .center)

        Self.ntText("\(d.powerWStr) W", x: 984, yCenter: 356, font: Self.digitFont(46), color: .white, anchor: .right)
        Self.ntText("挡位 \(d.gear) · \(d.modeText)", x: 984, yCenter: 404, font: Self.labelFont(15, weight: .bold), color: aqua, anchor: .right)

        Self.ntText("里程  \(d.tripStr) km", x: 34, yCenter: 486, font: Self.digitFont(24), color: .white)
        Self.ntText("续航  \(d.rangeStr)", x: 300, yCenter: 486, font: Self.digitFont(24), color: .white)
        Self.ntText("电量  \(d.socStr)", x: 600, yCenter: 486, font: Self.digitFont(24), color: mint)
        Self.ntText("电压  \(d.voltStr)", x: 984, yCenter: 486, font: Self.digitFont(24), color: aqua, anchor: .right)
        Self.ntTpmsLine(d, x: 34, y: 548, labelColor: Self.ntHex("#8EC4D8"), valueColor: .white)
    }

    // MARK: - 14-puremap 全屏地图

    func drawNativePureMapTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let ink = Self.ntHex("#141E2B")
        let muted = Self.ntHex("#637487")
        let route = Self.ntHex("#0F9D58")
        let blue = Self.ntHex("#1A73E8")

        // 浅色底图 + 道路网格
        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#F4F6F9"), Self.ntHex("#EBF0F5")])
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(14)
        for p in [(CGPoint(x: 240, y: 0), CGPoint(x: 860, y: 600)),
                  (CGPoint(x: 340, y: 400), CGPoint(x: 1024, y: 120)),
                  (CGPoint(x: 520, y: 0), CGPoint(x: 780, y: 600)),
                  (CGPoint(x: 300, y: 160), CGPoint(x: 1024, y: 380))] {
            ctx.move(to: p.0); ctx.addLine(to: p.1); ctx.strokePath()
        }
        // 高亮路线折线
        ctx.setStrokeColor(route.cgColor)
        ctx.setLineWidth(18)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: 680, y: 540))
        ctx.addLine(to: CGPoint(x: 680, y: 260))
        ctx.addLine(to: CGPoint(x: 520, y: 260))
        ctx.strokePath()

        // 左侧半透明信息栏
        Self.ntRoundRect(CGRect(x: 18, y: 18, width: 310, height: 564), radius: 22,
                         fill: UIColor.white.withAlphaComponent(0.92), stroke: Self.ntHex("#D5DEE8"), lineWidth: 1)
        Self.ntText(d.clock, x: 42, yCenter: 58, font: Self.digitFont(24), color: ink)
        Self.ntText("● 实时", x: 304, yCenter: 58, font: Self.labelFont(13, weight: .bold), color: route, anchor: .right)
        Self.ntText(d.speedInt, x: 112, yCenter: 152, font: Self.digitFont(112), color: ink, anchor: .center)
        Self.ntText("km/h", x: 196, yCenter: 184, font: Self.labelFont(18, weight: .bold), color: muted)

        Self.ntRoundRect(CGRect(x: 38, y: 244, width: 270, height: 92), radius: 14, fill: blue.withAlphaComponent(0.10))
        Self.ntText("挡位 \(d.gear) · \(d.modeText)", x: 56, yCenter: 276, font: Self.labelFont(18, weight: .bold), color: blue)
        Self.ntText("控温 \(d.ctrlTemp) · 电机 \(d.motorTemp)", x: 56, yCenter: 312, font: Self.labelFont(13, weight: .semibold), color: muted)

        Self.ntText("功率", x: 44, yCenter: 392, font: Self.labelFont(14, weight: .semibold), color: muted)
        Self.ntText("\(d.powerWStr) W", x: 304, yCenter: 392, font: Self.digitFont(28), color: ink, anchor: .right)
        Self.ntText("电量", x: 44, yCenter: 446, font: Self.labelFont(14, weight: .semibold), color: muted)
        Self.ntText(d.socStr, x: 304, yCenter: 446, font: Self.digitFont(28), color: route, anchor: .right)
        Self.ntText("续航", x: 44, yCenter: 500, font: Self.labelFont(14, weight: .semibold), color: muted)
        Self.ntText(d.rangeStr, x: 304, yCenter: 500, font: Self.digitFont(24), color: ink, anchor: .right)
        Self.ntText("F \(d.frontBar) / R \(d.rearBar) bar", x: 173, yCenter: 550, font: Self.labelFont(12, weight: .bold), color: muted, anchor: .center)
    }

    // MARK: - 17-windline 风切线

    func drawNativeWindlineTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                 now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let red = Self.ntHex("#FF3B30")
        let blue = Self.ntHex("#2563EB")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#03060E"), Self.ntHex("#07152D"), Self.ntHex("#02040A")])
        // 速度流线
        for i in 0..<8 {
            let p = UIBezierPath()
            let sy = 40 + CGFloat(i) * 52
            p.move(to: CGPoint(x: 0, y: sy + 60))
            p.addCurve(to: CGPoint(x: d.W, y: sy - 20),
                       controlPoint1: CGPoint(x: d.W * 0.35, y: sy + 10),
                       controlPoint2: CGPoint(x: d.W * 0.72, y: sy + 40))
            (i % 2 == 0 ? blue : red).withAlphaComponent(0.28).setStroke()
            p.lineWidth = i == 3 ? 6 : 2
            p.stroke()
        }

        // 右上大斜体速度
        Self.ntSkewText(d.speedInt, x: 560, yCenter: 190, font: Self.digitFont(196), color: .white, skew: -0.22, anchor: .center)
        Self.ntSkewText("km/h", x: 740, yCenter: 266, font: Self.labelFont(30, weight: .black), color: .white, skew: -0.22)

        // 中部红线与功率
        ctx.setFillColor(red.cgColor)
        ctx.fill(CGRect(x: 24, y: 342, width: 520, height: 6))
        Self.ntText("功率  +\(d.powerWStr) W", x: 960, yCenter: 356, font: Self.digitFont(36), color: red, anchor: .right)
        // 棋盘格条
        for i in 0..<18 {
            ctx.setFillColor((i % 2 == 0 ? UIColor.white : UIColor.clear).cgColor)
            ctx.fill(CGRect(x: 660 + CGFloat(i) * 18, y: 392, width: 16, height: 10))
            ctx.setFillColor((i % 2 == 1 ? UIColor.white : UIColor.clear).cgColor)
            ctx.fill(CGRect(x: 660 + CGFloat(i) * 18, y: 402, width: 16, height: 10))
        }

        let cols: [(String, String, UIColor)] = [
            ("挡位模式", "\(d.gear) · \(d.modeText)", red),
            ("当前时间", d.clock, .white),
            ("单程里程", "\(d.tripStr) km", .white),
            ("电量 / 续航", "\(d.socStr) · \(d.rangeStr)", Self.ntHex("#5CE1FF"))
        ]
        for (i, c) in cols.enumerated() {
            let x = 136 + CGFloat(i) * 250
            Self.ntText(c.0, x: x, yCenter: 468, font: Self.labelFont(13, weight: .semibold), color: Self.ntHex("#94A3B8"), anchor: .center)
            Self.ntText(c.1, x: x, yCenter: 506, font: Self.digitFont(26), color: c.2, anchor: .center)
        }
        Self.ntTpmsLine(d, x: 512, y: 558, labelColor: Self.ntHex("#94A3B8"), valueColor: .white, anchor: .center)
    }

    // MARK: - 18-orbitalpost 星轨邮局

    func drawNativeOrbitalPostTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                    now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let lav = Self.ntHex("#C084FC")
        let gold = Self.ntHex("#FDE047")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#0E0826"), Self.ntHex("#1E1248"), Self.ntHex("#09061A")])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 540, y: 270), radius: 290, colors: [lav.withAlphaComponent(0.28), .clear])

        // 星空点
        for i in 0..<42 {
            let sx = CGFloat((i * 197 + 43) % 1000) + 12
            let sy = CGFloat((i * 131 + 29) % 560) + 16
            let r: CGFloat = i % 5 == 0 ? 2.5 : 1.3
            (i % 4 == 0 ? gold : UIColor.white).withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: CGRect(x: sx, y: sy, width: r * 2, height: r * 2)).fill()
        }

        let c = CGPoint(x: 540, y: 268)
        Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: 135, endDeg: 405, lineWidth: 18, color: UIColor(white: 1, alpha: 0.12))
        Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: 135,
                   endDeg: 135 + 270 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 18, color: lav)
        Self.ntArc(ctx: ctx, center: c, radius: 170, startDeg: 135, endDeg: 405, lineWidth: 3, color: gold.withAlphaComponent(0.65))

        Self.ntSkewText(d.speedInt, x: c.x - 16, yCenter: c.y - 26, font: Self.digitFont(136), color: .white, skew: -0.14, anchor: .center)
        Self.ntText("km/h", x: c.x + 88, yCenter: c.y + 8, font: Self.labelFont(20, weight: .bold), color: lav)
        Self.ntText("+\(d.powerWStr) W", x: c.x, yCenter: c.y + 72, font: Self.digitFont(36), color: gold, anchor: .center)

        Self.ntText("当前时间", x: 56, yCenter: 446, font: Self.labelFont(13, weight: .semibold), color: lav)
        Self.ntText(d.clock, x: 56, yCenter: 486, font: Self.digitFont(40), color: gold)
        Self.ntText("续航预估", x: 966, yCenter: 280, font: Self.labelFont(13, weight: .semibold), color: lav, anchor: .right)
        Self.ntText(d.rangeStr, x: 966, yCenter: 318, font: Self.digitFont(30), color: gold, anchor: .right)
        Self.ntText("单程 \(d.tripStr) km", x: 966, yCenter: 374, font: Self.digitFont(24), color: .white, anchor: .right)
        Self.ntText("电量 \(d.socStr)", x: 966, yCenter: 422, font: Self.digitFont(24), color: Self.kelp, anchor: .right)
        Self.ntTpmsLine(d, x: 512, y: 552, labelColor: lav, valueColor: .white, anchor: .center)
    }

    // MARK: - 19-moon 月球

    func drawNativeMoonTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                             now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#020305"), Self.ntHex("#090B10"), Self.ntHex("#020305")])

        for i in 0..<48 {
            let sx = CGFloat((i * 211 + 17) % 1000) + 10
            let sy = CGFloat((i * 157 + 19) % 580) + 10
            UIColor(white: 1, alpha: i % 3 == 0 ? 0.65 : 0.25).setFill()
            UIBezierPath(ovalIn: CGRect(x: sx, y: sy, width: 2, height: 2)).fill()
        }

        // 月球圆盘
        let c = CGPoint(x: 512, y: 205)
        Self.ntRadial(ctx: ctx, center: c, radius: 196, colors: [UIColor(white: 1, alpha: 0.22), .clear])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: c.x - 24, y: c.y - 24), radius: 140,
                      colors: [Self.ntHex("#E5E7EB"), Self.ntHex("#9CA3AF"), Self.ntHex("#4B5563")])
        Self.ntArc(ctx: ctx, center: c, radius: 158, startDeg: 140, endDeg: 400, lineWidth: 5, color: UIColor(white: 1, alpha: 0.35))
        Self.ntArc(ctx: ctx, center: c, radius: 158, startDeg: 140,
                   endDeg: 140 + 260 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 5, color: .white)
        UIColor(white: 0.12, alpha: 0.62).setFill()
        UIBezierPath(ovalIn: CGRect(x: c.x - 98, y: c.y - 98, width: 196, height: 196)).fill()
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 8, font: Self.digitFont(98), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 44, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#D1D5DB"), anchor: .center)

        Self.ntText("\(d.powerWStr) W", x: 512, yCenter: 400, font: Self.digitFont(46), color: .white, anchor: .center)
        Self.ntTpmsLine(d, x: 512, y: 468, labelColor: Self.ntHex("#9CA3AF"), valueColor: .white, anchor: .center)

        let items: [(String, String, UIColor)] = [
            ("时间", d.clock, .white),
            ("里程", "\(d.tripStr) km", .white),
            ("电量", d.socStr, Self.kelp),
            ("续航", d.rangeStr, .white)
        ]
        for (i, it) in items.enumerated() {
            let x = 148 + CGFloat(i) * 242
            Self.ntText(it.0, x: x, yCenter: 516, font: Self.labelFont(12, weight: .semibold), color: Self.ntHex("#9CA3AF"), anchor: .center)
            Self.ntText(it.1, x: x, yCenter: 548, font: Self.digitFont(28), color: it.2, anchor: .center)
        }
    }

    // MARK: - 20-lightdots 光点

    func drawNativeLightDotsTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                  now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let amber = Self.ntHex("#FFB833")
        let hot = Self.ntHex("#FF7B1A")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#040302"), Self.ntHex("#0F0B04"), Self.ntHex("#040302")])
        let c = CGPoint(x: 512, y: 215)
        let sFrac = min(1.0, d.speed / 120.0)
        // 放射状 LED 点阵
        for ray in 0..<48 {
            let ang = CGFloat(ray) / 48.0 * 2.0 * .pi
            for ring in 0..<7 {
                let r: CGFloat = 132 + CGFloat(ring) * 28
                let px = c.x + cos(ang) * r * 1.45
                let py = c.y + sin(ang) * r * 0.90
                guard px > 10, px < d.W - 10, py > 10, py < 450 else { continue }
                let lit = Double(ring) / 7.0 < (0.3 + sFrac * 0.7)
                let col = lit ? (ring > 4 ? hot : amber) : UIColor(white: 1, alpha: 0.08)
                col.withAlphaComponent(lit ? (0.95 - CGFloat(ring) * 0.09) : 0.10).setFill()
                let dr: CGFloat = lit ? 4.2 : 2.6
                UIBezierPath(ovalIn: CGRect(x: px - dr, y: py - dr, width: dr * 2, height: dr * 2)).fill()
            }
        }
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 6, font: Self.digitFont(122), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 56, font: Self.labelFont(16, weight: .bold), color: amber, anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: 512, yCenter: 382, font: Self.digitFont(46), color: .white, anchor: .center)
        Self.ntTpmsLine(d, x: 512, y: 462, labelColor: amber, valueColor: .white, anchor: .center)

        let items: [(String, String, UIColor)] = [
            ("时间", d.clock, .white),
            ("里程", "\(d.tripStr) km", .white),
            ("电量", d.socStr, Self.kelp),
            ("续航", d.rangeStr, amber)
        ]
        for (i, it) in items.enumerated() {
            let x = 148 + CGFloat(i) * 242
            Self.ntText(it.0, x: x, yCenter: 514, font: Self.labelFont(12, weight: .semibold), color: amber, anchor: .center)
            Self.ntText(it.1, x: x, yCenter: 548, font: Self.digitFont(28), color: it.2, anchor: .center)
        }
    }

    // MARK: - 21-pocketarcade 掌上街机

    func drawNativePocketArcadeTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                     now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let coral = Self.ntHex("#F97352")
        let gold = Self.ntHex("#FDE047")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#2D1438"), Self.ntHex("#471E54"), Self.ntHex("#23102B")])
        // 像素街机机柜框
        let cab = CGRect(x: 320, y: 44, width: 384, height: 392)
        Self.ntRoundRect(cab, radius: 14, fill: Self.ntHex("#FFF3C4"), stroke: Self.ntHex("#1E1228"), lineWidth: 5)
        Self.ntRoundRect(CGRect(x: 344, y: 66, width: 336, height: 54), radius: 6, fill: coral, stroke: Self.ntHex("#1E1228"), lineWidth: 3)
        Self.ntText("ARCADE", x: 512, yCenter: 93, font: Self.labelFont(26, weight: .black), color: gold, anchor: .center)
        Self.ntRoundRect(CGRect(x: 356, y: 138, width: 312, height: 220), radius: 8, fill: Self.ntHex("#141926"), stroke: Self.ntHex("#1E1228"), lineWidth: 4)
        Self.ntText(d.speedInt, x: 512, yCenter: 226, font: Self.digitFont(114), color: gold, anchor: .center)
        Self.ntText("KM/H", x: 512, yCenter: 306, font: Self.labelFont(20, weight: .black), color: .white, anchor: .center)

        // 操纵杆与按钮
        UIColor(red: 0.9, green: 0.25, blue: 0.25, alpha: 1).setFill()
        UIBezierPath(ovalIn: CGRect(x: 374, y: 384, width: 28, height: 28)).fill()
        Self.ntHex("#38D4FF").setFill()
        UIBezierPath(ovalIn: CGRect(x: 560, y: 388, width: 22, height: 22)).fill()
        Self.ntHex("#4ADE80").setFill()
        UIBezierPath(ovalIn: CGRect(x: 600, y: 388, width: 22, height: 22)).fill()

        Self.ntText("\(d.powerWStr) W", x: 164, yCenter: 170, font: Self.digitFont(40), color: .white, anchor: .center)
        Self.ntText("挡位 \(d.gear)", x: 164, yCenter: 242, font: Self.digitFont(30), color: gold, anchor: .center)
        Self.ntText("单程里程", x: 860, yCenter: 358, font: Self.labelFont(14, weight: .bold), color: Self.ntHex("#F4C4F3"), anchor: .center)
        Self.ntText("\(d.tripStr) KM", x: 860, yCenter: 396, font: Self.digitFont(30), color: .white, anchor: .center)
        Self.ntTpmsLine(d, x: 860, y: 280, labelColor: Self.ntHex("#F4C4F3"), valueColor: .white, anchor: .center)

        Self.ntRoundRect(CGRect(x: 0, y: 468, width: d.W, height: 132), radius: 0, fill: Self.ntHex("#1E0E26"))
        Self.ntText("电量 \(d.socStr)", x: 176, yCenter: 518, font: Self.digitFont(32), color: Self.ntHex("#4ADE80"), anchor: .center)
        Self.ntText("续航 \(d.rangeStr)", x: 512, yCenter: 518, font: Self.digitFont(32), color: gold, anchor: .center)
        Self.ntText(d.clock, x: 860, yCenter: 518, font: Self.digitFont(40), color: gold, anchor: .center)
    }

    // MARK: - 22-coinop 投币乐园

    func drawNativeCoinOpTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                               now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let yellow = Self.ntHex("#FFE62E")
        let coral = Self.ntHex("#FF5E45")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#3B3FF5"), Self.ntHex("#5546FF")])
        // 像素机柜外框
        Self.ntRoundRect(CGRect(x: 332, y: 36, width: 360, height: 422), radius: 12,
                         fill: coral, stroke: .black, lineWidth: 5)
        Self.ntRoundRect(CGRect(x: 356, y: 60, width: 312, height: 54), radius: 6,
                         fill: Self.ntHex("#FFF4C2"), stroke: .black, lineWidth: 3)
        Self.ntText("1UP · \(d.gear)", x: 512, yCenter: 87, font: Self.labelFont(26, weight: .black), color: coral, anchor: .center)
        Self.ntRoundRect(CGRect(x: 364, y: 128, width: 296, height: 266), radius: 8,
                         fill: Self.ntHex("#0E111A"), stroke: .black, lineWidth: 4)
        Self.ntText(d.speedInt, x: 512, yCenter: 222, font: Self.digitFont(122), color: .white, anchor: .center)
        Self.ntText("km/h", x: 512, yCenter: 298, font: Self.labelFont(20, weight: .black), color: yellow, anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: 512, yCenter: 348, font: Self.digitFont(28), color: Self.ntHex("#5CE1FF"), anchor: .center)

        // 左右像素方块
        Self.ntText("挡位 \(d.gear)", x: 162, yCenter: 348, font: Self.digitFont(36), color: yellow, anchor: .center)
        Self.ntText("当前时间", x: 862, yCenter: 342, font: Self.labelFont(16, weight: .bold), color: .white, anchor: .center)
        Self.ntRoundRect(CGRect(x: 760, y: 368, width: 204, height: 64), radius: 10, fill: Self.ntHex("#1E1B4B"), stroke: yellow, lineWidth: 3)
        Self.ntText(d.clock, x: 862, yCenter: 400, font: Self.digitFont(38), color: yellow, anchor: .center)
        Self.ntTpmsLine(d, x: 862, y: 280, labelColor: .white, valueColor: .white, anchor: .center)

        // 底部条
        Self.ntRoundRect(CGRect(x: 0, y: 492, width: d.W, height: 108), radius: 0, fill: Self.ntHex("#1E22AA"))
        Self.ntText("电量 \(d.socStr)", x: 170, yCenter: 546, font: Self.digitFont(32), color: yellow, anchor: .center)
        Self.ntText("单程 \(d.tripStr) km", x: 512, yCenter: 546, font: Self.digitFont(32), color: .white, anchor: .center)
        Self.ntText("续航 \(d.rangeStr)", x: 854, yCenter: 546, font: Self.digitFont(30), color: yellow, anchor: .center)
    }

    // MARK: - 23-chromaflux 流光速域

    func drawNativeChromaFluxTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                   now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let pink = Self.ntHex("#FF4FA3")
        let cyan = Self.ntHex("#2CE3FF")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#1A5A8A"), Self.ntHex("#63376B"), Self.ntHex("#182138")],
                      start: .zero, end: CGPoint(x: d.W, y: d.H))
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 420, y: 270), radius: 300, colors: [pink.withAlphaComponent(0.38), .clear])

        // 两侧分段速度弧
        let c = CGPoint(x: 440, y: 274)
        for i in 0..<18 {
            let degL = 135 + CGFloat(i) * 5.2
            let degR = -45 + CGFloat(i) * 5.2
            let lit = Double(i) / 18.0 < min(1, d.speed / 120.0)
            Self.ntArc(ctx: ctx, center: c, radius: 204, startDeg: degL, endDeg: degL + 3.4,
                       lineWidth: 26, color: lit ? pink : UIColor(white: 1, alpha: 0.14))
            Self.ntArc(ctx: ctx, center: c, radius: 204, startDeg: degR, endDeg: degR + 3.4,
                       lineWidth: 26, color: lit ? cyan : UIColor(white: 1, alpha: 0.14))
        }
        Self.ntSkewText(d.speedInt, x: c.x, yCenter: c.y - 14, font: Self.digitFont(156), color: .white, skew: -0.18, anchor: .center)
        Self.ntRoundRect(CGRect(x: c.x - 146, y: c.y + 84, width: 292, height: 42), radius: 8,
                         fill: UIColor.black.withAlphaComponent(0.35), stroke: cyan, lineWidth: 1.5)
        Self.ntText("km/h  ·  \(d.powerWStr) W", x: c.x, yCenter: c.y + 105, font: Self.digitFont(24), color: .white, anchor: .center)

        Self.ntText(d.clock, x: 966, yCenter: 312, font: Self.digitFont(40), color: .white, anchor: .right)
        Self.ntText("挡位 \(d.gear) · \(d.modeText)", x: 966, yCenter: 360, font: Self.labelFont(16, weight: .bold), color: cyan, anchor: .right)
        Self.ntText("F \(d.frontBar) / R \(d.rearBar) bar", x: 966, yCenter: 428, font: Self.labelFont(14, weight: .bold), color: .white, anchor: .right)

        Self.ntText("里程 \(d.tripStr) km", x: 34, yCenter: 546, font: Self.digitFont(22), color: .white)
        Self.ntText("续航 \(d.rangeStr)", x: 380, yCenter: 546, font: Self.digitFont(22), color: cyan)
        Self.ntText("电量 \(d.socStr)", x: 660, yCenter: 546, font: Self.digitFont(22), color: pink)
        Self.ntText("控温 \(d.ctrlTemp)", x: 984, yCenter: 546, font: Self.digitFont(22), color: .white, anchor: .right)
    }

    // MARK: - 24-studio4580012345 Ferrari Giallo

    func drawNativeFerrariGialloTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                      now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let giallo = Self.ntHex("#F5C400")
        let red = Self.ntHex("#E11D24")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#1E2024"), Self.ntHex("#373B42"), Self.ntHex("#191B1F")])
        let c = CGPoint(x: 420, y: 296)
        // 外金属圈
        Self.ntArc(ctx: ctx, center: c, radius: 242, startDeg: 0, endDeg: 360, lineWidth: 16, color: Self.ntHex("#6B7280"))
        // Giallo 黄底表盘
        Self.ntRadial(ctx: ctx, center: CGPoint(x: c.x - 40, y: c.y - 40), radius: 234,
                      colors: [Self.ntHex("#FFE44D"), giallo, Self.ntHex("#C79A00")])
        // 红线区
        Self.ntArc(ctx: ctx, center: c, radius: 196, startDeg: -10, endDeg: 65, lineWidth: 22, color: red)

        for i in 0...10 {
            let deg = 135 + CGFloat(i) * (270.0 / 10.0)
            let rad = deg * .pi / 180
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(3)
            ctx.move(to: CGPoint(x: c.x + cos(rad) * 184, y: c.y + sin(rad) * 184))
            ctx.addLine(to: CGPoint(x: c.x + cos(rad) * 214, y: c.y + sin(rad) * 214))
            ctx.strokePath()
            Self.ntText("\(i)", x: c.x + cos(rad) * 156, yCenter: c.y + sin(rad) * 156,
                        font: Self.digitFont(24), color: i >= 8 ? red : .black, anchor: .center)
        }

        // 中央浮动速度卡
        Self.ntRoundRect(CGRect(x: 344, y: 242, width: 220, height: 108), radius: 12,
                         fill: Self.ntHex("#1E2024"), stroke: Self.ntHex("#9CA3AF"), lineWidth: 2)
        Self.ntSkewText(d.speedInt, x: 424, yCenter: 292, font: Self.digitFont(68), color: .white, skew: -0.14, anchor: .center)
        Self.ntText("km/h", x: 492, yCenter: 312, font: Self.labelFont(14, weight: .bold), color: giallo)
        Self.ntRoundRect(CGRect(x: 564, y: 170, width: 52, height: 40), radius: 6, fill: red)
        Self.ntSkewText(d.gear, x: 590, yCenter: 190, font: Self.digitFont(26), color: .white, skew: -0.14, anchor: .center)

        // 左右面板
        Self.ntText("BATTERY", x: 38, yCenter: 174, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#B8C0CC"))
        Self.ntText(d.socStr, x: 38, yCenter: 214, font: Self.digitFont(36), color: .white)
        Self.ntText("TRIP", x: 38, yCenter: 360, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#B8C0CC"))
        Self.ntText("\(d.tripStr) km", x: 38, yCenter: 398, font: Self.digitFont(30), color: .white)
        Self.ntText("TIME", x: 750, yCenter: 332, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#B8C0CC"))
        Self.ntText(d.clock, x: 750, yCenter: 372, font: Self.digitFont(38), color: .white)
        Self.ntText("POWER \(d.powerWStr) W", x: 750, yCenter: 432, font: Self.digitFont(22), color: giallo)
        Self.ntTpmsLine(d, x: 984, y: 556, labelColor: Self.ntHex("#B8C0CC"), valueColor: .white, anchor: .right)
    }

    // MARK: - 25-asuka 明日香 · 贰号机

    func drawNativeAsukaTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                              now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let orange = Self.ntHex("#FF6E1A")
        let red = Self.ntHex("#E52521")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#140704"), Self.ntHex("#2D0E06"), Self.ntHex("#100503")])
        // EVA 六边形外框
        let frame = UIBezierPath()
        frame.move(to: CGPoint(x: 90, y: 56)); frame.addLine(to: CGPoint(x: 934, y: 56))
        frame.addLine(to: CGPoint(x: 990, y: 120)); frame.addLine(to: CGPoint(x: 990, y: 458))
        frame.addLine(to: CGPoint(x: 934, y: 516)); frame.addLine(to: CGPoint(x: 90, y: 516))
        frame.addLine(to: CGPoint(x: 34, y: 458)); frame.addLine(to: CGPoint(x: 34, y: 120))
        frame.close()
        orange.withAlphaComponent(0.75).setStroke()
        frame.lineWidth = 3
        frame.stroke()

        Self.ntText("EVA-02 // SYNC 92.0%", x: 96, yCenter: 96, font: Self.labelFont(15, weight: .black), color: orange)
        let c = CGPoint(x: 248, y: 298)
        Self.ntArc(ctx: ctx, center: c, radius: 138, startDeg: 130, endDeg: 410, lineWidth: 16, color: UIColor(white: 1, alpha: 0.10))
        Self.ntArc(ctx: ctx, center: c, radius: 138, startDeg: 130,
                   endDeg: 130 + 280 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 16, color: orange)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 10, font: Self.digitFont(114), color: .white, anchor: .center)
        Self.ntText("km/h · \(d.powerWStr)W", x: c.x, yCenter: c.y + 56, font: Self.labelFont(15, weight: .bold), color: orange, anchor: .center)

        // 右侧大电量 + 档位徽章
        Self.ntRoundRect(CGRect(x: 540, y: 140, width: 120, height: 120), radius: 22,
                         fill: red.withAlphaComponent(0.24), stroke: orange, lineWidth: 2.5)
        Self.ntSkewText("02", x: 600, yCenter: 200, font: Self.digitFont(64), color: orange, skew: -0.14, anchor: .center)
        Self.ntText(d.socStr, x: 954, yCenter: 368, font: Self.digitFont(72), color: .white, anchor: .right)
        Self.ntText("续航 \(d.rangeStr)", x: 954, yCenter: 422, font: Self.digitFont(26), color: orange, anchor: .right)

        Self.ntText("\(d.clock)    \(d.gear) · \(d.tripStr) km", x: 96, yCenter: 552, font: Self.digitFont(24), color: .white)
        Self.ntTpmsLine(d, x: 954, y: 552, labelColor: orange, valueColor: .white, anchor: .right)
    }

    // MARK: - 29-papaya720 McLaren 720S

    func drawNativePapaya720Theme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                  now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let papaya = Self.ntHex("#FF8000")
        let red = Self.ntHex("#EF4444")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#0E1117"), Self.ntHex("#1A1F28"), Self.ntHex("#0A0D12")])
        // 左侧数据列
        Self.ntText("TRIP", x: 34, yCenter: 174, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#8E97A4"))
        Self.ntText("\(d.tripStr) km", x: 34, yCenter: 214, font: Self.digitFont(32), color: .white)
        Self.ntText("POWER", x: 34, yCenter: 296, font: Self.labelFont(13, weight: .bold), color: Self.ntHex("#8E97A4"))
        Self.ntText("\(d.powerWStr) W", x: 34, yCenter: 336, font: Self.digitFont(32), color: papaya)
        Self.ntText(d.clock, x: 34, yCenter: 418, font: Self.digitFont(28), color: .white)

        // 中央大转盘
        let c = CGPoint(x: 500, y: 312)
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 135, endDeg: 405, lineWidth: 16, color: UIColor(white: 1, alpha: 0.14))
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 350, endDeg: 405, lineWidth: 16, color: red)
        Self.ntArc(ctx: ctx, center: c, radius: 222, startDeg: 135,
                   endDeg: 135 + 270 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 16, color: papaya)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 6, font: Self.digitFont(122), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 58, font: Self.labelFont(17, weight: .semibold), color: Self.ntHex("#9CA3AF"), anchor: .center)
        Self.ntRoundRect(CGRect(x: c.x - 54, y: c.y + 84, width: 50, height: 42), radius: 8, fill: red)
        Self.ntText(d.gear, x: c.x - 29, yCenter: c.y + 105, font: Self.digitFont(26), color: .white, anchor: .center)
        Self.ntText(d.modeText, x: c.x + 12, yCenter: c.y + 105, font: Self.labelFont(16, weight: .bold), color: papaya)

        // 右侧 720S 双胎压圆环 + 电量
        Self.ntText("720S", x: 966, yCenter: 298, font: Self.labelFont(20, weight: .black), color: papaya, anchor: .right)
        let fC = CGPoint(x: 820, y: 408)
        let rC = CGPoint(x: 924, y: 408)
        Self.ntArc(ctx: ctx, center: fC, radius: 44, startDeg: 0, endDeg: 360, lineWidth: 5, color: Self.kelp)
        Self.ntText(d.frontBar, x: fC.x, yCenter: fC.y - 6, font: Self.digitFont(24), color: .white, anchor: .center)
        Self.ntText("F", x: fC.x, yCenter: fC.y + 20, font: Self.labelFont(11, weight: .bold), color: Self.ntHex("#9CA3AF"), anchor: .center)
        Self.ntArc(ctx: ctx, center: rC, radius: 44, startDeg: 0, endDeg: 360, lineWidth: 5, color: Self.kelp)
        Self.ntText(d.rearBar, x: rC.x, yCenter: rC.y - 6, font: Self.digitFont(24), color: .white, anchor: .center)
        Self.ntText("R", x: rC.x, yCenter: rC.y + 20, font: Self.labelFont(11, weight: .bold), color: Self.ntHex("#9CA3AF"), anchor: .center)
        Self.ntText("电量 \(d.socStr) · \(d.rangeStr)", x: 872, yCenter: 512, font: Self.digitFont(20), color: .white, anchor: .center)
    }

    // MARK: - 30-outproud OUT & PROUD

    func drawNativeOutProudTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                 now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let rainbow: [UIColor] = [
            Self.ntHex("#FF3B30"), Self.ntHex("#FF9500"), Self.ntHex("#FFCC00"),
            Self.ntHex("#34C759"), Self.ntHex("#0A84FF"), Self.ntHex("#AF52DE")
        ]

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#050507"), Self.ntHex("#0C0D12")])
        // 顶部白斜切速度带
        let topBand = UIBezierPath()
        topBand.move(to: CGPoint(x: 0, y: 120)); topBand.addLine(to: CGPoint(x: 1024, y: 120))
        topBand.addLine(to: CGPoint(x: 1024, y: 312)); topBand.addLine(to: CGPoint(x: 0, y: 312))
        topBand.close()
        UIColor.white.setFill()
        topBand.fill()

        // 6 色彩虹斜带
        for (i, c) in rainbow.enumerated() {
            let p = UIBezierPath()
            let sx = 630 + CGFloat(i) * 44
            p.move(to: CGPoint(x: sx + 96, y: 120))
            p.addLine(to: CGPoint(x: sx + 138, y: 120))
            p.addLine(to: CGPoint(x: sx + 36, y: 312))
            p.addLine(to: CGPoint(x: sx - 6, y: 312))
            p.close()
            c.setFill()
            p.fill()
        }

        Self.ntSkewText("OUT & PROUD", x: 34, yCenter: 162, font: Self.labelFont(20, weight: .black), color: .black, skew: -0.14)
        Self.ntRoundRect(CGRect(x: 34, y: 242, width: 72, height: 42), radius: 8, fill: .black)
        Self.ntSkewText(d.gear, x: 70, yCenter: 263, font: Self.digitFont(28), color: .white, skew: -0.14, anchor: .center)
        Self.ntSkewText(d.speedInt, x: 396, yCenter: 214, font: Self.digitFont(168), color: .black, skew: -0.18, anchor: .center)
        Self.ntText("km/h", x: 540, yCenter: 268, font: Self.labelFont(22, weight: .black), color: .black)

        // 底部彩虹功率 & 电量
        Self.ntText("\(d.powerWStr) W", x: 34, yCenter: 386, font: Self.digitFont(40), color: .white)
        Self.ntSegBar(rect: CGRect(x: 246, y: 368, width: 320, height: 28), count: 6,
                      fraction: CGFloat(min(1, abs(d.powerW) / 6000.0)), gap: 6, slant: 6,
                      colorAt: { i, _ in rainbow[i % rainbow.count] })
        Self.ntRoundRect(CGRect(x: 680, y: 356, width: 300, height: 52), radius: 10, fill: .white)
        Self.ntText("电量 \(d.socStr)", x: 830, yCenter: 382, font: Self.digitFont(30), color: .black, anchor: .center)

        Self.ntText("前 \(d.frontBar) / 后 \(d.rearBar) bar", x: 34, yCenter: 492, font: Self.labelFont(16, weight: .bold), color: .white)
        Self.ntText("里程 \(d.tripStr) km", x: 512, yCenter: 492, font: Self.digitFont(26), color: .white, anchor: .center)
        Self.ntText(d.clock, x: 984, yCenter: 492, font: Self.digitFont(30), color: .white, anchor: .right)

        // 底部彩虹收边
        let segW = d.W / CGFloat(rainbow.count)
        for (i, c) in rainbow.enumerated() {
            c.setFill()
            ctx.fill(CGRect(x: CGFloat(i) * segW, y: 546, width: segW + 1, height: 14))
        }
    }
}
