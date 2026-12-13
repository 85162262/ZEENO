import Combine
import CryptoKit
import Darwin
import Foundation
import Network

// MARK: - 统一诊断日志
//
// 所有高级工具（固件检测 / Key OTA / 镜像通道 / P2P）以及车辆协议层都往这里写，
// 「协议交互日志」页直接读它，避免每个页面各自维护一份。

final class DiagnosticsLog: ObservableObject {
    struct Entry: Identifiable {
        let id: UUID
        let date: Date
        let channel: String
        let text: String
        /// 0 普通 / 1 成功 / 2 警告 / 3 失败
        let tone: Int
    }

    static let shared = DiagnosticsLog()

    @Published private(set) var entries: [Entry] = []
    private let limit = 400

    private init() {}

    func append(_ channel: String, _ text: String, tone: Int = 0) {
        let entry = Entry(id: UUID(), date: Date(), channel: channel, text: text, tone: tone)
        NSLog("[ZYNPJ][%@] %@", channel, text)
        DispatchQueue.main.async {
            self.entries.append(entry)
            if self.entries.count > self.limit {
                self.entries.removeFirst(self.entries.count - self.limit)
            }
        }
    }

    func clear() {
        DispatchQueue.main.async { self.entries.removeAll() }
    }

    func recent(_ channel: String, limit: Int = 40) -> [Entry] {
        Array(entries.filter { $0.channel == channel }.suffix(limit))
    }

    func last(_ channel: String) -> Entry? {
        entries.last { $0.channel == channel }
    }
}

// MARK: - 小工具

enum DiagFormat {
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    static func hex(_ value: Int) -> String {
        String(format: "%08X", value)
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: date)
    }
}

/// 当前 Wi-Fi（en0）的 IPv4，用来告诉仪表去哪个地址拉包。
func diagWiFiIPv4Address() -> String? {
    var result: String?
    var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
    defer { freeifaddrs(ifaddrPtr) }

    var ptr = first
    while true {
        let flags = Int32(ptr.pointee.ifa_flags)
        if let addr = ptr.pointee.ifa_addr,
           addr.pointee.sa_family == UInt8(AF_INET),
           (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING) {
            let name = String(cString: ptr.pointee.ifa_name)
            if name == "en0" {
                var host = [CChar](repeating: 0, count: 256)
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                               &host, socklen_t(host.count),
                               nil, 0, NI_NUMERICHOST) == 0 {
                    result = String(cString: host)
                }
            }
        }
        guard let next = ptr.pointee.ifa_next else { break }
        ptr = next
    }
    return result
}

// MARK: - 网络状态

final class DiagNetworkMonitor: ObservableObject {
    static let shared = DiagNetworkMonitor()

    @Published private(set) var wifiReady = false
    @Published private(set) var summary = "未开始监听"

    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let queue = DispatchQueue(label: "local.zynpj.diag.network")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let ready = path.status == .satisfied && path.usesInterfaceType(.wifi)
            let ip = diagWiFiIPv4Address()
            DispatchQueue.main.async {
                self?.wifiReady = ready
                if ready {
                    self?.summary = ip.map { "Wi-Fi 已连接 · 本机 \($0)" } ?? "Wi-Fi 已连接 · 未取到 IPv4"
                } else {
                    self?.summary = "Wi-Fi 未连接（P2P / 直连时以仪表热点为准）"
                }
            }
        }
        monitor.start(queue: queue)
        summary = "监听中"
    }
}

// MARK: - TCP 端口探测

enum TCPProbe {
    private final class Box {
        var done = false
        let lock = NSLock()
    }

    static func probe(
        host: String,
        port: UInt16,
        timeout: TimeInterval = 3.0,
        completion: @escaping (Bool, Double, String) -> Void
    ) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            DispatchQueue.main.async { completion(false, 0, "端口无效") }
            return
        }

        let queue = DispatchQueue(label: "local.zynpj.diag.probe.\(port)")
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let start = Date()
        let box = Box()

        func finish(_ ok: Bool, _ message: String) {
            box.lock.lock()
            if box.done {
                box.lock.unlock()
                return
            }
            box.done = true
            box.lock.unlock()
            conn.cancel()
            let ms = Date().timeIntervalSince(start) * 1000
            DispatchQueue.main.async { completion(ok, ms, message) }
        }

        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                finish(true, "已连接")
            case .failed(let error):
                finish(false, error.localizedDescription)
            case .waiting(let error):
                finish(false, "等待：\(error.localizedDescription)")
            default:
                break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { finish(false, "超时") }
    }
}

// MARK: - 固件包解析
//
// 严格按 ZEEWHO 暴露的 Gemini（Sunplus 10086）规则做启发式识别：
// ISP_UPDT.BIN 魔数必须是 Gemini_ISP_image，包头必须有 MD5SUM 标记，
// 否则车机会拒刷；T507/SWU 与 MCU S-Record 明确拒绝。

struct FirmwareAnalysis {
    struct Finding: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let ok: Bool
    }

    enum Kind: String {
        case gemini = "Gemini ISP 镜像"
        case zip = "ZIP 压缩包"
        case sRecord = "MCU S-Record"
        case t507 = "T507 / SWU"
        case unknown = "未识别"
    }

    var fileName: String = ""
    var byteSize: Int = 0
    var kind: Kind = .unknown
    var sha256: String = ""
    var md5: String = ""
    var md5Declared: String?
    var md5Matches: Bool?
    var geminiVersion: String?
    var partitionNames: [String] = []
    var zipEntries: [String] = []
    var findings: [Finding] = []
    var verdict: String = "未知"
    var canPush: Bool = false
    var isAudioBundle: Bool = false

    var kindText: String { kind.rawValue }
}

enum FirmwareAnalyzer {
    private static let magicGemini = Data("Gemini_ISP_image".utf8)
    private static let markerMD5 = Data("MD5SUM".utf8)

    static func analyze(url: URL) throws -> FirmwareAnalysis {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return analyze(data: data, fileName: url.lastPathComponent)
    }

    static func analyze(data: Data, fileName: String) -> FirmwareAnalysis {
        var result = FirmwareAnalysis()
        result.fileName = fileName
        result.byteSize = data.count
        result.sha256 = sha256Hex(data)
        result.md5 = md5Hex(data)

        let head = Array(data.prefix(1_048_576))

        // 1) 容器类型
        if data.count >= 4, head[0] == 0x50, head[1] == 0x4B, head[2] == 0x03, head[3] == 0x04 {
            result.kind = .zip
            result.zipEntries = zipEntryNames(data)
        } else if let text = String(data: data.prefix(2048), encoding: .utf8),
                  text.hasPrefix("S0") || text.hasPrefix("S1") || text.hasPrefix("S2") {
            result.kind = .sRecord
        } else if findIndex(head, magicGemini) != nil
                    || fileName.uppercased().contains("ISP_UPDT") {
            result.kind = .gemini
        } else if findIndex(head, Data("T507".utf8)) != nil
                    || findIndex(head, Data("SWU".utf8)) != nil {
            result.kind = .t507
        } else {
            result.kind = .unknown
        }

        // 2) Gemini 版本 / 分区名
        result.geminiVersion = geminiVersionString(head)
        result.partitionNames = partitionNames(head)

        // 3) 包头 MD5SUM
        if let idx = findIndex(head, markerMD5) {
            result.md5Declared = hexToken(after: idx + markerMD5.count, in: head)
        } else if let idx = findIndex(head, Data("MD5".utf8)) {
            result.md5Declared = hexToken(after: idx + 3, in: head)
        }
        if let declared = result.md5Declared {
            result.md5Matches = declared.lowercased() == result.md5.lowercased()
        }

        result.isAudioBundle = result.kind == .zip && zipLooksLikeAudio(result.zipEntries)

        // 4) 逐项结论
        var findings: [FirmwareAnalysis.Finding] = []

        switch result.kind {
        case .gemini:
            findings.append(.init(title: "包类型", detail: "Gemini ISP 镜像，适用于 Sunplus GEMINI 10086", ok: true))
        case .zip:
            findings.append(.init(title: "包类型", detail: result.isAudioBundle
                ? "音频资源包（可推，仪表自动处理 audiofinished）"
                : "ZIP 升级包，需确认内含 Gemini 分区镜像", ok: !result.isAudioBundle))
        case .sRecord:
            findings.append(.init(title: "包类型", detail: "MCU S-Record 固件，不能直接通过 10086 Key OTA 刷入", ok: false))
        case .t507:
            findings.append(.init(title: "包类型", detail: "T507 / SWU 固件，不适用于 Sunplus GEMINI 10086 Key OTA", ok: false))
        case .unknown:
            findings.append(.init(title: "包类型", detail: "未识别到 Gemini_ISP_image 魔数，车机将拒绝刷写", ok: false))
        }

        if result.byteSize < 16 {
            findings.append(.init(title: "长度", detail: "长度不足 16 字节，固件结构异常", ok: false))
        } else {
            findings.append(.init(title: "长度", detail: DiagFormat.size(result.byteSize), ok: true))
        }

        if result.kind == .gemini {
            let magicOK = findIndex(head, magicGemini) != nil
            findings.append(.init(title: "魔数", detail: magicOK ? "Gemini_ISP_image 命中" : "文件名为 ISP_UPDT 但魔数缺失，结构异常", ok: magicOK))
        }

        if let declared = result.md5Declared, let match = result.md5Matches {
            findings.append(.init(title: "MD5SUM", detail: "包头 \(declared)", ok: match))
            if !match {
                findings.append(.init(title: "MD5 校验", detail: "实际 \(result.md5)，与包头不一致", ok: false))
            }
        } else if result.kind == .gemini {
            findings.append(.init(title: "MD5SUM", detail: "包头未找到 MD5SUM 标记，车机将拒绝刷写", ok: false))
        }

        let partitionOK = result.partitionNames.count >= 2
        findings.append(.init(title: "分区索引", detail: partitionOK
            ? "探测到 \(result.partitionNames.count) 个分区名：\(result.partitionNames.prefix(6).joined(separator: " / "))"
            : "未探测到分区索引表，需人工确认", ok: partitionOK))

        result.findings = findings

        // 5) 总结论
        let blocking = findings.contains { !$0.ok && $0.title != "分区索引" }
        if blocking {
            result.verdict = "拒绝：结构或校验不通过"
            result.canPush = false
        } else if result.md5Matches == false {
            result.verdict = "拒绝：MD5 不一致"
            result.canPush = false
        } else if result.kind == .gemini || result.isAudioBundle {
            result.verdict = "通过：可进入 Key OTA 推送"
            result.canPush = true
        } else {
            result.verdict = "警告：类型不在白名单"
            result.canPush = false
        }

        return result
    }

    // MARK: 字节工具

    private static func findIndex(_ bytes: [UInt8], _ needle: Data) -> Int? {
        let nb = [UInt8](needle)
        guard !nb.isEmpty, bytes.count >= nb.count else { return nil }
        var i = 0
        let last = bytes.count - nb.count
        while i <= last {
            if bytes[i] == nb[0] {
                var j = 1
                while j < nb.count, bytes[i + j] == nb[j] { j += 1 }
                if j == nb.count { return i }
            }
            i += 1
        }
        return nil
    }

    private static func hexToken(after index: Int, in bytes: [UInt8]) -> String? {
        var token = ""
        var i = index
        let end = min(bytes.count, index + 96)
        while i < end {
            let c = bytes[i]
            let isHex = (c >= 48 && c <= 57) || (c >= 97 && c <= 102) || (c >= 65 && c <= 70)
            if isHex {
                token += String(decoding: [c], as: UTF8.self)
                if token.count >= 32 { break }
            } else if !token.isEmpty {
                break
            }
            i += 1
        }
        return token.count >= 16 ? token : nil
    }

    private static func geminiVersionString(_ bytes: [UInt8]) -> String? {
        guard let idx = findIndex(bytes, Data("GEMINI".utf8)) else { return nil }
        var token = ""
        var i = idx + 6
        let end = min(bytes.count, i + 48)
        while i < end {
            let c = bytes[i]
            if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 46 || c == 95 || c == 45 {
                token += String(decoding: [c], as: UTF8.self)
            } else if !token.isEmpty {
                break
            }
            i += 1
        }
        let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static let partitionTokens = [
        "uboot", "u-boot", "boot", "kernel", "rootfs", "system", "app", "logo",
        "resource", "userdata", "data", "misc", "env", "dtb", "tee", "trustos", "spl"
    ]

    private static func partitionNames(_ bytes: [UInt8]) -> [String] {
        var hits: [String] = []
        let lower: [UInt8] = bytes.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
        for token in partitionTokens {
            let needle = [UInt8](token.utf8)
            var count = 0
            var i = 0
            let last = lower.count - needle.count
            while i <= last {
                if lower[i] == needle[0] {
                    var j = 1
                    while j < needle.count, lower[i + j] == needle[j] { j += 1 }
                    if j == needle.count {
                        count += 1
                        if count >= 2 { break }
                    }
                }
                i += 1
            }
            if count >= 2 { hits.append(token) }
        }
        return Array(hits.prefix(10))
    }

    /// 只读 ZIP 中央目录里的文件名，不解压。
    private static func zipEntryNames(_ data: Data) -> [String] {
        let bytes = [UInt8](data.prefix(4_194_304))
        var names: [String] = []
        var i = 0
        while i + 46 <= bytes.count {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x01, bytes[i + 3] == 0x02 {
                let nameLen = Int(bytes[i + 28]) | (Int(bytes[i + 29]) << 8)
                let extraLen = Int(bytes[i + 30]) | (Int(bytes[i + 31]) << 8)
                let commentLen = Int(bytes[i + 32]) | (Int(bytes[i + 33]) << 8)
                let start = i + 46
                if start + nameLen <= bytes.count, nameLen > 0 {
                    let nameBytes = Array(bytes[start..<(start + nameLen)])
                    if let name = String(bytes: nameBytes, encoding: .utf8), !name.isEmpty {
                        names.append(name)
                    }
                }
                i = start + nameLen + extraLen + commentLen
            } else {
                i += 1
            }
            if names.count >= 40 { break }
        }
        return names
    }

    private static func zipLooksLikeAudio(_ entries: [String]) -> Bool {
        guard !entries.isEmpty else { return false }
        let audioHints = ["audio", "voice", "sound", "pcm", "wav", "mp3", "audiofinished"]
        let joined = entries.joined(separator: "|").lowercased()
        return audioHints.contains { joined.contains($0) }
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 迷你 HTTP 固件服务
//
// ZEEWHO 的做法是手机起一个 HTTP 服务，仪表从手机拉升级包（FirmwareFileServer）。
// 这里同样只做「只读分发」，不主动向仪表写帧。

final class MiniHTTPServer: ObservableObject {
    enum ServerState: Equatable {
        case idle
        case starting
        case running(String)
        case failed(String)

        var text: String {
            switch self {
            case .idle: return "未启动"
            case .starting: return "启动中…"
            case .running(let url): return url
            case .failed(let message): return message
            }
        }

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    @Published private(set) var state: ServerState = .idle
    @Published private(set) var requestCount = 0
    @Published private(set) var lastRequest = "—"

    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "local.zynpj.diag.http")
    private var payload = Data()
    private var fileName = "firmware.bin"

    func start(port: UInt16, fileName: String, payload: Data) {
        stop()
        guard port > 0, payload.count > 0 else {
            publish(.failed("端口或固件包为空"))
            return
        }
        self.fileName = fileName
        self.payload = payload
        publish(.starting)

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            publish(.failed("端口 \(port) 无效"))
            return
        }

        do {
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let ip = diagWiFiIPv4Address() ?? "127.0.0.1"
                    let url = "http://\(ip):\(port)/\(fileName)"
                    self.publish(.running(url))
                    DiagnosticsLog.shared.append("ota", "HTTP 固件服务就绪：\(url)", tone: 1)
                case .failed(let error):
                    self.publish(.failed("监听失败：\(error.localizedDescription)"))
                    DiagnosticsLog.shared.append("ota", "HTTP 固件服务失败：\(error.localizedDescription)", tone: 3)
                case .waiting(let error):
                    self.publish(.failed("系统未放行本地网络：\(error.localizedDescription)"))
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
            DiagnosticsLog.shared.append("ota", "启动 HTTP 固件服务 :\(port)，文件 \(fileName) · \(DiagFormat.size(payload.count))")
        } catch {
            publish(.failed("无法启动服务：\(error.localizedDescription)"))
            DiagnosticsLog.shared.append("ota", "无法启动服务：\(error.localizedDescription)", tone: 3)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections { connection.cancel() }
        connections.removeAll()
        if case .idle = state { return }
        publish(.idle)
        DiagnosticsLog.shared.append("ota", "HTTP 固件服务已停止")
    }

    private func publish(_ next: ServerState) {
        DispatchQueue.main.async { self.state = next }
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.stateUpdateHandler = { state in
            if case .failed = state { connection.cancel() }
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            if accumulated.range(of: Data("\r\n\r\n".utf8)) != nil || isComplete || error != nil || accumulated.count >= 8192 {
                self.respond(connection, request: accumulated)
            } else {
                self.receive(connection, buffer: accumulated)
            }
        }
    }

    private func respond(_ connection: NWConnection, request: Data) {
        let head = String(data: request.prefix(4096), encoding: .utf8) ?? ""
        let firstLine = head.components(separatedBy: "\r\n").first ?? "?"
        let method = firstLine.split(separator: " ").first.map(String.init) ?? "GET"

        DispatchQueue.main.async {
            self.requestCount += 1
            self.lastRequest = "\(DiagFormat.time(Date()))  \(firstLine)"
        }
        DiagnosticsLog.shared.append("ota", "仪表请求 \(firstLine)")

        if method != "GET" && method != "HEAD" {
            send(connection, status: "405 Method Not Allowed", extra: "", body: Data())
            return
        }

        var start = 0
        var end = payload.count - 1
        var partial = false

        if let range = head.range(of: "Range: bytes=") {
            let value = head[range.upperBound...].prefix { $0 != "\r" && $0 != "\n" }
            let parts = value.split(separator: "-", omittingEmptySubsequences: false)
            if let first = parts.first, let s = Int(first) {
                start = max(0, min(s, payload.count - 1))
            }
            if parts.count > 1, let e = Int(parts[1]) {
                end = max(start, min(e, payload.count - 1))
            }
            partial = true
        }

        let length = max(0, end - start + 1)
        let body = method == "HEAD" ? Data() : payload.subdata(in: start..<(start + length))
        let rangeHeader = partial
            ? "Content-Range: bytes \(start)-\(end)/\(payload.count)\r\n"
            : ""

        send(connection, status: partial ? "206 Partial Content" : "200 OK", extra: rangeHeader, body: body, declaredLength: method == "HEAD" ? length : nil)
    }

    private func send(_ connection: NWConnection, status: String, extra: String, body: Data, declaredLength: Int? = nil) {
        let length = declaredLength ?? body.count
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: application/octet-stream\r\n"
        header += "Content-Length: \(length)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        header += "Content-Disposition: attachment; filename=\"\(fileName)\"\r\n"
        header += extra
        header += "Connection: close\r\n\r\n"

        var out = Data(header.utf8)
        out.append(body)

        connection.send(content: out, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
