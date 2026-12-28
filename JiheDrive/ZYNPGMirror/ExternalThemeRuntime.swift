import CoreGraphics
import Foundation
import UIKit
import WebKit

/// ZEEWHO 扩展主题运行时：
/// 1. 用离屏 WKWebView 执行主题 theme.js，生成 packed 绘制命令；
/// 2. 在后台队列用 CoreGraphics 还原命令为 1024×600 CGImage；
/// 3. 渲染线程同步读取最新帧，首帧/加载中显示主题包自带 preview.png。
final class ExternalThemeRuntime: NSObject, WKNavigationDelegate {
    static let shared = ExternalThemeRuntime()

    struct RenderInput {
        let themeID: String
        let themeKey: String
        let package: ExternalThemePackage
        let data: [String: Any]
        let timestamp: TimeInterval
    }

    private let lock = NSLock()
    private var currentThemeID: String = ""
    private var currentThemeKey: String = ""
    private var latestImage: CGImage?
    private var latestInput: RenderInput?
    private var requestInFlight = false
    private var lastRequestTimestamp: TimeInterval = 0
    private var lastInputTimestampByTheme: [String: TimeInterval] = [:]

    // 以下属性只在主线程读写
    private var webView: WKWebView?
    private var webReady = false
    private var installedThemeKey: String?
    private var pendingInput: RenderInput?
    private var mainRenderInFlight = false

    private static let canvasSize = CGSize(width: 1024, height: 600)
    private static let placeholderLock = NSLock()
    private static var placeholder: CGImage?

    private override init() {
        super.init()
    }

    /// 供 ZeehoUltraRenderer 渲染线程调用：立即返回当前最新帧（或预览图），并按主题 FPS 上限异步推进下一帧。
    func frame(for package: ExternalThemePackage,
               telemetry: ZeehoVehicleTelemetry,
               connected: Bool,
               now: TimeInterval,
               displaySpeed: Double,
               displayPowerKw: Double) -> CGImage? {
        lock.lock()
        let previous = lastInputTimestampByTheme[package.id]
        let dt = previous.map { max(0.016, min(0.25, now - $0)) } ?? 0.016
        lastInputTimestampByTheme[package.id] = now
        lock.unlock()

        let data = Self.makeData(package: package,
                                 telemetry: telemetry,
                                 connected: connected,
                                 now: now,
                                 dt: dt,
                                 displaySpeed: displaySpeed,
                                 displayPowerKw: displayPowerKw)
        let themeKey = "\(package.id)|\(package.version)|\(package.script.count)"
        let input = RenderInput(themeID: package.id, themeKey: themeKey, package: package,
                                data: data, timestamp: now)

        var shouldSchedule = false
        var image: CGImage?
        lock.lock()
        if currentThemeKey != themeKey {
            currentThemeID = package.id
            currentThemeKey = themeKey
            latestImage = package.previewCGImage ?? Self.placeholderImage()
            requestInFlight = false
            lastRequestTimestamp = 0
        }
        latestInput = input
        let fpsCap = max(6.0, min(12.0, package.preferredFPS))
        let interval = 1.0 / fpsCap
        let timedOut = requestInFlight && (now - lastRequestTimestamp > 3.0)
        if (!requestInFlight && (now - lastRequestTimestamp >= interval)) || timedOut {
            requestInFlight = true
            lastRequestTimestamp = now
            shouldSchedule = true
        }
        image = latestImage
        lock.unlock()

        if shouldSchedule {
            DispatchQueue.main.async { [weak self] in
                self?.enqueueOnMain(input)
            }
        }
        return image
    }

    /// 只获取当前帧，不触发渲染（用于 UI 刷新）。
    func currentImage(for themeID: String) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return currentThemeID == themeID ? latestImage : nil
    }

    // MARK: - 主线程 WebView 调度

    private func enqueueOnMain(_ input: RenderInput) {
        precondition(Thread.isMainThread)
        pendingInput = input
        if webView == nil {
            setupWebView()
        }
        if webReady {
            startRenderIfIdle()
        }
    }

    private func setupWebView() {
        precondition(Thread.isMainThread)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let userScript = WKUserScript(source: ExternalThemeRuntimeBootstrap.script,
                                      injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: true)
        config.userContentController.addUserScript(userScript)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 8, height: 8), configuration: config)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        webView = view
        webReady = false
        installedThemeKey = nil
        view.loadHTMLString("<!doctype html><html><head><meta charset=\"utf-8\"></head><body></body></html>",
                            baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        precondition(Thread.isMainThread)
        webReady = true
        startRenderIfIdle()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleWebFailure(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleWebFailure(error.localizedDescription)
    }

    private func handleWebFailure(_ reason: String) {
        precondition(Thread.isMainThread)
        NSLog("[ZEENO][ThemeExt] WKWebView load failed: \(reason)")
        webReady = false
        webView?.navigationDelegate = nil
        webView = nil
        lock.lock()
        requestInFlight = false
        lock.unlock()
    }

    private func startRenderIfIdle() {
        precondition(Thread.isMainThread)
        guard webReady, !mainRenderInFlight, let webView, let input = pendingInput else { return }
        pendingInput = nil
        mainRenderInFlight = true

        let script: String
        let needsInstall = installedThemeKey != input.themeKey
        if needsInstall {
            guard let payloadData = try? JSONSerialization.data(withJSONObject: input.package.payload(revision: 1), options: []),
                  let payloadJSON = String(data: payloadData, encoding: .utf8),
                  let dataData = try? JSONSerialization.data(withJSONObject: input.data, options: []),
                  let dataJSON = String(data: dataData, encoding: .utf8) else {
                finishRender(input: input, image: nil, errorMessage: "数据序列化失败")
                return
            }
            installedThemeKey = input.themeKey
            script = "(function(){ window.__zeewho_payload = \(payloadJSON); return __zeewho_render_packed_fast(window.__zeewho_payload, \(Self.jsString(dataJSON))); })()"
        } else {
            guard let dataData = try? JSONSerialization.data(withJSONObject: input.data, options: []),
                  let dataJSON = String(data: dataData, encoding: .utf8) else {
                finishRender(input: input, image: nil, errorMessage: "数据序列化失败")
                return
            }
            script = "__zeewho_tick_packed(\(Self.jsString(input.package.id)), 1, false, \(dataJSON))"
        }

        webView.evaluateJavaScript(script) { [weak self] result, error in
            guard let self else { return }
            if let error {
                if needsInstall { self.installedThemeKey = nil }
                self.finishRender(input: input, image: nil, errorMessage: error.localizedDescription)
                return
            }
            guard let text = result as? String else {
                self.finishRender(input: input, image: nil, errorMessage: "主题返回为空")
                return
            }
            if text.hasPrefix("E:") {
                self.installedThemeKey = nil
                self.finishRender(input: input, image: nil, errorMessage: String(text.dropFirst(2)))
                return
            }
            if text == "M" {
                self.installedThemeKey = nil
                self.finishRender(input: input, image: nil, errorMessage: "主题运行时未注册")
                return
            }
            if text == "=" {
                self.finishRender(input: input, image: nil, errorMessage: nil)
                return
            }
            guard text.hasPrefix("P:") else {
                self.finishRender(input: input, image: nil, errorMessage: "未知主题返回格式")
                return
            }
            let packedJSON = String(text.dropFirst(2))
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let image = ExternalThemeCommandRenderer.render(
                    packedJSON: packedJSON,
                    package: input.package,
                    canvasSize: Self.canvasSize
                )
                DispatchQueue.main.async {
                    self?.finishRender(input: input, image: image, errorMessage: image == nil ? "主题命令渲染失败" : nil)
                }
            }
        }
    }

    private func finishRender(input: RenderInput, image: CGImage?, errorMessage: String?) {
        precondition(Thread.isMainThread)
        mainRenderInFlight = false
        lock.lock()
        if let image, currentThemeKey == input.themeKey {
            latestImage = image
        }
        requestInFlight = false
        lock.unlock()
        if let errorMessage, !errorMessage.isEmpty {
            NSLog("[ZEENO][ThemeExt] render \(input.themeID) failed: \(errorMessage)")
        }
    }

    private static func jsString(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
           let json = String(data: data, encoding: .utf8),
           json.count >= 2 {
            return String(json.dropFirst().dropLast())
        }
        return "\"\""
    }

    // MARK: - 占位图

    private static func placeholderImage() -> CGImage? {
        placeholderLock.lock()
        if let placeholder {
            placeholderLock.unlock()
            return placeholder
        }
        placeholderLock.unlock()

        let width = Int(canvasSize.width)
        let height = Int(canvasSize.height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let cg = CGContext(data: nil, width: width, height: height,
                                 bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        cg.setFillColor(UIColor(red: 0.035, green: 0.045, blue: 0.065, alpha: 1).cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let colors = [UIColor(red: 0.10, green: 0.26, blue: 0.32, alpha: 0.7).cgColor,
                      UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 0).cgColor] as CFArray
        var locs: [CGFloat] = [0, 1]
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: &locs) {
            let center = CGPoint(x: width / 2, y: height / 2)
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 20,
                                  endCenter: center, endRadius: CGFloat(width) * 0.55,
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        guard let image = cg.makeImage() else { return nil }
        placeholderLock.lock()
        placeholder = image
        placeholderLock.unlock()
        return image
    }

    // MARK: - 遥测 → ZEEWHO data

    private static func makeData(package: ExternalThemePackage,
                                 telemetry: ZeehoVehicleTelemetry,
                                 connected: Bool,
                                 now: TimeInterval,
                                 dt: TimeInterval,
                                 displaySpeed: Double,
                                 displayPowerKw: Double) -> [String: Any] {
        let motorFresh = telemetry.isMotorFresh(at: now)
        let batteryFresh = telemetry.isBatteryFresh(at: now)
        let dashFresh = telemetry.isDashFresh(at: now)
        let rangeFresh = telemetry.isRangeFresh(at: now)
        let speedReady = connected && (motorFresh || dashFresh)
        let powerReady = connected && (motorFresh || batteryFresh)
        let socValue: Double? = batteryFresh ? telemetry.soc : nil
        let effectiveRange = telemetry.effectiveRange(at: now)
        let tire = AppTireSnapshotStore.shared.snapshot
        let weather = AppWeatherService.shared.snapshot
        let modeKey: String
        switch telemetry.driveMode {
        case .eco: modeKey = "eco"
        case .street: modeKey = "street"
        case .sport: modeKey = "sport"
        }
        let isRegen = telemetry.isRegen(at: now)
        let isBraking = telemetry.brakeCutoffActive || (telemetry.currentA ?? 0) < -3
        let gear = motorFresh ? (telemetry.driveGear ?? "P") : "P"
        let speedValue = speedReady ? max(0, displaySpeed) : 0
        let powerW = powerReady ? displayPowerKw * 1000.0 : 0
        let isPark = gear.uppercased() == "P" || speedValue < 1.0

        let components = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: now))
        let hhmm = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)

        var speedDict: [String: Any] = [
            "kmh": speedValue,
            "source": speedReady ? "vehicle" : "none",
            "maxScaleKmh": 120,
            "maxKmh": 140
        ]
        speedDict["rawSpeed"] = speedValue

        var driveDict: [String: Any] = [
            "gear": gear,
            "mode": modeKey,
            "modeLabel": telemetry.driveMode.description,
            "isCruise": motorFresh && telemetry.isCruise,
            "isFault": telemetry.hasFault,
            "isBraking": isBraking,
            "isRegen": isRegen,
            "isPark": isPark,
            "isLowSoc": (socValue ?? 100) <= 15,
            "longitudinalG": 0.0,
            "boostHot": powerReady && displayPowerKw > 6.0,
            "navActive": false,
            "navCueKey": "",
            "greenLight": false
        ]
        if let rpm = telemetry.rpm, motorFresh { driveDict["rpm"] = rpm }
        if let throttle = telemetry.throttlePercent, motorFresh { driveDict["throttlePct"] = throttle }

        var batteryDict: [String: Any] = [
            "isCharging": telemetry.isCharging
        ]
        if let soc = socValue { batteryDict["soc"] = soc }
        if batteryFresh || motorFresh {
            if let v = telemetry.voltageV { batteryDict["voltage"] = v }
            if let c = telemetry.currentA { batteryDict["current"] = c }
            if let temp = telemetry.batteryTempC ?? telemetry.controllerTempC { batteryDict["tempC"] = temp }
        }
        if powerReady { batteryDict["powerW"] = powerW }

        var tripDict: [String: Any] = [:]
        if let range = effectiveRange, rangeFresh || dashFresh || batteryFresh {
            tripDict["rangeKm"] = range.km
        } else if let range = telemetry.rangeKm, rangeFresh {
            tripDict["rangeKm"] = range
        }
        if let odo = telemetry.totalDistanceKm, dashFresh { tripDict["odometerKm"] = odo }
        if let trip = telemetry.tripKm, dashFresh { tripDict["distanceKm"] = trip }

        var tireDict: [String: Any] = [:]
        if let front = tire.frontBar { tireDict["frontBar"] = front }
        if let rear = tire.rearBar { tireDict["rearBar"] = rear }
        if let ft = tire.frontTemp { tireDict["frontTempC"] = ft }
        if let rt = tire.rearTemp { tireDict["rearTempC"] = rt }

        var deviceDict: [String: Any] = [
            "bleConnected": connected,
            "phoneBatteryPct": 100
        ]
        if connected { deviceDict["name"] = "ZEENO" }

        var obdDict: [String: Any] = [
            "online": connected,
            "isCharging": telemetry.isCharging,
            "isCruise": motorFresh && telemetry.isCruise
        ]
        if speedReady { obdDict["speedKmh"] = speedValue }
        if let soc = socValue { obdDict["soc"] = soc }
        if let range = effectiveRange?.km { obdDict["rangeKm"] = range }
        if let odo = telemetry.totalDistanceKm, dashFresh { obdDict["totalDistanceKm"] = odo }
        if let front = tire.frontBar { obdDict["frontTireBar"] = front }
        if let rear = tire.rearBar { obdDict["rearTireBar"] = rear }

        var telemetryMap: [String: Any] = [:]
        telemetryMap["imu.rollDeg"] = 0.0
        telemetryMap["imu.pitchDeg"] = 0.0
        if let ctrlTemp = telemetry.controllerTempC, motorFresh { telemetryMap["ctrl.temp"] = ctrlTemp }
        if let motorTemp = telemetry.motorTempC, motorFresh { telemetryMap["ctrl.motorTemp"] = motorTemp }
        if let p = telemetry.powerW, powerReady { telemetryMap["powerW"] = p }
        if let c = telemetry.currentA, batteryFresh || motorFresh { telemetryMap["currentA"] = c }
        if let v = telemetry.voltageV, batteryFresh || motorFresh { telemetryMap["voltageV"] = v }
        if let speed = telemetry.speedKmh, speedReady { telemetryMap["speed"] = speed }

        var root: [String: Any] = [
            "speed": speedDict,
            "drive": driveDict,
            "battery": batteryDict,
            "trip": tripDict,
            "tire": tireDict,
            "device": deviceDict,
            "obd": obdDict,
            "gps": ["hasFix": false, "headingDeg": 0.0],
            "nav": ["active": false],
            "imu": ["active": false, "hasReading": false, "leanDeg": 0.0],
            "controller": ["online": connected],
            "bms": ["online": connected && batteryFresh],
            "telemetry": telemetryMap,
            "time": [
                "nowSec": now,
                "dt": dt,
                "hhmm": hhmm
            ],
            "settings": package.settingsDefaults
        ]

        if let soc = socValue {
            root["speedBatteryFill"] = [
                "enabled": true,
                "soc": soc,
                "fraction": max(0, min(1, soc / 100.0))
            ]
        } else {
            root["speedBatteryFill"] = ["enabled": false]
        }

        if !weather.updatedAt.isEmpty {
            root["weather"] = weatherPayload(from: weather)
        }
        return root
    }

    private static func weatherPayload(from snap: WeatherSnapshot) -> [String: Any] {
        let code: String
        switch snap.code {
        case 0: code = "clear"
        case 1, 2: code = "partly_cloudy"
        case 3: code = "overcast"
        case 45: code = "mist"
        case 48: code = "fog"
        case 51...57: code = "drizzle"
        case 61...67, 80...82: code = "rain"
        case 71...77, 85, 86: code = "snow"
        case 95...99: code = "thunderstorm"
        default: code = "partly_cloudy"
        }
        let cloud: Double
        switch snap.code {
        case 0: cloud = 8
        case 1, 2: cloud = 40
        case 3: cloud = 88
        case 45, 48: cloud = 65
        default: cloud = 76
        }
        return [
            "code": code,
            "tempC": snap.temperature,
            "humidityPct": snap.humidity,
            "windKmh": snap.wind,
            "cloudPct": cloud
        ]
    }
}