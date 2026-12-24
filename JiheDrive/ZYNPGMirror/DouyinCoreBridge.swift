import Foundation

/// 进程内运行抖音解析服务的 Go 核心（`Frameworks/DouyinCore.a`）。
///
/// 对标 `HongguoCoreBridge.swift`：
/// - 符号通过 `dlsym` 动态解析，未链接静态库时 App 仍可正常编译启动，
///   状态返回 `.unavailable`（核心未安装），并可自动回退到外部 REST 地址。
/// - 约定 Go 侧导出两个 C 函数：
///   - `int32_t DouyinCoreStart(int32_t preferredPort, const char *dataDir);`
///     返回实际监听的本机端口号（>0 表示成功，<=0 表示失败）。
///   - `void DouyinCoreStop(void);`
///     停止本机 HTTP listener 并清理资源。
/// - 启动后执行本机 TCP 探测，若端口不可连则先 Stop 再重开一次；
///   运行期每 15 秒由看门狗复查，失联自动重启。
final class DouyinCoreBridge {
    static let shared = DouyinCoreBridge()

    enum State: Equatable {
        case unavailable
        case stopped
        case starting
        case running(Int)
        case failed(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var title: String {
            switch self {
            case .unavailable: return "核心未安装"
            case .stopped: return "核心未启动"
            case .starting: return "核心启动中"
            case .running(let port): return "核心运行中 · \(port)"
            case .failed(let message): return message
            }
        }

        var detail: String {
            switch self {
            case .unavailable: return "抖音核心未安装：Frameworks/DouyinCore.a 未链接"
            case .stopped: return "抖音核心未启动"
            case .starting: return "抖音核心正在启动…"
            case .running(let port): return "抖音核心运行中 · 端口 \(port)"
            case .failed(let message): return "抖音核心启动失败：\(message)"
            }
        }
    }

    private typealias StartFunction = @convention(c) (Int32, UnsafePointer<CChar>?) -> Int32
    private typealias StopFunction = @convention(c) () -> Void

    private let startFunction: StartFunction?
    private let stopFunction: StopFunction?

    private let lock = NSLock()
    private let timerLock = NSLock()
    private var stateStorage: State = .stopped
    private var portStorage = 0
    private var starting = false
    private var waiters: [(State) -> Void] = []
    private var watchdog: DispatchSourceTimer?

    var onLog: ((String) -> Void)?

    private init() {
        let handle = dlopen(nil, RTLD_NOW)
        startFunction = Self.resolve(handle, "DouyinCoreStart")
        stopFunction = Self.resolve(handle, "DouyinCoreStop")
        if startFunction == nil || stopFunction == nil {
            stateStorage = .unavailable
        }
    }

    var state: State {
        lock.lock(); defer { lock.unlock() }
        return stateStorage
    }

    /// 静态库是否已链接进主二进制。为 false 说明 `-force_load` 缺失或尚未放置 `DouyinCore.a`。
    var symbolsResolved: Bool { startFunction != nil && stopFunction != nil }

    var port: Int {
        lock.lock(); defer { lock.unlock() }
        return portStorage
    }

    var baseURL: URL? {
        let current = port
        guard current > 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(current)")
    }

    /// 启动核心，回调固定回到主线程。
    func start(completion: ((State) -> Void)? = nil) {
        lock.lock()
        if stateStorage.isRunning {
            let current = stateStorage
            lock.unlock()
            DispatchQueue.main.async { completion?(current) }
            return
        }
        if starting {
            if let completion { waiters.append(completion) }
            lock.unlock()
            return
        }
        guard let startFunction else {
            stateStorage = .unavailable
            lock.unlock()
            DispatchQueue.main.async { completion?(.unavailable) }
            return
        }
        starting = true
        stateStorage = .starting
        lock.unlock()

        Self.raiseFileDescriptorLimit()
        let directory = Self.dataDirectory()
        let savedPort = UserDefaults.standard.object(forKey: "douyinCorePort") as? Int ?? 0

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var bound = directory.withCString { startFunction(Int32(savedPort), $0) }
            var reachable = bound > 0 && Self.portIsOpen(Int(bound))
            if bound > 0 && !reachable {
                self?.log("抖音核心：端口 \(bound) TCP 探测不通，Stop 后重开一次")
                self?.stopFunction?()
                bound = directory.withCString { startFunction(0, $0) }
                reachable = bound > 0 && Self.portIsOpen(Int(bound))
            }
            guard let self else { return }
            self.lock.lock()
            self.starting = false
            if bound > 0 && reachable {
                self.portStorage = Int(bound)
                self.stateStorage = .running(Int(bound))
                UserDefaults.standard.set(Int(bound), forKey: "douyinCorePort")
            } else if bound > 0 {
                self.portStorage = 0
                self.stateStorage = .failed("核心已绑定端口 \(bound)，但本机 TCP 连不上")
            } else {
                self.portStorage = 0
                self.stateStorage = .failed("核心启动失败（返回码 \(bound)）")
            }
            let result = self.stateStorage
            let pending = self.waiters
            self.waiters = []
            self.lock.unlock()

            self.log("抖音核心：启动结果 \(result.detail)")
            if result.isRunning {
                self.startWatchdog(port: self.port)
            } else {
                self.stopWatchdog()
            }
            DispatchQueue.main.async {
                completion?(result)
                pending.forEach { $0(result) }
            }
        }
    }

    /// 停掉核心并把状态归零。
    func stop() {
        let function = stopFunction
        function?()
        lock.lock()
        portStorage = 0
        if symbolsResolved {
            stateStorage = .stopped
        } else {
            stateStorage = .unavailable
        }
        lock.unlock()
        stopWatchdog()
    }

    /// 异步重启：Stop → Start → 等结果。
    func restart() async -> State {
        stop()
        return await withCheckedContinuation { (continuation: CheckedContinuation<State, Never>) in
            start { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// 请求失败后的自愈入口：仅在静态库已安装时尝试自动恢复。
    func recoverIfNeeded() async -> Bool {
        guard symbolsResolved else { return false }
        let current = port
        if current > 0 && Self.portIsOpen(current) { return true }
        log("抖音核心：端口 \(current) 已失联，自动重启后重试请求")
        let result = await restart()
        return result.isRunning
    }

    func probeNow() -> Bool {
        let current = port
        return current > 0 && Self.portIsOpen(current)
    }

    // MARK: - 看门狗

    private func startWatchdog(port: Int) {
        stopWatchdog()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard case .running(let current) = self.state else { return }
            if !Self.portIsOpen(current) {
                self.log("抖音核心：端口 \(current) 看门狗探测失败，自动重启")
                Task { _ = await self.restart() }
            }
        }
        timerLock.lock()
        watchdog = timer
        timerLock.unlock()
        timer.resume()
    }

    private func stopWatchdog() {
        timerLock.lock()
        let timer = watchdog
        watchdog = nil
        timerLock.unlock()
        timer?.cancel()
    }

    private func log(_ message: String) {
        onLog?(message)
    }

    // MARK: - 探测与工具

    private static func portIsOpen(_ port: Int) -> Bool {
        guard port > 0, port < 65_536 else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private static func raiseFileDescriptorLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        let target = min(limit.rlim_max, 1024)
        guard limit.rlim_cur < target else { return }
        limit.rlim_cur = target
        _ = setrlimit(RLIMIT_NOFILE, &limit)
    }

    private static func resolve<T>(_ handle: UnsafeMutableRawPointer?, _ name: String) -> T? {
        guard let handle, let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    private static func dataDirectory() -> String {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        let directory = base.appendingPathComponent("douyin-core", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.path
    }
}
