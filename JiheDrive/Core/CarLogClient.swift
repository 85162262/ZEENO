import Foundation
import Darwin

/// 车机固件日志客户端：访问车机 18080 端口（zlink-logd 兼容协议），只读。
/// 兼容 `/logs`、`/api/logs`、`/` 列表入口；下载路径按 id 尝试 `/logs/<id>` 与 `/log/<id>`。
struct CarLogFile: Identifiable, Hashable {
    let id: String
    let name: String
    let size: Int64?
    let mtime: String?
}

enum CarLogError: LocalizedError {
    case badHost
    case http(Int)
    case invalidResponse(String)
    case tooLarge
    case noLogs

    var errorDescription: String? {
        switch self {
        case .badHost: return "车机地址不是合法的 IPv4 或主机名"
        case .http(let code): return "车机日志服务返回 HTTP \(code)"
        case .invalidResponse(let why): return "车机日志列表无法解析：\(why)"
        case .tooLarge: return "日志文件过大，已跳过"
        case .noLogs: return "车机上没有可下载的日志文件"
        }
    }
}

enum CarLogClient {
    static let port = 18080
    static let maxFileBytes = 4 * 1024 * 1024
    static let maxTotalBytes = 24 * 1024 * 1024

    /// 当前 Wi-Fi 网段推断车机地址：常见车机热点本机为 x.x.x.2，网关为 x.x.x.1。
    static func detectHost() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var candidates: [String] = []
        while let ptr = cursor {
            let interface = ptr.pointee
            cursor = interface.ifa_next
            guard let sa = interface.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(sa.pointee.sa_len)
            if getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !ip.hasPrefix("169.254.") && !ip.hasPrefix("127.") && !ip.hasPrefix("0.") {
                    candidates.append(ip)
                }
            }
        }
        for ip in candidates {
            let parts = ip.split(separator: ".")
            if parts.count == 4 { address = "\(parts[0]).\(parts[1]).\(parts[2]).1"; break }
        }
        return address
    }

    static func validHost(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.count <= 64 else { return false }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-")
        return host.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func request(host: String, path: String, timeout: TimeInterval = 4) async throws -> Data {
        guard validHost(host), let url = URL(string: "http://\(host):\(port)\(path)") else { throw CarLogError.badHost }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("close", forHTTPHeaderField: "Connection")
        req.setValue("ZEENO-iOS", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 2
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw CarLogError.http(status) }
        return data
    }

    static func list(host: String, timeout: TimeInterval = 4) async throws -> [CarLogFile] {
        var lastError: Error = CarLogError.noLogs
        for path in ["/logs", "/api/logs", "/"] {
            do {
                let data = try await request(host: host, path: path, timeout: timeout)
                if let files = parseList(data) {
                    return files
                }
                lastError = CarLogError.invalidResponse("非 JSON 或缺少文件字段")
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static func download(host: String, id: String, timeout: TimeInterval = 6) async throws -> Data {
        guard id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }), !id.contains(".."), !id.isEmpty else {
            throw CarLogError.invalidResponse("非法日志 ID")
        }
        var lastError: Error = CarLogError.http(404)
        for path in ["/logs/\(id)", "/log/\(id)", "/download/\(id)"] {
            do {
                let data = try await request(host: host, path: path, timeout: timeout)
                if data.count > maxFileBytes { throw CarLogError.tooLarge }
                return data
            } catch CarLogError.tooLarge {
                throw CarLogError.tooLarge
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func parseList(_ data: Data) -> [CarLogFile]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rawArray: [[String: Any]]?
        if let array = json as? [[String: Any]] {
            rawArray = array
        } else if let dict = json as? [String: Any] {
            if let files = dict["files"] as? [[String: Any]] {
                rawArray = files
            } else if let list = dict["list"] as? [[String: Any]] {
                rawArray = list
            } else if let logs = dict["logs"] as? [[String: Any]] {
                rawArray = logs
            } else if let nested = dict["data"] as? [String: Any] {
                rawArray = (nested["files"] as? [[String: Any]]) ?? (nested["list"] as? [[String: Any]])
            } else if let nestedArray = dict["data"] as? [[String: Any]] {
                rawArray = nestedArray
            } else {
                rawArray = nil
            }
        } else {
            rawArray = nil
        }
        guard let rows = rawArray else { return nil }
        var out: [CarLogFile] = []
        for row in rows {
            let id = stringValue(row["id"] ?? row["name"] ?? row["file"] ?? row["path"])
            guard !id.isEmpty else { continue }
            let name = stringValue(row["name"] ?? row["filename"] ?? row["file"] ?? id)
            let size = int64Value(row["size"] ?? row["bytes"] ?? row["length"])
            let mtime = stringValue(row["mtime"] ?? row["modified"] ?? row["time"] ?? row["date"])
            out.append(CarLogFile(id: id, name: name, size: size, mtime: mtime))
        }
        return out
    }

    private static func stringValue(_ raw: Any?) -> String {
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let n = raw as? NSNumber { return n.int64Value }
        if let s = raw as? String { return Int64(s) }
        return nil
    }
}
