import CryptoKit
import Foundation
import Network

/// 极核 AE5I 仪表 Wi-Fi OTA（Sunplus Gemini 平台）。
///
/// 协议从官方 Android 端 `MeterOtaActivity` + `fj2` 及 `AE5I-OTA-Tool` 还原，逐字节对齐：
///
/// ```
/// 请求/响应同构：u16 0x0000 | u32 cmd | u32 length | payload   （大端，共 10 字节头）
/// 0x10000001  查询版本        空 payload     → 期望 UTF-8 版本串，超时 5 s
/// 0x10000002  进度/日志通知   仪表 → 手机    全程异步接收并忽略，不阻断传输
/// 0x10000003  开始升级        JSON payload   → {"md5":"…","name":"…","size":字节数,"type":"gemini"}
/// 0x10000004  开始确认        空 payload     → 最多等 5 s（部分表状态不回 ACK，超时后仍继续推分片）
/// 0x10000005  数据块          4096 字节/块   → 基于 NWConnection 异步流控发送
/// 0x10000007  传输结束        空 payload
/// 0x10000006  结果            文本或二进制   → 超时 60 s
/// ```
///
/// 2.x 升级为 Apple `Network.framework`（`NWConnection`）异步长连接实现：
/// 1. 原生适配 iOS 本地网络权限与无互联网 Wi-Fi 热点（`ZEEHO-xxxx`）路由，消除 BSD Socket `SIGPIPE` 与 `IP_BOUND_IF` 绑错网卡问题；
/// 2. 全程异步 `receiveLoop()` 处理 TCP 粘包/拆包与错位重对齐，传输分片期间也能持续消费仪表回传帧；
/// 3. `push` 在同一条 TCP 长连接内完成「可选查版本 → 开始 → 分片 → 排空 → 结束 → 校验」，避免两次建连撞上仪表端口未释放；
/// 4. 保留 `commit` 开关语义：为 `false` 时传完分片即断开，不发 `0x10000007`，仪表不会进入升级。
public enum MeterOTACommand: UInt32 {
    case version = 0x1000_0001
    case progressNotice = 0x1000_0002
    case begin = 0x1000_0003
    case beginAck = 0x1000_0004
    case chunk = 0x1000_0005
    case result = 0x1000_0006
    case finish = 0x1000_0007
}

public enum MeterOTAError: Error, LocalizedError, Equatable {
    case invalidPackage(String)
    case socket(String)
    case connectFailed(String)
    case noResponse(String)
    case headerMismatch
    case lengthInvalid(Int)
    case outOfOrder(String)
    case timeout(String)
    case cancelled
    case device(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidPackage(reason): return reason
        case let .socket(reason): return "连接错误：\(reason)"
        case let .connectFailed(reason): return "连接仪表失败：\(reason)"
        case let .noResponse(detail): return "仪表没有响应：\(detail)"
        case .headerMismatch: return "仪表响应消息头错误"
        case let .lengthInvalid(len): return "仪表响应长度无效（\(len)）"
        case let .outOfOrder(cmd): return "仪表响应顺序异常，已停止推送（cmd=\(cmd)）"
        case let .timeout(step): return "等待仪表响应超时：\(step)"
        case .cancelled: return "已取消"
        case let .device(text): return "仪表返回：\(text)"
        }
    }
}

public struct MeterOTAPackage {
    public let url: URL
    public let name: String
    public let byteSize: Int
    public let md5Hex: String

    /// 读文件算 MD5，顺便做官方那两道尺寸校验（1 B ~ 512 MiB）。
    public static func make(from url: URL) throws -> MeterOTAPackage {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        let size = values.fileSize ?? 0
        guard values.isRegularFile != false else { throw MeterOTAError.invalidPackage("请选择 .bin 固件文件，不是文件夹") }
        guard size > 0 else { throw MeterOTAError.invalidPackage("固件文件为空") }
        guard size <= 512 * 1024 * 1024 else { throw MeterOTAError.invalidPackage("固件超过 512 MiB 限制") }

        var hasher = Insecure.MD5()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while true {
            let block = try handle.read(upToCount: 65536) ?? Data()
            if block.isEmpty { break }
            hasher.update(data: block)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return MeterOTAPackage(url: url, name: url.lastPathComponent, byteSize: size, md5Hex: digest)
    }
}

private struct MeterOTAStartPayload: Encodable {
    let md5: String
    let name: String
    let size: Int
    let type: String
}

/// 基于 `NWConnection` 的异步帧通道：支持粘包拆包、错位重对齐与单次长连接全流程。
final class MeterOTANWChannel {
    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "local.zynpj.meter-ota.nw")
    private var connection: NWConnection?
    private var recvBuffer: [UInt8] = []
    private(set) var isClosed = false

    private let stateLock = NSLock()
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var pendingExpected: MeterOTACommand?
    private var pendingContinuation: CheckedContinuation<Data, Error>?
    private var pendingTimeoutWork: DispatchWorkItem?

    private let inboundLock = NSLock()
    private var inboundFrameCount = 0
    private var lastInboundAt = Date()
    private var suppressUnexpectedFrames = false

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    deinit {
        close()
    }

    func open(timeout: TimeInterval = 10) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw MeterOTAError.connectFailed("端口无效 \(port)")
        }
        let params = NWParameters.tcp
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        queue.sync {
            self.connection = conn
            self.isClosed = false
            self.recvBuffer.removeAll(keepingCapacity: false)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let connectTimeout = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.resumeReady(with: .failure(MeterOTAError.noResponse(
                    "连接 \(self.host):\(self.port) 在 \(Int(timeout)) 秒内没有回应，请确认已连上仪表热点 ZEEHO-xxxx 并允许本地网络权限"
                )))
                self.close()
            }

            self.stateLock.lock()
            self.readyContinuation = continuation
            self.stateLock.unlock()

            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    connectTimeout.cancel()
                    self.inboundLock.lock()
                    self.lastInboundAt = Date()
                    self.inboundLock.unlock()
                    self.resumeReady(with: .success(()))
                    self.receiveLoop()
                case let .failed(error):
                    connectTimeout.cancel()
                    let err = MeterOTAError.connectFailed(error.localizedDescription)
                    self.resumeReady(with: .failure(err))
                    self.failPending(err)
                case .cancelled:
                    connectTimeout.cancel()
                    self.resumeReady(with: .failure(MeterOTAError.cancelled))
                    self.failPending(MeterOTAError.cancelled)
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + timeout, execute: connectTimeout)
        }
    }

    func close() {
        stateLock.lock()
        let already = isClosed
        isClosed = true
        stateLock.unlock()
        if !already {
            resumeReady(with: .failure(MeterOTAError.cancelled))
            failPending(MeterOTAError.cancelled)
        }
        queue.async {
            self.connection?.stateUpdateHandler = nil
            self.connection?.cancel()
            self.connection = nil
        }
    }

    func setSuppressUnexpectedFrames(_ value: Bool) {
        inboundLock.lock()
        suppressUnexpectedFrames = value
        inboundLock.unlock()
    }

    func inboundCount() -> Int {
        inboundLock.lock()
        defer { inboundLock.unlock() }
        return inboundFrameCount
    }

    func lastInboundDate() -> Date {
        inboundLock.lock()
        defer { inboundLock.unlock() }
        return lastInboundAt
    }

    func send(_ command: MeterOTACommand, payload: Data, stallTimeout: TimeInterval = 45) async throws {
        let frame = Self.encodeFrame(command, payload: payload)
        try await sendRaw(frame, stallTimeout: stallTimeout)
    }

    func request(_ command: MeterOTACommand,
                 payload: Data,
                 expecting: MeterOTACommand,
                 timeout: TimeInterval) async throws -> Data {
        let frame = Self.encodeFrame(command, payload: payload)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            queue.async {
                if self.isClosed || self.connection == nil {
                    continuation.resume(throwing: MeterOTAError.cancelled)
                    return
                }
                self.stateLock.lock()
                self.pendingExpected = expecting
                self.pendingContinuation = continuation
                self.stateLock.unlock()

                let timeoutWork = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let step = expecting == .result ? "仪表校验结果" : "仪表响应"
                    self.failPending(MeterOTAError.timeout(step))
                }
                self.stateLock.lock()
                self.pendingTimeoutWork?.cancel()
                self.pendingTimeoutWork = timeoutWork
                self.stateLock.unlock()
                self.queue.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)

                self.connection?.send(content: frame, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.failPending(MeterOTAError.socket(error.localizedDescription))
                    }
                })
            }
        }
    }

    // MARK: - 内部收发

    private func sendRaw(_ data: Data, stallTimeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard !self.isClosed, let conn = self.connection else {
                    continuation.resume(throwing: MeterOTAError.cancelled)
                    return
                }
                let lock = NSLock()
                var finished = false
                var stallWork: DispatchWorkItem?
                let finish: (Error?) -> Void = { error in
                    lock.lock()
                    defer { lock.unlock() }
                    guard !finished else { return }
                    finished = true
                    stallWork?.cancel()
                    stallWork = nil
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }

                let work = DispatchWorkItem {
                    finish(MeterOTAError.timeout("发送数据块超时（\(Int(stallTimeout)) 秒无进展）"))
                }
                stallWork = work
                self.queue.asyncAfter(deadline: .now() + stallTimeout, execute: work)

                conn.send(content: data, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                    if let error {
                        finish(MeterOTAError.socket(error.localizedDescription))
                    } else {
                        finish(nil)
                    }
                })
            }
        }
    }

    private func receiveLoop() {
        guard !isClosed, let conn = connection else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.recvBuffer.append(contentsOf: data)
                self.processBuffer()
            }
            if let error {
                self.failPending(MeterOTAError.socket(error.localizedDescription))
                return
            }
            if isComplete {
                self.failPending(MeterOTAError.connectFailed("仪表断开了连接"))
                return
            }
            self.receiveLoop()
        }
    }

    private func processBuffer() {
        while recvBuffer.count >= 10 {
            // 魔数 0x00 0x00 对齐：若头部错位则丢弃 1 字节继续向后对齐
            if recvBuffer[0] != 0 || recvBuffer[1] != 0 {
                recvBuffer.removeFirst()
                continue
            }
            let cmdRaw = Self.uint32(recvBuffer, at: 2)
            let length = Int(Self.uint32(recvBuffer, at: 6))
            guard length >= 0, length <= 65536 else {
                failPending(MeterOTAError.lengthInvalid(length))
                recvBuffer.removeFirst()
                continue
            }
            let total = 10 + length
            guard recvBuffer.count >= total else { break }

            let body = length == 0 ? Data() : Data(recvBuffer[10..<total])
            recvBuffer.removeFirst(total)
            handleInboundFrame(cmdRaw: cmdRaw, body: body)
        }
    }

    private func handleInboundFrame(cmdRaw: UInt32, body: Data) {
        inboundLock.lock()
        inboundFrameCount += 1
        lastInboundAt = Date()
        let suppress = suppressUnexpectedFrames
        inboundLock.unlock()

        if let cmd = MeterOTACommand(rawValue: cmdRaw) {
            if cmd == .progressNotice {
                return
            }
            stateLock.lock()
            let expected = pendingExpected
            stateLock.unlock()
            if expected == cmd {
                resumePending(with: .success(body))
                return
            }
            // 分片发送期间或刚切到下一阶段时，仪表可能晚到 beginAck / version，不视为致命错序
            if suppress || cmd == .beginAck {
                return
            }
        }
        if !suppress {
            failPending(MeterOTAError.outOfOrder("0x" + String(cmdRaw, radix: 16)))
        }
    }

    private func resumeReady(with result: Result<Void, Error>) {
        stateLock.lock()
        let cont = readyContinuation
        readyContinuation = nil
        stateLock.unlock()
        cont?.resume(with: result)
    }

    private func resumePending(with result: Result<Data, Error>) {
        stateLock.lock()
        let cont = pendingContinuation
        let work = pendingTimeoutWork
        pendingContinuation = nil
        pendingExpected = nil
        pendingTimeoutWork = nil
        stateLock.unlock()
        work?.cancel()
        cont?.resume(with: result)
    }

    private func failPending(_ error: Error) {
        resumePending(with: .failure(error))
    }

    private static func encodeFrame(_ command: MeterOTACommand, payload: Data) -> Data {
        var frame = Data(capacity: 10 + payload.count)
        frame.append(0x00)
        frame.append(0x00)
        var cmd = command.rawValue.bigEndian
        withUnsafeBytes(of: &cmd) { frame.append(contentsOf: $0) }
        var len = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &len) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    private static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
}

/// 面向 UI 的门面：所有网络 I/O 跑在 Swift Task + `NWConnection` 上，回调回主线程。
public final class MeterOTAClient {
    public static let shared = MeterOTAClient()

    public let host = "192.168.0.1"
    public let port: UInt16 = 10086
    public private(set) var deviceVersion: String?

    private let lock = NSLock()
    private var channel: MeterOTANWChannel?
    private var cancelled = false

    /// 只查版本，不动固件（官方 0x10000001）。
    public func queryVersion(completion: @escaping (Result<String, MeterOTAError>) -> Void) {
        Task {
            let ch = self.prepareChannel()
            defer { self.cleanupChannel(ch) }
            do {
                try await ch.open(timeout: 10)
                let data = try await ch.request(.version, payload: Data(), expecting: .version, timeout: 5)
                let version = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !version.isEmpty else { throw MeterOTAError.device("仪表未返回版本，已停止推送") }
                self.deviceVersion = version
                await MainActor.run { completion(.success(version)) }
            } catch let error as MeterOTAError {
                await MainActor.run { completion(.failure(error)) }
            } catch {
                await MainActor.run { completion(.failure(.socket(error.localizedDescription))) }
            }
        }
    }

    /// 完整单连接推送：连接 →（可选查版本，失败不阻断）→ begin → beginAck → 4096 字节分片 →（排空）→ finish → result。
    /// commit = false 时只把整包送进仪表并核对 size/MD5，不发送 0x10000007 提交帧 ——
    /// 官方实现里提交帧就是触发点，不发它仪表不会进入升级（协议里没有第二个「开始刷写」命令）。
    public func push(package: MeterOTAPackage,
                     commit: Bool = true,
                     progress: @escaping (Double) -> Void,
                     completion: @escaping (Result<String, MeterOTAError>) -> Void) {
        Task {
            let ch = self.prepareChannel()
            defer { self.cleanupChannel(ch) }
            do {
                guard package.byteSize > 0, package.byteSize <= 512 * 1024 * 1024 else {
                    throw MeterOTAError.invalidPackage("固件大小无效")
                }

                try await ch.open(timeout: 10)
                if self.isCancelled() { throw MeterOTAError.cancelled }

                // 同一条长连接上顺便查一次版本（失败不阻断升级，与 AE5I-OTA-Tool 一致）
                if let verData = try? await ch.request(.version, payload: Data(), expecting: .version, timeout: 5) {
                    let version = String(decoding: verData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !version.isEmpty { self.deviceVersion = version }
                }
                if self.isCancelled() { throw MeterOTAError.cancelled }

                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let meta = MeterOTAStartPayload(
                    md5: package.md5Hex,
                    name: package.name,
                    size: package.byteSize,
                    type: "gemini"
                )
                let metaData = try encoder.encode(meta)

                // 给 5 秒等待 beginAck；部分仪表状态不回 0x10000004，超时后仍继续推正文
                do {
                    _ = try await ch.request(.begin, payload: metaData, expecting: .beginAck, timeout: 5)
                } catch MeterOTAError.timeout {
                    // 不阻断，晚到的 ACK 会在 receiveLoop 里被吞掉
                }
                if self.isCancelled() { throw MeterOTAError.cancelled }

                // 分片传输阶段允许仪表异步回传 ACK/日志帧，不因意外帧中止
                ch.setSuppressUnexpectedFrames(true)
                let handle = try FileHandle(forReadingFrom: package.url)
                defer { try? handle.close() }
                var sent = 0
                var lastPercent = -1
                while true {
                    if self.isCancelled() { throw MeterOTAError.cancelled }
                    let block = try handle.read(upToCount: 4096) ?? Data()
                    if block.isEmpty { break }
                    try await ch.send(.chunk, payload: block, stallTimeout: 45)
                    sent += block.count
                    let percent = Int(Double(sent) * 100.0 / Double(package.byteSize))
                    if percent != lastPercent {
                        lastPercent = percent
                        await MainActor.run { progress(Double(percent) / 100.0) }
                    }
                }
                guard sent == package.byteSize else { throw MeterOTAError.invalidPackage("固件大小发生变化") }

                // 只校验模式：到这儿就断开，不提交。仪表等不到 0x10000007 会自己放弃这次升级。
                guard commit else {
                    await MainActor.run {
                        completion(.success("未提交：已发送 \(sent) 字节并核对 size/MD5，未发 0x10000007，仪表不会升级"))
                    }
                    return
                }

                // 若传输期间收到过仪表回包，等待其写闪存排空再发 0x10000007
                if ch.inboundCount() > 0 {
                    let drainStart = Date()
                    while true {
                        if self.isCancelled() { throw MeterOTAError.cancelled }
                        let elapsed = Date().timeIntervalSince(drainStart)
                        let quiet = Date().timeIntervalSince(ch.lastInboundDate())
                        if quiet >= 6, elapsed >= 6 { break }
                        if elapsed > 90 { break }
                        try await Task.sleep(nanoseconds: 200_000_000)
                    }
                }

                ch.setSuppressUnexpectedFrames(false)
                let result = try await ch.request(.finish, payload: Data(), expecting: .result, timeout: 60)
                let text = Self.describe(result)
                await MainActor.run { completion(.success(text)) }
            } catch let error as MeterOTAError {
                await MainActor.run { completion(.failure(error)) }
            } catch {
                await MainActor.run { completion(.failure(.socket(error.localizedDescription))) }
            }
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let ch = channel
        channel = nil
        lock.unlock()
        ch?.close()
    }

    public func resetCancelFlag() {
        lock.lock()
        cancelled = false
        lock.unlock()
    }

    // MARK: - 私有

    private func prepareChannel() -> MeterOTANWChannel {
        lock.lock()
        cancelled = false
        let old = channel
        let ch = MeterOTANWChannel(host: host, port: port)
        channel = ch
        lock.unlock()
        old?.close()
        return ch
    }

    private func cleanupChannel(_ ch: MeterOTANWChannel) {
        ch.close()
        lock.lock()
        if channel === ch { channel = nil }
        lock.unlock()
    }

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// 结果帧是"人看的字符串"也可能是二进制：可打印就出文本（≤2048），否则给 HEX（≤256 字节）。
    static func describe(_ data: Data) -> String {
        guard !data.isEmpty else { return "（空响应）" }
        let printable = data.allSatisfy { byte in
            byte == 0x09 || byte == 0x0A || byte == 0x0D || (0x20...0x7E).contains(byte) || byte >= 0x80
        }
        if printable, let text = String(data: data, encoding: .utf8) {
            return String(text.prefix(2048))
        }
        let hex = data.prefix(256).map { String(format: "%02x", $0) }.joined()
        return "HEX: " + hex
    }
}