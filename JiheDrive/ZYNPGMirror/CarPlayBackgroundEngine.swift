import Foundation
import Network
import NetworkExtension
import Security
import UIKit

extension Notification.Name {
    /// 后台 CarPlay 会话状态变化（主线程通知）。ReceiverViewController 用它在打开 App 时接管界面显示。
    static let carPlayBackgroundEngineDidChange = Notification.Name("JiheDrive.carPlayBackgroundEngineDidChange")
}

/// 锁屏 / 后台无界面自动启动 CarPlay 的会话引擎。
///
/// 解决的旧问题：
/// - 旧 StartCarPlayIntent 的 openAppWhenRun = true，锁屏时系统不允许把 App 拉到前台；
/// - 旧 AppAutoStartCoordinator 要等 ReceiverViewController.attach() 才能启动，
///   冷后台启动时界面还没加载，只会排队并弹“轻点打开”的通知。
///
/// 本引擎只依赖后台允许的 API：CoreBluetooth 状态恢复负责唤醒、静音 AVAudioSession 保活、
/// NWPathMonitor + getifaddrs 等待极核 Wi-Fi、NativeReceiver + SameDeviceProbe 直接建立 CarPlay 会话。
/// 所有可变态都在主线程访问。
final class CarPlayBackgroundEngine: @unchecked Sendable {
    enum Phase: Equatable {
        case idle
        case loadingIdentity
        case waitingNetwork
        case starting
        case running
        case stopping
        case failed(String)

        var isActive: Bool {
            switch self {
            case .loadingIdentity, .waitingNetwork, .starting, .running, .stopping:
                return true
            case .idle, .failed:
                return false
            }
        }

        var title: String {
            switch self {
            case .idle: return "空闲"
            case .loadingIdentity: return "读取配置"
            case .waitingNetwork: return "等待极核 Wi-Fi"
            case .starting: return "启动中"
            case .running: return "运行中"
            case .stopping: return "停止中"
            case .failed(let message): return "失败：\(message)"
            }
        }
    }

    struct Snapshot {
        let phase: Phase
        let reason: String
        let videoStarted: Bool
        let controlConnected: Bool
        let localAddress: String?
        let zeehoPhase: ZeehoStreamPhase
        let updatedAt: Date
    }

    struct EngineError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private struct LaunchInputs {
        let identity: AccessoryIdentity
        let ssid: String
        let password: String
        let channel: UInt8
    }

    static let shared = CarPlayBackgroundEngine()

    private lazy var receiver = NativeReceiver()
    private lazy var sameDevice = SameDeviceProbe()
    private lazy var keepAlive = BackgroundKeepAlive()
    private lazy var audioRouteManager = AudioRouteManager()

    private var pathMonitor: NWPathMonitor?
    private var networkTimer: DispatchSourceTimer?
    private var disconnectTimer: DispatchSourceTimer?
    private var startingTimeoutWorkItem: DispatchWorkItem?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private var phase: Phase = .idle
    private var triggerReason = ""
    private var inputs: LaunchInputs?
    private var configuration: ReceiverConfiguration?
    private var videoStarted = false
    private var controlConnected = false
    private var localAddress: String?
    private var candidateAddress: String?
    private var stableTicks = 0
    private var networkAttempt = 0
    private var waitStartedAt: TimeInterval = 0
    private var wifiDisconnectedSince: TimeInterval?
    private var detectedSSID: String?
    private var ssidMismatchLogged = false
    private var lastSSIDRefreshUptime: TimeInterval = 0
    private var dashboardProbeInFlight = false
    private var dashboardProbeConfirmedAddress: String?
    private var lastProbeFailedUptime: TimeInterval = 0
    private var dashboardProbeFailLogged = false
    private var appliedBackgroundState: Bool?
    private var appliedBackgroundHard = false
    private var zeehoPhase: ZeehoStreamPhase = .idle
    private var autoStopSeconds = ReceiverConfiguration.DisconnectAutoStop.defaultOption.rawValue
    private var otaExclusiveSilenceActive = false
    private var recentLogs: [String] = []
    private var logObserver: ((String) -> Void)?
    private var notificationObservers: [NSObjectProtocol] = []
    private var prepared = false
    private var reconnectWaitWorkItem: DispatchWorkItem?
    private var suppressFailureNotification = false

    private static let networkAttemptSeconds: TimeInterval = 60
    private static let maxNetworkAttempts = 5
    private static let maxStartingWaitSeconds: TimeInterval = 40
    private static let requiredStableTicks = 3
    private static let tickInterval: TimeInterval = 0.5
    private static let dashboardProbeTimeoutSeconds: TimeInterval = 1.0
    private static let dashboardProbeRetryCooldownSeconds: TimeInterval = 3.0

    private init() {}

    /// 由 App 启动引导调用：挂上 OTA 独占静默观察者，不启动会话、不创建接收器。
    func prepare() {
        guard !prepared else { return }
        prepared = true
        let center = NotificationCenter.default
        notificationObservers.append(center.addObserver(
            forName: .zynpgOTAExclusiveSilenceDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            self.otaExclusiveSilenceActive = (note.userInfo?["active"] as? Bool) ?? false
            if self.otaExclusiveSilenceActive, self.phase.isActive {
                self.log("OTA 刷写独占静默：停止后台 CarPlay 会话")
                self.stop(reason: "OTA 刷写独占静默", markSessionClean: true)
            }
        })
        notificationObservers.append(center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppBackground(hard: false)
        })
        notificationObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppBackground(hard: false)
        })
        notificationObservers.append(center.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppBackground(hard: true)
        })
        notificationObservers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppActive()
        })
    }

    /// IdleTimerManager 是主 actor 隔离的；引擎虽在主线程驱动，仍统一异步回主队列调用，避免 Swift 并发隔离编译错误。
    private func setBackgroundIdleTimer(_ active: Bool) {
        DispatchQueue.main.async {
            IdleTimerManager.setActive(active, owner: "carplay.background")
        }
    }

    private func handleAppBackground(hard: Bool) {
        guard phase == .starting || phase == .running else { return }
        setBackgroundIdleTimer(false)
        if appliedBackgroundState == true, (!hard || appliedBackgroundHard) {
            return
        }
        appliedBackgroundState = true
        appliedBackgroundHard = hard
        keepAlive.start()
        receiver.setTargetFPS(15)
        receiver.noteAppPhase(.background, hard: hard)
        AppScreenHost.shared.setAppBackground(true)
    }

    private func handleAppActive() {
        guard phase == .starting || phase == .running else { return }
        setBackgroundIdleTimer(true)
        if appliedBackgroundState == false {
            applyPreferredAppearance()
            return
        }
        appliedBackgroundState = false
        appliedBackgroundHard = false
        keepAlive.start()
        receiver.setTargetFPS(configuration?.zeehoFPS ?? ZeehoOutput.defaultFPS)
        receiver.noteAppPhase(.active)
        AppScreenHost.shared.setAppBackground(false)
        applyPreferredAppearance()
    }

    func setNightMode(_ night: Bool) {
        guard phase == .starting || phase == .running else { return }
        receiver.setNightMode(night)
    }

    func setUltraDisplayMode(_ mode: ReceiverConfiguration.UltraDisplayMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "ultraDisplayMode")
        configuration?.ultraDisplayMode = mode
        guard phase == .starting || phase == .running else { return }
        receiver.setUltraDisplayMode(mode)
    }

    func switchUltraMode(_ next: ReceiverConfiguration.UltraDisplayMode, reason: String) {
        UserDefaults.standard.set(next.rawValue, forKey: "ultraDisplayMode")
        configuration?.ultraDisplayMode = next
        guard phase == .starting || phase == .running else { return }
        receiver.switchUltraMode(next, reason: reason)
    }

    private func applyPreferredAppearance() {
        let choice = ReceiverConfiguration.Appearance(
            rawValue: UserDefaults.standard.integer(forKey: "carPlayAppearance")
        ) ?? .system
        let night: Bool
        switch choice {
        case .system: night = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        case .light: night = false
        case .dark: night = true
        }
        receiver.setNightMode(night)
    }

    var snapshot: Snapshot {
        Snapshot(phase: phase,
                 reason: triggerReason,
                 videoStarted: videoStarted,
                 controlConnected: controlConnected,
                 localAddress: localAddress,
                 zeehoPhase: zeehoPhase,
                 updatedAt: Date())
    }

    var isActive: Bool { phase.isActive }

    // MARK: - 1.0.25 手机预览 / 触控代理（界面接管后台引擎时使用同一份解码结果）

    func previewFrame() -> CVPixelBuffer? {
        receiver.previewFrame()
    }

    func setPreviewActive(_ active: Bool) {
        receiver.setPreviewActive(active)
    }

    func sendTouch(x: Int, y: Int, down: Bool) {
        receiver.sendTouch(x: x, y: y, down: down)
    }

    var lastFailureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    func setLogHandler(_ handler: ((String) -> Void)?) {
        logObserver = handler
    }

    func recentLogText() -> String {
        recentLogs.joined(separator: "\n")
    }

    // MARK: - Public entry points

    /// 快捷指令 App Intent、蓝牙状态恢复、通知/URL 最终都汇到这里。
    /// 无界面即可运行，不要求 ZEENO 在后台有窗口。
    func start(reason: String, suppressFailureNotification: Bool = false) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.start(reason: reason, suppressFailureNotification: suppressFailureNotification)
            }
            return
        }
        reconnectWaitWorkItem?.cancel()
        reconnectWaitWorkItem = nil
        // 兜底：快捷指令冷启动 App 时若 App.init / AppDelegate 尚未走到，也在真正启动前完成
        // Keychain 迁移、蓝牙唤醒武装和 OTA 观察者挂接（内部 once 幂等）。
        BackgroundRuntimeBootstrap.start()
        prepare()
        if otaExclusiveSilenceActive {
            log("忽略后台启动（\(reason)）：OTA 刷写独占静默中")
            return
        }
        if LANSimulator.isActive {
            log("忽略后台启动（\(reason)）：局域网投屏模拟器已开启，不走实车后台启动")
            return
        }
        if phase.isActive {
            log("忽略重复后台启动（\(reason)）：当前状态 \(phase.title)")
            return
        }

        resetStateForNewAttempt()
        self.suppressFailureNotification = suppressFailureNotification
        triggerReason = reason
        phase = .loadingIdentity
        notifyStateChanged()
        log("后台自动启动开始：\(reason)")

        beginBackgroundTask()
        keepAlive.onLog = { [weak self] message in self?.log(message) }
        keepAlive.start()

        let defaults = UserDefaults.standard
        let preset = WiFiPresetStore.lastBound() ?? WiFiPresetStore.selected()
        let ssid = (preset?.ssid ?? defaults.string(forKey: "wifiSSID") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isOpen = preset?.isOpen ?? false
        let savedChannel = defaults.object(forKey: "wifiChannel") as? Int ?? 36
        let rawChannel = preset.map { Int($0.channel) } ?? savedChannel
        let channel = UInt8(clamping: (1...196).contains(rawChannel) ? rawChannel : 36)

        guard !ssid.isEmpty else {
            fail("尚未绑定极核 Wi-Fi，SSID 为空")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Self.loadLaunchInputs(ssid: ssid, isOpen: isOpen, channel: channel)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.phase == .loadingIdentity else { return }
                switch result {
                case .failure(let error):
                    self.fail(error.localizedDescription)
                case .success(let loaded):
                    self.inputs = loaded
                    self.phase = .waitingNetwork
                    self.networkAttempt = 1
                    self.waitStartedAt = ProcessInfo.processInfo.systemUptime
                    self.startWatchingNetwork()
                    let totalSeconds = Int(Self.networkAttemptSeconds) * Self.maxNetworkAttempts
                    self.log("后台配置已就绪：SSID=\(loaded.ssid)，等待极核 \(LANSimulator.defaultZeehoAddress) 同网段 IP 稳定 1.5 秒（第 1/\(Self.maxNetworkAttempts) 次，累计最长 \(totalSeconds) 秒）")
                    self.notifyStateChanged()
                    self.evaluateNetworkAndStart()
                }
            }
        }
    }

    func stop(reason: String,
              markSessionClean: Bool = true,
              endNavigationIfEnabled: Bool = false,
              completion: (() -> Void)? = nil) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.stop(reason: reason,
                           markSessionClean: markSessionClean,
                           endNavigationIfEnabled: endNavigationIfEnabled,
                           completion: completion)
            }
            return
        }
        if phase == .stopping {
            completion?()
            return
        }
        guard phase.isActive else {
            completion?()
            return
        }
        let shouldEndNavigation = endNavigationIfEnabled && (phase == .starting || phase == .running)
        phase = .stopping
        notifyStateChanged()
        log("后台 CarPlay 停止：\(reason)")

        let finalize: () -> Void = { [weak self] in
            guard let self else {
                completion?()
                return
            }
            self.cleanupSession(markSessionClean: markSessionClean, keepFailure: false)
            self.phase = .idle
            self.triggerReason = ""
            self.log("后台 CarPlay 已停止：\(reason)")
            self.notifyStateChanged()
            self.schedulePostDisconnectReconnectIfNeeded(reason: reason)
            completion?()
        }

        if shouldEndNavigation {
            receiver.requestStopNavigation(reason: reason) {
                finalize()
            }
        } else {
            finalize()
        }
    }

    // MARK: - Inputs / configuration

    private static func loadLaunchInputs(ssid: String, isOpen: Bool, channel: UInt8) -> Result<LaunchInputs, Error> {
        do {
            // 后台锁屏绝不能回退到内置默认证书：用户可能导入了自己的 MFi 证书。
            let available = try AccessoryIdentityStore.loadAvailable(allowBundledImport: false)
            var password = ""
            if !isOpen {
                guard let saved = try WiFiCredentials.password(for: ssid), !saved.isEmpty else {
                    throw EngineError("缺少极核 Wi-Fi 密码，无法后台自动启动")
                }
                password = saved
            }
            return .success(LaunchInputs(identity: available.identity, ssid: ssid, password: password, channel: channel))
        } catch let error as EngineError {
            return .failure(error)
        } catch {
            if let storeError = error as? AccessoryIdentityStore.StoreError,
               case .keychain(let status) = storeError,
               status == errSecInteractionNotAllowed || status == errSecNotAvailable {
                return .failure(EngineError("MFi 证书锁屏不可读：请先解锁并打开一次 ZEENO 完成钥匙串后台权限迁移"))
            }
            let nsError = error as NSError
            if nsError.domain == NSOSStatusErrorDomain,
               (nsError.code == Int(errSecInteractionNotAllowed) || nsError.code == Int(errSecNotAvailable)) {
                return .failure(EngineError("热点密码锁屏不可读：请先解锁并打开一次 ZEENO 完成钥匙串后台权限迁移"))
            }
            return .failure(EngineError("MFi 证书或热点密码读取失败：\(error.localizedDescription)。若刚升级或重启后未解锁，请解锁并打开一次 ZEENO"))
        }
    }

    private func makeConfiguration(address: String, inputs: LaunchInputs) throws -> ReceiverConfiguration {
        let defaults = UserDefaults.standard
        let savedFPS = defaults.object(forKey: "zeehoTargetFPS") as? Int ?? ZeehoOutput.defaultFPS
        let selectedFPS = ReceiverConfiguration.zeehoFPSOptions.contains(savedFPS) ? savedFPS : ZeehoOutput.defaultFPS
        var fps = min(selectedFPS, ReceiverConfiguration.zeehoFPSMax)
        switch ProcessInfo.processInfo.thermalState {
        case .serious, .critical:
            fps = min(fps, 25)
        default:
            break
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            fps = min(fps, 30)
        }

        let savedWidth = defaults.object(forKey: "widthPhysicalMM") as? Int ?? CarPlayInfo.defaultWidthPhysicalMM
        let widthMM = ReceiverConfiguration.iconSizes.contains(where: { $0.widthMM == savedWidth })
            ? savedWidth
            : CarPlayInfo.defaultWidthPhysicalMM
        let ultraMode = ReceiverConfiguration.UltraDisplayMode(
            rawValue: defaults.object(forKey: "ultraDisplayMode") as? Int ?? ReceiverConfiguration.UltraDisplayMode.overlayBar.rawValue
        ) ?? .overlayBar
        let altScreenEnabled = defaults.object(forKey: "carPlayAltScreenEnabled_v2") as? Bool ?? false
        let previewTouchEnabled = defaults.object(forKey: "carPlayPreviewTouch") as? Bool ?? true

        let screen = UIScreen.main
        let phoneInfo = ZeehoPhoneInfo(
            package: Bundle.main.bundleIdentifier ?? "ZYNPG_JH",
            versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
            model: UIDevice.current.model,
            systemVersion: UIDevice.current.systemVersion,
            width: Int(screen.bounds.width * screen.scale),
            height: Int(screen.bounds.height * screen.scale),
            rotation: 0
        )

        var config = ReceiverConfiguration(
            name: "ZYNPG_JH",
            address: address,
            ssid: inputs.ssid,
            password: inputs.password,
            wifiChannel: inputs.channel,
            audioEnabled: false,
            deviceID: ReceiverConfiguration.persistentDeviceID()
        )
        config.width = ZeehoOutput.width
        config.height = ZeehoOutput.height
        config.maxFPS = min(60, max(30, fps))
        config.zeehoFPS = fps
        config.videoCodec = .h264
        config.widthPhysicalMM = widthMM
        config.zeehoAddress = LANSimulator.defaultZeehoAddress
        config.zeehoKeyControlEnabled = true
        config.zeehoKeyMap = ZeehoKeyMapConfig.load()
        config.ultraDisplayMode = ultraMode
        config.altScreenEnabled = altScreenEnabled
        config.previewTouchEnabled = previewTouchEnabled
        config.oemIconPNG = CarPlayInfo.defaultDashboardIconPNG()
        config.oemIconLabel = "极核仪表"
        config.zeehoPhoneInfo = phoneInfo
        return config
    }

    // MARK: - Network wait

    private func ensurePathMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.evaluateNetworkAndStart()
            }
        }
        let queue = DispatchQueue(label: "local.zynpg.jh.background.wifi-path", qos: .utility)
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    private func startWatchingNetwork() {
        ensurePathMonitor()
        networkTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.tickInterval, repeating: Self.tickInterval)
        timer.setEventHandler { [weak self] in
            self?.networkTick()
        }
        networkTimer = timer
        timer.resume()
    }

    private func stopNetworkTimer() {
        networkTimer?.cancel()
        networkTimer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        candidateAddress = nil
        stableTicks = 0
    }

    private var canDetectWiFiName: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "TDSWiFiNameDetection") as? String) == "YES"
    }

    /// 家里路由器也常用 192.168.0.1；能读到 SSID 时必须与绑定热点一致，避免在家误启动。
    /// 读不到 SSID（未授权定位/锁屏限制）时退回同网段判断，与界面逻辑保持一致。
    private func refreshDetectedSSIDIfNeeded(force: Bool = false) {
        guard canDetectWiFiName else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastSSIDRefreshUptime >= 1.5 else { return }
        lastSSIDRefreshUptime = now
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            DispatchQueue.main.async {
                guard let self, self.phase == .waitingNetwork else { return }
                let next = network?.ssid
                if next != self.detectedSSID {
                    self.detectedSSID = next
                    self.evaluateNetworkAndStart()
                }
            }
        }
    }

    private func networkTick() {
        guard phase == .waitingNetwork else { return }
        if ProcessInfo.processInfo.systemUptime - waitStartedAt >= Self.networkAttemptSeconds {
            if networkAttempt < Self.maxNetworkAttempts {
                beginNextNetworkAttempt()
            } else {
                let totalSeconds = Int(Self.networkAttemptSeconds) * Self.maxNetworkAttempts
                fail("等待极核 Wi-Fi 超时（已重试 \(Self.maxNetworkAttempts - 1) 次，共等待 \(totalSeconds) 秒）")
            }
            return
        }
        refreshDetectedSSIDIfNeeded()
        evaluateNetworkAndStart()
    }

    /// 单次等待 60 秒未拿到极核同网段地址时不立即放弃后台保活，重建 NWPathMonitor 后继续等待；
    /// 最多 5 次（累计 5 分钟），锁屏期间若系统稍晚才自动加入热点，仍可在后续尝试中启动投屏。
    private func beginNextNetworkAttempt() {
        let failedAttempt = networkAttempt
        networkAttempt += 1
        waitStartedAt = ProcessInfo.processInfo.systemUptime
        stopNetworkTimer()
        detectedSSID = nil
        ssidMismatchLogged = false
        lastSSIDRefreshUptime = 0
        lastProbeFailedUptime = 0
        dashboardProbeFailLogged = false
        startWatchingNetwork()
        let totalSeconds = Int(Self.networkAttemptSeconds) * Self.maxNetworkAttempts
        log("等待极核 Wi-Fi 第 \(failedAttempt)/\(Self.maxNetworkAttempts) 次超时（\(Int(Self.networkAttemptSeconds)) 秒），自动重试第 \(networkAttempt)/\(Self.maxNetworkAttempts) 次（累计最长 \(totalSeconds) 秒）")
        notifyStateChanged()
        refreshDetectedSSIDIfNeeded(force: true)
        evaluateNetworkAndStart()
    }

    private func evaluateNetworkAndStart() {
        guard phase == .waitingNetwork, let inputs else { return }
        let address = ReceiverConfiguration.localIPv4Address(inSameSubnet24As: LANSimulator.defaultZeehoAddress)
        if let address {
            if let detected = detectedSSID, !detected.isEmpty, detected != inputs.ssid {
                if !ssidMismatchLogged {
                    log("当前 Wi-Fi「\(detected)」不是绑定的极核热点「\(inputs.ssid)」，继续等待")
                    ssidMismatchLogged = true
                }
                candidateAddress = address
                stableTicks = 0
                return
            }
            ssidMismatchLogged = false
            if candidateAddress == address {
                stableTicks += 1
            } else {
                candidateAddress = address
                stableTicks = 1
                refreshDetectedSSIDIfNeeded(force: true)
            }
        } else {
            candidateAddress = nil
            stableTicks = 0
        }
        guard let address, stableTicks >= Self.requiredStableTicks else { return }
        let ssidConfirmed = (detectedSSID == inputs.ssid)
        if !ssidConfirmed && dashboardProbeConfirmedAddress != address {
            probeZeehoDashboardIfNeeded(localAddress: address)
            return
        }
        dashboardProbeFailLogged = false
        beginSession(localAddress: address, inputs: inputs)
    }

    /// 锁屏 / 未授予定位权限导致读不到 SSID 时，快速探测极核仪表特征端口（10930，1 秒超时，强制走 Wi-Fi），
    /// 防止家里同网段 192.168.0.1 路由器误触发后台 CarPlay。
    private func probeZeehoDashboardIfNeeded(localAddress: String) {
        guard !dashboardProbeInFlight else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastProbeFailedUptime >= Self.dashboardProbeRetryCooldownSeconds else { return }
        guard let port = NWEndpoint.Port(rawValue: ZeehoPorts.ios.announcement) else {
            dashboardProbeConfirmedAddress = localAddress
            guard let inputs else { return }
            beginSession(localAddress: localAddress, inputs: inputs)
            return
        }
        dashboardProbeInFlight = true
        let params = NWParameters.tcp
        params.requiredInterfaceType = .wifi
        let conn = NWConnection(host: NWEndpoint.Host(LANSimulator.defaultZeehoAddress), port: port, using: params)
        let queue = DispatchQueue(label: "local.zynpg.jh.background.probe10930", qos: .utility)
        final class Once {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        let finish: (Bool) -> Void = { [weak self] ok in
            guard once.claim() else { return }
            conn.cancel()
            DispatchQueue.main.async {
                guard let self else { return }
                self.dashboardProbeInFlight = false
                guard self.phase == .waitingNetwork, let inputs = self.inputs else { return }
                if ok {
                    self.dashboardProbeConfirmedAddress = localAddress
                    self.dashboardProbeFailLogged = false
                    self.log("锁屏未读到 SSID，已确认极核仪表 \(LANSimulator.defaultZeehoAddress):\(ZeehoPorts.ios.announcement) 可达，继续启动")
                    self.beginSession(localAddress: localAddress, inputs: inputs)
                } else {
                    self.lastProbeFailedUptime = ProcessInfo.processInfo.systemUptime
                    if !self.dashboardProbeFailLogged {
                        self.log("锁屏未读到 SSID，且 \(LANSimulator.defaultZeehoAddress):\(ZeehoPorts.ios.announcement) 暂不可达（可能非极核热点），继续等待")
                        self.dashboardProbeFailLogged = true
                    }
                }
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                finish(true)
            case .failed:
                finish(false)
            default:
                break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.dashboardProbeTimeoutSeconds) {
            finish(false)
        }
    }

    // MARK: - Session lifecycle

    private func beginSession(localAddress address: String, inputs: LaunchInputs) {
        stopNetworkTimer()
        do {
            var config = try makeConfiguration(address: address, inputs: inputs)
            try config.validate(requiresWiFiCredentials: true)
            self.configuration = config
            self.localAddress = address
            self.autoStopSeconds = {
                let raw = UserDefaults.standard.object(forKey: "wifiDisconnectAutoStopSeconds") as? Int
                    ?? ReceiverConfiguration.DisconnectAutoStop.defaultOption.rawValue
                return ReceiverConfiguration.DisconnectAutoStop(rawValue: raw)?.rawValue
                    ?? ReceiverConfiguration.DisconnectAutoStop.defaultOption.rawValue
            }()
            phase = .starting
            RunBreadcrumb.markSessionActive()
            if UIApplication.shared.applicationState == .active {
                setBackgroundIdleTimer(true)
                appliedBackgroundState = false
                appliedBackgroundHard = false
            } else {
                setBackgroundIdleTimer(false)
            }
            audioRouteManager.startMonitoring()
            wireCallbacks()
            receiver.setUltraDisplayMode(config.ultraDisplayMode)
            keepAlive.start()
            log("开始建立后台 CarPlay 会话：本机 \(address)，仪表 \(config.zeehoAddress ?? "-")，\(config.zeehoFPS) FPS")
            notifyStateChanged()

            let identity = inputs.identity
            receiver.onListening = { [weak self] port in
                guard let self, self.phase == .starting || self.phase == .running,
                      let identity = self.inputs?.identity, var live = self.configuration else { return }
                live.port = port
                self.sameDevice.start(configuration: live, identity: identity)
                self.log("RTSP 监听已就绪（端口 \(port)），开始 iAP2 / CarPlay 会话")
            }
            receiver.start(configuration: config, identity: identity)
            applyPreferredAppearance()
            if UIApplication.shared.applicationState != .active {
                // 后台/锁屏冷启动不会补发 willResignActive：主动按后台档位降载并标记 hard 锁屏阶段。
                handleAppBackground(hard: !UIApplication.shared.isProtectedDataAvailable)
            }
            startDisconnectWatchdog()
            startFirstFrameTimeout()
            if UIApplication.shared.applicationState != .active {
                VehicleBluetoothAutoStartManager.shared.postBackgroundWakeNotification(
                    title: "CarPlay 正在后台自动启动",
                    body: "\(triggerReason) · 已接入极核 Wi-Fi，无需解锁"
                )
            }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func wireCallbacks() {
        receiver.setTelemetryProvider { [obdManager = ZeehoOBDBleManager.shared] in
            obdManager.currentConnectionSummary()
        }
        receiver.setAudioRouteManager(audioRouteManager)
        receiver.onPresentSystemAudioPicker = { false }
        receiver.onUltraProbeUpdate = nil
        receiver.onUltraDisplayModeToggled = { [weak self] mode in
            UserDefaults.standard.set(mode.rawValue, forKey: "ultraDisplayMode")
            self?.configuration?.ultraDisplayMode = mode
            self?.notifyStateChanged()
        }
        receiver.onLog = { [weak self] message in self?.log(message) }
        receiver.onControlConnected = { [weak self] in
            guard let self, self.phase == .starting || self.phase == .running else { return }
            self.controlConnected = true
            if AppScreenHost.shared.isActive {
                AppScreenHost.shared.deactivate()
            }
            self.sameDevice.didConnectControl()
            self.log("CarPlay 控制连接已建立（后台引擎）")
            self.notifyStateChanged()
        }
        receiver.onVideoStarted = { [weak self] in
            guard let self, self.phase == .starting || self.phase == .running else { return }
            guard !self.videoStarted else { return }
            self.videoStarted = true
            self.cancelFirstFrameTimeout()
            if self.phase == .starting { self.phase = .running }
            self.endBackgroundTask()
            self.log("后台 CarPlay 视频流已启动（锁屏/后台继续运行）")
            self.notifyStateChanged()
        }
        receiver.onZeehoState = { [weak self] message in
            self?.log("仪表推流：\(message)")
        }
        receiver.onZeehoPhase = { [weak self] phase in
            guard let self, self.phase == .starting || self.phase == .running else { return }
            guard self.zeehoPhase != phase else { return }
            self.zeehoPhase = phase
            self.notifyStateChanged()
        }
        receiver.onFailure = { [weak self] in
            guard let self, self.phase == .starting || self.phase == .running else { return }
            self.fail("RTSP 监听端口异常")
        }

        sameDevice.onLog = { [weak self] message in self?.log(message) }
        sameDevice.onStep = { [weak self] step in
            self?.log("CarPlay 连接阶段：\(step)")
        }
        sameDevice.onStage = { _ in }
        sameDevice.diagnosticProvider = { [weak self] in
            self?.receiver.listenerSnapshot() ?? "后台引擎已释放"
        }
        sameDevice.onRefreshListener = { [weak self] completion in
            guard let self else { completion(nil); return }
            self.log("CarPlay 会话重建：确认 RTSP 控制监听")
            self.receiver.refreshListenerIfNeeded { port in completion(port) }
        }
        sameDevice.onSelfProbe = { [weak self] completion in
            guard let self else { completion(false); return }
            self.receiver.probeLoopback { ok in completion(ok) }
        }
        sameDevice.onFinished = { [weak self] message in
            guard let self, self.phase == .starting || self.phase == .running else { return }
            self.fail("CarPlay 连接未完成：\(message)")
        }
    }

    private func startDisconnectWatchdog() {
        disconnectTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            self?.evaluateDisconnectWatchdog()
        }
        disconnectTimer = timer
        timer.resume()
        wifiDisconnectedSince = nil
    }

    private func startFirstFrameTimeout() {
        startingTimeoutWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.startingTimeoutWorkItem = nil
            guard self.phase == .starting, !self.videoStarted else { return }
            self.fail("后台启动超时（\(Int(Self.maxStartingWaitSeconds)) 秒未收到首帧，已释放后台保活）")
        }
        startingTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.maxStartingWaitSeconds, execute: work)
    }

    private func cancelFirstFrameTimeout() {
        startingTimeoutWorkItem?.cancel()
        startingTimeoutWorkItem = nil
    }

    private func stopDisconnectWatchdog() {
        disconnectTimer?.cancel()
        disconnectTimer = nil
        wifiDisconnectedSince = nil
    }

    private func evaluateDisconnectWatchdog() {
        guard phase == .starting || phase == .running else { return }
        let lostWiFi = ReceiverConfiguration.localIPv4Address(inSameSubnet24As: LANSimulator.defaultZeehoAddress) == nil
        let lostZeeho = zeehoPhase == .retrying
        if lostWiFi || lostZeeho {
            let now = ProcessInfo.processInfo.systemUptime
            if wifiDisconnectedSince == nil {
                wifiDisconnectedSince = now
                log("\(lostWiFi ? "Wi-Fi 已离开极核网段" : "极核仪表连接中断")，\(autoStopSeconds > 0 ? "\(autoStopSeconds) 秒后自动关闭" : "已关闭断网自动停止")")
            }
            if autoStopSeconds > 0, let since = wifiDisconnectedSince, now - since >= Double(autoStopSeconds) {
                stop(reason: "断网自动关闭", markSessionClean: true)
            }
        } else if wifiDisconnectedSince != nil {
            wifiDisconnectedSince = nil
            log("极核 Wi-Fi 与仪表连接已恢复，取消自动关闭")
        }
    }

    private func cleanupSession(markSessionClean: Bool, keepFailure _: Bool) {
        stopNetworkTimer()
        networkAttempt = 0
        stopDisconnectWatchdog()
        cancelFirstFrameTimeout()
        endBackgroundTask()
        keepAlive.stop()
        audioRouteManager.stopMonitoring()
        receiver.onListening = nil
        sameDevice.stop(markClean: markSessionClean)
        receiver.stop()
        RunBreadcrumb.markSessionFinished()
        setBackgroundIdleTimer(false)
        configuration = nil
        inputs = nil
        localAddress = nil
        videoStarted = false
        controlConnected = false
        zeehoPhase = .idle
        wifiDisconnectedSince = nil
        dashboardProbeConfirmedAddress = nil
        dashboardProbeFailLogged = false
        appliedBackgroundState = nil
        appliedBackgroundHard = false
    }

    private func fail(_ message: String) {
        switch phase {
        case .loadingIdentity, .waitingNetwork, .starting, .running:
            break
        default:
            return
        }
        log("后台 CarPlay 启动失败：\(message)")
        let wasActive = phase.isActive
        cleanupSession(markSessionClean: false, keepFailure: true)
        phase = .failed(message)
        notifyStateChanged()
        if !suppressFailureNotification, wasActive || UIApplication.shared.applicationState != .active {
            VehicleBluetoothAutoStartManager.shared.postBackgroundWakeNotification(
                title: "CarPlay 后台自动启动失败",
                body: message
            )
        }
    }

    /// 1.0.25：锁屏/后台因断网自动关闭后，如果自动唤醒仍开启，不立刻释放一切：
    /// 保留 5 分钟极核 Wi-Fi 回连监听（静音保活 + NWPathMonitor + 10930 探测），
    /// 手机锁着重新连上热点时直接续投，不需要解锁 App；最终超时不发失败通知打扰。
    private func schedulePostDisconnectReconnectIfNeeded(reason: String) {
        guard reason == "断网自动关闭",
              UIApplication.shared.applicationState != .active,
              !otaExclusiveSilenceActive,
              !LANSimulator.isActive,
              VehicleBluetoothAutoStartManager.shared.snapshot.enabled else { return }
        reconnectWaitWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reconnectWaitWorkItem = nil
            guard self.phase == .idle,
                  UIApplication.shared.applicationState != .active,
                  !self.otaExclusiveSilenceActive,
                  !LANSimulator.isActive,
                  VehicleBluetoothAutoStartManager.shared.snapshot.enabled else { return }
            let totalSeconds = Int(Self.networkAttemptSeconds) * Self.maxNetworkAttempts
            self.log("断网自动关闭后保持极核 Wi-Fi 回连监听（锁屏/后台，累计最长 \(totalSeconds) 秒）")
            self.start(reason: "断网后等待极核 Wi-Fi 回连", suppressFailureNotification: true)
        }
        reconnectWaitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func resetStateForNewAttempt() {
        stopNetworkTimer()
        networkAttempt = 0
        stopDisconnectWatchdog()
        cancelFirstFrameTimeout()
        inputs = nil
        configuration = nil
        videoStarted = false
        controlConnected = false
        localAddress = nil
        candidateAddress = nil
        stableTicks = 0
        wifiDisconnectedSince = nil
        detectedSSID = nil
        ssidMismatchLogged = false
        lastSSIDRefreshUptime = 0
        dashboardProbeInFlight = false
        dashboardProbeConfirmedAddress = nil
        lastProbeFailedUptime = 0
        dashboardProbeFailLogged = false
        appliedBackgroundState = nil
        appliedBackgroundHard = false
        zeehoPhase = .idle
        recentLogs.removeAll()
    }

    // MARK: - Background task / logging / state

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ZYNPG_JH.BackgroundCarPlay") { [weak self] in
            guard let self else { return }
            self.endBackgroundTask()
            if self.phase == .loadingIdentity || self.phase == .waitingNetwork, !self.keepAlive.isRunning {
                self.fail("后台启动超时（系统回收后台执行时间）")
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        let task = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    private func notifyStateChanged() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .carPlayBackgroundEngineDidChange, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .carPlayBackgroundEngineDidChange, object: nil)
            }
        }
    }

    private func log(_ message: String) {
        let deliver: () -> Void = { [weak self] in
            guard let self else { return }
            self.recentLogs.append(message)
            if self.recentLogs.count > 200 { self.recentLogs.removeFirst(self.recentLogs.count - 200) }
            AppDebugLog.shared.logAuto(message)
            NSLog("[ZYNPG_JH][BG] %@", message)
            self.logObserver?(message)
        }
        if Thread.isMainThread {
            deliver()
        } else {
            DispatchQueue.main.async(execute: deliver)
        }
    }
}