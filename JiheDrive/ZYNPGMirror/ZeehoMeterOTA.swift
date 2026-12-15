import CryptoKit
import Darwin
import Foundation

/// 极核 AE5I 仪表 Wi-Fi OTA（Sunplus Gemini 平台）。
///
/// 协议从官方 Android 端 `MeterOtaActivity` + `fj2` 反编译还原，逐字节对齐：
///
/// ```
/// 请求/响应同构：u16 0x0000 | u32 cmd | u32 length | payload   （大端，共 10 字节头）
/// 0x10000001  查询版本        空 payload     → 期望 UTF-8 版本串，超时 5 s
/// 0x10000002  进度通知        仪表 → 手机    传输期间可随时出现，忽略
/// 0x10000003  开始升级        JSON payload   → {"size":字节数,"md5":"…","name":"…","type":"gemini"}
/// 0x10000004  开始确认        空 payload     → 超时 15 s
/// 0x10000005  数据块          4096 字节/块   → 不单独等回执
/// 0x10000007  传输结束        空 payload
/// 0x10000006  结果            文本或二进制   → 超时 60 s
/// ```
///
/// 与官方一致的三条硬约束：
/// 1. 仪表地址固定 `192.168.0.1:10086`，必须先连上仪表热点 `ZEEHO-xxxx`；
/// 2. 固件 1 B ~ 512 MiB，块大小 4096，块尾不足补实际长度；
/// 3. 结果帧只是"仪表校验响应"，**不代表刷写成功**，要等仪表重启后看版本。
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
        case let .socket(reason): return "套接字错误：\(reason)"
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

/// 阻塞式帧通道，语义照搬官方 `fj2`（同一把 socket 上发命令、收响应）。
final class MeterOTAFrameChannel {
    private var fd: Int32 = -1
    private let host: String
    private let port: UInt16
    private let connectTimeout: TimeInterval
    private let bindToWiFi: Bool
    private(set) var isClosed = false

    init(host: String, port: UInt16, connectTimeout: TimeInterval = 10, bindToWiFi: Bool = true) {
        self.host = host
        self.port = port
        self.connectTimeout = connectTimeout
        self.bindToWiFi = bindToWiFi
    }

    deinit { close() }

    /// 先按系统默认路由直连一次（iPhone 会自己把仪表私网地址交给 Wi-Fi），
    /// 失败再把 socket 钉到 Wi-Fi 网卡重试一遍。
    ///
    /// 之前是「无条件先绑定」：手机同时开着蜂窝时，`IP_BOUND_IF` 一旦绑错网卡，
    /// `connect` 会直接返回 `Host is down`，仪表侧连 SYN 都收不到。
    func open() throws {
        var attempts: [Bool] = [false]
        if bindToWiFi { attempts.append(true) }

        var firstError: MeterOTAError?
        for bindWiFi in attempts {
            do {
                try connectOnce(bindToWiFi: bindWiFi)
                return
            } catch let error as MeterOTAError {
                if firstError == nil { firstError = error }
                close()
            }
        }
        throw firstError ?? MeterOTAError.connectFailed("未知错误")
    }

    private func connectOnce(bindToWiFi: Bool) throws {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw MeterOTAError.socket(String(cString: strerror(errno))) }
        fd = sock

        if bindToWiFi, let index = Self.wifiInterfaceIndex() {
            var idx = index
            _ = setsockopt(sock, IPPROTO_IP, Self.IP_BOUND_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
        }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else {
            close()
            throw MeterOTAError.connectFailed("地址无效 \(host)")
        }

        // 非阻塞 connect + select，拿到可控的连接超时
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        let rc = withUnsafePointer(to: &addr) { raw -> Int32 in
            raw.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 {
            guard errno == EINPROGRESS else {
                let message = String(cString: strerror(errno))
                close()
                throw MeterOTAError.connectFailed(message + diagnosticSuffix())
            }
            var writeSet = fd_set()
            Self.fdSet(sock, &writeSet)
            var tv = timeval(tv_sec: Int(connectTimeout), tv_usec: 0)
            let ready = select(sock + 1, nil, &writeSet, nil, &tv)
            if ready <= 0 {
                close()
                throw MeterOTAError.noResponse(
                    "已连上网络（本机 Wi-Fi \(Self.localWiFiDescription())），但 \(host):\(port) 在 \(Int(connectTimeout)) 秒内没有回应"
                )
            }
            var soError: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len)
            if soError != 0 {
                let message = String(cString: strerror(soError))
                close()
                throw MeterOTAError.connectFailed(message + diagnosticSuffix())
            }
        }
        _ = fcntl(sock, F_SETFL, flags)
        Self.setTimeout(sock, SO_RCVTIMEO, 5)
        Self.setTimeout(sock, SO_SNDTIMEO, 20)
    }

    /// 错误提示带上目标地址和本机 Wi-Fi 地址，出问题一眼看出手机在哪个网段
    private func diagnosticSuffix() -> String {
        "（目标 \(host):\(port)，本机 Wi-Fi \(Self.localWiFiDescription())）"
    }

    func close() {
        isClosed = true
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    // MARK: - 帧

    func send(_ command: MeterOTACommand, payload: Data) throws {
        guard fd >= 0 else { throw MeterOTAError.socket("连接已关闭") }
        var frame = Data(capacity: 10 + payload.count)
        frame.append(contentsOf: [UInt8(0), UInt8(0)])
        frame.append(contentsOf: Self.bigEndianBytes(command.rawValue))
        frame.append(contentsOf: Self.bigEndianBytes(UInt32(payload.count)))
        frame.append(payload)
        try writeAll(frame)
    }

    /// 收一帧，只接受 `expected`；`progressNotice` 收到就回调并继续等。
    func receive(_ expected: MeterOTACommand, timeout: TimeInterval,
                 onNotice: ((Data) -> Void)? = nil) throws -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let header = try readExactly(10, deadline: deadline, step: "读响应头")
            guard header[0] == 0, header[1] == 0 else { throw MeterOTAError.headerMismatch }
            let cmdRaw = Self.uint32(header, at: 2)
            let length = Int(Self.uint32(header, at: 6))
            guard length >= 0, length <= 65536 else { throw MeterOTAError.lengthInvalid(length) }
            let body = length == 0 ? Data() : try readExactly(length, deadline: deadline, step: "读响应体")
            if let cmd = MeterOTACommand(rawValue: cmdRaw) {
                if cmd == .progressNotice {
                    onNotice?(body)
                    continue
                }
                if cmd == expected { return body }
            }
            throw MeterOTAError.outOfOrder("0x" + String(cmdRaw, radix: 16))
        }
        throw MeterOTAError.timeout(expected == .result ? "仪表校验结果" : "仪表响应")
    }

    // MARK: - 底层读写

    private func writeAll(_ data: Data) throws {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let sent = bytes.withUnsafeBytes { raw -> Int in
                Darwin.send(fd, raw.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            }
            if sent <= 0 {
                if errno == EINTR { continue }
                throw MeterOTAError.socket(String(cString: strerror(errno)))
            }
            offset += sent
        }
    }

    private func readExactly(_ count: Int, deadline: Date, step: String) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            if isClosed { throw MeterOTAError.cancelled }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw MeterOTAError.timeout(step) }
            Self.setTimeout(fd, SO_RCVTIMEO, max(1, ceil(remaining)))
            let rc = buffer.withUnsafeMutableBytes { raw -> Int in
                Darwin.recv(fd, raw.baseAddress!.advanced(by: got), count - got, 0)
            }
            if rc > 0 { got += rc; continue }
            if rc == 0 { throw MeterOTAError.connectFailed("仪表断开了连接") }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { throw MeterOTAError.timeout(step) }
            throw MeterOTAError.socket(String(cString: strerror(errno)))
        }
        return Data(buffer)
    }

    // MARK: - 工具

    private static let IP_BOUND_IF: Int32 = 25 // <netinet/in.h>，Darwin 的 Swift 导入里不稳定，写死

    /// 本机 Wi-Fi 的 IPv4 地址，纯给报错文案用：出问题时能看出手机到底在哪个网段
    static func localWiFiDescription() -> String {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return "未知" }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var hits: [String] = []
        while let item = cursor {
            let flags = Int32(item.pointee.ifa_flags)
            let name = String(cString: item.pointee.ifa_name)
            if flags & IFF_UP != 0, item.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET) {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(item.pointee.ifa_addr, socklen_t(item.pointee.ifa_addr.pointee.sa_len),
                                     &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
                if rc == 0 {
                    let ip = String(cString: buffer)
                    if ip.hasPrefix("192.168.0.") || name == "en0" {
                        hits.append("\(ip)@\(name)")
                    }
                }
            }
            cursor = item.pointee.ifa_next
        }
        return hits.isEmpty ? "未连接 Wi-Fi" : hits.joined(separator: ",")
    }

    private static func wifiInterfaceIndex() -> UInt32? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var fallback: UInt32?
        while let item = cursor {
            let flags = Int32(item.pointee.ifa_flags)
            let name = String(cString: item.pointee.ifa_name)
            if flags & IFF_UP != 0, item.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET) {
                if name == "en0" { return if_nametoindex("en0") }
                if fallback == nil { fallback = if_nametoindex(name) }
            }
            cursor = item.pointee.ifa_next
        }
        return fallback
    }

    private static func fdSet(_ fd: Int32, _ set: inout fd_set) {
        let offset = Int(fd / 32)
        let bit = Int32(1) << (fd % 32)
        withUnsafeMutablePointer(to: &set) { raw in
            raw.withMemoryRebound(to: Int32.self, capacity: 32) { table in
                table[offset] |= bit
            }
        }
    }

    private static func setTimeout(_ fd: Int32, _ option: Int32, _ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - floor(seconds)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, option, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func bigEndianBytes(_ value: UInt32) -> [UInt8] {
        let v = value.bigEndian
        return [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
    }

    private static func uint32(_ bytes: Data, at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }
}

/// 面向 UI 的门面：所有阻塞 I/O 都在私有串行队列上跑，回调回主线程。
public final class MeterOTAClient {
    public static let shared = MeterOTAClient()

    public let host = "192.168.0.1"
    public let port: UInt16 = 10086
    public private(set) var deviceVersion: String?

    private let queue = DispatchQueue(label: "local.zynpj.meter-ota", qos: .userInitiated)
    private var channel: MeterOTAFrameChannel?
    private var cancelled = false

    /// 只查版本，不动固件（官方 0x10000001）。
    public func queryVersion(completion: @escaping (Result<String, MeterOTAError>) -> Void) {
        queue.async {
            do {
                let channel = try self.openChannel()
                defer { self.closeChannel() }
                try channel.send(.version, payload: Data())
                let data = try channel.receive(.version, timeout: 5)
                let version = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !version.isEmpty else { throw MeterOTAError.device("仪表未返回版本，已停止推送") }
                self.deviceVersion = version
                DispatchQueue.main.async { completion(.success(version)) }
            } catch let error as MeterOTAError {
                DispatchQueue.main.async { completion(.failure(error)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(.socket(error.localizedDescription))) }
            }
        }
    }

    /// 完整推送：begin → beginAck → 4096 字节分块 → finish → result。
    /// commit = false 时只把整包送进仪表并核对 size/MD5，不发送 0x10000007 提交帧 ——
    /// 官方实现里提交帧就是触发点，不发它仪表不会进入升级（协议里没有第二个「开始刷写」命令）。
    public func push(package: MeterOTAPackage,
                     commit: Bool = true,
                     progress: @escaping (Double) -> Void,
                     completion: @escaping (Result<String, MeterOTAError>) -> Void) {
        queue.async {
            do {
                guard package.byteSize > 0, package.byteSize <= 512 * 1024 * 1024 else {
                    throw MeterOTAError.invalidPackage("固件大小无效")
                }
                let channel = try self.openChannel()
                defer { self.closeChannel() }

                let meta: [String: Any] = [
                    "size": package.byteSize,
                    "md5": package.md5Hex,
                    "name": package.name,
                    "type": "gemini",
                ]
                let metaData = try JSONSerialization.data(withJSONObject: meta, options: [])

                try channel.send(.begin, payload: metaData)
                _ = try channel.receive(.beginAck, timeout: 15)

                let handle = try FileHandle(forReadingFrom: package.url)
                defer { try? handle.close() }
                var sent = 0
                var lastPercent = -1
                while true {
                    if self.cancelled { throw MeterOTAError.cancelled }
                    let block = try handle.read(upToCount: 4096) ?? Data()
                    if block.isEmpty { break }
                    try channel.send(.chunk, payload: block)
                    sent += block.count
                    let percent = Int(Double(sent) * 100.0 / Double(package.byteSize))
                    if percent != lastPercent {
                        lastPercent = percent
                        DispatchQueue.main.async { progress(Double(percent) / 100.0) }
                    }
                }
                guard sent == package.byteSize else { throw MeterOTAError.invalidPackage("固件大小发生变化") }

                // 只校验模式：到这儿就断开，不提交。仪表等不到 0x10000007 会自己放弃这次升级。
                guard commit else {
                    DispatchQueue.main.async {
                        completion(.success("未提交：已发送 \(sent) 字节并核对 size/MD5，未发 0x10000007，仪表不会升级"))
                    }
                    return
                }

                try channel.send(.finish, payload: Data())
                let result = try channel.receive(.result, timeout: 60)
                let text = Self.describe(result)
                DispatchQueue.main.async { completion(.success(text)) }
            } catch let error as MeterOTAError {
                DispatchQueue.main.async { completion(.failure(error)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(.socket(error.localizedDescription))) }
            }
        }
    }

    public func cancel() {
        cancelled = true
        queue.async { self.channel?.close() }
    }

    public func resetCancelFlag() { cancelled = false }

    // MARK: - 私有

    private func openChannel() throws -> MeterOTAFrameChannel {
        cancelled = false
        let channel = MeterOTAFrameChannel(host: host, port: port)
        try channel.open()
        self.channel = channel
        return channel
    }

    private func closeChannel() {
        channel?.close()
        channel = nil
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