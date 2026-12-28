import CoreGraphics
import CoreVideo
import Foundation
import UIKit

/// 纯 CPU (`CoreGraphics` + `UIKit` + `CVPixelBufferPool`) 的 CarPlay Ultra 双模式渲染器：
/// - 不使用 Metal/GPU，手机锁屏或 App 退入后台时仍可 60FPS 稳定运行；
/// - `.overlayBar` 模式将底部/顶部胶囊 `CGImage` 缓存至 ≤10Hz 重绘，每帧仅一次内存拷贝 + 单次 `CGContext.draw`，单帧耗时 <0.5ms；
/// - `.fullCluster` 模式直接在 `1024×600` 画布绘制 CarPlay Ultra 风格主题仪表，并对车速与功率做 60FPS 指数阻尼插值。
final class ZeehoUltraRenderer {
    static let width = ZeehoOutput.width
    static let height = ZeehoOutput.height

    static let topBarHeight: CGFloat = 84
    private static let pillOriginX: CGFloat = 0
    private static let pillWidth: CGFloat = 1024
    private static let pillHeight: CGFloat = topBarHeight

    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private let pixelBufferPool: CVPixelBufferPool?

    // Cached pill, fusion foreground/vignette, and full cluster CGImages
    private var cachedPillImage: CGImage?
    private var lastPillRenderUptime: TimeInterval = -.infinity
    private var lastPillKey: PillCacheKey?
    private var didActivateWeather = false
    private lazy var cachedFusionVignette: CGImage? = Self.buildFusionVignetteImage(colorSpace: colorSpace)
    private var cachedFusionImage: CGImage?
    private var lastFusionRenderUptime: TimeInterval = -.infinity
    private var lastFusionKey: DashboardCacheKey?
    private var cachedClusterImage: CGImage?
    private var lastClusterRenderUptime: TimeInterval = -.infinity
    private var lastClusterKey: DashboardCacheKey?

    // 60FPS damping state for full-screen cluster
    private var smoothSpeed: Double = 0
    private var smoothPowerKw: Double = 0
    private var lastStepUptime: TimeInterval?

    // Static font & formatter caches (renderer runs on Zeeho worker thread)
    private static let fontLock = NSLock()
    private static var fontCache: [String: UIFont] = [:]
    private static let clockLock = NSLock()
    private static let clockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "HH:mm"
        return df
    }()

    // Palette
    private static let obsidian = hex("#05080F")
    private static let glassFill = hex("#0E1522", alpha: 0.90)
    private static let cardFill = hex("#101826", alpha: 0.92)
    private static let bone = hex("#F5F7FA")
    static let ash = hex("#8C9BB0")
    private static let iceCyan = hex("#38D4FF")
    static let kelp = hex("#00E58B")
    static let amber = hex("#FF9F1C")
    private static let ember = hex("#FF453A")

    private struct PillCacheKey: Equatable {
        let connected: Bool
        let boundName: String?
        let blinkOn: Bool
        let fresh: Bool
        let speedRounded: Int?
        let socRounded: Int?
        let powerDeciKw: Int?
        let powerFromController: Bool
        let voltageDeci: Int?
        let controllerTempRounded: Int?
        let motorTempDeci: Int?
        let batTempRounded: Int?
        let ambientTempC: Int?
        let tireFrontDeci: Int?
        let tireRearDeci: Int?
        let tireWarning: Int
        let clockMinute: Int
        let rangeRounded: Int?
        let rangeSourceRaw: Int?
        let gear: String?
        let modeRaw: Int
        let isCruise: Bool
        let isCharging: Bool
        let sideStandDown: Bool
        let hasFault: Bool
        let leftTurn: Bool
        let rightTurn: Bool
        let highBeam: Bool
        let lowBeam: Bool
        let positionLamp: Bool
    }

    private struct DashboardCacheKey: Equatable {
        let hasMapBackground: Bool
        let connected: Bool
        let boundName: String?
        let clockMinute: Int
        let ambientTempC: Int?
        let tireFrontDeci: Int?
        let tireRearDeci: Int?
        let tireWarning: Int
        let blinkOn: Bool
        let speedReady: Bool
        let speedRounded: Int
        let speedHalfStep: Int
        let powerReady: Bool
        let powerCentiKw: Int
        let socRounded: Int?
        let availableSocRounded: Int?
        let rangeDeci: Int?
        let rangeSourceRaw: Int?
        let voltageDeci: Int?
        let currentDeci: Int?
        let throttle: Int?
        let controllerTempRounded: Int?
        let motorTempRounded: Int?
        let batTempRounded: Int?
        let cellTempMaxRounded: Int?
        let cellTempMinRounded: Int?
        let cellDeltaMv: Int?
        let regenState: UInt8
        let autoHoldState: UInt8
        let brakeCutoffActive: Bool
        let rearRadarPresent: Bool
        let rearRadarMode: UInt8
        let rearRadarStatus: UInt8
        let rearRadarBsd: UInt8
        let rearRadarRcw: UInt8
        let rpm: Int?
        let torqueRounded: Int?
        let soeRounded: Int?
        let sohPercent: Int?
        let batterySpecText: String?
        let odoDeci: Int?
        let tripDeci: Int?
        let gear: String?
        let modeRaw: Int
        let isCruise: Bool
        let isCharging: Bool
        let isDischarge: Bool
        let runStateText: String?
        let assistGear: UInt8?
        let sideStandDown: Bool
        let speedLimitUnlocked: Bool
        let etcsActive: Bool
        let hasFault: Bool
        let motorDtcHex: String?
        let leftTurn: Bool
        let rightTurn: Bool
        let highBeam: Bool
        let lowBeam: Bool
        let positionLamp: Bool
        let overlayState: FusionOverlayState
        let clusterStyleRaw: String
        let animTick: Int
        let themeVersion: Int
    }

    init() {
        let poolAttributes: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 3
        ]
        let pixelAttributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Self.width,
            kCVPixelBufferHeightKey: Self.height,
            kCVPixelBufferBytesPerRowAlignmentKey: Self.width * 4,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttributes as CFDictionary,
                                             pixelAttributes as CFDictionary, &pool)
        self.pixelBufferPool = status == kCVReturnSuccess ? pool : nil
    }

    /// 模式 1：CarPlay 主画面 + 底部 Ultra 悬浮数据条（未绑定且无数据则零拷贝直通）。
    func compositeOverlay(onto source: CVPixelBuffer,
                          telemetry: ZeehoVehicleTelemetry,
                          connected: Bool,
                          boundName: String?,
                          now: TimeInterval) -> CVPixelBuffer? {
        let fresh = telemetry.isAnyFresh(at: now)
        guard connected || boundName != nil || fresh else {
            return source
        }
        guard CVPixelBufferGetWidth(source) == Self.width,
              CVPixelBufferGetHeight(source) == Self.height,
              CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
              let dest = dequeueBuffer() else {
            return source
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        let blinkOn = (Int(now * 1000.0) / 350) % 2 == 0
        guard let pillImage = obtainPillImage(telemetry: telemetry, connected: connected, boundName: boundName,
                                              fresh: fresh, blinkOn: blinkOn, now: now, uptime: uptime) else {
            return source
        }

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(dest, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dest, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }

        guard let srcBase = CVPixelBufferGetBaseAddress(source),
              let dstBase = CVPixelBufferGetBaseAddress(dest) else {
            return source
        }

        let srcBPR = CVPixelBufferGetBytesPerRow(source)
        let dstBPR = CVPixelBufferGetBytesPerRow(dest)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let srcCtx = CGContext(data: srcBase, width: Self.width, height: Self.height,
                                     bitsPerComponent: 8, bytesPerRow: srcBPR,
                                     space: colorSpace, bitmapInfo: bitmapInfo),
              let srcImage = srcCtx.makeImage(),
              let ctx = CGContext(data: dstBase, width: Self.width, height: Self.height,
                                  bitsPerComponent: 8, bytesPerRow: dstBPR,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return source
        }

        // Solid dark backdrop behind the entire frame so top bar stays crisp with no bleed
        ctx.setFillColor(Self.obsidian.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: Self.width, height: Self.height))

        // Unflipped CGContext: bottom-left origin.
        // Scale CarPlay vertically into (0 .. height - topBarHeight) so nothing overlaps the top bar.
        let carPlayHeight = CGFloat(Self.height) - Self.pillHeight
        let carPlayRect = CGRect(x: 0, y: 0, width: CGFloat(Self.width), height: carPlayHeight)
        ctx.interpolationQuality = .medium
        ctx.draw(srcImage, in: carPlayRect)

        // Draw full-width sharp-cornered telemetry bar flush at the very top edge.
        let drawRect = CGRect(
            x: Self.pillOriginX,
            y: carPlayHeight,
            width: Self.pillWidth,
            height: Self.pillHeight
        )
        ctx.draw(pillImage, in: drawRect)
        drawCustomOverlays(
            in: ctx,
            telemetry: telemetry,
            now: now,
            displaySpeed: telemetry.speedKmh ?? 0,
            displayPowerKw: (telemetry.powerW ?? 0) / 1000.0
        )
        return dest
    }

    /// 模式 2：全屏 `1024×600` CarPlay Ultra 数字仪表盘（带状态键与 ≤15Hz CGImage 缓存）。
    func renderFullCluster(telemetry: ZeehoVehicleTelemetry,
                           connected: Bool,
                           boundName: String?,
                           now: TimeInterval,
                           overlayState: FusionOverlayState = .empty) -> CVPixelBuffer? {
        let (speedVal, powerVal) = stepMotionDamping(telemetry: telemetry, now: now)
        let uptime = ProcessInfo.processInfo.systemUptime
        guard let clusterImage = obtainClusterImage(
            telemetry: telemetry,
            connected: connected,
            boundName: boundName,
            now: now,
            uptime: uptime,
            displaySpeed: speedVal,
            displayPowerKw: powerVal,
            overlayState: overlayState
        ) else {
            return nil
        }

        guard let dest = dequeueBuffer() else { return nil }
        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }

        guard let base = CVPixelBufferGetBaseAddress(dest) else { return nil }
        let bpr = CVPixelBufferGetBytesPerRow(dest)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: base, width: Self.width, height: Self.height,
                                  bitsPerComponent: 8, bytesPerRow: bpr,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        ctx.draw(clusterImage, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
        drawCustomOverlays(
            in: ctx,
            telemetry: telemetry,
            now: now,
            displaySpeed: speedVal,
            displayPowerKw: powerVal
        )
        return dest
    }

    /// 在车机投屏画面顶层叠加自定义 HUD 组件与通知气泡（未开启时零开销跳过）。
    private func drawCustomOverlays(in ctx: CGContext,
                                    telemetry: ZeehoVehicleTelemetry,
                                    now: TimeInterval,
                                    displaySpeed: Double,
                                    displayPowerKw: Double) {
        let hudStore = CustomHUDLayoutStore.shared
        let bubble = DashboardNotificationBubble.shared
        guard hudStore.overlayEnabled || (bubble.enabled && bubble.current != nil) else { return }

        let canvasSize = CGSize(width: CGFloat(Self.width), height: CGFloat(Self.height))
        ctx.saveGState()
        // 翻转到 UIKit 左上角原点坐标系，确保 NSString.draw 与拖拽编辑器坐标一致。
        ctx.translateBy(x: 0, y: canvasSize.height)
        ctx.scaleBy(x: 1, y: -1)

        if hudStore.overlayEnabled {
            let df = DateFormatter()
            df.dateFormat = "HH:mm"
            let socText = telemetry.soc.map { String(format: "%.0f%%", $0) } ?? "--%"
            let voltText = telemetry.voltageV.map { String(format: "%.1f V", $0) } ?? "-- V"
            let rangeText = telemetry.effectiveRange(at: now).map { String(format: "%.0f km", $0.km) } ?? "-- km"
            let tempVal = telemetry.batteryTempC ?? telemetry.controllerTempC
            let tempText = tempVal.map { String(format: "%.0f°C", $0) } ?? "--°C"
            let frontTire = TireTrend.shared.frontStats.latest.map { String(format: "%.1f", $0) } ?? "-"
            let rearTire = TireTrend.shared.rearStats.latest.map { String(format: "%.1f", $0) } ?? "-"
            let values: [CustomHUDWidgetKind: String] = [
                .speed: String(format: "%.0f km/h", max(0, displaySpeed)),
                .soc: socText,
                .power: String(format: "%.1f kW", displayPowerKw),
                .voltage: voltText,
                .range: rangeText,
                .clock: df.string(from: Date()),
                .temp: tempText,
                .tire: "\(frontTire) / \(rearTire)",
            ]
            hudStore.drawOverlay(in: ctx, canvasSize: canvasSize, values: values)
        }

        bubble.drawIfNeeded(in: ctx, canvasSize: canvasSize)
        ctx.restoreGState()
    }

    /// 手机端主题库实时预览（1024×600）：直接复用投屏渲染管线，使用样例车辆数据，
    /// 确保 32 套主题（含 09-cockpit / 31-sixstars 1:1 原版直绘）与实车仪表一致。
    func renderThemePreviewImage(clusterThemeID: String) -> UIImage? {
        let now = Date().timeIntervalSince1970
        let sample = ZeehoVehicleTelemetry(
            speedKmh: 88,
            driveGear: "S",
            driveMode: .sport,
            isCruise: false,
            soc: 86,
            availableSoc: 86,
            voltageV: 74.8,
            currentA: 42.8,
            powerW: 3200,
            isCharging: false,
            rangeKm: 112,
            estimatedRangeKm: 104,
            sohPercent: 98,
            totalDistanceKm: 1286.4,
            tripKm: 42.6,
            controllerTempC: 34,
            motorTempC: 41,
            batteryTempC: 27,
            cellDeltaMv: 12,
            rpm: 6200,
            throttlePercent: 56,
            torqueNm: 28.5,
            motorTimestamp: now,
            batteryTimestamp: now,
            dashTimestamp: now,
            rangeTimestamp: now,
            tboxTimestamp: now,
            rearRadarTimestamp: now
        )
        guard let cgImage = renderOffscreenCGImage({ ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(Self.height))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            drawFullCluster(
                rect: CGRect(x: 0, y: 0, width: Self.width, height: Self.height),
                telemetry: sample,
                connected: true,
                boundName: "ZEENO",
                now: now,
                displaySpeed: 88,
                displayPowerKw: 3.2,
                overlayState: .empty,
                overrideClusterThemeID: clusterThemeID
            )
            UIGraphicsPopContext()
            ctx.restoreGState()
        }) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// 模式 3：三栏「融合地图仪表」——左右为极核实车数字仪表卡片，中间独立圆角视窗等比居中铺设
    /// CarPlay / 苹果原生 `altScreen (111)` 画面，避免 CarPlay 被左右卡片遮挡割裂。
    func renderFusionDashboard(mapSource: CVPixelBuffer?,
                               telemetry: ZeehoVehicleTelemetry,
                               connected: Bool,
                               boundName: String?,
                               now: TimeInterval,
                               overlayState: FusionOverlayState = .empty,
                               isAltMapStream: Bool = false) -> CVPixelBuffer? {
        guard let dest = dequeueBuffer() else { return nil }
        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }

        guard let dstBase = CVPixelBufferGetBaseAddress(dest) else { return nil }
        let dstBPR = CVPixelBufferGetBytesPerRow(dest)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: dstBase, width: Self.width, height: Self.height,
                                  bitsPerComponent: 8, bytesPerRow: dstBPR,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }

        let (speedVal, powerVal) = stepMotionDamping(telemetry: telemetry, now: now)

        // 整屏先铺统一深色仪表底色，让左右仪表卡片与中间 CarPlay 视窗协调分离
        ctx.setFillColor(Self.obsidian.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: Self.width, height: Self.height))

        // 地图铺满整屏（1024×600）做底图，左右仪表卡片与上下状态栏以半透明玻璃卡片叠在上面：
        // - 副屏 111 整帧地图：直接铺满整屏；
        // - 主屏 110 回退：裁出 CarPlay 分屏里的实时地图卡片，按整屏高度放大铺满中间可视区，
        //   两侧被卡片遮住的区域用同一张地图放大压暗补齐，避免漏出 CarPlay 的 Dock / 音乐卡。
        var hasMapBackground = false
        if let mapSource,
           CVPixelBufferGetWidth(mapSource) == Self.width,
           CVPixelBufferGetHeight(mapSource) == Self.height,
           CVPixelBufferGetPixelFormatType(mapSource) == kCVPixelFormatType_32BGRA {
            CVPixelBufferLockBaseAddress(mapSource, .readOnly)
            if let srcBase = CVPixelBufferGetBaseAddress(mapSource) {
                let srcBPR = CVPixelBufferGetBytesPerRow(mapSource)
                let srcSize = srcBPR * Self.height
                if let provider = CGDataProvider(dataInfo: nil, data: srcBase, size: srcSize, releaseData: { _, _, _ in }),
                   let mapCG = CGImage(
                    width: Self.width,
                    height: Self.height,
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: srcBPR,
                    space: colorSpace,
                    bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                   ) {
                    let sourceImage: CGImage
                    if isAltMapStream {
                        sourceImage = mapCG
                    } else {
                        let cropX = (CGFloat(Self.width) * 0.10).rounded()
                        let cropY = (CGFloat(Self.height) * 0.03).rounded()
                        let cropW = (CGFloat(Self.width) * 0.47).rounded()
                        let cropH = (CGFloat(Self.height) * 0.94).rounded()
                        let mapCardRect = CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
                        sourceImage = mapCG.cropping(to: mapCardRect) ?? mapCG
                    }
                    let srcW = max(1, CGFloat(sourceImage.width))
                    let srcH = max(1, CGFloat(sourceImage.height))
                    let fullRect = CGRect(x: 0, y: 0, width: CGFloat(Self.width), height: CGFloat(Self.height))
                    ctx.interpolationQuality = .high

                    // 1) 两侧/边缘底图：整张图放大铺满整屏并压暗，给半透明卡片一层连续的地图底色
                    let bgScale = max(fullRect.width / srcW, fullRect.height / srcH)
                    let bgW = srcW * bgScale
                    let bgH = srcH * bgScale
                    let bgRect = CGRect(x: fullRect.midX - bgW * 0.5, y: fullRect.midY - bgH * 0.5,
                                        width: bgW, height: bgH)
                    ctx.saveGState()
                    ctx.setAlpha(0.62)
                    ctx.draw(sourceImage, in: bgRect)
                    ctx.restoreGState()
                    ctx.setFillColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 0.72)
                    ctx.fill(fullRect)

                    // 2) 中间锐利地图：按左右卡片之间 520 宽的可视区与整屏高度等比铺满；
                    //    主屏分屏裁出的地图约 520×610，刚好盖满可视区，不再有中间小窗和黑边。
                    let visibleW = CGFloat(Self.width) - 252 * 2
                    let sharpScale = max(visibleW / srcW, fullRect.height / srcH)
                    let sharpW = srcW * sharpScale
                    let sharpH = srcH * sharpScale
                    let sharpRect = CGRect(x: fullRect.midX - sharpW * 0.5,
                                           y: fullRect.midY - sharpH * 0.5,
                                           width: sharpW, height: sharpH)
                    ctx.draw(sourceImage, in: sharpRect)

                    hasMapBackground = true
                }
            }
            CVPixelBufferUnlockBaseAddress(mapSource, .readOnly)
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        if let overlay = obtainFusionOverlayImage(
            hasMapBackground: hasMapBackground,
            telemetry: telemetry,
            connected: connected,
            boundName: boundName,
            now: now,
            uptime: uptime,
            displaySpeed: speedVal,
            displayPowerKw: powerVal,
            overlayState: overlayState
        ) {
            ctx.draw(overlay, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
        }
        return dest
    }

    private func stepMotionDamping(telemetry: ZeehoVehicleTelemetry, now: TimeInterval) -> (speed: Double, powerKw: Double) {
        let uptime = ProcessInfo.processInfo.systemUptime
        let dt = lastStepUptime.map { min(0.12, max(0.001, uptime - $0)) } ?? (1.0 / 60.0)
        lastStepUptime = uptime

        let speedFresh = telemetry.isMotorFresh(at: now) || telemetry.isDashFresh(at: now)
        let targetSpeed = (speedFresh ? telemetry.speedKmh : nil).flatMap { $0.isFinite ? max(0, $0) : nil } ?? 0
        let powerFresh = telemetry.isMotorFresh(at: now) || telemetry.isBatteryFresh(at: now)
        let targetPowerKw = (powerFresh ? telemetry.powerW : nil).flatMap { $0.isFinite ? ($0 / 1000.0) : nil } ?? 0

        // 对齐 DiPlay-Android 阻尼：速度 45ms、功率圆弧 60ms
        let kSpeed = 1.0 - exp(-dt / 0.045)
        let kPower = 1.0 - exp(-dt / 0.060)
        smoothSpeed += (targetSpeed - smoothSpeed) * kSpeed
        smoothPowerKw += (targetPowerKw - smoothPowerKw) * kPower
        return (smoothSpeed, smoothPowerKw)
    }

    private static func buildFusionVignetteImage(colorSpace: CGColorSpace) -> CGImage? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        let dark = UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 0.86).cgColor
        let mid = UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 0.36).cgColor
        let clear = UIColor.clear.cgColor
        if let leftGrad = CGGradient(colorsSpace: colorSpace, colors: [dark, mid, clear] as CFArray, locations: [0, 0.72, 1]) {
            ctx.drawLinearGradient(leftGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 280, y: 0), options: [])
        }
        if let rightGrad = CGGradient(colorsSpace: colorSpace, colors: [dark, mid, clear] as CFArray, locations: [0, 0.72, 1]) {
            ctx.drawLinearGradient(rightGrad, start: CGPoint(x: CGFloat(width), y: 0), end: CGPoint(x: CGFloat(width - 280), y: 0), options: [])
        }
        // Top & bottom thin contrast bands (CG bottom-left origin: bottom is y=0, top is y=height)
        if let bottomGrad = CGGradient(colorsSpace: colorSpace, colors: [dark, clear] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(bottomGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 68), options: [])
        }
        if let topGrad = CGGradient(colorsSpace: colorSpace, colors: [dark, clear] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(topGrad, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: 0, y: CGFloat(height - 64)), options: [])
        }
        return ctx.makeImage()
    }

    private func dequeueBuffer() -> CVPixelBuffer? {
        guard let pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &buffer) == kCVReturnSuccess else {
            return nil
        }
        return buffer
    }

    // MARK: - Full Cluster & Fusion Foreground Cache (0 redraw when steady, <= 15 Hz when updating)

    private func makeDashboardCacheKey(hasMapBackground: Bool,
                                       telemetry: ZeehoVehicleTelemetry,
                                       connected: Bool,
                                       boundName: String?,
                                       now: TimeInterval,
                                       displaySpeed: Double,
                                       displayPowerKw: Double,
                                       overlayState: FusionOverlayState) -> DashboardCacheKey {
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let effectiveRange = telemetry.effectiveRange(at: now)
        let blinkOn = (Int(now * 1000.0) / 350) % 2 == 0
        if !didActivateWeather {
            didActivateWeather = true
            DispatchQueue.main.async {
                AppWeatherService.shared.activate()
            }
        }
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientTempC: Int? = weatherSnap.updatedAt.isEmpty ? nil : weatherSnap.temperature
        let tireSnap = AppTireSnapshotStore.shared.snapshot
        let tireFrontDeci = tireSnap.frontBar.map { Int(($0 * 10.0).rounded()) }
        let tireRearDeci = tireSnap.rearBar.map { Int(($0 * 10.0).rounded()) }
        let tireWarning = tireSnap.warning
        let themeSnap = DashboardThemeStore.shared.renderSnapshot
        let themeVersion = themeSnap.version
        let isExternalTheme = ExternalThemeID.isExternal(themeSnap.clusterThemeID)
        let activeSpec = DashboardThemeCatalog.spec(for: themeSnap.clusterThemeID)
        let shouldAnimate = isExternalTheme
            || (activeSpec.archetype == .warpTunnel && displaySpeed > 0.5)
            || activeSpec.archetype == .auroraWave
        let animTick = isExternalTheme
            ? Int(now * 12.0) % 1_000_000
            : (shouldAnimate ? Int(now * 10.0) % 60 : 0)
        return DashboardCacheKey(
            hasMapBackground: hasMapBackground,
            connected: connected,
            boundName: boundName,
            clockMinute: Int(now / 60.0),
            ambientTempC: ambientTempC,
            tireFrontDeci: tireFrontDeci,
            tireRearDeci: tireRearDeci,
            tireWarning: tireWarning,
            blinkOn: (dashFresh && (telemetry.leftTurn || telemetry.rightTurn)) ? blinkOn : false,
            speedReady: motorFresh || dashFresh,
            speedRounded: Int(max(0, displaySpeed).rounded()),
            speedHalfStep: Int((max(0, displaySpeed) * 2.0).rounded()),
            powerReady: motorFresh || batteryFresh,
            powerCentiKw: Int((displayPowerKw * 100.0).rounded()),
            socRounded: batteryFresh ? telemetry.soc.map { Int($0.rounded()) } : nil,
            availableSocRounded: batteryFresh ? telemetry.availableSoc.map { Int($0.rounded()) } : nil,
            rangeDeci: effectiveRange.map { Int(($0.km * 10.0).rounded()) },
            rangeSourceRaw: effectiveRange?.source.rawValue,
            voltageDeci: (batteryFresh || motorFresh) ? telemetry.voltageV.map { Int(($0 * 10.0).rounded()) } : nil,
            currentDeci: (batteryFresh || motorFresh) ? telemetry.currentA.map { Int(($0 * 10.0).rounded()) } : nil,
            throttle: motorFresh ? telemetry.throttlePercent : nil,
            controllerTempRounded: motorFresh ? telemetry.controllerTempC.map { Int($0.rounded()) } : nil,
            motorTempRounded: motorFresh ? telemetry.motorTempC.map { Int($0.rounded()) } : nil,
            batTempRounded: batteryFresh ? telemetry.batteryTempC.map { Int($0.rounded()) } : nil,
            cellTempMaxRounded: batteryFresh ? telemetry.cellTempMaxC.map { Int($0.rounded()) } : nil,
            cellTempMinRounded: batteryFresh ? telemetry.cellTempMinC.map { Int($0.rounded()) } : nil,
            cellDeltaMv: dashFresh ? telemetry.cellDeltaMv : nil,
            regenState: motorFresh ? telemetry.regenState : 0,
            autoHoldState: motorFresh ? telemetry.autoHoldState : 0,
            brakeCutoffActive: motorFresh && telemetry.brakeCutoffActive,
            rearRadarPresent: telemetry.rearRadarPresent,
            rearRadarMode: telemetry.rearRadarMode,
            rearRadarStatus: telemetry.rearRadarStatus,
            rearRadarBsd: telemetry.rearRadarBsd,
            rearRadarRcw: telemetry.rearRadarRcw,
            rpm: motorFresh ? telemetry.rpm : nil,
            torqueRounded: motorFresh ? telemetry.torqueNm.map { Int(($0 * 10.0).rounded()) } : nil,
            soeRounded: batteryFresh ? telemetry.soeWh.map { Int($0.rounded()) } : nil,
            sohPercent: batteryFresh ? telemetry.sohPercent : nil,
            batterySpecText: telemetry.batterySpecText,
            odoDeci: dashFresh ? telemetry.totalDistanceKm.map { Int(($0 * 10.0).rounded()) } : nil,
            tripDeci: dashFresh ? telemetry.tripKm.map { Int(($0 * 10.0).rounded()) } : nil,
            gear: motorFresh ? telemetry.driveGear : nil,
            modeRaw: telemetry.driveMode.rawValue,
            isCruise: motorFresh && telemetry.isCruise,
            isCharging: batteryFresh && telemetry.isCharging,
            isDischarge: telemetry.isDischarge(at: now),
            runStateText: motorFresh ? telemetry.runStateText : nil,
            assistGear: motorFresh ? telemetry.assistGear : nil,
            sideStandDown: motorFresh && telemetry.sideStandDown,
            speedLimitUnlocked: telemetry.speedLimitUnlocked,
            etcsActive: motorFresh && telemetry.etcsActive,
            hasFault: telemetry.hasFault,
            motorDtcHex: telemetry.motorDtcHex,
            leftTurn: dashFresh && telemetry.leftTurn,
            rightTurn: dashFresh && telemetry.rightTurn,
            highBeam: dashFresh && telemetry.highBeam,
            lowBeam: dashFresh && telemetry.lowBeam,
            positionLamp: dashFresh && telemetry.positionLamp,
            overlayState: overlayState,
            clusterStyleRaw: themeSnap.clusterThemeID,
            animTick: animTick,
            themeVersion: themeVersion
        )
    }

    private func renderOffscreenCGImage(_ draw: (CGContext) -> Void) -> CGImage? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: Self.width, height: Self.height,
                                  bitsPerComponent: 8, bytesPerRow: Self.width * 4,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        return autoreleasepool {
            ctx.clear(CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
            draw(ctx)
            return ctx.makeImage()
        }
    }

    private func obtainClusterImage(telemetry: ZeehoVehicleTelemetry, connected: Bool, boundName: String?,
                                    now: TimeInterval, uptime: TimeInterval,
                                    displaySpeed: Double, displayPowerKw: Double,
                                    overlayState: FusionOverlayState) -> CGImage? {
        let key = makeDashboardCacheKey(hasMapBackground: false, telemetry: telemetry, connected: connected,
                                        boundName: boundName, now: now, displaySpeed: displaySpeed,
                                        displayPowerKw: displayPowerKw, overlayState: overlayState)
        if let cachedClusterImage, lastClusterKey == key || (lastClusterKey?.themeVersion == key.themeVersion && uptime - lastClusterRenderUptime < 0.066) {
            return cachedClusterImage
        }
        let image = renderOffscreenCGImage { ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(Self.height))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            drawFullCluster(
                rect: CGRect(x: 0, y: 0, width: Self.width, height: Self.height),
                telemetry: telemetry,
                connected: connected,
                boundName: boundName,
                now: now,
                displaySpeed: displaySpeed,
                displayPowerKw: displayPowerKw,
                overlayState: overlayState
            )
            UIGraphicsPopContext()
            ctx.restoreGState()
        }
        if let image {
            cachedClusterImage = image
            lastClusterKey = key
            lastClusterRenderUptime = uptime
        }
        return image ?? cachedClusterImage
    }

    private func obtainFusionOverlayImage(hasMapBackground: Bool, telemetry: ZeehoVehicleTelemetry,
                                          connected: Bool, boundName: String?,
                                          now: TimeInterval, uptime: TimeInterval,
                                          displaySpeed: Double, displayPowerKw: Double,
                                          overlayState: FusionOverlayState) -> CGImage? {
        let key = makeDashboardCacheKey(hasMapBackground: hasMapBackground, telemetry: telemetry, connected: connected,
                                        boundName: boundName, now: now, displaySpeed: displaySpeed,
                                        displayPowerKw: displayPowerKw, overlayState: overlayState)
        if let cachedFusionImage,
           lastFusionKey == key || (lastFusionKey?.hasMapBackground == hasMapBackground && uptime - lastFusionRenderUptime < 0.066) {
            return cachedFusionImage
        }
        let image = renderOffscreenCGImage { ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(Self.height))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            drawFusionForeground(
                rect: CGRect(x: 0, y: 0, width: Self.width, height: Self.height),
                hasMapBackground: hasMapBackground,
                telemetry: telemetry,
                connected: connected,
                boundName: boundName,
                now: now,
                displaySpeed: displaySpeed,
                displayPowerKw: displayPowerKw,
                overlayState: overlayState
            )
            UIGraphicsPopContext()
            ctx.restoreGState()
        }
        if let image {
            cachedFusionImage = image
            lastFusionKey = key
            lastFusionRenderUptime = uptime
        }
        return image ?? cachedFusionImage
    }

    // MARK: - Overlay Pill Cache (<= 10 Hz rebuild)

    private func obtainPillImage(telemetry: ZeehoVehicleTelemetry, connected: Bool, boundName: String?,
                                 fresh: Bool, blinkOn: Bool, now: TimeInterval, uptime: TimeInterval) -> CGImage? {
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let effectiveRange = resolveOverlayPillRange(telemetry: telemetry, now: now)
        if !didActivateWeather {
            didActivateWeather = true
            DispatchQueue.main.async {
                AppWeatherService.shared.activate()
            }
        }
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientTempC: Int? = weatherSnap.updatedAt.isEmpty ? nil : weatherSnap.temperature
        let tireSnap = AppTireSnapshotStore.shared.snapshot
        let tireFrontDeci = tireSnap.frontBar.map { Int(($0 * 10.0).rounded()) }
        let tireRearDeci = tireSnap.rearBar.map { Int(($0 * 10.0).rounded()) }
        let tireWarning = tireSnap.warning
        let clockMinute = Int(now / 60.0)
        // 顶栏功率优先取外接控制器实时功率（控制器已连接且帧新鲜），否则回退车辆总线功率。
        let controllerPowerW = ExternalControllerManager.shared.liveRendererPowerWatts()
        let busPowerW = (motorFresh || batteryFresh) ? telemetry.powerW : nil
        let effectivePowerW = controllerPowerW ?? busPowerW

        let key = PillCacheKey(
            connected: connected,
            boundName: boundName,
            blinkOn: (dashFresh && (telemetry.leftTurn || telemetry.rightTurn)) ? blinkOn : false,
            fresh: fresh,
            speedRounded: (motorFresh || dashFresh) ? telemetry.speedKmh.map { Int($0.rounded()) } : nil,
            socRounded: batteryFresh ? telemetry.soc.map { Int($0.rounded()) } : nil,
            powerDeciKw: effectivePowerW.map { Int(($0 / 100.0).rounded()) },
            powerFromController: controllerPowerW != nil,
            voltageDeci: (batteryFresh || motorFresh) ? telemetry.voltageV.map { Int(($0 * 10.0).rounded()) } : nil,
            controllerTempRounded: motorFresh ? telemetry.controllerTempC.map { Int($0.rounded()) } : nil,
            motorTempDeci: motorFresh ? telemetry.motorTempC.map { Int(($0 * 10.0).rounded()) } : nil,
            batTempRounded: batteryFresh ? telemetry.batteryTempC.map { Int($0.rounded()) } : nil,
            ambientTempC: ambientTempC,
            tireFrontDeci: tireFrontDeci,
            tireRearDeci: tireRearDeci,
            tireWarning: tireWarning,
            clockMinute: clockMinute,
            rangeRounded: effectiveRange.map { Int($0.km.rounded()) },
            rangeSourceRaw: effectiveRange?.sourceRaw,
            gear: motorFresh ? telemetry.driveGear : nil,
            modeRaw: telemetry.driveMode.rawValue,
            isCruise: motorFresh && telemetry.isCruise,
            isCharging: batteryFresh && telemetry.isCharging,
            sideStandDown: motorFresh && telemetry.sideStandDown,
            hasFault: telemetry.hasFault,
            leftTurn: dashFresh && telemetry.leftTurn,
            rightTurn: dashFresh && telemetry.rightTurn,
            highBeam: dashFresh && telemetry.highBeam,
            lowBeam: dashFresh && telemetry.lowBeam,
            positionLamp: dashFresh && telemetry.positionLamp
        )

        if let cachedPillImage, lastPillKey == key, uptime - lastPillRenderUptime < 0.10 {
            return cachedPillImage
        }

        let widthInt = Int(Self.pillWidth)
        let heightInt = Int(Self.pillHeight)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: widthInt, height: heightInt,
                                  bitsPerComponent: 8, bytesPerRow: widthInt * 4,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return cachedPillImage
        }

        let image: CGImage? = autoreleasepool {
            ctx.clear(CGRect(x: 0, y: 0, width: widthInt, height: heightInt))
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(heightInt))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            drawOverlayPill(
                rect: CGRect(x: 0, y: 0, width: Self.pillWidth, height: Self.pillHeight),
                telemetry: telemetry,
                connected: connected,
                boundName: boundName,
                now: now,
                blinkOn: blinkOn,
                controllerPowerW: controllerPowerW
            )
            UIGraphicsPopContext()
            ctx.restoreGState()
            return ctx.makeImage()
        }

        if let image {
            cachedPillImage = image
            lastPillKey = key
            lastPillRenderUptime = uptime
        }
        return image ?? cachedPillImage
    }

    /// 悬浮条续航取值优先级：手机端 BMS 真实续航预估 > 本地样本×OBD 电量 > 车辆/OBD 默认续航
    func resolveOverlayPillRange(telemetry: ZeehoVehicleTelemetry,
                                         now: TimeInterval) -> (km: Double, sourceRaw: Int)? {
        let store = RangeEstimateStore.shared
        if let realEstimate = store.estimate, realEstimate.remainingRangeKm > 0 {
            return (realEstimate.remainingRangeKm, 100)
        }
        if let local = store.localEstimate,
           telemetry.isBatteryFresh(at: now),
           let soc = telemetry.soc, soc > 0 {
            let estimatedKm = local.fullRangeKm * min(100, max(0, soc)) / 100.0
            if estimatedKm > 0 {
                return (estimatedKm, 101)
            }
        }
        if let eff = telemetry.effectiveRange(at: now) {
            return (eff.km, eff.source.rawValue)
        }
        return nil
    }

    private func drawOverlayPill(rect: CGRect, telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                 boundName: String?, now: TimeInterval, blinkOn: Bool,
                                 controllerPowerW: Double? = nil) {
        // 直角全宽矩形背景（保持 1024×84 比例不变，放大字体提升骑行可视性）
        Self.obsidian.withAlphaComponent(0.97).setFill()
        UIRectFill(rect)

        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let rangeFresh = telemetry.isRangeFresh(at: now)
        let hasControllerPower = controllerPowerW != nil
        let anyFresh = motorFresh || batteryFresh || dashFresh || rangeFresh || hasControllerPower
        let regen = hasControllerPower ? ((controllerPowerW ?? 0) < -10) : telemetry.isRegen(at: now)

        let borderColor: UIColor
        if telemetry.hasFault || AppTireSnapshotStore.shared.snapshot.isAlert {
            borderColor = Self.ember.withAlphaComponent(0.92)
        } else if motorFresh && telemetry.sideStandDown {
            borderColor = Self.amber.withAlphaComponent(0.85)
        } else if regen {
            borderColor = Self.kelp.withAlphaComponent(0.75)
        } else {
            borderColor = Self.amber.withAlphaComponent(0.55)
        }
        borderColor.setFill()
        UIRectFill(CGRect(x: rect.minX, y: rect.maxY - 2.0, width: rect.width, height: 2.0))

        let cy = rect.midY
        let clockText = Self.formattedClock()
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"

        // 左转 / 右转箭头（分别位于最左侧与最右侧）
        let turnIdle = Self.amber.withAlphaComponent(0.18)
        let turnLit = Self.amber.withAlphaComponent(blinkOn ? 1.0 : 0.22)
        drawTurnArrow(cx: rect.minX + 22, cy: cy, r: 10, left: true,
                      color: (dashFresh && telemetry.leftTurn) ? turnLit : turnIdle)
        drawTurnArrow(cx: rect.maxX - 22, cy: cy, r: 10, left: false,
                      color: (dashFresh && telemetry.rightTurn) ? turnLit : turnIdle)

        // 右侧固定：时间 + 灯光
        drawDivider(x: rect.minX + 860, cy: cy, height: 58)
        drawText(clockText, x: rect.minX + 919, yCenter: rect.minY + 28,
                 font: Self.digitFont(32), color: Self.bone, anchor: .center)
        let headOn = dashFresh && (telemetry.highBeam || telemetry.lowBeam || telemetry.positionLamp)
        let headColor: UIColor = !dashFresh ? Self.amber.withAlphaComponent(0.70)
            : (telemetry.highBeam ? Self.iceCyan : (telemetry.lowBeam ? Self.bone : Self.amber))
        drawHeadlightIcon(cx: rect.minX + 890, cy: rect.minY + 62, size: 17, on: headOn,
                          highBeam: telemetry.highBeam, color: headColor)
        drawText(dashFresh ? telemetry.headlightText : "--", x: rect.minX + 908, yCenter: rect.minY + 62,
                 font: Self.labelFont(16, weight: .semibold), color: headColor, anchor: .left)

        // 胎压（无 OBD 时也显示）+ 顶部 2×2 温区（气温 / 电池 / 控温 / 电机）
        let tireSnapPill = AppTireSnapshotStore.shared.snapshot
        let tireAlert = tireSnapPill.isAlert
        let tireLabelColor: UIColor = tireAlert ? Self.ember : (tireSnapPill.hasData ? Self.kelp : Self.ash)
        let fBarStr = tireSnapPill.frontBar.map { String(format: "%.1f", $0) } ?? "--"
        let rBarStr = tireSnapPill.rearBar.map { String(format: "%.1f", $0) } ?? "--"
        drawDivider(x: rect.minX + 602, cy: cy, height: 58)
        drawText("前", x: rect.minX + 610, yCenter: rect.minY + 26,
                 font: Self.labelFont(13, weight: .bold), color: tireSnapPill.isFrontAlert ? Self.ember : tireLabelColor, anchor: .left)
        drawText(fBarStr, x: rect.minX + 658, yCenter: rect.minY + 26,
                 font: Self.digitFont(20), color: tireSnapPill.isFrontAlert ? Self.ember : Self.bone, anchor: .right)
        drawText("后", x: rect.minX + 610, yCenter: rect.minY + 59,
                 font: Self.labelFont(13, weight: .bold), color: tireSnapPill.isRearAlert ? Self.ember : tireLabelColor, anchor: .left)
        drawText(rBarStr, x: rect.minX + 658, yCenter: rect.minY + 59,
                 font: Self.digitFont(20), color: tireSnapPill.isRearAlert ? Self.ember : Self.bone, anchor: .right)

        let batTempVal = batteryFresh ? telemetry.batteryTempC : nil
        let batTempStr = batTempVal.map { Self.temperatureText($0) } ?? "--"
        let batTempColor: UIColor = {
            guard let batTempVal else { return Self.ash }
            if batTempVal >= 55 { return Self.ember }
            if batTempVal >= 45 { return Self.amber }
            return Self.bone
        }()
        let ctrlTempVal = motorFresh ? telemetry.controllerTempC : nil
        let ctrlTempStr = ctrlTempVal.map { Self.temperatureText($0) } ?? "--"
        let ctrlTempColor: UIColor = {
            guard let ctrlTempVal else { return Self.ash }
            if ctrlTempVal >= 85 { return Self.ember }
            if ctrlTempVal >= 65 { return Self.amber }
            return Self.bone
        }()
        let motorTempVal = motorFresh ? telemetry.motorTempC : nil
        let motorTempStr = motorTempVal.map { Self.temperatureText($0, allowDecimal: true) } ?? "--"
        let motorTempColor: UIColor = {
            guard let motorTempVal else { return Self.ash }
            if motorTempVal >= 100 { return Self.ember }
            if motorTempVal >= 75 { return Self.amber }
            return Self.bone
        }()
        drawDivider(x: rect.minX + 664, cy: cy, height: 58)
        drawDivider(x: rect.minX + 758, cy: cy, height: 48)
        let tempRow1Y = rect.minY + 23
        let tempRow2Y = rect.minY + 60
        let tempLabelFont = Self.labelFont(11, weight: .bold)
        let tempValueFont = Self.digitFont(20)
        let tempUnitFont = Self.labelFont(10, weight: .semibold)
        drawText("气温", x: rect.minX + 671, yCenter: tempRow1Y, font: tempLabelFont, color: Self.amber, anchor: .left)
        drawMetricPair(value: ambientStr, unit: "℃", x: rect.minX + 752, yCenter: tempRow1Y,
                       valueFont: tempValueFont, unitFont: tempUnitFont,
                       valueColor: Self.bone, unitColor: Self.ash, anchor: .right, spacing: 1)
        drawText("电池", x: rect.minX + 671, yCenter: tempRow2Y, font: tempLabelFont, color: Self.amber, anchor: .left)
        drawMetricPair(value: batTempStr, unit: "℃", x: rect.minX + 752, yCenter: tempRow2Y,
                       valueFont: tempValueFont, unitFont: tempUnitFont,
                       valueColor: batTempColor, unitColor: batTempColor.withAlphaComponent(0.85), anchor: .right, spacing: 1)
        drawText("控温", x: rect.minX + 765, yCenter: tempRow1Y, font: tempLabelFont, color: Self.amber, anchor: .left)
        drawMetricPair(value: ctrlTempStr, unit: "℃", x: rect.minX + 854, yCenter: tempRow1Y,
                       valueFont: tempValueFont, unitFont: tempUnitFont,
                       valueColor: ctrlTempColor, unitColor: ctrlTempColor.withAlphaComponent(0.85), anchor: .right, spacing: 1)
        drawText("电机", x: rect.minX + 765, yCenter: tempRow2Y, font: tempLabelFont, color: Self.amber, anchor: .left)
        drawMetricPair(value: motorTempStr, unit: "℃", x: rect.minX + 854, yCenter: tempRow2Y,
                       valueFont: tempValueFont, unitFont: tempUnitFont,
                       valueColor: motorTempColor, unitColor: motorTempColor.withAlphaComponent(0.85), anchor: .right, spacing: 1)

        if !anyFresh {
            let statusText: String
            let dotColor: UIColor
            if connected {
                statusText = "OBD 已连接 · 等待车辆总线帧…"
                dotColor = Self.kelp
            } else if let boundName {
                statusText = "OBD \(boundName) 连接中…"
                dotColor = Self.amber
            } else {
                statusText = "OBD 未绑定"
                dotColor = Self.ash
            }
            let dotRect = CGRect(x: rect.minX + 46, y: cy - 5, width: 10, height: 10)
            dotColor.setFill()
            UIBezierPath(ovalIn: dotRect).fill()
            drawText(statusText, x: rect.minX + 64, yCenter: cy,
                     font: Self.labelFont(18, weight: .semibold), color: Self.bone, anchor: .left)
            return
        }

        // 左转箭头右侧（第一行：电量 + 电压 | 模式 + 功率；第二行：电量条 + 续航）
        let socVal = batteryFresh ? telemetry.soc : nil
        let socStr = socVal.map { String(format: "%.0f", min(100, max(0, $0))) } ?? "--"
        let socColor: UIColor = {
            guard let socVal else { return Self.ash }
            if telemetry.isCharging || regen { return Self.kelp }
            if socVal <= 15 { return Self.ember }
            if socVal <= 30 { return Self.amber }
            return Self.kelp
        }()
        drawMetricPair(value: socStr, unit: "%", x: rect.minX + 42, yCenter: rect.minY + 28,
                       valueFont: Self.digitFont(30), unitFont: Self.digitFont(15),
                       valueColor: socColor, unitColor: socColor.withAlphaComponent(0.85), anchor: .left, spacing: 1)

        let voltVal = (batteryFresh || motorFresh) ? telemetry.voltageV : nil
        let voltStr = voltVal.map { String(format: "%.1f", $0) } ?? "--"
        drawMetricPair(value: voltStr, unit: "V", x: rect.minX + 194, yCenter: rect.minY + 29,
                       valueFont: Self.digitFont(25), unitFont: Self.labelFont(13, weight: .semibold),
                       valueColor: Self.iceCyan, unitColor: Self.ash, anchor: .right, spacing: 1)

        drawDivider(x: rect.minX + 204, cy: rect.minY + 28, height: 28)

        let modeTitle = motorFresh ? (telemetry.isCruise ? "巡航" : telemetry.driveMode.description) : "待机"
        let modeColor: UIColor
        if !motorFresh {
            modeColor = Self.ash
        } else if telemetry.isCruise {
            modeColor = Self.iceCyan
        } else {
            switch telemetry.driveMode {
            case .eco: modeColor = Self.kelp
            case .street: modeColor = Self.iceCyan
            case .sport: modeColor = Self.amber
            }
        }
        let modeRect = CGRect(x: rect.minX + 214, y: rect.minY + 13, width: 60, height: 30)
        modeColor.withAlphaComponent(0.22).setFill()
        UIRectFill(modeRect)
        drawText(modeTitle, x: modeRect.midX, yCenter: modeRect.midY,
                 font: Self.labelFont(17, weight: .bold), color: modeColor, anchor: .center)

        let powerKw: Double?
        if let controllerPowerW {
            powerKw = controllerPowerW / 1000.0
        } else {
            powerKw = (motorFresh || batteryFresh) ? telemetry.powerW.map { $0 / 1000.0 } : nil
        }
        let powerStr = powerKw.map { String(format: "%.1f", $0) } ?? "--"
        let powerColor = regen ? Self.kelp : ((powerKw ?? 0) >= 6.0 ? Self.amber : Self.bone)
        drawMetricPair(value: powerStr, unit: regen ? "kW 回充" : "kW", x: rect.minX + 284, yCenter: rect.minY + 28,
                       valueFont: Self.digitFont(29), unitFont: Self.labelFont(14, weight: .bold),
                       valueColor: powerColor, unitColor: regen ? Self.kelp : Self.amber, anchor: .left, spacing: 3)

        // 第二行：电池电量条 + 右侧紧跟「续航 144 km」
        let barRect = CGRect(x: rect.minX + 42, y: rect.minY + 57, width: 150, height: 10)
        UIColor(white: 1, alpha: 0.14).setFill()
        UIRectFill(barRect)
        if let socVal {
            let frac = CGFloat(min(1.0, max(0.0, socVal / 100.0)))
            let fillW = max(5, barRect.width * frac)
            socColor.setFill()
            UIRectFill(CGRect(x: barRect.minX, y: barRect.minY, width: fillW, height: barRect.height))
        }

        let effRange = resolveOverlayPillRange(telemetry: telemetry, now: now)
        let rangeStr = effRange.map { String(format: "%.0f", max(0, $0.km)) } ?? "--"
        drawMetricPair(value: "续航 \(rangeStr)", unit: "km", x: rect.minX + 206, yCenter: rect.minY + 62,
                       valueFont: Self.labelFont(20, weight: .semibold), unitFont: Self.labelFont(14, weight: .bold),
                       valueColor: Self.bone, unitColor: Self.amber, anchor: .left, spacing: 3)

        // 中间正上方：车速数字严格居中对齐屏幕中线 (x = 512) 即 CarPlay 车速圆圈正上方
        drawDivider(x: rect.minX + 394, cy: cy, height: 58)
        let gear = motorFresh ? (telemetry.driveGear ?? "-") : "-"
        let gearBg: UIColor = gear == "P" ? Self.ember.withAlphaComponent(0.24)
            : (gear == "D" ? Self.iceCyan.withAlphaComponent(0.25) : UIColor(white: 1, alpha: 0.12))
        let gearStroke: UIColor = gear == "P" ? Self.ember.withAlphaComponent(0.90)
            : (gear == "D" ? Self.iceCyan.withAlphaComponent(0.85) : UIColor(white: 1, alpha: 0.25))
        let gearTextColor: UIColor = gear == "P" ? Self.amber : (gear == "D" ? Self.iceCyan : Self.ash)
        let speedCenterX = rect.midX
        let gearRect = CGRect(x: speedCenterX - 102, y: cy - 32, width: 60, height: 64)
        gearBg.setFill()
        UIRectFill(gearRect)
        gearStroke.setStroke()
        let gearBorder = UIBezierPath(rect: gearRect.insetBy(dx: 1, dy: 1))
        gearBorder.lineWidth = 2.0
        gearBorder.stroke()
        drawText(gear, x: gearRect.midX, yCenter: gearRect.midY,
                 font: Self.digitFont(40), color: gearTextColor, anchor: .center)

        let speedStr = (motorFresh || dashFresh) ? telemetry.speedKmh.map { String(format: "%.0f", max(0, $0)) } ?? "--" : "--"
        let speedFont = Self.digitFont(62)
        let speedSize = (speedStr as NSString).size(withAttributes: [.font: speedFont])
        drawText(speedStr, x: speedCenterX, yCenter: cy,
                 font: speedFont, color: Self.bone, anchor: .center)
        drawText("km/h", x: speedCenterX + speedSize.width * 0.5 + 6, yCenter: cy + 8,
                 font: Self.labelFont(16, weight: .semibold), color: Self.ash, anchor: .left)
    }

    // MARK: - Full Screen Ultra Cluster (1024 x 600)

    private func drawFullCluster(rect: CGRect, telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                 boundName: String?, now: TimeInterval,
                                 displaySpeed: Double, displayPowerKw: Double,
                                 overlayState: FusionOverlayState,
                                 overrideClusterThemeID: String? = nil) {
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let rangeFresh = telemetry.isRangeFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let blinkOn = (Int(now * 1000.0) / 350) % 2 == 0

        let themeSnap = DashboardThemeStore.shared.renderSnapshot
        let auraColor: UIColor
        if regen {
            auraColor = Self.kelp
        } else if displaySpeed >= 90 {
            auraColor = Self.ember
        } else if displaySpeed >= 18 || telemetry.isDischarge(at: now) {
            auraColor = Self.amber
        } else {
            auraColor = themeSnap.theme.accentUIColor
        }

        let requestedThemeID = overrideClusterThemeID ?? themeSnap.clusterThemeID
        if let package = ExternalThemeRegistry.shared.package(for: requestedThemeID),
           let frameImage = ExternalThemeRuntime.shared.frame(
               for: package,
               telemetry: telemetry,
               connected: connected,
               now: now,
               displaySpeed: displaySpeed,
               displayPowerKw: displayPowerKw
           ) {
            UIImage(cgImage: frameImage).draw(in: rect)
            return
        }
        if ExternalThemeID.isExternal(requestedThemeID),
           let preview = ExternalThemeRegistry.shared.previewImage(forThemeID: requestedThemeID) {
            preview.draw(in: rect)
            return
        }

        let clusterSpec = DashboardThemeCatalog.spec(for: requestedThemeID)
        if clusterSpec.archetype != .classic {
            drawThemedCluster(rect: rect, spec: clusterSpec, telemetry: telemetry, connected: connected,
                              boundName: boundName, now: now, displaySpeed: displaySpeed,
                              displayPowerKw: displayPowerKw, overlayState: overlayState)
            return
        }

        // Backdrop (主题仪表固定使用纯深色主题底色，保证读数清晰)
        themeSnap.theme.backdropUIColor.setFill()
        UIRectFill(rect)
        if let ctx = UIGraphicsGetCurrentContext() {
            let center = CGPoint(x: W * 0.5, y: H * 0.48)
            let colors = [auraColor.withAlphaComponent(themeSnap.wallpaperEnabled ? 0.16 : 0.24).cgColor,
                          themeSnap.theme.backdropUIColor.withAlphaComponent(0.0).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) {
                ctx.drawRadialGradient(grad, startCenter: center, startRadius: 10,
                                       endCenter: center, endRadius: W * 0.45, options: [])
            }
        }

        let pad: CGFloat = 24
        let topH: CGFloat = 56
        let topRect = CGRect(x: pad, y: 16, width: W - pad * 2, height: topH)
        drawGlassCard(topRect, cornerRadius: 18, border: UIColor(white: 1, alpha: 0.14))

        // Top Bar Content
        let topCy = topRect.midY
        let turnIdle = Self.amber.withAlphaComponent(0.18)
        let turnLit = Self.amber.withAlphaComponent(blinkOn ? 1.0 : 0.22)
        drawTurnArrow(cx: topRect.minX + 26, cy: topCy, r: 9, left: true,
                      color: (dashFresh && telemetry.leftTurn) ? turnLit : turnIdle)
        drawTurnArrow(cx: topRect.maxX - 26, cy: topCy, r: 9, left: false,
                      color: (dashFresh && telemetry.rightTurn) ? turnLit : turnIdle)

        let headOn = dashFresh && (telemetry.highBeam || telemetry.lowBeam || telemetry.positionLamp)
        let headColor: UIColor = !dashFresh ? Self.ash
            : (telemetry.highBeam ? Self.iceCyan : (telemetry.lowBeam ? Self.bone : Self.ash))
        drawHeadlightIcon(cx: topRect.minX + 68, cy: topCy, size: 18, on: headOn,
                          highBeam: telemetry.highBeam, color: headColor)
        drawText(dashFresh ? telemetry.headlightText : "灯光 --", x: topRect.minX + 86, yCenter: topCy,
                 font: Self.labelFont(14, weight: .semibold), color: headColor, anchor: .left)

        // OBD pill left-center
        let obdText: String
        let obdDot: UIColor
        if connected && telemetry.isAnyFresh(at: now) {
            obdText = boundName ?? "OBD 在线"
            obdDot = Self.kelp
        } else if connected {
            obdText = "\(boundName ?? "OBD") 等待帧"
            obdDot = Self.iceCyan
        } else if let boundName {
            obdText = "\(boundName) 连接中"
            obdDot = Self.amber
        } else {
            obdText = "OBD 未绑定"
            obdDot = Self.ash
        }
        let dotRect = CGRect(x: topRect.minX + 178, y: topCy - 4, width: 8, height: 8)
        obdDot.setFill()
        UIBezierPath(ovalIn: dotRect).fill()
        drawText(obdText, x: topRect.minX + 194, yCenter: topCy,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .left)

        // Center Clock
        drawText(Self.formattedClock(), x: topRect.midX, yCenter: topCy,
                 font: Self.digitFont(22), color: Self.bone, anchor: .center)

        // Ambient Temperature right of clock (symmetrical with OBD pill on left)
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientValueStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"
        let ambientX = topRect.midX + 145
        drawText("气温", x: ambientX - 28, yCenter: topCy,
                 font: Self.labelFont(13, weight: .semibold), color: Self.amber, anchor: .right)
        drawMetricPair(value: ambientValueStr, unit: "℃", x: ambientX - 20, yCenter: topCy,
                       valueFont: Self.digitFont(20), unitFont: Self.labelFont(12, weight: .semibold),
                       valueColor: Self.bone, unitColor: Self.ash, anchor: .left)

        // Drive mode badge right-center
        let modeText = motorFresh ? (telemetry.isCruise ? "巡航模式" : "\(telemetry.driveMode.description)模式") : "CarPlay Ultra"
        let modeColor: UIColor = !motorFresh ? Self.iceCyan : (telemetry.isCruise ? Self.iceCyan : auraColor)
        let modePill = CGRect(x: topRect.maxX - 210, y: topCy - 14, width: 110, height: 28)
        modeColor.withAlphaComponent(0.18).setFill()
        UIBezierPath(roundedRect: modePill, cornerRadius: 14).fill()
        drawText(modeText, x: modePill.midX, yCenter: topCy,
                 font: Self.labelFont(13, weight: .bold), color: modeColor, anchor: .center)

        // Main 3-column stage
        let mainY: CGFloat = topRect.maxY + 18
        let mainH: CGFloat = 414
        let sideW: CGFloat = 248
        let sideGap: CGFloat = 16
        let halfCardH: CGFloat = (mainH - sideGap) * 0.5

        // Left Top: SOC & Range
        let socCard = CGRect(x: pad, y: mainY, width: sideW, height: halfCardH)
        let socVal = batteryFresh ? telemetry.soc : nil
        let socColor: UIColor = {
            guard let socVal else { return Self.ash }
            if telemetry.isCharging || regen { return Self.kelp }
            if socVal <= 15 { return Self.ember }
            if socVal <= 30 { return Self.amber }
            return Self.kelp
        }()
        drawGlassCard(socCard, cornerRadius: 20, border: socColor.withAlphaComponent(0.32))
        drawText("剩余电量 SOC", x: socCard.minX + 18, yCenter: socCard.minY + 26,
                 font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        if let specBadge = telemetry.batterySpecText ?? telemetry.sohPercent.flatMap({ $0 > 0 ? "SOH \($0)%" : nil }) {
            drawText(specBadge, x: socCard.maxX - 18, yCenter: socCard.minY + 26,
                     font: Self.labelFont(12, weight: .semibold), color: Self.iceCyan, anchor: .right)
        }
        let socStr = socVal.map { String(format: "%.0f", min(100, max(0, $0))) } ?? "--"
        drawMetricPair(value: socStr, unit: "%", x: socCard.minX + 18, yCenter: socCard.minY + 84,
                       valueFont: Self.digitFont(54), unitFont: Self.digitFont(22),
                       valueColor: socColor, unitColor: socColor.withAlphaComponent(0.75), anchor: .left)
        let clusterRange = telemetry.effectiveRange(at: now)
        let rangeStr = clusterRange.map { String(format: "%@ %.1f km", $0.source.label, $0.km) } ?? "续航 --"
        drawText(rangeStr, x: socCard.minX + 18, yCenter: socCard.maxY - 52,
                 font: Self.labelFont(15, weight: .semibold), color: Self.bone, anchor: .left)
        drawSegmentedBar(rect: CGRect(x: socCard.minX + 18, y: socCard.maxY - 30, width: sideW - 36, height: 12),
                         fraction: CGFloat((socVal ?? 0) / 100.0), segments: 10, fillColor: socColor)

        // Left Bottom: Voltage / Current / Battery Temp & Available SOC
        let elecCard = CGRect(x: pad, y: mainY + halfCardH + sideGap, width: sideW, height: halfCardH)
        drawGlassCard(elecCard, cornerRadius: 20)
        drawText("电池电气", x: elecCard.minX + 18, yCenter: elecCard.minY + 26,
                 font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        if let avail = batteryFresh ? telemetry.availableSoc : nil {
            drawText(String(format: "可用 %.0f%%", avail), x: elecCard.maxX - 18, yCenter: elecCard.minY + 26,
                     font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .right)
        }
        let voltStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1f", $0) } ?? "--" : "--"
        let curStr = (batteryFresh || motorFresh) ? telemetry.currentA.map { String(format: "%.1f", $0) } ?? "--" : "--"
        let batTempStr = batteryFresh ? telemetry.batteryTempC.map { String(format: "%.0f ℃", $0) } ?? "--" : "--"
        let cellTempText: String = {
            guard batteryFresh else { return "电温 --" }
            if let tMax = telemetry.cellTempMaxC, let tMin = telemetry.cellTempMinC {
                return String(format: "芯温 %.0f~%.0f℃", tMin, tMax)
            }
            if let tMax = telemetry.cellTempMaxC {
                return String(format: "芯高 %.0f℃", tMax)
            }
            return "电温 \(batTempStr)"
        }()
        let cellTempColor: UIColor = {
            guard batteryFresh, let tMax = telemetry.cellTempMaxC else { return Self.ash }
            if tMax >= 55 { return Self.ember }
            if tMax >= 45 { return Self.amber }
            return Self.ash
        }()
        drawMetricPair(value: voltStr, unit: "V", x: elecCard.minX + 18, yCenter: elecCard.minY + 76,
                       valueFont: Self.digitFont(34), unitFont: Self.labelFont(15, weight: .semibold),
                       valueColor: Self.iceCyan, unitColor: Self.ash, anchor: .left)
        // 右侧展示电芯单体压差 ΔV（max - min，来自 0x81）
        let deltaVal = dashFresh ? telemetry.cellDeltaMv : nil
        let deltaColor: UIColor = {
            guard let d = deltaVal else { return Self.ash.withAlphaComponent(0.7) }
            if d >= 100 { return Self.ember }
            if d >= 50 { return Self.amber }
            return Self.kelp
        }()
        drawText("压差 ΔV", x: elecCard.maxX - 18, yCenter: elecCard.minY + 62,
                 font: Self.labelFont(11, weight: .semibold), color: Self.ash, anchor: .right)
        drawText(deltaVal.map { "\($0)mV" } ?? "-- mV", x: elecCard.maxX - 18, yCenter: elecCard.minY + 84,
                 font: Self.digitFont(19), color: deltaColor, anchor: .right)
        drawMetricPair(value: curStr, unit: "A", x: elecCard.minX + 18, yCenter: elecCard.minY + 126,
                       valueFont: Self.digitFont(30), unitFont: Self.labelFont(14, weight: .semibold),
                       valueColor: regen ? Self.kelp : Self.bone, unitColor: Self.ash, anchor: .left)
        drawText(cellTempText, x: elecCard.minX + 18, yCenter: elecCard.maxY - 24,
                 font: Self.labelFont(13, weight: .medium), color: cellTempColor, anchor: .left)
        if let soh = batteryFresh ? telemetry.sohPercent : nil, soh > 0 {
            drawText("SOH \(soh)%", x: elecCard.maxX - 18, yCenter: elecCard.maxY - 24,
                     font: Self.labelFont(12, weight: .semibold), color: Self.kelp, anchor: .right)
        }

        // Center Hero: 220-deg Speed Arc Gauge
        let gaugeCenter = CGPoint(x: W * 0.5, y: mainY + mainH * 0.54)
        let gaugeRadius: CGFloat = 178
        let gaugeRunState: String? = {
            if telemetry.hasFault { return "故障" }
            if motorFresh && telemetry.sideStandDown { return "边撑" }
            if batteryFresh && telemetry.isCharging { return "充电中" }
            return motorFresh ? telemetry.runStateText : nil
        }()
        drawSpeedGauge(center: gaugeCenter, radius: gaugeRadius, speed: displaySpeed,
                       speedReady: speedReady, accent: auraColor, gear: motorFresh ? (telemetry.driveGear ?? "-") : "-",
                       runState: gaugeRunState,
                       alertColor: telemetry.hasFault ? Self.ember : ((motorFresh && telemetry.sideStandDown) ? Self.amber : nil))

        // 中央速度表下方状态角标条：自动驻车 / 刹车断电 / 能量回收 / 后雷达
        let chipY: CGFloat = mainY + mainH - 18
        let holdOn = motorFresh && telemetry.autoHoldState == 1
        let brakeOn = motorFresh && telemetry.brakeCutoffActive
        let regenLvl = motorFresh ? telemetry.regenState : 0
        let regenChipText: String = {
            if regenLvl == 2 { return "回收·强" }
            if regenLvl == 1 { return "回收·弱" }
            return regen ? "回收中" : "回收·关"
        }()
        let regenOn = regenLvl > 0 || regen
        let radarChipText: String = {
            guard telemetry.rearRadarPresent else { return "雷达 --" }
            if telemetry.rearRadarStatus == 2 { return "雷达故障" }
            if telemetry.rearRadarBsd == 2 || telemetry.rearRadarRcw == 2 { return "雷达预警" }
            if telemetry.rearRadarMode == 1 { return "雷达在线" }
            if telemetry.rearRadarStatus == 1 { return "雷达待机" }
            return "雷达关"
        }()
        let radarChipColor: UIColor = {
            guard telemetry.rearRadarPresent else { return Self.ash }
            if telemetry.rearRadarStatus == 2 || telemetry.rearRadarBsd == 2 || telemetry.rearRadarRcw == 2 { return Self.ember }
            if telemetry.rearRadarMode == 1 { return Self.iceCyan }
            if telemetry.rearRadarStatus == 1 { return Self.amber }
            return Self.ash
        }()
        let chips: [(String, UIColor, Bool)] = [
            (holdOn ? "自动驻车" : "驻车关", Self.amber, holdOn),
            (brakeOn ? "刹车断电" : "刹车正常", brakeOn ? Self.ember : Self.ash, brakeOn),
            (regenChipText, Self.kelp, regenOn),
            (radarChipText, radarChipColor, telemetry.rearRadarPresent && telemetry.rearRadarMode != 0)
        ]
        let chipW: CGFloat = 92
        let chipH: CGFloat = 26
        let chipGap: CGFloat = 10
        let totalChipW = chipW * CGFloat(chips.count) + chipGap * CGFloat(chips.count - 1)
        var chipX = W * 0.5 - totalChipW * 0.5
        for (text, color, active) in chips {
            let chipRect = CGRect(x: chipX, y: chipY - chipH * 0.5, width: chipW, height: chipH)
            drawClusterStatusChip(chipRect, text: text, color: color, active: active)
            chipX += chipW + chipGap
        }



        // Right Top: Real-time Power & Throttle
        let rightX = W - pad - sideW
        let powCard = CGRect(x: rightX, y: mainY, width: sideW, height: halfCardH)
        drawGlassCard(powCard, cornerRadius: 20, border: regen ? Self.kelp.withAlphaComponent(0.4) : UIColor(white: 1, alpha: 0.14))
        drawText(regen ? "动能回收 POWER" : "实时功率 POWER", x: powCard.minX + 18, yCenter: powCard.minY + 26,
                 font: Self.labelFont(13, weight: .semibold), color: regen ? Self.kelp : Self.ash, anchor: .left)
        if motorFresh && telemetry.speedLimitUnlocked {
            drawText("已解限速", x: powCard.maxX - 18, yCenter: powCard.minY + 26,
                     font: Self.labelFont(12, weight: .semibold), color: Self.kelp, anchor: .right)
        }
        let powStr = powerReady ? String(format: "%.2f", displayPowerKw) : "--"
        let powColor = regen ? Self.kelp : (displayPowerKw >= 6.0 ? Self.amber : Self.bone)
        drawMetricPair(value: powStr, unit: "kW", x: powCard.minX + 18, yCenter: powCard.minY + 84,
                       valueFont: Self.digitFont(46), unitFont: Self.labelFont(18, weight: .semibold),
                       valueColor: powColor, unitColor: Self.ash, anchor: .left)
        let throttleStr = motorFresh ? telemetry.throttlePercent.map { "转把开度 \($0)%" } ?? "转把 --" : "转把 --"
        drawText(throttleStr, x: powCard.minX + 18, yCenter: powCard.maxY - 52,
                 font: Self.labelFont(14, weight: .semibold), color: Self.ash, anchor: .left)
        let powerFrac = powerReady ? CGFloat(min(1.0, abs(displayPowerKw) / 12.0)) : 0
        drawSegmentedBar(rect: CGRect(x: powCard.minX + 18, y: powCard.maxY - 30, width: sideW - 36, height: 12),
                         fraction: powerFrac, segments: 10, fillColor: regen ? Self.kelp : Self.iceCyan)

        // Right Bottom: Motor RPM / Torque / Controller Temp / SoE
        let motorCard = CGRect(x: rightX, y: mainY + halfCardH + sideGap, width: sideW, height: halfCardH)
        drawGlassCard(motorCard, cornerRadius: 20)
        drawText("驱动系统", x: motorCard.minX + 18, yCenter: motorCard.minY + 26,
                 font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        let torqueStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1f Nm", $0) } ?? "-- Nm" : "-- Nm"
        drawText("扭矩 \(torqueStr)", x: motorCard.maxX - 18, yCenter: motorCard.minY + 26,
                 font: Self.labelFont(12, weight: .semibold), color: Self.iceCyan, anchor: .right)
        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0)" } ?? "--" : "--"
        drawMetricPair(value: rpmStr, unit: "RPM", x: motorCard.minX + 18, yCenter: motorCard.minY + 76,
                       valueFont: Self.digitFont(32), unitFont: Self.labelFont(14, weight: .semibold),
                       valueColor: Self.bone, unitColor: Self.ash, anchor: .left)
        let ctrlTempVal = motorFresh ? telemetry.controllerTempC : nil
        let ctrlTempStr = ctrlTempVal.map { String(format: "%.0f ℃", $0) } ?? "--"
        let tempLabel: String = {
            if let mt = motorFresh ? telemetry.motorTempC : nil {
                return "控温 \(ctrlTempStr) · 机温 \(Self.temperatureText(mt, allowDecimal: true))℃"
            }
            return "控温 \(ctrlTempStr)"
        }()
        let ctrlTempColor: UIColor = (ctrlTempVal ?? 0) >= 85 ? Self.ember : ((ctrlTempVal ?? 0) >= 70 ? Self.amber : Self.bone)
        let soeStr = batteryFresh ? telemetry.soeWh.map { String(format: "%.0f Wh", $0) } ?? "--" : "--"
        drawText(tempLabel, x: motorCard.minX + 18, yCenter: motorCard.minY + 124,
                 font: Self.labelFont(14, weight: .medium), color: ctrlTempColor, anchor: .left)
        drawText("剩余能量  \(soeStr)", x: motorCard.minX + 18, yCenter: motorCard.maxY - 26,
                 font: Self.labelFont(14, weight: .medium), color: Self.ash, anchor: .left)

        // Bottom Dock
        let dockY = mainY + mainH + 14
        let dockRect = CGRect(x: pad, y: dockY, width: W - pad * 2, height: H - dockY - 14)
        drawGlassCard(dockRect, cornerRadius: 18)
        let dockCy = dockRect.midY
        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("总里程 \(odoStr)", x: dockRect.minX + 24, yCenter: dockCy,
                 font: Self.labelFont(15, weight: .semibold), color: Self.bone, anchor: .left)
        drawTireAlertStrip(rect: rect, spec: DashboardThemeCatalog.spec(for: "classic"),
                           x: dockRect.minX + 356, yCenter: dockCy, anchor: .left)
        drawText("小计 \(tripStr)", x: dockRect.minX + 240, yCenter: dockCy,
                 font: Self.labelFont(15, weight: .semibold), color: Self.iceCyan, anchor: .left)
        drawAudioBadgePill(centerX: dockRect.midX + 34, cy: dockCy, overlayState: overlayState)
        let dockHint = overlayState.menuOpen ? "▲▼ 选择 · SET 确认 · BACK 关闭" : "SET 菜单 · BACK 返回"
        drawText(dockHint, x: dockRect.maxX - 24, yCenter: dockCy,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }


    // MARK: - Dynamic Theme Helper: 4 Status Chips

    private func clusterStatusChips(telemetry: ZeehoVehicleTelemetry, motorFresh: Bool, regen: Bool) -> [(String, UIColor, Bool)] {
        let holdOn = motorFresh && telemetry.autoHoldState == 1
        let brakeOn = motorFresh && telemetry.brakeCutoffActive
        let regenLvl = motorFresh ? telemetry.regenState : 0
        let regenChipText: String = {
            if regenLvl == 2 { return "回收·强" }
            if regenLvl == 1 { return "回收·弱" }
            return regen ? "回收中" : "回收·关"
        }()
        let regenOn = regenLvl > 0 || regen
        let radarChipText: String = {
            guard telemetry.rearRadarPresent else { return "雷达 --" }
            if telemetry.rearRadarStatus == 2 { return "雷达故障" }
            if telemetry.rearRadarBsd == 2 || telemetry.rearRadarRcw == 2 { return "雷达预警" }
            if telemetry.rearRadarMode == 1 { return "雷达在线" }
            if telemetry.rearRadarStatus == 1 { return "雷达待机" }
            return "雷达关"
        }()
        let radarChipColor: UIColor = {
            guard telemetry.rearRadarPresent else { return Self.ash }
            if telemetry.rearRadarStatus == 2 || telemetry.rearRadarBsd == 2 || telemetry.rearRadarRcw == 2 { return Self.ember }
            if telemetry.rearRadarMode == 1 { return Self.iceCyan }
            if telemetry.rearRadarStatus == 1 { return Self.amber }
            return Self.ash
        }()
        return [
            (holdOn ? "自动驻车" : "驻车关", Self.amber, holdOn),
            (brakeOn ? "刹车断电" : "刹车正常", brakeOn ? Self.ember : Self.ash, brakeOn),
            (regenChipText, Self.kelp, regenOn),
            (radarChipText, radarChipColor, telemetry.rearRadarPresent && telemetry.rearRadarMode != 0)
        ]
    }

    private func drawChipRow(centerX: CGFloat, centerY: CGFloat, chips: [(String, UIColor, Bool)],
                             chipW: CGFloat = 92, chipH: CGFloat = 26, chipGap: CGFloat = 10) {
        let totalW = chipW * CGFloat(chips.count) + chipGap * CGFloat(chips.count - 1)
        var x = centerX - totalW * 0.5
        for (text, color, active) in chips {
            let r = CGRect(x: x, y: centerY - chipH * 0.5, width: chipW, height: chipH)
            drawClusterStatusChip(r, text: text, color: color, active: active)
            x += chipW + chipGap
        }
    }

    private func cellTempSummary(telemetry: ZeehoVehicleTelemetry, batteryFresh: Bool) -> (text: String, color: UIColor) {
        let batStr = batteryFresh ? telemetry.batteryTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        guard batteryFresh else { return ("电温 --", Self.ash) }
        if let tMax = telemetry.cellTempMaxC, let tMin = telemetry.cellTempMinC {
            let col: UIColor = tMax >= 55 ? Self.ember : (tMax >= 45 ? Self.amber : Self.ash)
            return (String(format: "芯温 %.0f~%.0f℃", tMin, tMax), col)
        }
        if let tMax = telemetry.cellTempMaxC {
            let col: UIColor = tMax >= 55 ? Self.ember : (tMax >= 45 ? Self.amber : Self.ash)
            return (String(format: "芯高 %.0f℃", tMax), col)
        }
        return ("电温 \(batStr)", Self.ash)
    }

    // MARK: - Theme 2: 钛曜巨盘 (Apex)

    private func drawApexCluster(rect: CGRect, telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                 boundName: String?, now: TimeInterval,
                                 displaySpeed: Double, displayPowerKw: Double,
                                 themeSnap: DashboardThemeRenderSnapshot,
                                 overlayState: FusionOverlayState) {
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"

        UIColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1.0).setFill()
        UIRectFill(rect)

        let cx: CGFloat = 310
        let cy: CGFloat = H * 0.50
        let radius: CGFloat = 216
        let startA: CGFloat = 135.0 * .pi / 180.0
        let endA: CGFloat = 405.0 * .pi / 180.0
        let speedFrac = speedReady ? CGFloat(min(1.0, max(0.0, displaySpeed / 140.0))) : 0
        let accent = displaySpeed >= 100 ? Self.ember : (regen ? Self.kelp : Self.bone)

        let track = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: radius, startAngle: startA, endAngle: endA, clockwise: true)
        UIColor(white: 1, alpha: 0.10).setStroke()
        track.lineWidth = 10
        track.lineCapStyle = .round
        track.stroke()

        if speedFrac > 0.005 {
            let active = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: radius,
                                      startAngle: startA, endAngle: startA + (endA - startA) * speedFrac, clockwise: true)
            accent.setStroke()
            active.lineWidth = 10
            active.lineCapStyle = .round
            active.stroke()
        }

        for i in 0...28 {
            let f = CGFloat(i) / 28.0
            let a = startA + (endA - startA) * f
            let major = i % 4 == 0
            let rIn = radius - (major ? 26 : 18)
            let rOut = radius - 10
            let lp = UIBezierPath()
            lp.move(to: CGPoint(x: cx + cos(a) * rIn, y: cy + sin(a) * rIn))
            lp.addLine(to: CGPoint(x: cx + cos(a) * rOut, y: cy + sin(a) * rOut))
            ((f >= 0.78) ? Self.ember : UIColor(white: 1, alpha: major ? 0.8 : 0.35)).setStroke()
            lp.lineWidth = major ? 2.5 : 1.2
            lp.stroke()
        }

        let spdStr = speedReady ? String(format: "%.0f", max(0, displaySpeed)) : "--"
        drawText(spdStr, x: cx, yCenter: cy - 16, font: Self.digitFont(128), color: Self.bone, anchor: .center)
        drawText("KM/H", x: cx, yCenter: cy + 62, font: Self.labelFont(16, weight: .bold), color: Self.ash, anchor: .center)
        let gearStr = motorFresh ? (telemetry.driveGear ?? "-") : "-"
        let modeStr = motorFresh ? telemetry.driveMode.description : "待机"
        drawText("\(gearStr) · \(modeStr)", x: cx, yCenter: cy + 102,
                 font: Self.labelFont(16, weight: .bold), color: regen ? Self.kelp : themeSnap.theme.accentUIColor, anchor: .center)

        let rx: CGFloat = 580
        let rw: CGFloat = W - rx - 32
        drawText(Self.formattedClock(), x: rx, yCenter: 42, font: Self.digitFont(28), color: Self.bone, anchor: .left)
        drawText("气温 \(ambientStr)℃", x: rx + rw, yCenter: 42, font: Self.labelFont(15, weight: .semibold), color: Self.amber, anchor: .right)

        UIColor(white: 1, alpha: 0.14).setFill()
        UIRectFill(CGRect(x: rx, y: 70, width: rw, height: 1))

        let powVal = powerReady ? String(format: "%.2f", displayPowerKw) : "--"
        drawText(regen ? "动能回收" : "输出功率", x: rx, yCenter: 102, font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        drawMetricPair(value: powVal, unit: "kW", x: rx + rw, yCenter: 102,
                       valueFont: Self.digitFont(30), unitFont: Self.labelFont(13, weight: .semibold),
                       valueColor: regen ? Self.kelp : Self.bone, unitColor: Self.ash, anchor: .right)
        let powFrac = powerReady ? CGFloat(min(1.0, abs(displayPowerKw) / 12.0)) : 0
        drawSegmentedBar(rect: CGRect(x: rx, y: 126, width: rw, height: 12), fraction: powFrac, segments: 18,
                         fillColor: regen ? Self.kelp : (displayPowerKw >= 6 ? Self.ember : themeSnap.theme.accentUIColor))

        let socVal = batteryFresh ? telemetry.soc : nil
        let socStr = socVal.map { String(format: "%.0f%%", $0) } ?? "--%"
        let rangeStr = telemetry.effectiveRange(at: now).map { String(format: "%.1f km", $0.km) } ?? "-- km"
        drawText("电量 SOC", x: rx, yCenter: 176, font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        drawText("\(socStr)  ·  续航 \(rangeStr)", x: rx + rw, yCenter: 176,
                 font: Self.digitFont(22), color: (socVal ?? 100) <= 20 ? Self.ember : Self.kelp, anchor: .right)
        drawSegmentedBar(rect: CGRect(x: rx, y: 198, width: rw, height: 10), fraction: CGFloat((socVal ?? 0) / 100.0), segments: 16,
                         fillColor: (socVal ?? 100) <= 20 ? Self.ember : Self.kelp)

        let cellInfo = cellTempSummary(telemetry: telemetry, batteryFresh: batteryFresh)
        let deltaStr = (dashFresh ? telemetry.cellDeltaMv : nil).map { "\($0)mV" } ?? "-- mV"
        let deltaCol: UIColor = (telemetry.cellDeltaMv ?? 0) >= 100 ? Self.ember : ((telemetry.cellDeltaMv ?? 0) >= 50 ? Self.amber : Self.kelp)
        let ctrlStr = motorFresh ? telemetry.controllerTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        let motStr = motorFresh ? telemetry.motorTempC.map { "\(Self.temperatureText($0, allowDecimal: true))℃" } ?? "--" : "--"
        let vStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--" : "--"
        let iStr = (batteryFresh || motorFresh) ? telemetry.currentA.map { String(format: "%.1fA", $0) } ?? "--" : "--"
        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0)" } ?? "--" : "--"
        let tqStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1fNm", $0) } ?? "--" : "--"

        let gridItems: [(String, String, UIColor)] = [
            ("电压 / 电流", "\(vStr)  \(iStr)", Self.iceCyan),
            ("电芯压差 ΔV", deltaStr, deltaCol),
            ("温度分布", cellInfo.text, cellInfo.color),
            ("控温 / 机温", "\(ctrlStr) / \(motStr)", Self.bone),
            ("转速 RPM", rpmStr, Self.bone),
            ("估算扭矩", tqStr, Self.iceCyan)
        ]
        for (idx, item) in gridItems.enumerated() {
            let col = idx % 2
            let row = idx / 2
            let ix = rx + CGFloat(col) * (rw * 0.5 + 8)
            let iy = 240 + CGFloat(row) * 70
            let tile = CGRect(x: ix, y: iy, width: rw * 0.5 - 8, height: 56)
            drawGlassCard(tile, cornerRadius: 12, fill: UIColor(white: 1, alpha: 0.05), border: UIColor(white: 1, alpha: 0.12))
            drawText(item.0, x: tile.minX + 12, yCenter: tile.minY + 18, font: Self.labelFont(11, weight: .semibold), color: Self.ash, anchor: .left)
            drawText(item.1, x: tile.minX + 12, yCenter: tile.minY + 39, font: Self.digitFont(16), color: item.2, anchor: .left)
        }

        let chips = clusterStatusChips(telemetry: telemetry, motorFresh: motorFresh, regen: regen)
        drawChipRow(centerX: rx + rw * 0.5, centerY: 486, chips: chips, chipW: 94, chipH: 26, chipGap: 8)

        UIColor(white: 1, alpha: 0.12).setFill()
        UIRectFill(CGRect(x: 28, y: H - 56, width: W - 56, height: 1))
        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("总里程 \(odoStr)   ·   小计 \(tripStr)", x: 32, yCenter: H - 28,
                 font: Self.labelFont(14, weight: .medium), color: Self.ash, anchor: .left)
        drawAudioBadgePill(centerX: W * 0.5 + 80, cy: H - 28, overlayState: overlayState)
        drawText(boundName ?? "ZEENO", x: W - 32, yCenter: H - 28,
                 font: Self.labelFont(13, weight: .semibold), color: connected ? Self.kelp : Self.ash, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }

    // MARK: - 31 套 NinebotDash 风格动态主题分发 + 胎压告警角标

    private func drawTireAlertStrip(rect: CGRect, spec: DashboardClusterSpec, x: CGFloat, yCenter: CGFloat, anchor: Anchor = .left) {
        let tire = AppTireSnapshotStore.shared.snapshot
        let text: String
        let col: UIColor
        if let alert = tire.alertSummary {
            text = "⚠ \(alert)  \(tire.compactText)"
            col = Self.ember
        } else if tire.hasData {
            text = "胎压 \(tire.compactText) bar"
            col = spec.isDark ? Self.kelp : UIColor(red: 0.08, green: 0.52, blue: 0.28, alpha: 1.0)
        } else {
            text = "胎压 -- / --"
            col = spec.textSecondary
        }
        drawText(text, x: x, yCenter: yCenter, font: Self.labelFont(12, weight: .bold), color: col, anchor: anchor)
    }

    private func drawThemedCluster(rect: CGRect, spec: DashboardClusterSpec,
                                   telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                   boundName: String?, now: TimeInterval,
                                   displaySpeed: Double, displayPowerKw: Double,
                                   overlayState: FusionOverlayState) {
        switch spec.id {
        case "cyber":
            drawNativeCyberTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "track":
            drawNativeTrackTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "daylight":
            drawNativeDaylightTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "motosport":
            drawNativeMotoSportTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "hyper":
            drawNativeHyperTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "firefly":
            drawNativeFireflyTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "blade":
            drawNativeBladeTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "kinetik":
            drawNativeKinetikTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "cockpit":
            drawNativeCockpitTheme(rect: rect, telemetry: telemetry, connected: connected,
                                   boundName: boundName, now: now,
                                   displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "navhud":
            drawNativeNavHudTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "warp":
            drawNativeWarpTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "apex":
            drawNativeApexTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "aurorachord":
            drawNativeAuroraChordTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "puremap":
            drawNativePureMapTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "gearshift":
            drawNativeGearshiftTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "freedom":
            drawNativeFreedomTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "windline":
            drawNativeWindlineTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "orbitalpost":
            drawNativeOrbitalPostTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "moon":
            drawNativeMoonTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "lightdots":
            drawNativeLightDotsTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "pocketarcade":
            drawNativePocketArcadeTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "coinop":
            drawNativeCoinOpTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "chromaflux":
            drawNativeChromaFluxTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "studio4580012345":
            drawNativeFerrariGialloTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "asuka":
            drawNativeAsukaTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "hajimiao":
            drawNativeHajimiaoTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "bigfish":
            drawNativeBigFishTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "claudenoble":
            drawNativeClaudeNobleTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "papaya720":
            drawNativePapaya720Theme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "outproud":
            drawNativeOutProudTheme(rect: rect, telemetry: telemetry, now: now, displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        case "sixstars":
            drawNativeSixStarsTheme(rect: rect, spec: spec, telemetry: telemetry, connected: connected,
                                    boundName: boundName, now: now,
                                    displaySpeed: displaySpeed, displayPowerKw: displayPowerKw); return
        default:
            break
        }
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"
        let accent = regen ? Self.kelp : (displaySpeed >= 100 ? Self.ember : spec.accentPrimary)
        let sec = spec.accentSecondary
        let txt = spec.textPrimary
        let sub = spec.textSecondary
        let isDark = spec.isDark

        spec.bgColor.setFill()
        UIRectFill(rect)

        switch spec.archetype {
        case .artworkHud:
            if let img = spec.heroImage {
                let iw = img.size.width, ih = img.size.height
                if iw > 0 && ih > 0 {
                    let scale = min((W * 0.56) / iw, (H * 0.88) / ih)
                    let dw = iw * scale, dh = ih * scale
                    let drawRect = CGRect(x: W * 0.5 - dw * 0.5, y: H * 0.5 - dh * 0.5 - 8, width: dw, height: dh)
                    img.draw(in: drawRect, blendMode: .normal, alpha: 0.90)
                }
            }
            UIColor(white: 0, alpha: 0.24).setFill()
            UIRectFill(rect)

        case .evaSlash:
            let stripeH: CGFloat = 14
            for sx in stride(from: -20 as CGFloat, to: W + 20, by: 26) {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: sx, y: 0))
                p.addLine(to: CGPoint(x: sx + 12, y: 0))
                p.addLine(to: CGPoint(x: sx + 2, y: stripeH))
                p.addLine(to: CGPoint(x: sx - 10, y: stripeH))
                p.close()
                (sx < W * 0.3 ? spec.accentWarn : accent).setFill()
                p.fill()

                let pb = UIBezierPath()
                pb.move(to: CGPoint(x: sx, y: H - stripeH))
                pb.addLine(to: CGPoint(x: sx + 12, y: H - stripeH))
                pb.addLine(to: CGPoint(x: sx + 2, y: H))
                pb.addLine(to: CGPoint(x: sx - 10, y: H))
                pb.close()
                accent.withAlphaComponent(0.75).setFill()
                pb.fill()
            }
            let beam = UIBezierPath()
            beam.move(to: CGPoint(x: W * 0.56, y: stripeH))
            beam.addLine(to: CGPoint(x: W * 0.64, y: stripeH))
            beam.addLine(to: CGPoint(x: W * 0.34, y: H - stripeH))
            beam.addLine(to: CGPoint(x: W * 0.28, y: H - stripeH))
            beam.close()
            accent.withAlphaComponent(0.18).setFill()
            beam.fill()

        case .warpTunnel:
            let center = CGPoint(x: W * 0.5, y: H * 0.48)
            let phase = CGFloat(now.truncatingRemainder(dividingBy: 1.0))
            let streakScale = CGFloat(min(1.0, max(0.20, displaySpeed / 90.0)))
            if let ctx = UIGraphicsGetCurrentContext() {
                for i in 0..<40 {
                    let ang = CGFloat(i) / 40.0 * 2.0 * .pi
                    let off = ((CGFloat(i) * 0.37) + phase * (0.4 + streakScale * 1.4)).truncatingRemainder(dividingBy: 1.0)
                    let r1 = 120 + off * 340
                    let r2 = r1 + 18 + streakScale * 54
                    ctx.setStrokeColor(accent.withAlphaComponent(0.12 + Double(off) * 0.28).cgColor)
                    ctx.setLineWidth(1.2 + streakScale)
                    ctx.move(to: CGPoint(x: center.x + cos(ang) * r1, y: center.y + sin(ang) * r1))
                    ctx.addLine(to: CGPoint(x: center.x + cos(ang) * r2, y: center.y + sin(ang) * r2))
                    ctx.strokePath()
                }
            }

        case .auroraWave:
            if let ctx = UIGraphicsGetCurrentContext() {
                for layer in 0..<3 {
                    let wp = UIBezierPath()
                    let baseY = H * (0.36 + CGFloat(layer) * 0.14)
                    wp.move(to: CGPoint(x: 0, y: baseY))
                    for x in stride(from: 0 as CGFloat, through: W, by: 24) {
                        let y = baseY + sin(x * 0.008 + CGFloat(layer) * 1.4 + CGFloat(now) * 0.6) * 28
                        wp.addLine(to: CGPoint(x: x, y: y))
                    }
                    ctx.addPath(wp.cgPath)
                    (layer == 0 ? accent : sec).withAlphaComponent(0.16).setStroke()
                    ctx.setLineWidth(14)
                    ctx.strokePath()
                }
            }

        case .dotMatrix:
            let step: CGFloat = 34
            accent.withAlphaComponent(0.08).setFill()
            for gx in stride(from: 20 as CGFloat, to: W, by: step) {
                for gy in stride(from: 20 as CGFloat, to: H, by: step) {
                    UIBezierPath(ovalIn: CGRect(x: gx, y: gy, width: 3, height: 3)).fill()
                }
            }

        case .wantedStars:
            for i in 0..<6 {
                let sx = W - 210 + CGFloat(i) * 30
                let lit = Double(i) < max(1, min(6, displaySpeed / 20.0))
                drawText("★", x: sx, yCenter: 34, font: Self.labelFont(20, weight: .bold),
                         color: lit ? accent : UIColor(white: 1, alpha: 0.18), anchor: .center)
            }

        default:
            break
        }

        let topY: CGFloat = spec.archetype == .evaSlash ? 36 : 30
        drawText(spec.name, x: 28, yCenter: topY, font: Self.labelFont(14, weight: .bold), color: accent, anchor: .left)
        drawText(Self.formattedClock(), x: W * 0.5 - 58, yCenter: topY, font: Self.digitFont(22), color: txt, anchor: .center)
        drawText("气温 \(ambientStr)℃", x: W * 0.5 + 58, yCenter: topY, font: Self.labelFont(14, weight: .semibold), color: spec.accentWarn, anchor: .center)
        let modeStr = motorFresh ? "\(telemetry.driveMode.description) · \(telemetry.driveGear ?? "-")" : "STANDBY"
        drawText(modeStr, x: W - 28, yCenter: topY, font: Self.labelFont(13, weight: .bold), color: sec, anchor: .right)

        let cx = spec.archetype == .apexDial ? 300 : W * 0.5
        let cy = H * 0.46
        let spdStr = speedReady ? String(format: "%.0f", max(0, displaySpeed)) : "--"
        let speedFrac = speedReady ? CGFloat(min(1.0, max(0.0, displaySpeed / 140.0))) : 0

        if spec.archetype == .trackBars || spec.archetype == .bladeSlash || spec.archetype == .kinetikRace {
            let count = 24
            let bw = (W - 48 - CGFloat(count - 1) * 5) / CGFloat(count)
            let lit = Int((speedFrac * CGFloat(count)).rounded())
            for i in 0..<count {
                let bx = 24 + CGFloat(i) * (bw + 5)
                let col: UIColor = i < 12 ? sec : (i < 18 ? spec.accentWarn : Self.ember)
                (i < lit ? col : (isDark ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 0, alpha: 0.10))).setFill()
                UIBezierPath(roundedRect: CGRect(x: bx, y: 54, width: bw, height: 14), cornerRadius: 3).fill()
            }
        } else if spec.archetype == .cockpitDual {
            let lr: CGFloat = 150
            let lc = CGPoint(x: 240, y: cy)
            let rc = CGPoint(x: W - 240, y: cy)
            let sa: CGFloat = 135 * .pi / 180, ea: CGFloat = 405 * .pi / 180
            for (pt, frac, col) in [(lc, speedFrac, accent), (rc, powerReady ? CGFloat(min(1.0, abs(displayPowerKw) / 12.0)) : 0, spec.accentWarn)] {
                let tr = UIBezierPath(arcCenter: pt, radius: lr, startAngle: sa, endAngle: ea, clockwise: true)
                (isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.12)).setStroke()
                tr.lineWidth = 10; tr.lineCapStyle = .round; tr.stroke()
                if frac > 0.01 {
                    let ac = UIBezierPath(arcCenter: pt, radius: lr, startAngle: sa, endAngle: sa + (ea - sa) * frac, clockwise: true)
                    col.setStroke(); ac.lineWidth = 10; ac.lineCapStyle = .round; ac.stroke()
                }
            }
        } else {
            let r: CGFloat = spec.archetype == .apexDial ? 202 : 162
            let sa: CGFloat = 135 * .pi / 180, ea: CGFloat = 405 * .pi / 180
            let tr = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: r, startAngle: sa, endAngle: ea, clockwise: true)
            (isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.12)).setStroke()
            tr.lineWidth = 12; tr.lineCapStyle = .round; tr.stroke()
            if speedFrac > 0.005 {
                let ac = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: r,
                                      startAngle: sa, endAngle: sa + (ea - sa) * speedFrac, clockwise: true)
                accent.setStroke(); ac.lineWidth = 12; ac.lineCapStyle = .round; ac.stroke()
            }
        }

        drawText(spdStr, x: cx, yCenter: cy - 12, font: Self.digitFont(128), color: txt, anchor: .center)
        drawText("KM/H", x: cx, yCenter: cy + 62, font: Self.labelFont(15, weight: .bold), color: accent, anchor: .center)
        let powVal = powerReady ? String(format: "%.2f kW", displayPowerKw) : "-- kW"
        drawText(powVal, x: cx, yCenter: cy + 94, font: Self.digitFont(22), color: regen ? Self.kelp : spec.accentWarn, anchor: .center)

        let cellInfo = cellTempSummary(telemetry: telemetry, batteryFresh: batteryFresh)
        let socVal = batteryFresh ? telemetry.soc : nil
        let socStr = socVal.map { String(format: "%.0f%%", $0) } ?? "--"
        let rangeStr = telemetry.effectiveRange(at: now).map { String(format: "%.1f km", $0.km) } ?? "--"
        let vStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--" : "--"
        let iStr = (batteryFresh || motorFresh) ? telemetry.currentA.map { String(format: "%.1fA", $0) } ?? "--" : "--"
        let deltaStr = (dashFresh ? telemetry.cellDeltaMv : nil).map { "\($0)mV" } ?? "--"
        let deltaCol: UIColor = (telemetry.cellDeltaMv ?? 0) >= 100 ? Self.ember : ((telemetry.cellDeltaMv ?? 0) >= 50 ? spec.accentWarn : Self.kelp)
        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0)" } ?? "--" : "--"
        let tqStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1fNm", $0) } ?? "--" : "--"
        let thrVal = motorFresh ? telemetry.throttlePercent : nil
        let thrStr = thrVal.map { "\($0)%" } ?? "--"
        let soeStr = batteryFresh ? telemetry.soeWh.map { String(format: "%.0fWh", $0) } ?? "--" : "--"
        let ctrlStr = motorFresh ? telemetry.controllerTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        let motStr = motorFresh ? telemetry.motorTempC.map { "\(Self.temperatureText($0, allowDecimal: true))℃" } ?? "--" : "--"
        let sohBadge: String? = {
            if let s = telemetry.batterySpecText, !s.isEmpty { return s }
            if batteryFresh, let soh = telemetry.sohPercent, soh > 0 { return "SOH \(soh)%" }
            return nil
        }()

        let divCol = isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.12)
        let cardBorder = accent.withAlphaComponent(0.32)
        if spec.archetype != .apexDial {
            // 左舱：电池与电芯全量信息（对称两列，无杂乱堆砌）
            let lCard = CGRect(x: 24, y: 98, width: 232, height: 318)
            drawGlassCard(lCard, cornerRadius: 14, fill: spec.surfaceColor, border: cardBorder)
            drawText("SOC", x: lCard.minX + 16, yCenter: lCard.minY + 22, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            if let badge = sohBadge {
                drawText(badge, x: lCard.maxX - 16, yCenter: lCard.minY + 22, font: Self.labelFont(11, weight: .bold), color: sec, anchor: .right)
            }
            drawText(socStr, x: lCard.minX + 16, yCenter: lCard.minY + 54, font: Self.digitFont(34), color: accent, anchor: .left)
            drawText(rangeStr, x: lCard.maxX - 16, yCenter: lCard.minY + 58, font: Self.labelFont(14, weight: .semibold), color: txt, anchor: .right)
            drawSegmentedBar(rect: CGRect(x: lCard.minX + 16, y: lCard.minY + 84, width: lCard.width - 32, height: 8),
                             fraction: CGFloat((socVal ?? 0) / 100.0), segments: 12,
                             fillColor: (socVal ?? 100) <= 20 ? Self.ember : accent)

            divCol.setFill()
            UIRectFill(CGRect(x: lCard.minX + 16, y: lCard.minY + 110, width: lCard.width - 32, height: 1))

            drawText("电压", x: lCard.minX + 16, yCenter: lCard.minY + 132, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            drawText("电流", x: lCard.maxX - 16, yCenter: lCard.minY + 132, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .right)
            drawText(vStr, x: lCard.minX + 16, yCenter: lCard.minY + 158, font: Self.digitFont(21), color: txt, anchor: .left)
            drawText(iStr, x: lCard.maxX - 16, yCenter: lCard.minY + 158, font: Self.digitFont(21), color: sec, anchor: .right)

            drawText("压差 ΔV", x: lCard.minX + 16, yCenter: lCard.minY + 196, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            drawText("电芯 / 电温", x: lCard.maxX - 16, yCenter: lCard.minY + 196, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .right)
            drawText(deltaStr, x: lCard.minX + 16, yCenter: lCard.minY + 222, font: Self.digitFont(18), color: deltaCol, anchor: .left)
            drawText(cellInfo.text, x: lCard.maxX - 16, yCenter: lCard.minY + 222, font: Self.labelFont(13, weight: .semibold), color: cellInfo.color, anchor: .right)

            divCol.setFill()
            UIRectFill(CGRect(x: lCard.minX + 16, y: lCard.minY + 252, width: lCard.width - 32, height: 1))
            drawTireAlertStrip(rect: rect, spec: spec, x: lCard.minX + 16, yCenter: lCard.minY + 284, anchor: .left)

            // 右舱：驱动与能耗全量信息（对称两列）
            let rCard = CGRect(x: W - 256, y: 98, width: 232, height: 318)
            drawGlassCard(rCard, cornerRadius: 14, fill: spec.surfaceColor, border: cardBorder)
            drawText("电机转速", x: rCard.minX + 16, yCenter: rCard.minY + 22, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            drawText("转把 \(thrStr)", x: rCard.maxX - 16, yCenter: rCard.minY + 22, font: Self.labelFont(11, weight: .bold), color: spec.accentWarn, anchor: .right)
            drawText("\(rpmStr) RPM", x: rCard.minX + 16, yCenter: rCard.minY + 54, font: Self.digitFont(28), color: txt, anchor: .left)
            drawSegmentedBar(rect: CGRect(x: rCard.minX + 16, y: rCard.minY + 84, width: rCard.width - 32, height: 8),
                             fraction: CGFloat(min(1.0, max(0.0, Double(thrVal ?? 0) / 100.0))), segments: 12,
                             fillColor: spec.accentWarn)

            divCol.setFill()
            UIRectFill(CGRect(x: rCard.minX + 16, y: rCard.minY + 110, width: rCard.width - 32, height: 1))

            drawText("估算扭矩", x: rCard.minX + 16, yCenter: rCard.minY + 132, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            drawText("剩余能量", x: rCard.maxX - 16, yCenter: rCard.minY + 132, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .right)
            drawText(tqStr, x: rCard.minX + 16, yCenter: rCard.minY + 158, font: Self.digitFont(20), color: sec, anchor: .left)
            drawText(soeStr, x: rCard.maxX - 16, yCenter: rCard.minY + 158, font: Self.digitFont(20), color: txt, anchor: .right)

            drawText("控制器温度", x: rCard.minX + 16, yCenter: rCard.minY + 196, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
            drawText("电机温度", x: rCard.maxX - 16, yCenter: rCard.minY + 196, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .right)
            drawText(ctrlStr, x: rCard.minX + 16, yCenter: rCard.minY + 222, font: Self.digitFont(19), color: (telemetry.controllerTempC ?? 0) >= 75 ? Self.amber : txt, anchor: .left)
            drawText(motStr, x: rCard.maxX - 16, yCenter: rCard.minY + 222, font: Self.digitFont(19), color: (telemetry.motorTempC ?? 0) >= 85 ? Self.amber : txt, anchor: .right)

            divCol.setFill()
            UIRectFill(CGRect(x: rCard.minX + 16, y: rCard.minY + 252, width: rCard.width - 32, height: 1))
            drawText(connected ? (boundName ?? "OBD 已连接") : "OBD 未连接",
                     x: rCard.maxX - 16, yCenter: rCard.minY + 284,
                     font: Self.labelFont(12, weight: .bold), color: connected ? Self.kelp : sub, anchor: .right)
        } else {
            let rx: CGFloat = 532, rw: CGFloat = W - rx - 28
            let socDetail = sohBadge.map { "\(socStr) · \($0)" } ?? socStr
            let tiles: [(String, String, UIColor)] = [
                ("电量 / 规格", socDetail, accent),
                ("续航里程", rangeStr, txt),
                ("电压 / 电流", "\(vStr) · \(iStr)", sec),
                ("电芯压差 ΔV", deltaStr, deltaCol),
                ("温度分布", cellInfo.text, cellInfo.color),
                ("控温 / 机温", "\(ctrlStr) / \(motStr)", txt),
                ("转速 / 扭矩", "\(rpmStr) · \(tqStr)", spec.accentWarn),
                ("转把 / 剩余", "\(thrStr) · \(soeStr)", txt)
            ]
            for (idx, item) in tiles.enumerated() {
                let col = idx % 2, row = idx / 2
                let ix = rx + CGFloat(col) * (rw * 0.5 + 8)
                let iy = 94 + CGFloat(row) * 76
                let tRect = CGRect(x: ix, y: iy, width: rw * 0.5 - 8, height: 64)
                drawGlassCard(tRect, cornerRadius: 12, fill: spec.surfaceColor, border: cardBorder)
                drawText(item.0, x: tRect.minX + 12, yCenter: tRect.minY + 20, font: Self.labelFont(11, weight: .semibold), color: sub, anchor: .left)
                drawText(item.1, x: tRect.minX + 12, yCenter: tRect.minY + 44, font: Self.digitFont(16), color: item.2, anchor: .left)
            }
            drawTireAlertStrip(rect: rect, spec: spec, x: rx + rw * 0.5, yCenter: 422, anchor: .center)
        }

        let chips = clusterStatusChips(telemetry: telemetry, motorFresh: motorFresh, regen: regen)
        drawChipRow(centerX: spec.archetype == .apexDial ? 764 : W * 0.5, centerY: 468, chips: chips, chipW: 96, chipH: 26, chipGap: 10)

        let botY: CGFloat = spec.archetype == .evaSlash ? H - 36 : H - 28
        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("ODO \(odoStr)  ·  TRIP \(tripStr)", x: 28, yCenter: botY, font: Self.labelFont(13, weight: .semibold), color: sub, anchor: .left)
        drawAudioBadgePill(centerX: W * 0.5 + 80, cy: botY, overlayState: overlayState)
        drawTireAlertStrip(rect: rect, spec: spec, x: W - 28, yCenter: botY, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }

    // MARK: - Theme 3: 赛道遥测 (Track)

    private func drawTrackCluster(rect: CGRect, telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                  boundName: String?, now: TimeInterval,
                                  displaySpeed: Double, displayPowerKw: Double,
                                  themeSnap: DashboardThemeRenderSnapshot,
                                  overlayState: FusionOverlayState) {
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"

        UIColor(red: 0.03, green: 0.04, blue: 0.05, alpha: 1.0).setFill()
        UIRectFill(rect)

        let barCount = 24
        let barPad: CGFloat = 24
        let barGap: CGFloat = 5
        let bw = (W - barPad * 2 - barGap * CGFloat(barCount - 1)) / CGFloat(barCount)
        let loadFrac = speedReady ? CGFloat(min(1.0, max(displaySpeed / 120.0, abs(displayPowerKw) / 12.0))) : 0
        let litBars = Int((loadFrac * CGFloat(barCount)).rounded())
        for i in 0..<barCount {
            let bx = barPad + CGFloat(i) * (bw + barGap)
            let bRect = CGRect(x: bx, y: 18, width: bw, height: 22)
            let col: UIColor = i < 12 ? Self.kelp : (i < 18 ? Self.amber : Self.ember)
            (i < litBars ? col : UIColor(white: 1, alpha: 0.08)).setFill()
            UIBezierPath(roundedRect: bRect, cornerRadius: 4).fill()
        }

        drawText(Self.formattedClock(), x: 28, yCenter: 66, font: Self.digitFont(22), color: Self.bone, anchor: .left)
        drawText("气温 \(ambientStr)℃", x: 120, yCenter: 66, font: Self.labelFont(14, weight: .semibold), color: Self.amber, anchor: .left)
        let modeStr = motorFresh ? telemetry.driveMode.description : "TRACK"
        drawText("\(modeStr) MODE", x: W * 0.5, yCenter: 66, font: Self.labelFont(15, weight: .bold), color: themeSnap.theme.accentUIColor, anchor: .center)
        drawText(connected ? (boundName ?? "OBD 在线") : "OBD 离线", x: W - 28, yCenter: 66,
                 font: Self.labelFont(13, weight: .semibold), color: connected ? Self.kelp : Self.ash, anchor: .right)

        let spdStr = speedReady ? String(format: "%.0f", max(0, displaySpeed)) : "--"
        drawText(spdStr, x: W * 0.5, yCenter: 225, font: Self.digitFont(152), color: Self.bone, anchor: .center)
        drawText("KM/H", x: W * 0.5, yCenter: 312, font: Self.labelFont(16, weight: .bold), color: Self.ash, anchor: .center)

        let pBarRect = CGRect(x: 160, y: 344, width: W - 320, height: 18)
        UIColor(white: 1, alpha: 0.08).setFill()
        UIBezierPath(roundedRect: pBarRect, cornerRadius: 9).fill()
        let midX = pBarRect.midX
        UIColor(white: 1, alpha: 0.35).setFill()
        UIRectFill(CGRect(x: midX - 1, y: pBarRect.minY - 3, width: 2, height: pBarRect.height + 6))
        if powerReady {
            let pf = CGFloat(min(1.0, abs(displayPowerKw) / 12.0))
            let fw = (pBarRect.width * 0.5 - 4) * pf
            let fillR = regen
                ? CGRect(x: midX - fw, y: pBarRect.minY + 2, width: fw, height: pBarRect.height - 4)
                : CGRect(x: midX, y: pBarRect.minY + 2, width: fw, height: pBarRect.height - 4)
            (regen ? Self.kelp : (displayPowerKw >= 6 ? Self.ember : Self.amber)).setFill()
            UIBezierPath(roundedRect: fillR, cornerRadius: 7).fill()
        }
        drawText("回收", x: pBarRect.minX - 14, yCenter: pBarRect.midY, font: Self.labelFont(12, weight: .bold), color: Self.kelp, anchor: .right)
        drawText(String(format: "%.2f kW", displayPowerKw), x: pBarRect.maxX + 14, yCenter: pBarRect.midY,
                 font: Self.digitFont(15), color: regen ? Self.kelp : Self.bone, anchor: .left)

        let cellInfo = cellTempSummary(telemetry: telemetry, batteryFresh: batteryFresh)
        let socStr = batteryFresh ? telemetry.soc.map { String(format: "%.0f%%", $0) } ?? "--" : "--"
        let deltaStr = (dashFresh ? telemetry.cellDeltaMv : nil).map { "\($0) mV" } ?? "-- mV"
        let vStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1f V", $0) } ?? "--" : "--"
        let leftRows: [(String, String, UIColor)] = [
            ("SOC 电量", socStr, Self.kelp),
            ("电池电压", vStr, Self.iceCyan),
            ("压差 ΔV", deltaStr, (telemetry.cellDeltaMv ?? 0) >= 50 ? Self.amber : Self.kelp),
            ("温度", cellInfo.text, cellInfo.color)
        ]
        for (i, row) in leftRows.enumerated() {
            let y = 136 + CGFloat(i) * 52
            drawText(row.0, x: 32, yCenter: y, font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .left)
            drawText(row.1, x: 32, yCenter: y + 20, font: Self.digitFont(20), color: row.2, anchor: .left)
        }

        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0) RPM" } ?? "--" : "--"
        let tqStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1f Nm", $0) } ?? "--" : "--"
        let ctrlStr = motorFresh ? telemetry.controllerTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        let motStr = motorFresh ? telemetry.motorTempC.map { "\(Self.temperatureText($0, allowDecimal: true))℃" } ?? "--" : "--"
        let rangeStr = telemetry.effectiveRange(at: now).map { String(format: "%.1f km", $0.km) } ?? "--"
        let rightRows: [(String, String, UIColor)] = [
            ("续航里程", rangeStr, Self.bone),
            ("电机转速", rpmStr, Self.iceCyan),
            ("估算扭矩", tqStr, Self.bone),
            ("控温 / 机温", "\(ctrlStr) / \(motStr)", (telemetry.controllerTempC ?? 0) >= 75 ? Self.amber : Self.bone)
        ]
        for (i, row) in rightRows.enumerated() {
            let y = 136 + CGFloat(i) * 52
            drawText(row.0, x: W - 32, yCenter: y, font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .right)
            drawText(row.1, x: W - 32, yCenter: y + 20, font: Self.digitFont(20), color: row.2, anchor: .right)
        }

        let chips = clusterStatusChips(telemetry: telemetry, motorFresh: motorFresh, regen: regen)
        drawChipRow(centerX: W * 0.5, centerY: 428, chips: chips, chipW: 108, chipH: 28, chipGap: 14)

        drawGlassCard(CGRect(x: 24, y: H - 62, width: W - 48, height: 46), cornerRadius: 12)
        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("ODO \(odoStr)   ·   TRIP \(tripStr)", x: 44, yCenter: H - 39,
                 font: Self.labelFont(14, weight: .semibold), color: Self.bone, anchor: .left)
        drawAudioBadgePill(centerX: W * 0.5 + 80, cy: H - 39, overlayState: overlayState)
        drawText("档位 \(motorFresh ? (telemetry.driveGear ?? "-") : "-")", x: W - 44, yCenter: H - 39,
                 font: Self.labelFont(14, weight: .bold), color: Self.amber, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }

    // MARK: - Theme 4: 曲速穿梭 (Warp)

    private func drawWarpCluster(rect: CGRect, telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                 boundName: String?, now: TimeInterval,
                                 displaySpeed: Double, displayPowerKw: Double,
                                 themeSnap: DashboardThemeRenderSnapshot,
                                 overlayState: FusionOverlayState) {
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let weatherSnap = AppWeatherService.shared.snapshot
        let ambientStr = weatherSnap.updatedAt.isEmpty ? "--" : "\(weatherSnap.temperature)"
        let accent = regen ? Self.kelp : (displaySpeed >= 95 ? Self.ember : themeSnap.theme.accentUIColor)

        UIColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 1.0).setFill()
        UIRectFill(rect)

        let center = CGPoint(x: W * 0.5, y: H * 0.48)
        let phase = CGFloat(now.truncatingRemainder(dividingBy: 1.0))
        let streakScale = CGFloat(min(1.0, max(0.18, displaySpeed / 90.0)))
        if let ctx = UIGraphicsGetCurrentContext() {
            let lineCount = 44
            for i in 0..<lineCount {
                let ang = CGFloat(i) / CGFloat(lineCount) * 2.0 * .pi
                let offset = ((CGFloat(i) * 0.37) + phase * (0.4 + streakScale * 1.4)).truncatingRemainder(dividingBy: 1.0)
                let r1 = 120 + offset * 340
                let r2 = r1 + 18 + streakScale * 58
                ctx.setStrokeColor(accent.withAlphaComponent(0.12 + Double(offset) * 0.28).cgColor)
                ctx.setLineWidth(1.0 + streakScale * 1.2)
                ctx.move(to: CGPoint(x: center.x + cos(ang) * r1, y: center.y + sin(ang) * r1))
                ctx.addLine(to: CGPoint(x: center.x + cos(ang) * r2, y: center.y + sin(ang) * r2))
                ctx.strokePath()
            }
        }

        let arcR: CGFloat = 178
        let speedFrac = speedReady ? CGFloat(min(1.0, max(0, displaySpeed / 140.0))) : 0
        let leftStart: CGFloat = 130.0 * .pi / 180.0
        let leftEnd: CGFloat = 230.0 * .pi / 180.0
        let lTrack = UIBezierPath(arcCenter: center, radius: arcR, startAngle: leftStart, endAngle: leftEnd, clockwise: true)
        UIColor(white: 1, alpha: 0.14).setStroke(); lTrack.lineWidth = 10; lTrack.lineCapStyle = .round; lTrack.stroke()
        if speedFrac > 0.005 {
            let lAct = UIBezierPath(arcCenter: center, radius: arcR, startAngle: leftStart,
                                    endAngle: leftStart + (leftEnd - leftStart) * speedFrac, clockwise: true)
            accent.setStroke(); lAct.lineWidth = 10; lAct.lineCapStyle = .round; lAct.stroke()
        }

        let powFrac = powerReady ? CGFloat(min(1.0, abs(displayPowerKw) / 12.0)) : 0
        let rightStart: CGFloat = 50.0 * .pi / 180.0
        let rightEnd: CGFloat = -50.0 * .pi / 180.0
        let rTrack = UIBezierPath(arcCenter: center, radius: arcR, startAngle: rightStart, endAngle: rightEnd, clockwise: false)
        UIColor(white: 1, alpha: 0.14).setStroke(); rTrack.lineWidth = 10; rTrack.lineCapStyle = .round; rTrack.stroke()
        if powFrac > 0.005 {
            let rAct = UIBezierPath(arcCenter: center, radius: arcR, startAngle: rightStart,
                                    endAngle: rightStart + (rightEnd - rightStart) * powFrac, clockwise: false)
            (regen ? Self.kelp : Self.amber).setStroke(); rAct.lineWidth = 10; rAct.lineCapStyle = .round; rAct.stroke()
        }

        drawText(Self.formattedClock(), x: W * 0.5 - 64, yCenter: 34, font: Self.digitFont(22), color: Self.bone, anchor: .center)
        drawText("气温 \(ambientStr)℃", x: W * 0.5 + 64, yCenter: 34, font: Self.labelFont(14, weight: .semibold), color: Self.amber, anchor: .center)
        drawText(connected ? (boundName ?? "WARP LINK") : "OFFLINE", x: 32, yCenter: 34,
                 font: Self.labelFont(12, weight: .bold), color: connected ? Self.kelp : Self.ash, anchor: .left)
        drawText(motorFresh ? "\(telemetry.driveMode.description) · \(telemetry.driveGear ?? "-")" : "STANDBY",
                 x: W - 32, yCenter: 34, font: Self.labelFont(13, weight: .bold), color: accent, anchor: .right)

        let spdStr = speedReady ? String(format: "%.0f", max(0, displaySpeed)) : "--"
        drawText(spdStr, x: center.x, yCenter: center.y - 16, font: Self.digitFont(120), color: Self.bone, anchor: .center)
        drawText("KM/H", x: center.x, yCenter: center.y + 52, font: Self.labelFont(15, weight: .bold), color: accent, anchor: .center)
        drawText(String(format: "%.2f kW", displayPowerKw), x: center.x, yCenter: center.y + 84,
                 font: Self.digitFont(22), color: regen ? Self.kelp : Self.amber, anchor: .center)

        let cellInfo = cellTempSummary(telemetry: telemetry, batteryFresh: batteryFresh)
        let socStr = batteryFresh ? telemetry.soc.map { String(format: "%.0f%%", $0) } ?? "--" : "--"
        let rangeStr = telemetry.effectiveRange(at: now).map { String(format: "%.1f km", $0.km) } ?? "--"
        let vStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1fV", $0) } ?? "--" : "--"
        let deltaStr = (dashFresh ? telemetry.cellDeltaMv : nil).map { "\($0)mV" } ?? "--"
        let lCard = CGRect(x: 24, y: 150, width: 220, height: 240)
        drawGlassCard(lCard, cornerRadius: 16, fill: UIColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 0.62), border: accent.withAlphaComponent(0.35))
        drawText("SOC \(socStr)", x: lCard.minX + 18, yCenter: lCard.minY + 34, font: Self.digitFont(26), color: Self.kelp, anchor: .left)
        drawText("续航 \(rangeStr)", x: lCard.minX + 18, yCenter: lCard.minY + 76, font: Self.labelFont(14, weight: .semibold), color: Self.bone, anchor: .left)
        drawText("电压 \(vStr)", x: lCard.minX + 18, yCenter: lCard.minY + 120, font: Self.labelFont(14, weight: .semibold), color: Self.iceCyan, anchor: .left)
        drawText("压差 ΔV \(deltaStr)", x: lCard.minX + 18, yCenter: lCard.minY + 162, font: Self.labelFont(14, weight: .semibold), color: (telemetry.cellDeltaMv ?? 0) >= 50 ? Self.amber : Self.kelp, anchor: .left)
        drawText(cellInfo.text, x: lCard.minX + 18, yCenter: lCard.minY + 204, font: Self.labelFont(14, weight: .medium), color: cellInfo.color, anchor: .left)

        let rCard = CGRect(x: W - 244, y: 150, width: 220, height: 240)
        drawGlassCard(rCard, cornerRadius: 16, fill: UIColor(red: 0.05, green: 0.10, blue: 0.18, alpha: 0.62), border: accent.withAlphaComponent(0.35))
        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0)" } ?? "--" : "--"
        let tqStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1f Nm", $0) } ?? "--" : "--"
        let ctrlStr = motorFresh ? telemetry.controllerTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        let motStr = motorFresh ? telemetry.motorTempC.map { "\(Self.temperatureText($0, allowDecimal: true))℃" } ?? "--" : "--"
        let soeStr = batteryFresh ? telemetry.soeWh.map { String(format: "%.0f Wh", $0) } ?? "--" : "--"
        drawText("\(rpmStr) RPM", x: rCard.maxX - 18, yCenter: rCard.minY + 34, font: Self.digitFont(24), color: Self.bone, anchor: .right)
        drawText("扭矩 \(tqStr)", x: rCard.maxX - 18, yCenter: rCard.minY + 76, font: Self.labelFont(14, weight: .semibold), color: Self.iceCyan, anchor: .right)
        drawText("控温 \(ctrlStr)", x: rCard.maxX - 18, yCenter: rCard.minY + 120, font: Self.labelFont(14, weight: .semibold), color: Self.bone, anchor: .right)
        drawText("机温 \(motStr)", x: rCard.maxX - 18, yCenter: rCard.minY + 162, font: Self.labelFont(14, weight: .semibold), color: Self.bone, anchor: .right)
        drawText("剩余 \(soeStr)", x: rCard.maxX - 18, yCenter: rCard.minY + 204, font: Self.labelFont(14, weight: .medium), color: Self.ash, anchor: .right)

        let chips = clusterStatusChips(telemetry: telemetry, motorFresh: motorFresh, regen: regen)
        drawChipRow(centerX: W * 0.5, centerY: 472, chips: chips, chipW: 100, chipH: 26, chipGap: 12)

        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("总里程 \(odoStr)   ·   小计 \(tripStr)", x: 32, yCenter: H - 28, font: Self.labelFont(13, weight: .semibold), color: Self.ash, anchor: .left)
        drawAudioBadgePill(centerX: W * 0.5 + 80, cy: H - 28, overlayState: overlayState)
        drawText("SET 菜单 · BACK 返回", x: W - 32, yCenter: H - 28, font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }

    private func drawFusionForeground(rect: CGRect, hasMapBackground: Bool,
                                      telemetry: ZeehoVehicleTelemetry, connected: Bool,
                                      boundName: String?, now: TimeInterval,
                                      displaySpeed: Double, displayPowerKw: Double,
                                      overlayState: FusionOverlayState) {
        let W = rect.width, H = rect.height
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let rangeFresh = telemetry.isRangeFresh(at: now)
        let regen = telemetry.isRegen(at: now)
        let speedReady = motorFresh || dashFresh
        let powerReady = motorFresh || batteryFresh
        let blinkOn = (Int(now * 1000.0) / 350) % 2 == 0

        let themeSnap = DashboardThemeStore.shared.renderSnapshot
        let auraColor: UIColor
        if regen {
            auraColor = Self.kelp
        } else if displaySpeed >= 90 {
            auraColor = Self.ember
        } else if displaySpeed >= 18 || telemetry.isDischarge(at: now) {
            auraColor = Self.amber
        } else {
            auraColor = themeSnap.theme.accentUIColor
        }

        // Top Bar (y: 10..54)
        let topRect = CGRect(x: 16, y: 10, width: W - 32, height: 44)
        let topCy = topRect.midY
        drawGlassCard(topRect, cornerRadius: 16, fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.80),
                      border: UIColor(white: 1, alpha: 0.15))

        let turnIdle = Self.amber.withAlphaComponent(0.18)
        let turnLit = Self.amber.withAlphaComponent(blinkOn ? 1.0 : 0.22)
        drawTurnArrow(cx: topRect.minX + 24, cy: topCy, r: 8, left: true,
                      color: (dashFresh && telemetry.leftTurn) ? turnLit : turnIdle)
        drawTurnArrow(cx: topRect.maxX - 24, cy: topCy, r: 8, left: false,
                      color: (dashFresh && telemetry.rightTurn) ? turnLit : turnIdle)

        let headOn = dashFresh && (telemetry.highBeam || telemetry.lowBeam || telemetry.positionLamp)
        let headColor: UIColor = !dashFresh ? Self.ash
            : (telemetry.highBeam ? Self.iceCyan : (telemetry.lowBeam ? Self.bone : Self.ash))
        drawHeadlightIcon(cx: topRect.minX + 62, cy: topCy, size: 16, on: headOn,
                          highBeam: telemetry.highBeam, color: headColor)
        drawText(dashFresh ? telemetry.headlightText : "灯光 --", x: topRect.minX + 78, yCenter: topCy,
                 font: Self.labelFont(13, weight: .semibold), color: headColor, anchor: .left)

        // Top-bar compact vehicle status flags (max 2 badges left of center clock)
        var topBadges: [(String, UIColor)] = []
        if telemetry.hasFault {
            topBadges.append(("故障", Self.ember))
        }
        if motorFresh && telemetry.sideStandDown {
            topBadges.append(("边撑", Self.amber))
        }
        if motorFresh && telemetry.etcsActive {
            topBadges.append(("eTCS", Self.iceCyan))
        } else if telemetry.speedLimitUnlocked {
            topBadges.append(("已解限", Self.kelp))
        }
        var badgeX = topRect.minX + 136
        for (title, bColor) in topBadges.prefix(2) {
            let bFont = Self.labelFont(11, weight: .bold)
            let bW = max(40, (title as NSString).size(withAttributes: [.font: bFont]).width + 14)
            guard badgeX + bW < topRect.midX - 54 else { break }
            let bRect = CGRect(x: badgeX, y: topCy - 10, width: bW, height: 20)
            bColor.withAlphaComponent(0.22).setFill()
            let bPath = UIBezierPath(roundedRect: bRect, cornerRadius: 10)
            bPath.fill()
            bColor.withAlphaComponent(0.55).setStroke()
            bPath.lineWidth = 0.8
            bPath.stroke()
            drawText(title, x: bRect.midX, yCenter: topCy, font: bFont, color: bColor, anchor: .center)
            badgeX += bW + 6
        }

        drawText(Self.formattedClock(), x: topRect.midX, yCenter: topCy,
                 font: Self.digitFont(20), color: Self.bone, anchor: .center)

        let modeText = motorFresh ? (telemetry.isCruise ? "巡航模式" : "\(telemetry.driveMode.description)模式") : "融合仪表"
        let modeColor: UIColor = !motorFresh ? Self.iceCyan : (telemetry.isCruise ? Self.iceCyan : auraColor)
        let modePill = CGRect(x: topRect.maxX - 236, y: topCy - 12, width: 92, height: 24)
        modeColor.withAlphaComponent(0.20).setFill()
        UIBezierPath(roundedRect: modePill, cornerRadius: 12).fill()
        drawText(modeText, x: modePill.midX, yCenter: topCy,
                 font: Self.labelFont(12, weight: .bold), color: modeColor, anchor: .center)

        let obdDotColor: UIColor = (connected && telemetry.isAnyFresh(at: now)) ? Self.kelp
            : (connected ? Self.iceCyan : (boundName != nil ? Self.amber : Self.ash))
        obdDotColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: topRect.maxX - 126, y: topCy - 4, width: 8, height: 8)).fill()
        drawText(connected ? "OBD" : (boundName != nil ? "OBD…" : "未绑"), x: topRect.maxX - 112, yCenter: topCy,
                 font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .left)

        // 地图已全屏铺底，不再画中间小窗边框；只在还没拿到地图画面时显示等待提示。
        if !hasMapBackground && !overlayState.menuOpen {
            let hintRect = CGRect(x: W * 0.5 - 140, y: H * 0.5 - 24, width: 280, height: 48)
            drawGlassCard(hintRect, cornerRadius: 24, fill: UIColor(white: 1, alpha: 0.06), border: UIColor(white: 1, alpha: 0.14))
            drawText("正在等待 CarPlay / 地图画面…", x: hintRect.midX, yCenter: hintRect.midY,
                     font: Self.labelFont(14, weight: .medium), color: Self.ash, anchor: .center)
        }

        // Left Wing Glass Card (x: 16..252, y: 66..526) — Circular Speed + Power Arc + Gear + Power/Temp/Torque
        let leftCard = CGRect(x: 16, y: 66, width: 236, height: 460)
        let leftBorder: UIColor = telemetry.hasFault
            ? Self.ember.withAlphaComponent(0.55)
            : (regen ? Self.kelp.withAlphaComponent(0.38) : UIColor(white: 1, alpha: 0.15))
        drawGlassCard(leftCard, cornerRadius: 22, fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.80),
                      border: leftBorder)

        let ringCenter = CGPoint(x: leftCard.midX, y: leftCard.minY + 126)
        let ringRadius: CGFloat = 88
        let startA = CGFloat.pi * 0.78
        let endA = CGFloat.pi * 2.22
        let sweepA = endA - startA

        let trackArc = UIBezierPath(arcCenter: ringCenter, radius: ringRadius, startAngle: startA, endAngle: endA, clockwise: true)
        trackArc.lineWidth = 12
        trackArc.lineCapStyle = .round
        UIColor(white: 1, alpha: 0.12).setStroke()
        trackArc.stroke()

        // Power-driven arc around speed numeral (matches DiPlay DashboardPowerRing)
        let powerFrac = powerReady ? CGFloat(min(1.0, max(0.0, abs(displayPowerKw) / 10.0))) : 0
        if powerFrac > 0.01 {
            let arcColor = regen ? Self.kelp : (displayPowerKw >= 6.0 ? Self.amber : Self.iceCyan)
            let activeArc = UIBezierPath(arcCenter: ringCenter, radius: ringRadius,
                                         startAngle: startA, endAngle: startA + sweepA * powerFrac, clockwise: true)
            activeArc.lineWidth = 12
            activeArc.lineCapStyle = .round
            arcColor.setStroke()
            activeArc.stroke()
        }

        let speedText = speedReady ? String(format: "%.0f", max(0, displaySpeed)) : "--"
        drawText(speedText, x: ringCenter.x, yCenter: ringCenter.y - 8,
                 font: Self.digitFont(70), color: speedReady ? Self.bone : Self.ash, anchor: .center)
        drawText("KM/H", x: ringCenter.x, yCenter: ringCenter.y + 32,
                 font: Self.labelFont(12, weight: .bold), color: Self.ash, anchor: .center)

        let gear = motorFresh ? (telemetry.driveGear ?? "-") : "-"
        let runState: String? = {
            if telemetry.hasFault { return "故障" }
            if motorFresh && telemetry.sideStandDown { return "边撑" }
            if gear == "R" { return "倒车" }
            if batteryFresh && telemetry.isCharging { return "充电" }
            return motorFresh ? telemetry.runStateText : nil
        }()
        let gearColor: UIColor = telemetry.hasFault ? Self.ember
            : ((motorFresh && telemetry.sideStandDown) || gear == "P" || gear == "R" ? Self.amber
               : (gear == "D" ? Self.kelp : Self.ash))
        let gearPill = CGRect(x: leftCard.midX - 54, y: leftCard.minY + 210, width: 108, height: 30)
        gearColor.withAlphaComponent(0.20).setFill()
        UIBezierPath(roundedRect: gearPill, cornerRadius: 15).fill()
        drawText(runState != nil ? "\(gear) · \(runState!)" : "\(gear) 档",
                 x: gearPill.midX, yCenter: gearPill.midY,
                 font: Self.labelFont(14, weight: .bold), color: gearColor, anchor: .center)

        // Left Card Power + Torque Row
        let powStr = powerReady ? String(format: "%.2f", displayPowerKw) : "--"
        drawText(regen ? "回充功率" : "输出功率", x: leftCard.minX + 18, yCenter: leftCard.minY + 268,
                 font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .left)
        drawText("估算扭矩", x: leftCard.maxX - 18, yCenter: leftCard.minY + 268,
                 font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .right)
        drawMetricPair(value: powStr, unit: "kW", x: leftCard.minX + 18, yCenter: leftCard.minY + 300,
                       valueFont: Self.digitFont(32), unitFont: Self.labelFont(13, weight: .semibold),
                       valueColor: regen ? Self.kelp : Self.bone, unitColor: Self.ash, anchor: .left)
        let torqueValStr = motorFresh ? telemetry.torqueNm.map { String(format: "%.1f", $0) } ?? "--" : "--"
        drawMetricPair(value: torqueValStr, unit: "Nm", x: leftCard.maxX - 18, yCenter: leftCard.minY + 302,
                       valueFont: Self.digitFont(22), unitFont: Self.labelFont(11, weight: .semibold),
                       valueColor: Self.iceCyan, unitColor: Self.ash, anchor: .right)

        // Left Card 3 Clean Telemetry Rows
        let throttleStr = motorFresh ? telemetry.throttlePercent.map { "\($0)%" } ?? "--" : "--"
        let ctrlTempVal = motorFresh ? telemetry.controllerTempC : nil
        let ctrlTempStr = ctrlTempVal.map { String(format: "%.0f℃", $0) } ?? "--"
        let ctrlTempColor: UIColor = (ctrlTempVal ?? 0) >= 85 ? Self.ember : ((ctrlTempVal ?? 0) >= 70 ? Self.amber : Self.bone)
        let rpmStr = motorFresh ? telemetry.rpm.map { "\($0)" } ?? "--" : "--"
        drawText("转把 \(throttleStr)", x: leftCard.minX + 18, yCenter: leftCard.maxY - 88,
                 font: Self.labelFont(13, weight: .medium), color: Self.bone, anchor: .left)
        drawText("控温 \(ctrlTempStr)", x: leftCard.maxX - 18, yCenter: leftCard.maxY - 88,
                 font: Self.labelFont(13, weight: .medium), color: ctrlTempColor, anchor: .right)
        drawText("转速 \(rpmStr) RPM", x: leftCard.minX + 18, yCenter: leftCard.maxY - 58,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .left)
        if let motorWinding = motorFresh ? telemetry.motorTempC : nil {
            drawText("机温 \(Self.temperatureText(motorWinding, allowDecimal: true))℃", x: leftCard.maxX - 18, yCenter: leftCard.maxY - 58,
                     font: Self.labelFont(12, weight: .medium), color: Self.ash, anchor: .right)
        }
        if telemetry.hasFault {
            let faultLabel = "故障 F\(telemetry.sysFaultLevel) · \(telemetry.motorDtcHex ?? "")"
            drawText(faultLabel, x: leftCard.minX + 18, yCenter: leftCard.maxY - 28,
                     font: Self.labelFont(12, weight: .bold), color: Self.ember, anchor: .left)
        } else {
            drawText(telemetry.speedLimitUnlocked ? "已解限速" : "标准限速",
                     x: leftCard.minX + 18, yCenter: leftCard.maxY - 28,
                     font: Self.labelFont(12, weight: .semibold),
                     color: telemetry.speedLimitUnlocked ? Self.kelp : Self.ash, anchor: .left)
            let rightTag: String = {
                if motorFresh && telemetry.etcsActive { return "eTCS 介入" }
                if let a = motorFresh ? telemetry.assistGear : nil, a > 0 { return "助力 \(a) 档" }
                return motorFresh ? "驱动正常" : "等待驱动帧"
            }()
            drawText(rightTag, x: leftCard.maxX - 18, yCenter: leftCard.maxY - 28,
                     font: Self.labelFont(12, weight: .medium),
                     color: (motorFresh && telemetry.etcsActive) ? Self.iceCyan : Self.ash, anchor: .right)
        }

        // Right Wing Glass Card (x: W-252..W-16, y: 66..526) — SOC + Spec + Range + Voltage/Current/Temp
        let rightCard = CGRect(x: W - 16 - 236, y: 66, width: 236, height: 460)
        let socVal = batteryFresh ? telemetry.soc : nil
        let socColor: UIColor = {
            guard let socVal else { return Self.ash }
            if telemetry.isCharging || regen { return Self.kelp }
            if socVal <= 15 { return Self.ember }
            if socVal <= 30 { return Self.amber }
            return Self.kelp
        }()
        drawGlassCard(rightCard, cornerRadius: 22, fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.80),
                      border: socVal != nil ? socColor.withAlphaComponent(0.32) : UIColor(white: 1, alpha: 0.15))

        drawText("剩余电量", x: rightCard.minX + 18, yCenter: rightCard.minY + 26,
                 font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .left)
        if let spec = telemetry.batterySpecText ?? (batteryFresh ? telemetry.sohPercent.map { "SOH \($0)%" } : nil) {
            drawText(spec, x: rightCard.maxX - 18, yCenter: rightCard.minY + 26,
                     font: Self.labelFont(12, weight: .semibold), color: Self.iceCyan, anchor: .right)
        }
        let socStr = socVal.map { String(format: "%.0f", min(100, max(0, $0))) } ?? "--"
        drawMetricPair(value: socStr, unit: "%", x: rightCard.minX + 18, yCenter: rightCard.minY + 72,
                       valueFont: Self.digitFont(56), unitFont: Self.digitFont(22),
                       valueColor: socColor, unitColor: socColor.withAlphaComponent(0.75), anchor: .left)

        drawSegmentedBar(rect: CGRect(x: rightCard.minX + 18, y: rightCard.minY + 118, width: rightCard.width - 36, height: 10),
                         fraction: CGFloat((socVal ?? 0) / 100.0), segments: 10, fillColor: socColor)

        // Range priority: 0x41 表显 > GD32 EBA/EAC 查表 > SOC 估算
        let fusionRange = telemetry.effectiveRange(at: now)
        let rangeTitle = fusionRange?.source.label ?? "续航里程"
        let rangeValue = fusionRange.map {
            $0.source == .socFallback ? String(format: "%.0f km", $0.km) : String(format: "%.1f km", $0.km)
        } ?? "--"
        drawText(rangeTitle, x: rightCard.minX + 18, yCenter: rightCard.minY + 158,
                 font: Self.labelFont(12, weight: .semibold), color: Self.ash, anchor: .left)
        drawText(rangeValue, x: rightCard.minX + 18, yCenter: rightCard.minY + 190,
                 font: Self.digitFont(30), color: Self.bone, anchor: .left)

        let voltStr = (batteryFresh || motorFresh) ? telemetry.voltageV.map { String(format: "%.1f", $0) } ?? "--" : "--"
        let curStr = (batteryFresh || motorFresh) ? telemetry.currentA.map { String(format: "%.1f", $0) } ?? "--" : "--"
        drawMetricPair(value: voltStr, unit: "V", x: rightCard.minX + 18, yCenter: rightCard.minY + 256,
                       valueFont: Self.digitFont(32), unitFont: Self.labelFont(14, weight: .semibold),
                       valueColor: Self.iceCyan, unitColor: Self.ash, anchor: .left)
        drawMetricPair(value: curStr, unit: "A", x: rightCard.minX + 18, yCenter: rightCard.minY + 304,
                       valueFont: Self.digitFont(28), unitFont: Self.labelFont(14, weight: .semibold),
                       valueColor: regen ? Self.kelp : Self.bone, unitColor: Self.ash, anchor: .left)
        if batteryFresh && telemetry.isCharging {
            drawText("充电中", x: rightCard.maxX - 18, yCenter: rightCard.minY + 258,
                     font: Self.labelFont(12, weight: .bold), color: Self.kelp, anchor: .right)
        }

        let batTempStr = batteryFresh ? telemetry.batteryTempC.map { String(format: "%.0f℃", $0) } ?? "--" : "--"
        let availSocStr = batteryFresh ? telemetry.availableSoc.map { String(format: "%.0f%%", $0) } ?? "--" : "--"
        let soeStr = batteryFresh ? telemetry.soeWh.map { String(format: "%.0fWh", $0) } ?? "--" : "--"
        drawText("电温 \(batTempStr)", x: rightCard.minX + 18, yCenter: rightCard.maxY - 88,
                 font: Self.labelFont(13, weight: .medium), color: Self.bone, anchor: .left)
        drawText("可用 \(availSocStr)", x: rightCard.maxX - 18, yCenter: rightCard.maxY - 88,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .right)
        drawText("剩余能量 \(soeStr)", x: rightCard.minX + 18, yCenter: rightCard.maxY - 58,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .left)
        if let soh = batteryFresh ? telemetry.sohPercent : nil {
            drawText("健康度 \(soh)%", x: rightCard.maxX - 18, yCenter: rightCard.maxY - 58,
                     font: Self.labelFont(12, weight: .semibold), color: Self.kelp, anchor: .right)
        }
        let bmsFoot = batteryFresh
            ? (telemetry.batterySpecText.map { "\($0) · BMS 在线" } ?? "485 BMS 在线")
            : "等待 BMS 帧"
        drawText(bmsFoot, x: rightCard.minX + 18, yCenter: rightCard.maxY - 28,
                 font: Self.labelFont(12, weight: .medium), color: batteryFresh ? Self.kelp : Self.ash, anchor: .left)

        // Bottom Slim Dock (y: 540..586)
        let dockRect = CGRect(x: 16, y: 540, width: W - 32, height: 46)
        drawGlassCard(dockRect, cornerRadius: 16, fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.80),
                      border: UIColor(white: 1, alpha: 0.14))
        let dockCy = dockRect.midY
        let odoStr = dashFresh ? telemetry.totalDistanceKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        let tripStr = dashFresh ? telemetry.tripKm.map { String(format: "%.1f km", $0) } ?? "--" : "--"
        drawText("总里程 \(odoStr)", x: dockRect.minX + 22, yCenter: dockCy,
                 font: Self.labelFont(14, weight: .semibold), color: Self.bone, anchor: .left)
        drawText("小计 \(tripStr)", x: dockRect.minX + 206, yCenter: dockCy,
                 font: Self.labelFont(14, weight: .semibold), color: Self.iceCyan, anchor: .left)
        drawAudioBadgePill(centerX: 540, cy: dockCy, overlayState: overlayState)
        let fusionHint = overlayState.menuOpen ? "▲▼ 选择 · SET 确认 · BACK 关闭" : "SET 菜单 · ▲▼ 切歌 · BACK 返回"
        drawText(fusionHint, x: dockRect.maxX - 22, yCenter: dockCy,
                 font: Self.labelFont(13, weight: .medium), color: Self.ash, anchor: .right)
        drawFusionQuickOverlay(rect: rect, overlayState: overlayState)
    }

    private func drawAudioBadgePill(centerX: CGFloat, cy: CGFloat, overlayState: FusionOverlayState) {
        let dotColor = overlayState.audioIsTopPriority ? Self.kelp : Self.amber
        let label = overlayState.audioSummary
        let font = Self.labelFont(12, weight: .semibold)
        let textW = (label as NSString).size(withAttributes: [.font: font]).width
        let maxPillW: CGFloat = 240
        let pillW = min(maxPillW, max(120, textW + 34))
        let pillRect = CGRect(x: centerX - pillW * 0.5, y: cy - 13, width: pillW, height: 26)
        UIColor(white: 1, alpha: 0.08).setFill()
        let bg = UIBezierPath(roundedRect: pillRect, cornerRadius: 13)
        bg.fill()
        dotColor.withAlphaComponent(0.45).setStroke()
        bg.lineWidth = 1.0
        bg.stroke()

        dotColor.setFill()
        UIBezierPath(ovalIn: CGRect(x: pillRect.minX + 10, y: cy - 3.5, width: 7, height: 7)).fill()

        let textRect = CGRect(x: pillRect.minX + 23, y: cy - 8.5, width: pillRect.width - 33, height: 17)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (label as NSString).draw(
            in: textRect,
            withAttributes: [.font: font, .foregroundColor: Self.bone, .paragraphStyle: style]
        )
    }

    private func drawFusionQuickOverlay(rect: CGRect, overlayState: FusionOverlayState) {
        if overlayState.menuOpen && !overlayState.menuItems.isEmpty {
            let cardRect = CGRect(x: 272, y: 74, width: 480, height: 444)
            drawGlassCard(
                cardRect,
                cornerRadius: 22,
                fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.94),
                border: Self.iceCyan.withAlphaComponent(0.36)
            )
            let headerCy = cardRect.minY + 24
            drawText("快捷控制 · 音频与仪表", x: cardRect.minX + 20, yCenter: headerCy,
                     font: Self.labelFont(15, weight: .bold), color: Self.bone, anchor: .left)
            let dotColor = overlayState.audioIsTopPriority ? Self.kelp : Self.amber
            dotColor.setFill()
            UIBezierPath(ovalIn: CGRect(x: cardRect.maxX - 188, y: headerCy - 3.5, width: 7, height: 7)).fill()
            let audioFont = Self.labelFont(12, weight: .semibold)
            let audioStyle = NSMutableParagraphStyle()
            audioStyle.lineBreakMode = .byTruncatingTail
            (overlayState.audioSummary as NSString).draw(
                in: CGRect(x: cardRect.maxX - 176, y: headerCy - 8.5, width: 156, height: 17),
                withAttributes: [.font: audioFont, .foregroundColor: Self.iceCyan, .paragraphStyle: audioStyle]
            )

            UIColor(white: 1, alpha: 0.12).setFill()
            UIRectFill(CGRect(x: cardRect.minX + 16, y: cardRect.minY + 46, width: cardRect.width - 32, height: 1))

            let rowX = cardRect.minX + 14
            let rowW = cardRect.width - 28
            let rowH: CGFloat = 58
            let rowGap: CGFloat = 6
            let startY = cardRect.minY + 56

            for (idx, item) in overlayState.menuItems.prefix(6).enumerated() {
                let rowRect = CGRect(x: rowX, y: startY + CGFloat(idx) * (rowH + rowGap), width: rowW, height: rowH)
                let selected = (idx == overlayState.selectedIndex)
                let rowPath = UIBezierPath(roundedRect: rowRect, cornerRadius: 14)
                if selected {
                    Self.iceCyan.withAlphaComponent(0.20).setFill()
                    rowPath.fill()
                    Self.iceCyan.withAlphaComponent(0.85).setStroke()
                    rowPath.lineWidth = 1.5
                    rowPath.stroke()

                    Self.iceCyan.setFill()
                    UIBezierPath(roundedRect: CGRect(x: rowRect.minX + 6, y: rowRect.minY + 12, width: 4, height: rowH - 24),
                                 cornerRadius: 2).fill()
                } else {
                    UIColor(white: 1, alpha: 0.04).setFill()
                    rowPath.fill()
                }

                let textLeft = rowRect.minX + 20
                let titleColor = selected ? Self.bone : UIColor(white: 0.92, alpha: 0.88)
                drawText(item.title, x: textLeft, yCenter: rowRect.minY + 20,
                         font: Self.labelFont(15, weight: .bold), color: titleColor, anchor: .left)

                let detailFont = Self.labelFont(11.5, weight: .medium)
                let detailStyle = NSMutableParagraphStyle()
                detailStyle.lineBreakMode = .byTruncatingTail
                (item.detail as NSString).draw(
                    in: CGRect(x: textLeft, y: rowRect.minY + 34, width: rowW - 104, height: 16),
                    withAttributes: [.font: detailFont, .foregroundColor: Self.ash, .paragraphStyle: detailStyle]
                )

                if let badge = item.badge, !badge.isEmpty {
                    let bFont = Self.labelFont(11, weight: .bold)
                    let bSize = (badge as NSString).size(withAttributes: [.font: bFont])
                    let bW = max(44, bSize.width + 16)
                    let bRect = CGRect(x: rowRect.maxX - bW - 12, y: rowRect.midY - 11, width: bW, height: 22)
                    (selected ? Self.iceCyan : UIColor(white: 1, alpha: 0.14)).withAlphaComponent(selected ? 0.28 : 0.14).setFill()
                    UIBezierPath(roundedRect: bRect, cornerRadius: 11).fill()
                    drawText(badge, x: bRect.midX, yCenter: bRect.midY, font: bFont,
                             color: selected ? Self.iceCyan : Self.ash, anchor: .center)
                }
            }
            return
        }

        if let toast = overlayState.toastText, !toast.isEmpty {
            let toastRect = CGRect(x: 312, y: 68, width: 400, height: 38)
            drawGlassCard(
                toastRect,
                cornerRadius: 19,
                fill: UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 0.90),
                border: Self.iceCyan.withAlphaComponent(0.45)
            )
            drawText(toast, x: toastRect.midX, yCenter: toastRect.midY,
                     font: Self.labelFont(14, weight: .bold), color: Self.bone, anchor: .center)
        }
    }

    private func drawSpeedGauge(center: CGPoint, radius: CGFloat, speed: Double,
                                speedReady: Bool, accent: UIColor, gear: String, runState: String?,
                                alertColor: UIColor? = nil) {
        let startAngle = CGFloat.pi * 0.78
        let endAngle = CGFloat.pi * 2.22
        let sweep = endAngle - startAngle

        // Outer track ring
        let track = UIBezierPath(arcCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        track.lineWidth = 18
        track.lineCapStyle = .round
        UIColor(white: 1, alpha: 0.10).setStroke()
        track.stroke()

        // Tick marks
        for i in 0...12 {
            let frac = CGFloat(i) / 12.0
            let angle = startAngle + sweep * frac
            let rOuter = radius - 16
            let rInner = radius - (i % 2 == 0 ? 28 : 22)
            let p1 = CGPoint(x: center.x + cos(angle) * rInner, y: center.y + sin(angle) * rInner)
            let p2 = CGPoint(x: center.x + cos(angle) * rOuter, y: center.y + sin(angle) * rOuter)
            let tick = UIBezierPath()
            tick.move(to: p1); tick.addLine(to: p2)
            tick.lineWidth = i % 2 == 0 ? 2.5 : 1.2
            UIColor(white: 1, alpha: i % 2 == 0 ? 0.35 : 0.18).setStroke()
            tick.stroke()
        }

        // Active arc
        let speedFrac = CGFloat(min(1.0, max(0.0, speed / 120.0)))
        if speedReady, speedFrac > 0.005 {
            let activeEnd = startAngle + sweep * speedFrac
            let glow = UIBezierPath(arcCenter: center, radius: radius, startAngle: startAngle, endAngle: activeEnd, clockwise: true)
            glow.lineWidth = 24
            glow.lineCapStyle = .round
            accent.withAlphaComponent(0.24).setStroke()
            glow.stroke()

            let progress = UIBezierPath(arcCenter: center, radius: radius, startAngle: startAngle, endAngle: activeEnd, clockwise: true)
            progress.lineWidth = 14
            progress.lineCapStyle = .round
            accent.setStroke()
            progress.stroke()
        }

        // Speed numeral
        let speedText = speedReady ? String(format: "%.0f", max(0, speed)) : "--"
        drawText(speedText, x: center.x, yCenter: center.y - 16,
                 font: Self.digitFont(112), color: speedReady ? Self.bone : Self.ash, anchor: .center)
        drawText("KM/H", x: center.x, yCenter: center.y + 46,
                 font: Self.labelFont(16, weight: .bold), color: Self.ash, anchor: .center)

        // Gear badge inside bottom opening
        let gearColor: UIColor = alertColor ?? (gear == "P" || gear == "R" ? Self.amber : (gear == "D" ? Self.kelp : Self.ash))
        let gearPill = CGRect(x: center.x - 52, y: center.y + 82, width: 104, height: 38)
        gearColor.withAlphaComponent(0.20).setFill()
        let gearPath = UIBezierPath(roundedRect: gearPill, cornerRadius: 19)
        gearPath.fill()
        gearColor.withAlphaComponent(0.55).setStroke()
        gearPath.lineWidth = 1.2
        gearPath.stroke()

        let gearLabel = runState != nil ? "\(gear) · \(runState!)" : "\(gear) 档"
        drawText(gearLabel, x: gearPill.midX, yCenter: gearPill.midY,
                 font: Self.labelFont(16, weight: .bold), color: gearColor, anchor: .center)
    }

    // MARK: - Primitive Drawing Helpers

    private func drawGlassCard(_ rect: CGRect, cornerRadius: CGFloat, fill: UIColor = cardFill, border: UIColor = UIColor(white: 1, alpha: 0.12)) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        fill.setFill()
        path.fill()
        let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: max(0, cornerRadius - 0.5))
        borderPath.lineWidth = 1.0
        border.setStroke()
        borderPath.stroke()
    }

    private func drawSegmentedBar(rect: CGRect, fraction: CGFloat, segments: Int, fillColor: UIColor) {
        let clamped = min(1, max(0, fraction))
        let gap: CGFloat = 4
        let segW = (rect.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let activeCount = Int((clamped * CGFloat(segments)).rounded(.up))
        for i in 0..<segments {
            let segRect = CGRect(x: rect.minX + CGFloat(i) * (segW + gap), y: rect.minY, width: segW, height: rect.height)
            let isActive = clamped > 0.01 && i < activeCount
            let color = isActive ? fillColor : UIColor(white: 1, alpha: 0.12)
            color.setFill()
            UIBezierPath(roundedRect: segRect, cornerRadius: 3).fill()
        }
    }

    private func drawClusterStatusChip(_ rect: CGRect, text: String, color: UIColor, active: Bool) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: rect.height * 0.5)
        let bg = active ? color.withAlphaComponent(0.22) : UIColor(white: 1, alpha: 0.06)
        let border = active ? color.withAlphaComponent(0.75) : UIColor(white: 1, alpha: 0.14)
        bg.setFill()
        path.fill()
        border.setStroke()
        path.lineWidth = active ? 1.2 : 0.8
        path.stroke()
        drawText(text, x: rect.midX, yCenter: rect.midY,
                 font: Self.labelFont(12, weight: active ? .bold : .medium),
                 color: active ? color : Self.ash.withAlphaComponent(0.75),
                 anchor: .center)
    }

    private func drawDivider(x: CGFloat, cy: CGFloat, height: CGFloat) {
        UIColor(white: 1, alpha: 0.16).setFill()
        UIRectFill(CGRect(x: x, y: cy - height * 0.5, width: 1, height: height))
    }

    private func drawTurnArrow(cx: CGFloat, cy: CGFloat, r: CGFloat, left: Bool, color: UIColor) {
        let path = UIBezierPath()
        if left {
            path.move(to: CGPoint(x: cx - r, y: cy))
            path.addLine(to: CGPoint(x: cx + r * 0.65, y: cy - r * 0.85))
            path.addLine(to: CGPoint(x: cx + r * 0.65, y: cy + r * 0.85))
        } else {
            path.move(to: CGPoint(x: cx + r, y: cy))
            path.addLine(to: CGPoint(x: cx - r * 0.65, y: cy - r * 0.85))
            path.addLine(to: CGPoint(x: cx - r * 0.65, y: cy + r * 0.85))
        }
        path.close()
        color.setFill()
        path.fill()
    }

    private func drawHeadlightIcon(cx: CGFloat, cy: CGFloat, size: CGFloat, on: Bool, highBeam: Bool, color: UIColor) {
        let cup = CGRect(x: cx - size * 0.38, y: cy - size * 0.28, width: size * 0.42, height: size * 0.56)
        let cupPath = UIBezierPath(ovalIn: cup)
        color.withAlphaComponent(on ? 0.95 : 0.40).setStroke()
        cupPath.lineWidth = max(1.1, size * 0.09)
        cupPath.stroke()
        if on {
            color.withAlphaComponent(0.24).setFill()
            cupPath.fill()
        }
        let beamCount = highBeam ? 3 : 2
        color.withAlphaComponent(on ? 0.90 : 0.30).setStroke()
        for i in 0..<beamCount {
            let t = CGFloat(i) / CGFloat(max(beamCount - 1, 1))
            let y = cy - size * 0.22 + t * size * 0.44
            let line = UIBezierPath()
            line.move(to: CGPoint(x: cx + size * 0.08, y: y))
            line.addLine(to: CGPoint(x: cx + size * 0.48, y: y + (t - 0.5) * size * 0.12))
            line.lineWidth = max(1.1, size * 0.08)
            line.lineCapStyle = .round
            line.stroke()
        }
    }

    enum Anchor { case left, center, right }

    /// 温度数值格式化：默认取整；电机绕组温度允许保留一位小数，并把 -0 归一成 0，避免顶部出现 “-0℃”。
    private static func temperatureText(_ value: Double, allowDecimal: Bool = false) -> String {
        guard value.isFinite else { return "--" }
        let tenth = (value * 10.0).rounded() / 10.0
        if allowDecimal && abs(tenth - tenth.rounded()) > 0.05 {
            let text = String(format: "%.1f", tenth)
            return text == "-0.0" ? "0.0" : text
        }
        let rounded = tenth.rounded()
        if abs(rounded) < 0.5 { return "0" }
        return String(format: "%.0f", rounded)
    }

    private func drawText(_ text: String, x: CGFloat, yCenter: CGFloat, font: UIFont, color: UIColor, anchor: Anchor) {
        guard !text.isEmpty, x.isFinite, yCenter.isFinite else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sz = (text as NSString).size(withAttributes: attrs)
        let dx: CGFloat = anchor == .center ? -sz.width / 2 : (anchor == .right ? -sz.width : 0)
        (text as NSString).draw(at: CGPoint(x: x + dx, y: yCenter - sz.height / 2), withAttributes: attrs)
    }

    private func drawMetricPair(value: String, unit: String, x: CGFloat, yCenter: CGFloat,
                                valueFont: UIFont, unitFont: UIFont, valueColor: UIColor, unitColor: UIColor,
                                anchor: Anchor, spacing: CGFloat = 4) {
        guard !value.isEmpty else { return }
        // 无传感器/无数据时显示纯 “--”，不要拼成 “--℃”。
        let displayUnit = value == "--" ? "" : unit
        if displayUnit.isEmpty {
            drawText(value, x: x, yCenter: yCenter, font: valueFont, color: valueColor, anchor: anchor)
            return
        }
        let vSz = (value as NSString).size(withAttributes: [.font: valueFont])
        let uSz = (displayUnit as NSString).size(withAttributes: [.font: unitFont])
        let totalW = vSz.width + spacing + uSz.width
        let startX: CGFloat
        switch anchor {
        case .left: startX = x
        case .center: startX = x - totalW * 0.5
        case .right: startX = x - totalW
        }
        drawText(value, x: startX, yCenter: yCenter, font: valueFont, color: valueColor, anchor: .left)
        let unitY = yCenter + (vSz.height - uSz.height) * 0.24
        drawText(displayUnit, x: startX + vSz.width + spacing, yCenter: unitY, font: unitFont, color: unitColor, anchor: .left)
    }

    // MARK: - Helpers

    private static func hex(_ value: String, alpha: CGFloat = 1) -> UIColor {
        let cleaned = value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = Int(cleaned, radix: 16) else { return UIColor(white: 0, alpha: alpha) }
        return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                       green: CGFloat((rgb >> 8) & 0xFF) / 255,
                       blue: CGFloat(rgb & 0xFF) / 255,
                       alpha: alpha)
    }

    static func digitFont(_ size: CGFloat) -> UIFont {
        let quantized = (max(size, 1) * 2).rounded() / 2
        let key = "dig|\(quantized)"
        fontLock.lock()
        if let cached = fontCache[key] { fontLock.unlock(); return cached }
        fontLock.unlock()

        let base = UIFont(name: "DINAlternate-Bold", size: quantized)
            ?? UIFont.monospacedDigitSystemFont(ofSize: quantized, weight: .bold)
        let desc = base.fontDescriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: 6,
                UIFontDescriptor.FeatureKey.selector: 0
            ]]
        ])
        let created = UIFont(descriptor: desc, size: quantized)
        fontLock.lock()
        fontCache[key] = created
        fontLock.unlock()
        return created
    }

    static func labelFont(_ size: CGFloat, weight: UIFont.Weight = .semibold) -> UIFont {
        let quantized = (max(size, 1) * 2).rounded() / 2
        let key = "lbl|\(quantized)|\(weight.rawValue)"
        fontLock.lock()
        if let cached = fontCache[key] { fontLock.unlock(); return cached }
        fontLock.unlock()

        let created = UIFont.systemFont(ofSize: quantized, weight: weight)
        fontLock.lock()
        fontCache[key] = created
        fontLock.unlock()
        return created
    }

    static func formattedClock() -> String {
        clockLock.lock()
        defer { clockLock.unlock() }
        return clockFormatter.string(from: Date())
    }
}
