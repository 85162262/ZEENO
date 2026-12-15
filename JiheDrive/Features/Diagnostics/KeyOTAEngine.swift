import Combine
import CryptoKit
import Foundation
import Network

// MARK: - AE5I 仪表 WiFi OTA 协议
//
// 移植自 https://github.com/yin-john/AE5I-OTA-Tool
// 协议逆向自仪表 libapis.so.1.0.0（凌阳 Sunplus Gemini 平台）。
//
// 10 字节消息头：00 00 | cmd(大端32) | length(大端32)
// 流程：VERSION → OTA_START(JSON size/md5/name/type) → OTA_PREPARE
//       → OTA_PROGRESS × N(4KB) → OTA_END → OTA_VERIFY → 仪表重启刷写

enum OTAWire {
    /// 常规 ZEEHO- 热点：仪表 192.168.0.1（AE5I-OTA-Tool 同一套）
    static let defaultHost = "192.168.0.1"
    /// 仪表进入 Key OTA / P2P 组网后自建的 KeyOTA- 热点：仪表 192.168.49.1
    /// （取自 ZEEWHO 0.0.16 的 Dart 快照：`KeyOTA-` + `192.168.49.1`）
    static let keyOTAHost = "192.168.49.1"
    static let defaultPort: UInt16 = 10086
    static let headerSize = 10
    static let chunkSize = 4096
    static let ssidPrefix = "ZEEHO-"
    static let keyOTASSIDPrefix = "KeyOTA-"
    static let wifiPasswords = ["00A0400022", "12345678"]

    enum Cmd: UInt32 {
        case version = 0x10000001
        case log = 0x10000002
        case otaStart = 0x10000003
        case otaPrepare = 0x10000004
        case otaProgress = 0x10000005
        case otaVerify = 0x10000006
        case otaEnd = 0x10000007
        // 官方协议表里没有“取消 OTA”命令。0x10000043 实为 INFO（与 0x10000044 SLICE /
        // 0x10000045 COMPLETE / 0x10000046 VERIFY 同族，属 10950 端口的信息通道），
        // 发到 :10086 会被真表当成 INFO。取消只做 TCP 断开，不发送任何帧。

        var name: String {
            switch self {
            case .version: return "VERSION"
            case .log: return "LOG"
            case .otaStart: return "OTA_START"
            case .otaPrepare: return "OTA_PREPARE"
            case .otaProgress: return "OTA_PROGRESS"
            case .otaVerify: return "OTA_VERIFY"
            case .otaEnd: return "OTA_END"
            }
        }
    }

    static func packet(_ cmd: Cmd, payload: Data = Data()) -> Data {
        var out = Data(capacity: headerSize + payload.count)
        out.append(0x00)
        out.append(0x00)
        var command = cmd.rawValue.bigEndian
        withUnsafeBytes(of: &command) { out.append(contentsOf: $0) }
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }

    /// 从 10 字节头解析 cmd 与 payload 长度（手写取字节，避免对齐问题）。
    static func parseHeader(_ head: [UInt8]) -> (cmd: Cmd, length: Int)? {
        guard head.count >= headerSize else { return nil }
        let raw = UInt32(head[2]) << 24 | UInt32(head[3]) << 16 | UInt32(head[4]) << 8 | UInt32(head[5])
        guard let cmd = Cmd(rawValue: raw) else { return nil }
        let length = Int(UInt32(head[6]) << 24 | UInt32(head[7]) << 16 | UInt32(head[8]) << 8 | UInt32(head[9]))
        return (cmd, length)
    }
}

struct OTAStartInfo: Encodable {
    let size: UInt64
    let md5: String
    let name: String
    let type: String
}

enum OTAError: LocalizedError, Equatable {
    case notConnected
    case timeout
    case emptyFile
    case cancelled
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "还没有连上仪表 :10086"
        case .timeout: return "等待仪表响应超时"
        case .emptyFile: return "固件包是空的"
        case .cancelled: return "已取消"
        case .rejected(let text): return text
        }
    }
}

// MARK: - 推送引擎

final class KeyOTAEngine: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case connected
        case queryingVersion
        case starting
        case transferring
        /// 分片发完，等仪表把 ACK 排空（ZEEWHO 同款：排空最多等 25 秒）
        case draining
        case ending
        case verifying
        case success
        /// 只推包不刷写：分片传完后没有发 OTA_END
        case staged
        case failed(String)
        case cancelled

        var text: String {
            switch self {
            case .idle: return "待命"
            case .connecting: return "正在连接仪表…"
            case .connected: return "已连接"
            case .queryingVersion: return "查询仪表版本…"
            case .starting: return "发送 OTA_START…"
            case .transferring: return "传输固件…"
            case .draining: return "等待仪表排空…"
            case .ending: return "发送 OTA_END…"
            case .verifying: return "仪表校验中…"
            case .success: return "推送成功"
            case .staged: return "已推送 · 未触发刷写"
            case .failed(let message): return "失败：\(message)"
            case .cancelled: return "已取消"
            }
        }

        var isBusy: Bool {
            switch self {
            case .connecting, .connected, .queryingVersion, .starting,
                 .transferring, .draining, .ending, .verifying:
                return true
            default:
                return false
            }
        }

        var isTerminal: Bool {
            switch self {
            case .success, .staged, .failed, .cancelled: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var sentBytes = 0
    @Published private(set) var totalBytes = 0
    @Published private(set) var instrumentVersion = "—"
    @Published private(set) var verifyResponse = "—"
    @Published private(set) var fileName = ""

    private var connection: NWConnection?
    private var host = OTAWire.defaultHost
    private var port = OTAWire.defaultPort
    private var isCancelled = false
    private var buffer: [UInt8] = []

    private let queue = DispatchQueue(label: "local.zynpj.ota.wire")
    private let stateLock = NSLock()
    private var currentPhase: Phase = .idle

    private var pendingCmd: OTAWire.Cmd?
    private var pendingBox: ReplyBox?
    /// 最近一次收到仪表回包的时刻（用于「排空等待」判断）
    private var lastInboundAt = Date()
    private let inboundLock = NSLock()
    private var inboundFrames = 0

    // MARK: 对外

    func reset() {
        guard !phase.isBusy else { return }
        setPhase(.idle)
        progress = 0
        sentBytes = 0
        totalBytes = 0
        verifyResponse = "—"
    }

    func cancel() {
        isCancelled = true
        queue.async {
            // 不发 0x10000043（官方表里是 INFO，不是取消）。直接收掉 TCP，
            // 仪表等不到 OTA_END 会自己放弃这次升级，不会进入刷写。
            self.connection?.cancel()
            self.connection = nil
            self.failPending(OTAError.cancelled)
            self.setPhase(.cancelled)
            DiagnosticsLog.shared.append("ota", "用户取消推送，已断开连接（不发取消帧）", tone: 2)
        }
    }

    func push(fileURL: URL, host: String, port: UInt16, triggerFlash: Bool = true) async {
        self.host = host.isEmpty ? OTAWire.defaultHost : host
        self.port = port
        isCancelled = false
        buffer = []
        progress = 0
        sentBytes = 0
        verifyResponse = "—"
        instrumentVersion = "—"

        do {
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard !data.isEmpty else { throw OTAError.emptyFile }

            fileName = fileURL.lastPathComponent
            totalBytes = data.count
            let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            log("[0/4] 本地暂存包二次 SHA-256 复验通过 · \(sha256.prefix(32))…")
            log("固件 \(fileName) · \(DiagFormat.size(data.count)) · MD5 \(md5)")

            try await connect()
            guard !isCancelled else { throw OTAError.cancelled }

            setPhase(.queryingVersion)
            do {
                let version = try await request(.version, timeout: 5, expecting: .version)
                if let text = String(data: version, encoding: .utf8) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    DispatchQueue.main.async { self.instrumentVersion = trimmed.isEmpty ? "（空）" : trimmed }
                    log("仪表版本：\(trimmed)", tone: 1)
                }
            } catch {
                log("版本查询失败（不影响升级）：\(error.localizedDescription)", tone: 2)
            }

            guard !isCancelled else { throw OTAError.cancelled }

            setPhase(.starting)
            let info = OTAStartInfo(size: UInt64(data.count), md5: md5, name: fileName, type: "gemini")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let payload = try encoder.encode(info)
            log("OTA_START \(String(data: payload, encoding: .utf8) ?? "")")

            _ = try await request(.otaStart, payload: payload, timeout: 15, expecting: .otaPrepare)
            log("仪表已就绪，开始分片传输（4KB/片）", tone: 1)

            setPhase(.transferring)
            var sent = 0
            let step = max(data.count / 10, 1)
            var nextMark = step
            var lastPercent = -1
            while sent < data.count {
                if isCancelled { throw OTAError.cancelled }
                let end = min(sent + OTAWire.chunkSize, data.count)
                try await sendChunk(data.subdata(in: sent..<end))
                sent = end
                // 128 MB 包会有 3 万多个分片，进度按 1% 粒度刷新，避免主线程被刷爆。
                let percent = Int(Double(sent) / Double(data.count) * 100)
                if percent != lastPercent || sent == data.count {
                    lastPercent = percent
                    publishProgress(sent, total: data.count)
                }
                if sent >= nextMark && sent < data.count {
                    log("已发送 \(percent)% · \(DiagFormat.size(sent))/\(DiagFormat.size(data.count))")
                    nextMark += step
                }
            }

            log("文件传输完成，共 \(data.count) 字节（[2/4] 分片发完）", tone: 1)

            if !triggerFlash {
                // 只落盘：不发 OTA_END，仪表不会进入校验/刷写；主动收掉 TCP 会话。
                queue.async {
                    self.connection?.cancel()
                    self.connection = nil
                }
                setPhase(.staged)
                log("[3/4] 已发送全部数据，未发 OTA_END：升级包留在仪表，不会自动刷写", tone: 2)
                return
            }

            // ZEEWHO 的 KeyOTA 在发 OTA_END 前会先等仪表把 ACK 排空。
            // 真表收完 128 MB 还要写闪存，擦块/写块中间静默十几秒很正常，所以判定
            // “排空完成”必须同时满足：距最后一包 ≥ 12 秒、距传完 ≥ 30 秒。
            // 提前发 0x10000007 就是直接触发刷写且不可回退，宁可多等。
            // 上限 300 秒：一直有回包说明仪表仍在忙，中止也不会误触发。
            let quietNeeded: TimeInterval = 12
            let minimumHold: TimeInterval = 30
            let maximumWait: TimeInterval = 300
            setPhase(.draining)
            log("[3/4] 等待仪表排空 ACK（≥\(Int(minimumHold)) 秒且静默 \(Int(quietNeeded)) 秒）…")
            let drainStart = Date()
            while true {
                if isCancelled { throw OTAError.cancelled }
                let elapsed = Date().timeIntervalSince(drainStart)
                let quiet = Date().timeIntervalSince(lastInbound())
                if quiet >= quietNeeded && elapsed >= minimumHold { break }
                if elapsed > maximumWait {
                    throw OTAError.rejected("排空等待超过 \(Int(maximumWait)) 秒仍有回包，仪表可能仍在写入；为防止误触发刷写已中止")
                }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            log("排空完成，共等待 \(String(format: "%.1f", Date().timeIntervalSince(drainStart))) 秒")

            setPhase(.ending)
            log("[4/4] 发送 OTA_END")
            let verify = try await request(.otaEnd, timeout: 60, expecting: .otaVerify)
            setPhase(.verifying)

            let verifyText = String(data: verify, encoding: .utf8) ?? "\(verify.count) 字节"
            DispatchQueue.main.async { self.verifyResponse = verifyText }
            log("校验响应：\(verifyText)", tone: 1)

            setPhase(.success)
            log("已发送 OTA；仪表开始 VerifyChecksum 与底层刷写", tone: 1)
        } catch {
            if isCancelled || (error as? OTAError) == .cancelled {
                setPhase(.cancelled)
            } else {
                setPhase(.failed(error.localizedDescription))
                log("推送失败：\(error.localizedDescription)", tone: 3)
            }
        }
    }

    // MARK: 连接

    private func connect() async throws {
        setPhase(.connecting)
        log("连接 \(host):\(port)…")

        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw OTAError.notConnected }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        connection = conn

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.inboundLock.lock()
                self.lastInboundAt = Date()
                self.inboundLock.unlock()
                self.setPhase(.connected)
                self.log("10086 已连通")
                self.receiveLoop()
            case .failed(let error):
                self.setPhase(.failed("连接失败：\(error.localizedDescription)"))
                self.log("连接失败：\(error.localizedDescription)", tone: 3)
            default:
                break
            }
        }
        conn.start(queue: queue)

        // 2.4G 热点 + P2P 组网刚起来时 SYN 很容易拖到 8 秒以上，6 秒过于乐观。
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if isCancelled { throw OTAError.cancelled }
            if case .connected = currentPhaseSnapshot() { return }
            if case .failed(let message) = currentPhaseSnapshot() { throw OTAError.rejected(message) }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw OTAError.rejected("连接 10086 超时；请先让仪表进入 Key OTA 并完成 P2P 组网")
    }

    // MARK: 收发

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(contentsOf: data)
                self.processBuffer()
            }
            if isComplete || error != nil {
                self.log("连接已关闭", tone: 2)
                return
            }
            self.receiveLoop()
        }
    }

    private func processBuffer() {
        while buffer.count >= OTAWire.headerSize {
            guard let (cmd, length) = OTAWire.parseHeader(Array(buffer.prefix(OTAWire.headerSize))) else {
                buffer.removeFirst()
                continue
            }
            let total = OTAWire.headerSize + length
            guard buffer.count >= total else { break }
            let payload = Data(buffer[OTAWire.headerSize..<total])
            buffer.removeFirst(total)
            handle(cmd, payload: payload)
        }
    }

    private func handle(_ cmd: OTAWire.Cmd, payload: Data) {
        inboundLock.lock()
        lastInboundAt = Date()
        inboundFrames += 1
        let frameIndex = inboundFrames
        inboundLock.unlock()
        // 每个 4KB 分片都可能回一帧 ACK，全量写日志会把 400 条环形缓冲刷爆。
        let bulkPhase = currentPhaseSnapshot() == .transferring
        let shouldLog = !bulkPhase || frameIndex % 128 == 1
        if shouldLog {
            log("收到 [\(cmd.name)] \(payload.count) 字节")
        }

        switch cmd {
        case .version:
            if let text = String(data: payload, encoding: .utf8) {
                DispatchQueue.main.async { self.instrumentVersion = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        case .log:
            if shouldLog, let text = String(data: payload, encoding: .utf8), !text.isEmpty {
                log("仪表日志：\(text)")
            }
        case .otaVerify:
            if let text = String(data: payload, encoding: .utf8) {
                DispatchQueue.main.async { self.verifyResponse = text }
            }
        default:
            break
        }

        if let expected = pendingCmd, expected == cmd, let box = pendingBox {
            pendingCmd = nil
            pendingBox = nil
            box.resume(.success(payload))
        }
    }

    private func sendRaw(_ data: Data, completion: @escaping (Error?) -> Void) {
        guard let connection else {
            completion(OTAError.notConnected)
            return
        }
        connection.send(content: data, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { error in
            completion(error)
        })
    }

    private func request(
        _ cmd: OTAWire.Cmd,
        payload: Data = Data(),
        timeout: TimeInterval,
        expecting: OTAWire.Cmd
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let box = ReplyBox(continuation)
            queue.async {
                self.pendingCmd = expecting
                self.pendingBox = box
                self.sendRaw(OTAWire.packet(cmd, payload: payload)) { error in
                    if let error { box.resume(.failure(error)) }
                }
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    if self.pendingBox === box {
                        self.pendingCmd = nil
                        self.pendingBox = nil
                    }
                    box.resume(.failure(OTAError.timeout))
                }
            }
        }
    }

    private func sendChunk(_ chunk: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.sendRaw(OTAWire.packet(.otaProgress, payload: chunk)) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func failPending(_ error: Error) {
        let box = pendingBox
        pendingBox = nil
        pendingCmd = nil
        box?.resume(.failure(error))
    }

    private func lastInbound() -> Date {
        inboundLock.lock()
        defer { inboundLock.unlock() }
        return lastInboundAt
    }

    // MARK: 状态

    private func currentPhaseSnapshot() -> Phase {
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentPhase
    }

    private func setPhase(_ next: Phase) {
        stateLock.lock()
        currentPhase = next
        stateLock.unlock()
        DispatchQueue.main.async { self.phase = next }
    }

    private func publishProgress(_ sent: Int, total: Int) {
        let percent = total > 0 ? Double(sent) / Double(total) : 0
        DispatchQueue.main.async {
            self.sentBytes = sent
            self.totalBytes = total
            self.progress = percent
        }
    }

    private func log(_ text: String, tone: Int = 0) {
        DiagnosticsLog.shared.append("ota", text, tone: tone)
    }
}

private final class ReplyBox {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?

    init(_ continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<Data, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

// MARK: - 分享菜单 / 文件 App 导入的固件收件箱
//
// 微信、QQ 收到的 .bin/.zip 不在「文件」App 里，iOS 的文件选择器根本看不到。
// 在 Info.plist 声明 CFBundleDocumentTypes 后，分享菜单里可以直接「用ZEENO打开」，
// 走 onOpenURL 落到这里，Key OTA 页拿到后自动填入并解析。

final class OTAImportInbox: ObservableObject {
    static let shared = OTAImportInbox()

    @Published private(set) var pendingURL: URL?
    @Published private(set) var pendingName: String?

    private init() {}

    func receive(_ url: URL) {
        let name = url.lastPathComponent
        DispatchQueue.main.async {
            self.pendingName = name
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }

            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("inbox-\(UUID().uuidString)-\(url.lastPathComponent)")
            var copyError: Error?
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
                do {
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.copyItem(at: coordinated, to: dest)
                } catch {
                    copyError = error
                }
            }
            if let coordinationError { copyError = coordinationError }

            DispatchQueue.main.async {
                if let copyError {
                    self.pendingName = nil
                    DiagnosticsLog.shared.append("ota", "外部导入失败：\(copyError.localizedDescription)", tone: 3)
                    return
                }
                guard FileManager.default.fileExists(atPath: dest.path) else {
                    self.pendingName = nil
                    DiagnosticsLog.shared.append("ota", "外部导入失败：临时文件不存在", tone: 3)
                    return
                }
                self.pendingURL = dest
                self.pendingName = name
                let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
                let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                DiagnosticsLog.shared.append("ota", "外部导入固件 \(name) · \(DiagFormat.size(size))", tone: 1)
            }
        }
    }

    @discardableResult
    func consume() -> URL? {
        defer {
            pendingURL = nil
            pendingName = nil
        }
        return pendingURL
    }
}
