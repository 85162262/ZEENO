import Foundation
import WebKit

/// 抖音推荐流登录态的本机存储。
///
/// - Cookie 与配套 User-Agent 只保存在钥匙串，不上传任何外部服务器；
/// - Go 核心只在本机 `127.0.0.1` 回环接口里使用这份 Cookie 请求抖音推荐流；
/// - User-Agent 固定为 Chrome/90 Windows，与 Go 核心 `a_bogus` 签名指纹保持一致，
///   登录 WebView 也用同一个 UA，避免「iPhone 网页登录 Cookie + 桌面签名」错配。
final class DouyinAccountStore {
    static let shared = DouyinAccountStore()

    /// 与 Go 核心 `apiUA` 完全一致（Chrome 90 / Windows）。
    static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.212 Safari/537.36"

    static let sessionDidChangeNotification = Notification.Name("DouyinAccountStore.sessionDidChange")

    private let keychain = KeychainStore.shared

    private init() {}

    var cookie: String {
        keychain.value(for: .douyinCookie) ?? ""
    }

    var userAgent: String {
        let saved = keychain.value(for: .douyinUserAgent) ?? ""
        return saved.isEmpty ? Self.webUserAgent : saved
    }

    var nickname: String {
        keychain.value(for: .douyinAccountName) ?? ""
    }

    var uid: String {
        keychain.value(for: .douyinAccountUID) ?? ""
    }

    var hasSession: Bool {
        Self.hasLoginCredential(cookie)
    }

    /// 设置页展示用的一行摘要。
    var summary: String {
        guard hasSession else { return "未登录" }
        if !nickname.isEmpty { return "已登录 · \(nickname)" }
        if !uid.isEmpty { return "已登录 · UID \(uid)" }
        return "已登录 · 待同步"
    }

    static func hasLoginCredential(_ rawCookie: String) -> Bool {
        let map = parse(rawCookie)
        for key in ["sessionid", "sessionid_ss", "sid_tt"] {
            if let value = map[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
               value.count >= 8,
               value.lowercased() != "undefined",
               value.lowercased() != "null" {
                return true
            }
        }
        return false
    }

    static func parse(_ rawCookie: String) -> [String: String] {
        var out: [String: String] = [:]
        for chunk in rawCookie.split(separator: ";", omittingEmptySubsequences: true) {
            guard let eq = chunk.firstIndex(of: "=") else { continue }
            let name = chunk[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = chunk[chunk.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !value.isEmpty {
                out[name] = value
            }
        }
        return out
    }

    /// 抓取到登录 Cookie 后立刻落钥匙串（即使核心同步暂时失败也不丢登录态）。
    func saveCredential(cookie: String, userAgent: String) {
        keychain.set(cookie, for: .douyinCookie)
        keychain.set(userAgent.isEmpty ? Self.webUserAgent : userAgent, for: .douyinUserAgent)
        notifyChange()
    }

    func updateProfile(nickname: String, uid: String, notify: Bool = true) {
        var changed = false
        if !nickname.isEmpty, nickname != self.nickname {
            keychain.set(nickname, for: .douyinAccountName)
            changed = true
        }
        if !uid.isEmpty, uid != self.uid {
            keychain.set(uid, for: .douyinAccountUID)
            changed = true
        }
        if changed && notify { notifyChange() }
    }

    func clear() {
        keychain.set(nil, for: .douyinCookie)
        keychain.set(nil, for: .douyinUserAgent)
        keychain.set(nil, for: .douyinAccountName)
        keychain.set(nil, for: .douyinAccountUID)
        notifyChange()
    }

    /// 清除内嵌登录 WebView 里保存的抖音 Cookie，避免退出后再次打开登录页被旧登录态自动接管。
    static func clearWebCookies(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        store.fetchDataRecords(ofTypes: [WKWebsiteDataTypeCookies]) { records in
            let targets = records.filter { $0.displayName.lowercased().contains("douyin") }
            guard !targets.isEmpty else {
                DispatchQueue.main.async { completion() }
                return
            }
            store.removeData(ofTypes: [WKWebsiteDataTypeCookies], for: targets) {
                DispatchQueue.main.async { completion() }
            }
        }
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: Self.sessionDidChangeNotification, object: self)
    }
}