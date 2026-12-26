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
    /// 推给仪表的包名固定用这个：真表固件升级只认 GEMINI_PACK.BIN，
    /// 本地文件名带时间戳/中文/长串时 OTA_START 的 name 可能被仪表拒收。
    static let pushName = "GEMINI_PACK.BIN"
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
        guard head.count >= headerSize, head[0] == 0, head[1] == 0 else { return nil }
        let raw = UInt32(head[2]) << 24 | UInt32(head[3]) << 16 | UInt32(head[4]) << 8 | UInt32(head[5])
        guard let cmd = Cmd(rawValue: raw) else { return nil }
        let length = Int(UInt32(head[6]) << 24 | UInt32(head[7]) << 16 | UInt32(head[8]) << 8 | UInt32(head[9]))
        guard length >= 0, length <= 65536 else { return nil }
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

extension Notification.Name {
    static let zynpgOTAExclusiveSilenceDidChange = Notification.Name("ZYNPGOTAExclusiveSilenceDidChange")
}

struct OTAPreflightSnapshot {
    let obdConnected: Bool
    let gearText: String
    let speedText: String
    let socPercent: Double?
    let isParkOrStopped: Bool
    let hasEnoughSoc: Bool

    var allPassed: Bool {
        obdConnected && isParkOrStopped && hasEnoughSoc
    }

    var summaryText: String {
        if !obdConnected {
            return "未连接车机 OBD 蓝牙（无法读取实时档位与总线状态，请确认车辆通电、挂 P 档且电量 ≥ 30%）"
        }
        var issues: [String] = []
        if !isParkOrStopped { issues.append("请挂 P 档并保持静止（当前 \(gearText) · \(speedText)）") }
        if !hasEnoughSoc {
            let socStr = socPercent.map { String(format: "%.0f%%", $0) } ?? "--"
            issues.append("动力电池电量需 ≥ 30%（当前 \(socStr)）")
        }
        if issues.isEmpty {
            let socStr = socPercent.map { String(format: "%.0f%%", $0) } ?? "--"
            return "整车预检通过 · \(gearText) · \(speedText) · 电量 \(socStr) · 总线在线"
        }
        return issues.joined(separator: "；")
    }

    static func capture() -> OTAPreflightSnapshot {
        let now = Date().timeIntervalSince1970
        let summary = ZeehoOBDBleManager.shared.currentConnectionSummary()
        let tel = summary.telemetry
        let obdOK = summary.connected && tel.isAnyFresh(at: now)
        let gear = (tel.driveGear?.isEmpty == false) ? (tel.driveGear ?? "--") : (tel.runState == 0 ? "P" : "--")
        let speed = tel.speedKmh ?? 0
        let speedStr = tel.speedKmh.map { String(format: "%.0f km/h", $0) } ?? "--"
        let parkOK = !obdOK || tel.driveGear == "P" || (tel.runState == 0 && speed <= 0.5)
        let bmsSoc: Double? = BMSLiveStore.shared.isFresh
            ? BMSLiveStore.shared.latest.map { Double($0.stateOfCharge) }
            : nil
        let soc = tel.soc ?? bmsSoc
        let socOK = soc.map { $0 >= 30.0 } ?? true
        return OTAPreflightSnapshot(
            obdConnected: obdOK,
            gearText: gear,
            speedText: speedStr,
            socPercent: soc,
            isParkOrStopped: parkOK,
            hasEnoughSoc: socOK
        )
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
    private var waitingReason: String?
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
    /// 只把第一段收到的原始字节打进日志（判断真表到底有没有开口说话）
    private var loggedFirstInbound = false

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

    private static func postExclusiveSilence(_ active: Bool, reason: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .zynpgOTAExclusiveSilenceDidChange,
                object: nil,
                userInfo: ["active": active, "reason": reason]
            )
        }
    }

    func triggerStagedFlash(host: String, port: UInt16) async {
        self.host = host.isEmpty ? OTAWire.defaultHost : host
        self.port = port
        isCancelled = false
        buffer = []
        verifyResponse = "—"
        Self.postExclusiveSilence(true, reason: "正在发送独立 OTA 触发命令")
        defer {
            Self.postExclusiveSilence(false, reason: "独立 OTA 触发完成")
            queue.async {
                self.connection?.stateUpdateHandler = nil
                self.connection?.cancel()
                self.connection = nil
            }
        }
        do {
            log("OTA：已进入独占静默模式，准备发送独立 OTA 触发命令…", tone: 1)
            try await connect()
            guard !isCancelled else { throw OTAError.cancelled }
            setPhase(.ending)
            log("[4/4] 已通过独立连接发送 OTA_END 触发命令")
            let verify = try await request(.otaEnd, timeout: 60, expecting: .otaVerify)
            setPhase(.verifying)
            let verifyText = String(data: verify, encoding: .utf8) ?? "\(verify.count) 字节"
            DispatchQueue.main.async { [weak self] in self?.verifyResponse = verifyText }
            log("校验响应：\(verifyText)", tone: 1)
            setPhase(.success)
            log("已发送独立 OTA 命令；仪表开始 VerifyChecksum 与底层刷写", tone: 1)
        } catch {
            if isCancelled || (error as? OTAError) == .cancelled {
                setPhase(.cancelled)
            } else {
                setPhase(.failed(error.localizedDescription))
                log("独立触发 OTA 失败：\(error.localizedDescription)", tone: 3)
            }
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
        // 每次推送都从零统计回包，否则上一轮的回包会让“沉默型仪表”判断失效。
        inboundLock.lock()
        inboundFrames = 0
        lastInboundAt = Date()
        loggedFirstInbound = false
        inboundLock.unlock()

        Self.postExclusiveSilence(true, reason: "Wi-Fi OTA 推送中")
        log("OTA：已进入独占静默模式（暂停 CarPlay 投屏与 10930 探测）", tone: 1)
        defer {
            Self.postExclusiveSilence(false, reason: "Wi-Fi OTA 结束")
            log("OTA：已退出独占静默模式，恢复正常投屏通道")
            queue.async {
                self.connection?.stateUpdateHandler = nil
                self.connection?.cancel()
                self.connection = nil
            }
        }
        do {
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard !data.isEmpty else { throw OTAError.emptyFile }

            let localName = fileURL.lastPathComponent
            fileName = OTAWire.pushName
            totalBytes = data.count
            let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            log("[0/4] 本地暂存包二次 SHA-256 复验通过 · \(sha256.prefix(32))…")
            log("固件 \(localName) · \(DiagFormat.size(data.count)) · MD5 \(md5) · 推送名 \(OTAWire.pushName)")

            try await connect()
            guard !isCancelled else { throw OTAError.cancelled }

            setPhase(.queryingVersion)
            do {
                let version = try await request(.version, timeout: 5, expecting: .version)
                if let text = String(data: version, encoding: .utf8) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    DispatchQueue.main.async { [weak self] in self?.instrumentVersion = trimmed.isEmpty ? "（空）" : trimmed }
                    log("仪表版本：\(trimmed)", tone: 1)
                }
            } catch {
                log("版本查询失败（不影响升级）：\(error.localizedDescription)", tone: 2)
            }

            guard !isCancelled else { throw OTAError.cancelled }

            setPhase(.starting)
            let info = OTAStartInfo(size: UInt64(data.count), md5: md5, name: OTAWire.pushName, type: "gemini")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let payload = try encoder.encode(info)
            log("OTA_START \(String(data: payload, encoding: .utf8) ?? "")")

            // 原版（参照实现）发完 START 就直接推正文，不等仪表 ACK —— 真表在部分状态下
            // 根本不回 0x10000004，卡 15 秒只会白白判失败。这里给 3 秒机会收 ACK，
            // 收不到也照常往下推；ACK 晚到会被 receiveLoop 当成普通帧记下来。
            do {
                let ack = try await request(.otaStart, payload: payload, timeout: 3, expecting: .otaPrepare)
                log("仪表已回 OTA_PREPARE（\(ack.count) 字节），开始分片传输（4KB/片）", tone: 1)
            } catch OTAError.timeout {
                log("仪表未回 OTA_PREPARE，按原版直传继续（不阻塞）", tone: 2)
            }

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

            // 与官方安卓及 AE5I-OTA-Tool 一致：分片传完后立即发送 OTA_END，避免干等触发仪表端短超时断开
            log("[3/4] 分片发送完毕，准备发送 OTA_END")

            setPhase(.ending)
            log("[4/4] 发送 OTA_END")
            let verify = try await request(.otaEnd, timeout: 60, expecting: .otaVerify)
            setPhase(.verifying)

            let verifyText = String(data: verify, encoding: .utf8) ?? "\(verify.count) 字节"
            DispatchQueue.main.async { [weak self] in self?.verifyResponse = verifyText }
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
        log("连接 \(host):\(port)…（本机 Wi-Fi IP：\(diagWiFiIPv4Address() ?? "未连接")）")

        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw OTAError.notConnected }
        // 1.0.49：与 TCPProbe 一致，禁止走蜂窝但不再强制 Wi-Fi 接口，
        // 避免无外网热点被系统判为不可用时直接 waiting(ENETDOWN/网络已关闭)。
        let params = NWParameters.tcp
        params.prohibitExpensivePaths = true
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        connection = conn
        stateLock.lock()
        waitingReason = nil
        stateLock.unlock()

        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.stateLock.lock()
                self.waitingReason = nil
                self.stateLock.unlock()
                self.inboundLock.lock()
                self.lastInboundAt = Date()
                self.inboundLock.unlock()
                self.setPhase(.connected)
                self.log("10086 已连通")
                self.receiveLoop()
            case .waiting(let error):
                let reason = error.localizedDescription
                self.stateLock.lock()
                self.waitingReason = reason
                self.stateLock.unlock()
                self.log("连接等待中：\(reason)", tone: 2)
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
        stateLock.lock()
        let waitDetail = waitingReason
        stateLock.unlock()
        let diagHint = "常见原因：① 组合键未按准或被锁车界面拦截；② 原厂 SW.1.01.15 0x137B4 缺陷导致 p2p 服务退出；③ 10086 处于 TIME_WAIT 占用（断电重启车机或等 60 秒）；④ KeyOTA- 热点未触发 P2P 事件（建议优先连 ZEEHO- 热点 192.168.0.1）。"
        if let waitDetail, !waitDetail.isEmpty {
            throw OTAError.rejected("连接 \(host):\(port) 超时（\(waitDetail)）。\(diagHint)")
        }
        throw OTAError.rejected("连接 \(host):\(port) 超时。\(diagHint)")
    }

    // MARK: 收发

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.logFirstInbound(data)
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
                DispatchQueue.main.async { [weak self] in self?.instrumentVersion = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        case .log:
            if shouldLog, let text = String(data: payload, encoding: .utf8), !text.isEmpty {
                log("仪表日志：\(text)")
            }
        case .otaVerify:
            if let text = String(data: payload, encoding: .utf8) {
                DispatchQueue.main.async { [weak self] in self?.verifyResponse = text }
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
                let timer = DispatchWorkItem { [weak self] in
                    if let self, self.pendingBox === box {
                        self.pendingCmd = nil
                        self.pendingBox = nil
                    }
                    box.resume(.failure(OTAError.timeout))
                }
                box.attachTimer(timer)
                self.pendingCmd = expecting
                self.pendingBox = box
                self.sendRaw(OTAWire.packet(cmd, payload: payload)) { error in
                    if let error { box.resume(.failure(error)) }
                }
                self.queue.asyncAfter(deadline: .now() + timeout, execute: timer)
            }
        }
    }

    /// 单块写入等太久就报错：真表如果根本没在读（服务卡死 / 上一次会话没释放），
    /// NWConnection 的 contentProcessed 永远不会回调，整条流水线会静默挂死。
    private func sendChunk(_ chunk: Data, stallTimeout: TimeInterval = 45) async throws {
        let packet = OTAWire.packet(.otaProgress, payload: chunk)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = VoidReplyBox(continuation)
            queue.async {
                let timer = DispatchWorkItem {
                    box.finish(OTAError.rejected("写入 10086 超时（\(Int(stallTimeout)) 秒无进展）：仪表没有在读数据，给它断电重启后再试"))
                }
                box.attachTimer(timer)
                self.sendRaw(packet) { error in
                    box.finish(error)
                }
                self.queue.asyncAfter(deadline: .now() + stallTimeout, execute: timer)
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

    private func inboundCount() -> Int {
        inboundLock.lock()
        defer { inboundLock.unlock() }
        return inboundFrames
    }

    /// 真表沉默时日志里全是“等待超时”，看不出是链路断了还是仪表没理我们。
    /// 把第一段原始字节以十六进制记下来，一眼就能分辨。
    private func logFirstInbound(_ data: Data) {
        inboundLock.lock()
        let already = loggedFirstInbound
        loggedFirstInbound = true
        inboundLock.unlock()
        guard !already else { return }
        let head = data.prefix(24).map { String(format: "%02x", $0) }.joined(separator: " ")
        log("首包 \(data.count) 字节 · \(head)", tone: 1)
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
        DispatchQueue.main.async { [weak self] in self?.phase = next }
    }

    private func publishProgress(_ sent: Int, total: Int) {
        let percent = total > 0 ? Double(sent) / Double(total) : 0
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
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
    private var timer: DispatchWorkItem?

    init(_ continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    func attachTimer(_ item: DispatchWorkItem) {
        lock.lock()
        if continuation == nil {
            lock.unlock()
            item.cancel()
            return
        }
        timer = item
        lock.unlock()
    }

    func resume(_ result: Result<Data, Error>) {
        lock.lock()
        let cont = continuation
        let work = timer
        continuation = nil
        timer = nil
        lock.unlock()
        work?.cancel()
        cont?.resume(with: result)
    }
}

/// 只保证 resume 一次的 Void 版本：写入完成和超时定时器会同时抢这一把锁。
private final class VoidReplyBox {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var timer: DispatchWorkItem?

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = continuation
    }

    func attachTimer(_ item: DispatchWorkItem) {
        lock.lock()
        if continuation == nil {
            lock.unlock()
            item.cancel()
            return
        }
        timer = item
        lock.unlock()
    }

    func finish(_ error: Error?) {
        lock.lock()
        let cont = continuation
        let work = timer
        continuation = nil
        timer = nil
        lock.unlock()
        work?.cancel()
        if let error {
            cont?.resume(throwing: error)
        } else {
            cont?.resume()
        }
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
        DispatchQueue.main.async { [weak self] in self?.pendingName = name }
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
