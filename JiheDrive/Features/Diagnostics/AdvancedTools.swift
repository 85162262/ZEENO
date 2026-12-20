import Combine
import Foundation
import Network

// MARK: - 镜像通道调试中枢
//
// ZEEWHO 0.0.16 的 `_MirrorControlDebugPage` 直接观察 P2C 控制帧：
// `0x20590`（mirrorControl，JSON {"control":1/0}）、`0x20430`（round-screen mirror position）
// 以及 `openFTPResult`。这里把 ZeehoConnection 的反向控制通道暴露给调试页，
// 既能看真实收发，也能手发一帧做对照。

final class MirrorDebugHub: ObservableObject {
    struct Frame: Identifiable {
        let id = UUID()
        let date: Date
        let direction: String       // RX / TX
        let command: UInt32
        let payload: Data

        var commandText: String { String(format: "0x%08X", command) }
        var payloadText: String {
            if let object = try? JSONSerialization.jsonObject(with: payload),
               let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return payload.map { String(format: "%02X", $0) }.joined(separator: " ")
        }
    }

    static let shared = MirrorDebugHub()

    @Published private(set) var frames: [Frame] = []
    @Published private(set) var attached = false
    @Published private(set) var lastError: String?

    private let lock = NSLock()
    private var sender: ((UInt32, Data) -> Bool)?

    private init() {}

    func attach(_ send: @escaping (UInt32, Data) -> Bool) {
        lock.lock()
        sender = send
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.attached = true
            self.lastError = nil
        }
    }

    func detach() {
        lock.lock()
        sender = nil
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.attached = false }
    }

    func observe(direction: String, command: UInt32, payload: Data) {
        let frame = Frame(date: Date(), direction: direction, command: command, payload: payload)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frames.append(frame)
            if self.frames.count > 300 {
                self.frames.removeFirst(self.frames.count - 300) }
        }
    }

    func send(command: UInt32, payload: Data) -> Bool {
        lock.lock()
        let sender = self.sender
        lock.unlock()
        guard let sender else {
            DispatchQueue.main.async { [weak self] in self?.lastError = "镜像通道未建立：先开始投屏，等仪表回连控制端口" }
            return false
        }
        let ok = sender(command, payload)
        if ok {
            observe(direction: "TX", command: command, payload: payload)
            DispatchQueue.main.async { [weak self] in self?.lastError = nil }
        } else {
            DispatchQueue.main.async { [weak self] in self?.lastError = "发送失败：控制通道已断开或写入超时" }
        }
        return ok
    }

    func sendJSON(command: UInt32, object: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            DispatchQueue.main.async { [weak self] in self?.lastError = "JSON 序列化失败" }
            return false
        }
        return send(command: command, payload: data)
    }

    func clear() {
        frames.removeAll()
        lastError = nil
    }
}

// MARK: - 本机固件 HTTP 服务器（P2P 固件升级）
//
// ZEEWHO 的 `FirmwareFileServer` 提供：
//   GET /mmi_upgrade_files.txt   仪表拉取的清单
//   GET /                         <h1>Firmware Package</h1>
//   GET /<file>                   固件本体
// 启动后通过 P2C 控制帧 `openFTPResult` 通知仪表“文件服务就绪”。
// 这里按同一套路径实现，仪表请求会全部写进请求日志，便于确认它到底拉没拉。

final class FirmwareHTTPServer: ObservableObject {
    static let shared = FirmwareHTTPServer()

    @Published private(set) var running = false
    @Published private(set) var port: UInt16 = 8080
    @Published private(set) var addressText = ""
    @Published private(set) var fileName = ""
    @Published private(set) var fileSize = 0
    @Published private(set) var requests: [String] = []
    @Published private(set) var lastError: String?

    private var listener: NWListener?
    private var fileData: Data?
    private var fileURL: URL?
    private let queue = DispatchQueue(label: "local.zynpj.firmware.server")
    private let startedAt = Date()

    private init() {}

    var manifestURL: String {
        addressText.isEmpty ? "" : "\(addressText)/mmi_upgrade_files.txt"
    }

    func start(fileURL: URL, port: UInt16) throws {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "firmware.server", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "端口号无效"])
        }
        let secured = fileURL.startAccessingSecurityScopedResource()
        defer { if secured { fileURL.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        guard !data.isEmpty else {
            throw NSError(domain: "firmware.server", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "固件文件为空"])
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: nwPort)
        self.listener = listener
        self.fileData = data
        self.fileURL = fileURL
        self.port = port
        self.fileName = fileURL.lastPathComponent
        self.fileSize = data.count
        self.requests = []
        self.lastError = nil

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let ip = diagWiFiIPv4Address() ?? "本机IP"
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.addressText = "http://\(ip):\(port)"
                    self.running = true
                }
                DiagnosticsLog.shared.append("p2p", "文件服务器已启动: \(self.addressText)/mmi_upgrade_files.txt", tone: 1)
            case .failed(let error):
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.running = false
                    self.lastError = "文件服务器启动失败: \(error.localizedDescription)"
                }
                DiagnosticsLog.shared.append("p2p", "启动文件服务器失败: \(error.localizedDescription)", tone: 3)
                self.stop()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.running = false
            self.addressText = ""
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, accumulated: Data())
    }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = accumulated
            if let data { buffer.append(data) }
            if let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: buffer.startIndex..<headerRange.lowerBound)
                self.route(connection, header: headerData)
                return
            }
            if isComplete || error != nil || buffer.count > 128 * 1024 {
                connection.cancel()
                return
            }
            self.receive(connection, accumulated: buffer)
        }
    }

    private func route(_ connection: NWConnection, header: Data) {
        guard let text = String(data: header, encoding: .utf8),
              let first = text.components(separatedBy: "\r\n").first else {
            respond(connection, status: "400 Bad Request", body: Data("Bad Request".utf8),
                    contentType: "text/plain; charset=utf-8")
            return
        }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else {
            respond(connection, status: "400 Bad Request", body: Data("Bad Request".utf8),
                    contentType: "text/plain; charset=utf-8")
            return
        }
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath
        let decoded = path.removingPercentEncoding ?? path
        let peer = connection.endpoint.debugDescription
        let entry = "\(Self.clock()) \(peer) \(first)"
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.requests.append(entry)
            if self.requests.count > 200 { self.requests.removeFirst(self.requests.count - 200) }
        }
        DiagnosticsLog.shared.append("p2p", "仪表请求: \(first)", tone: 1)

        switch decoded {
        case "/", "/index.html":
            let html = """
            <!DOCTYPE html><html><head><meta charset="utf-8"><title>Firmware Files</title></head>\
            <body><h1>Firmware Package</h1><ul>\
            <li><a href="/\(escapeHTML(fileName))">\(escapeHTML(fileName))</a></li>\
            </ul></body></html>
            """
            respond(connection, status: "200 OK", body: Data(html.utf8),
                    contentType: "text/html; charset=utf-8")
        case "/mmi_upgrade_files.txt":
            let manifest = "\(fileName)\n"
            respond(connection, status: "200 OK", body: Data(manifest.utf8),
                    contentType: "text/plain; charset=utf-8")
        default:
            if decoded == "/\(fileName)" || decoded == "/\(fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName)" {
                sendFile(connection)
            } else {
                respond(connection, status: "404 Not Found", body: Data("Not Found".utf8),
                        contentType: "text/plain; charset=utf-8")
            }
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: Data, contentType: String) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n"
        header += "Access-Control-Allow-Origin: *\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in
            connection.send(content: body, completion: .contentProcessed { _ in
                connection.cancel()
            })
        })
    }

    private func sendFile(_ connection: NWConnection) {
        guard let data = fileData else {
            respond(connection, status: "500 Internal Server Error", body: Data("No file".utf8),
                    contentType: "text/plain; charset=utf-8")
            return
        }
        var header = "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: application/octet-stream\r\n"
        header += "Content-Length: \(data.count)\r\n"
        header += "Content-Disposition: attachment; filename=\"\(fileName)\"\r\n"
        header += "Connection: close\r\n"
        header += "Access-Control-Allow-Origin: *\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else { connection.cancel(); return }
            self?.sendChunk(connection, data: data, offset: 0)
        })
    }

    private func sendChunk(_ connection: NWConnection, data: Data, offset: Int) {
        let chunkSize = 1 << 20
        let end = min(offset + chunkSize, data.count)
        let chunk = data.subdata(in: offset..<end)
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard error == nil else { connection.cancel(); return }
            if end >= data.count {
                connection.cancel()
            } else {
                self?.sendChunk(connection, data: data, offset: end)
            }
        })
    }

    private static func clock() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - 固件备份检测
//
// ZEEWHO 的原文很明确：
//   发现 Telnet 入口，但仍需有效账号及 root 权限后才能读取 NAND。
//   发现无线 ADB，但仍需验证授权与 root 权限后才能读取 NAND。
//   未发现无线 shell；现有 App 协议不能读取 Raw NAND/UBI，暂不可直接备份。
// 所以这页做的不是“导出固件”，而是探测候选入口并给出能力结论，绝不伪造 Dump。

struct BackupPortResult: Identifiable {
    let id = UUID()
    let port: UInt16
    let service: String
    let ok: Bool
    let latency: Double
    let detail: String
}

enum BackupProbeEngine {
    static let ports: [(UInt16, String)] = [
        (23, "Telnet"),
        (5555, "ADB"),
        (10086, "Key OTA"),
        (8080, "HTTP 文件服务"),
        (80, "HTTP")
    ]

    static func verdict(from results: [BackupPortResult]) -> String {
        let telnet = results.contains { $0.port == 23 && $0.ok }
        let adb = results.contains { $0.port == 5555 && $0.ok }
        if telnet && adb {
            return "发现 Telnet 与无线 ADB 入口，但仍需有效账号、ADB 授权及 root 权限后才能读取 NAND。"
        }
        if telnet {
            return "发现 Telnet 入口，但仍需有效账号及 root 权限后才能读取 NAND。"
        }
        if adb {
            return "发现无线 ADB，但仍需验证授权与 root 权限后才能读取 NAND。"
        }
        return "未发现无线 shell；现有 App 协议不能读取 Raw NAND/UBI，暂不可直接备份。"
    }
}
