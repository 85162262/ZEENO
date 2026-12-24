import UIKit

// MARK: - 1:1 原版直绘：插画 / 角色原画资源系主题（5 套，复用内置 ThemeAssets PNG）
// 包含：06-firefly, 16-freedom, 26-hajimiao, 27-bigfish, 28-claudenoble

extension ZeehoUltraRenderer {

    // MARK: - 06-firefly 流萤 · 萨姆

    func drawNativeFireflyTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let teal = Self.ntHex("#55F0D2")
        let mint = Self.ntHex("#9AFCE5")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#06171C"), Self.ntHex("#0B2A30"), Self.ntHex("#051216")])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 680, y: 260), radius: 340, colors: [teal.withAlphaComponent(0.28), .clear])

        // 叠合流萤与萨姆原画图层
        if let wingL = Self.ntLoadAsset(folder: "firefly", name: "firefly_sam_wing_l") {
            Self.ntDrawFit(image: wingL, in: CGRect(x: 370, y: 20, width: 320, height: 420), alpha: 0.72)
        }
        if let wingR = Self.ntLoadAsset(folder: "firefly", name: "firefly_sam_wing_r") {
            Self.ntDrawFit(image: wingR, in: CGRect(x: 690, y: 20, width: 320, height: 420), alpha: 0.72)
        }
        if let core = Self.ntLoadAsset(folder: "firefly", name: "firefly_sam_core") {
            Self.ntDrawFit(image: core, in: CGRect(x: 500, y: 10, width: 380, height: 460), alpha: 0.55)
        }
        if let hair = Self.ntLoadAsset(folder: "firefly", name: "firefly_hair_back") {
            Self.ntDrawFit(image: hair, in: CGRect(x: 510, y: 18, width: 380, height: 480))
        }
        if let body = Self.ntLoadAsset(folder: "firefly", name: "firefly_body") {
            Self.ntDrawFit(image: body, in: CGRect(x: 510, y: 18, width: 380, height: 480))
        }
        if let head = Self.ntLoadAsset(folder: "firefly", name: "firefly_head_open") {
            Self.ntDrawFit(image: head, in: CGRect(x: 510, y: 18, width: 380, height: 480))
        }
        if let logo = Self.ntLoadAsset(folder: "firefly", name: "firefly_hsr_logo") {
            Self.ntDrawFit(image: logo, in: CGRect(x: 28, y: 24, width: 120, height: 44), alpha: 0.92)
        }

        // 左侧速度与功率 HUD
        let c = CGPoint(x: 260, y: 268)
        Self.ntArc(ctx: ctx, center: c, radius: 146, startDeg: 135, endDeg: 405, lineWidth: 12, color: UIColor(white: 1, alpha: 0.14))
        Self.ntArc(ctx: ctx, center: c, radius: 146, startDeg: 135,
                   endDeg: 135 + 270 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 12, color: teal)
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 8, font: Self.digitFont(122), color: .white, anchor: .center)
        Self.ntText("KM / H", x: c.x, yCenter: c.y + 56, font: Self.labelFont(16, weight: .bold), color: mint, anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: c.x, yCenter: 442, font: Self.digitFont(34), color: teal, anchor: .center)

        // 底部半透明条
        Self.ntRoundRect(CGRect(x: 0, y: 516, width: d.W, height: 84), radius: 0, fill: UIColor.black.withAlphaComponent(0.55))
        Self.ntText("电量 \(d.socStr) · \(d.voltStr)", x: 34, yCenter: 556, font: Self.digitFont(22), color: teal)
        Self.ntText("续航 \(d.rangeStr)", x: 320, yCenter: 556, font: Self.digitFont(22), color: .white)
        Self.ntTpmsLine(d, x: 640, y: 556, labelColor: mint, valueColor: .white, anchor: .center)
        Self.ntText("\(d.tripStr) km · \(d.clock)", x: 984, yCenter: 556, font: Self.digitFont(20), color: .white, anchor: .right)
    }

    // MARK: - 16-freedom 自由高达 · X10A

    func drawNativeFreedomTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)
        let cyan = Self.ntHex("#5CE1FF")
        let pink = Self.ntHex("#FF5EC4")

        Self.ntLinear(ctx: ctx, rect: rect, colors: [Self.ntHex("#0E1D46"), Self.ntHex("#1E3068"), Self.ntHex("#0A1228")])
        if let wp = Self.ntLoadAsset(folder: "freedom", name: "freedom_wallpaper") {
            Self.ntDrawFill(image: wp, in: rect, alpha: 0.96)
        }
        if let crest = Self.ntLoadAsset(folder: "freedom", name: "freedom_zaft_crest") {
            Self.ntDrawFit(image: crest, in: CGRect(x: 924, y: 24, width: 64, height: 64), alpha: 0.85)
        }
        // 左侧柔和暗角衬字
        Self.ntLinear(ctx: ctx, rect: CGRect(x: 0, y: 0, width: 420, height: 520),
                      colors: [UIColor.black.withAlphaComponent(0.55), .clear],
                      start: .zero, end: CGPoint(x: 420, y: 0))

        Self.ntText("ZGMF-X10A · FREEDOM", x: 34, yCenter: 44, font: Self.labelFont(14, weight: .bold), color: UIColor(white: 1, alpha: 0.88))
        Self.ntSkewText(d.speedInt, x: 148, yCenter: 266, font: Self.digitFont(136), color: .white, skew: -0.10, anchor: .center)
        Self.ntText("KM/H", x: 248, yCenter: 298, font: Self.labelFont(20, weight: .bold), color: cyan)
        Self.ntRoundRect(CGRect(x: 34, y: 340, width: 44, height: 34), radius: 6, fill: pink.withAlphaComponent(0.28), stroke: pink, lineWidth: 1.5)
        Self.ntText(d.gear, x: 56, yCenter: 357, font: Self.digitFont(22), color: .white, anchor: .center)
        Self.ntText(d.modeText, x: 90, yCenter: 357, font: Self.labelFont(16, weight: .bold), color: .white)
        Self.ntText("\(d.powerKwStr) kW", x: 256, yCenter: 357, font: Self.digitFont(24), color: cyan)

        // 底部半透明条
        Self.ntRoundRect(CGRect(x: 0, y: 520, width: d.W, height: 80), radius: 0, fill: UIColor.black.withAlphaComponent(0.62))
        Self.ntText("电量 \(d.socStr)  \(d.voltStr)", x: 34, yCenter: 560, font: Self.digitFont(21), color: Self.kelp)
        Self.ntText("续航 \(d.rangeStr)", x: 280, yCenter: 560, font: Self.digitFont(21), color: .white)
        Self.ntTpmsLine(d, x: 610, y: 560, labelColor: cyan, valueColor: .white, anchor: .center)
        Self.ntText("TRIP \(d.tripStr) km · \(d.clock)", x: 984, yCenter: 560, font: Self.digitFont(19), color: .white, anchor: .right)
    }

    // MARK: - 26/27/28 三套星光角色主题共享布局（严格对齐原版 preview.jpg）

    private func drawStarCharacterCluster(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                          now: TimeInterval, displaySpeed: Double, displayPowerKw: Double,
                                          brand: String, folder: String, logoName: String,
                                          layers: [String],
                                          bgColors: [UIColor], accent: UIColor, sec: UIColor) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let d = collectNativeThemeData(rect: rect, telemetry: telemetry, now: now,
                                       displaySpeed: displaySpeed, displayPowerKw: displayPowerKw)

        Self.ntLinear(ctx: ctx, rect: rect, colors: bgColors, start: .zero, end: CGPoint(x: d.W, y: d.H))
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 560, y: 270), radius: 340, colors: [accent.withAlphaComponent(0.24), .clear])
        Self.ntRadial(ctx: ctx, center: CGPoint(x: 248, y: 280), radius: 220, colors: [sec.withAlphaComponent(0.20), .clear])

        // 星空点
        for i in 0..<36 {
            let sx = CGFloat((i * 223 + 31) % 1000) + 12
            let sy = CGFloat((i * 149 + 23) % 480) + 14
            UIColor(white: 1, alpha: i % 4 == 0 ? 0.65 : 0.25).setFill()
            UIBezierPath(ovalIn: CGRect(x: sx, y: sy, width: 2.2, height: 2.2)).fill()
        }

        // 顶栏品牌 + logo + 时间
        if let logo = Self.ntLoadAsset(folder: folder, name: logoName) {
            Self.ntDrawFit(image: logo, in: CGRect(x: 28, y: 22, width: 28, height: 28))
        }
        Self.ntText(brand, x: 64, yCenter: 36, font: Self.labelFont(17, weight: .black), color: .white)
        Self.ntText("● 实时   \(d.clock)", x: 660, yCenter: 36, font: Self.digitFont(22), color: .white, anchor: .right)

        // 左侧速度圆盘
        let c = CGPoint(x: 248, y: 282)
        Self.ntArc(ctx: ctx, center: c, radius: 158, startDeg: 135, endDeg: 405, lineWidth: 16, color: UIColor(white: 1, alpha: 0.12))
        Self.ntArc(ctx: ctx, center: c, radius: 158, startDeg: 135,
                   endDeg: 135 + 270 * CGFloat(min(1, d.speed / 120.0)), lineWidth: 16, color: accent)
        Self.ntArc(ctx: ctx, center: c, radius: 132, startDeg: 135, endDeg: 405, lineWidth: 2, color: sec.withAlphaComponent(0.55))
        Self.ntText(d.speedInt, x: c.x, yCenter: c.y - 10, font: Self.digitFont(108), color: .white, anchor: .center)
        Self.ntText("km/h", x: c.x, yCenter: c.y + 44, font: Self.labelFont(16, weight: .bold), color: accent, anchor: .center)
        Self.ntText("\(d.powerWStr) W", x: c.x, yCenter: c.y + 78, font: Self.digitFont(28), color: sec, anchor: .center)

        // 右中角色立绘叠层
        let charRect = CGRect(x: 410, y: 20, width: 390, height: 470)
        for name in layers {
            if let img = Self.ntLoadAsset(folder: folder, name: name) {
                Self.ntDrawFit(image: img, in: charRect)
            }
        }

        // 右侧电量与功率条
        Self.ntText("电量", x: 760, yCenter: 320, font: Self.labelFont(13, weight: .bold), color: accent)
        Self.ntText(d.socStr, x: 760, yCenter: 354, font: Self.digitFont(30), color: .white)
        Self.ntText("控温", x: 984, yCenter: 320, font: Self.labelFont(13, weight: .bold), color: accent, anchor: .right)
        Self.ntText(d.ctrlTemp, x: 984, yCenter: 354, font: Self.digitFont(26), color: sec, anchor: .right)
        Self.ntSegBar(rect: CGRect(x: 760, y: 382, width: 224, height: 14), count: 14,
                      fraction: CGFloat((d.socVal ?? 0) / 100.0), gap: 3,
                      colorAt: { i, n in i < n / 2 ? accent : sec })

        // 底部统一栏
        Self.ntRoundRect(CGRect(x: 0, y: 496, width: d.W, height: 104), radius: 0, fill: UIColor.black.withAlphaComponent(0.55))
        ctx.setFillColor(accent.withAlphaComponent(0.35).cgColor)
        ctx.fill(CGRect(x: 0, y: 496, width: d.W, height: 1.5))
        Self.ntTpmsLine(d, x: 34, y: 548, labelColor: accent, valueColor: .white)
        Self.ntText("里程  \(d.tripStr) km", x: 470, yCenter: 548, font: Self.digitFont(24), color: .white, anchor: .center)
        Self.ntText("挡位  \(d.gear)", x: 690, yCenter: 548, font: Self.digitFont(24), color: sec, anchor: .center)
        Self.ntText("续航  \(d.rangeStr)", x: 984, yCenter: 548, font: Self.digitFont(24), color: accent, anchor: .right)
    }

    // MARK: - 26-hajimiao 哈吉喵

    func drawNativeHajimiaoTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                 now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        drawStarCharacterCluster(
            rect: rect, telemetry: telemetry, now: now,
            displaySpeed: displaySpeed, displayPowerKw: displayPowerKw,
            brand: "GEMINI", folder: "hajimiao", logoName: "logo_gemini",
            layers: ["hajimiao_hair_back", "hajimiao_tail", "hajimiao_body", "hajimiao_ear_l", "hajimiao_head_open"],
            bgColors: [Self.ntHex("#141136"), Self.ntHex("#2B1F5C"), Self.ntHex("#0F0C29")],
            accent: Self.ntHex("#38D4FF"), sec: Self.ntHex("#C084FC")
        )
    }

    // MARK: - 27-bigfish 蓝色大肥鱼

    func drawNativeBigFishTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        drawStarCharacterCluster(
            rect: rect, telemetry: telemetry, now: now,
            displaySpeed: displaySpeed, displayPowerKw: displayPowerKw,
            brand: "DEEPSEEK", folder: "bigfish", logoName: "logo_deepseek",
            layers: ["bigfish_hair_back", "bigfish_tail", "bigfish_fin_l", "bigfish_fin_r", "bigfish_body", "bigfish_head_open"],
            bgColors: [Self.ntHex("#081B38"), Self.ntHex("#12396B"), Self.ntHex("#061329")],
            accent: Self.ntHex("#38BDF8"), sec: Self.ntHex("#67E8F9")
        )
    }

    // MARK: - 28-claudenoble 傲娇大小姐

    func drawNativeClaudeNobleTheme(rect: CGRect, telemetry: ZeehoVehicleTelemetry,
                                    now: TimeInterval, displaySpeed: Double, displayPowerKw: Double) {
        drawStarCharacterCluster(
            rect: rect, telemetry: telemetry, now: now,
            displaySpeed: displaySpeed, displayPowerKw: displayPowerKw,
            brand: "CLAUDE", folder: "claudenoble", logoName: "logo_claude",
            layers: ["claude_hair_back", "claude_tassels", "claude_body", "claude_head_open"],
            bgColors: [Self.ntHex("#1E140B"), Self.ntHex("#422A14"), Self.ntHex("#140D07")],
            accent: Self.ntHex("#F59E0B"), sec: Self.ntHex("#FDE68A")
        )
    }
}
