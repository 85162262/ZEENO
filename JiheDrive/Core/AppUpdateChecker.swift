import Foundation
import UIKit

/// 远端发布信息（AltStore 软件源或 GitHub Release）。
struct AppUpdateInfo: Sendable {
    let version: String
    let build: String?
    let downloadURL: URL
    let notes: String?

    var versionDisplay: String {
        if let build, !build.isEmpty { return "\(version)（build \(build)）" }
        return version
    }
}

enum AppUpdateError: LocalizedError {
    case badPayload
    case badStatus(Int)
    case serverMessage(String)
    case allChannelsFailed([String])

    var errorDescription: String? {
        switch self {
        case .badPayload:
            return "返回数据格式不对"
        case .badStatus(let code):
            return "HTTP \(code)"
        case .serverMessage(let text):
            return text
        case .allChannelsFailed(let reasons):
            return reasons.isEmpty ? "网络请求失败" : reasons.joined(separator: "；")
        }
    }
}

/// 软件更新检查：不再只依赖 api.github.com（国内网络经常超时/被限流），
/// 依次并行尝试 jsDelivr CDN、Fastly CDN、raw.githubusercontent 与 GitHub API，
/// 谁先返回合法结果就用谁。
enum AppUpdateChecker {
    static let repo = "85162262/ZEENO"
    static let bundleID = "local.zynpj.jihe"
    static let sourceURLString = "https://raw.githubusercontent.com/85162262/ZEENO/main/altstore-source.json"
    static let releasePageString = "https://github.com/85162262/ZEENO/releases/latest"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    static var currentDisplay: String {
        "\(currentVersion)（build \(currentBuild)）"
    }

    private enum ChannelKind: Sendable {
        case altstoreSource
        case githubReleaseAPI
    }

    private struct Channel: Sendable {
        let name: String
        let kind: ChannelKind
        let url: URL
    }

    private static func channels() -> [Channel] {
        // 每 5 分钟换一次 query，避免 CDN 缓存住旧版本。
        let bucket = Int(Date().timeIntervalSince1970 / 300)
        var list: [Channel] = []
        let jsd = "https://cdn.jsdelivr.net/gh/\(repo)@main/altstore-source.json?t=\(bucket)"
        let fastly = "https://fastly.jsdelivr.net/gh/\(repo)@main/altstore-source.json?t=\(bucket)"
        let raw = "https://raw.githubusercontent.com/\(repo)/main/altstore-source.json?t=\(bucket)"
        let api = "https://api.github.com/repos/\(repo)/releases/latest"
        if let u = URL(string: jsd) { list.append(Channel(name: "jsDelivr", kind: .altstoreSource, url: u)) }
        if let u = URL(string: fastly) { list.append(Channel(name: "Fastly", kind: .altstoreSource, url: u)) }
        if let u = URL(string: raw) { list.append(Channel(name: "GitHub Raw", kind: .altstoreSource, url: u)) }
        if let u = URL(string: api) { list.append(Channel(name: "GitHub API", kind: .githubReleaseAPI, url: u)) }
        return list
    }

    static func fetchLatest() async throws -> AppUpdateInfo {
        try await withThrowingTaskGroup(of: Result<AppUpdateInfo, AppUpdateError>.self) { group in
            for channel in channels() {
                group.addTask { await fetch(channel: channel) }
            }
            var failures: [String] = []
            while let result = try await group.next() {
                switch result {
                case .success(let info):
                    group.cancelAll()
                    return info
                case .failure(let error):
                    failures.append(error.localizedDescription)
                }
            }
            throw AppUpdateError.allChannelsFailed(failures)
        }
    }

    private static func fetch(channel: Channel) async -> Result<AppUpdateInfo, AppUpdateError> {
        do {
            var request = URLRequest(url: GitHubProxyManager.shared.rewrittenURL(from: channel.url))
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("ZEENO/\(currentVersion) (iOS)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw AppUpdateError.badStatus(http.statusCode)
            }
            let info = try parse(data: data, kind: channel.kind)
            return .success(info)
        } catch {
            let reason = (error as? AppUpdateError)?.errorDescription ?? error.localizedDescription
            return .failure(AppUpdateError.allChannelsFailed(["\(channel.name): \(reason)"]))
        }
    }

    private static func parse(data: Data, kind: ChannelKind) throws -> AppUpdateInfo {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppUpdateError.badPayload
        }
        switch kind {
        case .altstoreSource:
            guard let apps = root["apps"] as? [[String: Any]],
                  let app = apps.first(where: { ($0["bundleIdentifier"] as? String) == bundleID }) ?? apps.first,
                  let versions = app["versions"] as? [[String: Any]], !versions.isEmpty else {
                throw AppUpdateError.badPayload
            }
            let candidates: [AppUpdateInfo] = versions.compactMap { entry in
                guard let version = entry["version"] as? String,
                      let urlString = entry["downloadURL"] as? String,
                      let url = URL(string: urlString) else { return nil }
                let build: String?
                if let s = entry["buildVersion"] as? String {
                    build = s
                } else if let n = entry["buildVersion"] as? NSNumber {
                    build = n.stringValue
                } else {
                    build = nil
                }
                return AppUpdateInfo(version: version, build: build, downloadURL: url,
                                     notes: entry["localizedDescription"] as? String)
            }
            guard let best = candidates.max(by: { a, b in
                compareVersion(a.version, b.version) < 0 ||
                (compareVersion(a.version, b.version) == 0 && (Int(a.build ?? "0") ?? 0) < (Int(b.build ?? "0") ?? 0))
            }) else { throw AppUpdateError.badPayload }
            return best

        case .githubReleaseAPI:
            guard let tag = root["tag_name"] as? String, !tag.isEmpty else {
                if let message = root["message"] as? String {
                    throw AppUpdateError.serverMessage(message)
                }
                throw AppUpdateError.badPayload
            }
            let version = tag.replacingOccurrences(of: "v", with: "")
            let assets = root["assets"] as? [[String: Any]] ?? []
            let ipa = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".ipa") == true })
            let urlString = ipa?["browser_download_url"] as? String
                ?? "https://github.com/\(repo)/releases/download/\(tag)/ZEENO-\(version)-unsigned.ipa"
            guard let url = URL(string: urlString) else { throw AppUpdateError.badPayload }
            return AppUpdateInfo(version: version, build: nil, downloadURL: url, notes: root["body"] as? String)
        }
    }

    static func isRemoteNewer(version: String, build: String?,
                              localVersion: String = currentVersion,
                              localBuild: String = currentBuild) -> Bool {
        let cmp = compareVersion(version, localVersion)
        if cmp != 0 { return cmp > 0 }
        if let build, let rb = Int(build), let lb = Int(localBuild) {
            return rb > lb
        }
        return false
    }

    private static func compareVersion(_ lhs: String, _ rhs: String) -> Int {
        let a = lhs.split(separator: ".").compactMap { Int($0) }
        let b = rhs.split(separator: ".").compactMap { Int($0) }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }
}

/// 更新提示：进 App 自动查一次（有节流），系统诊断里手动点也走这里，统一用 UIKit 弹框，
/// 这样无论当前是否已经弹出 SwiftUI 页面 / Sheet 都能盖在最上层。
@MainActor
final class AppUpdatePrompt {
    static let shared = AppUpdatePrompt()

    enum ManualResult {
        case newer(String)
        case upToDate(String)
        case failed(String)
    }

    private let lastAutoCheckKey = "appUpdate.lastAutoCheckAt"
    private let promptedKey = "appUpdate.lastPromptedVersion"
    private let autoCheckInterval: TimeInterval = 6 * 3600

    private init() {}

    /// 冷启动自动检查：6 小时内最多查一次；同一版本只自动弹一次框，不反复打扰。
    func checkOnLaunchIfNeeded() async {
        let defaults = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        let last = defaults.double(forKey: lastAutoCheckKey)
        if last > 0, now - last < autoCheckInterval { return }
        defaults.set(now, forKey: lastAutoCheckKey)

        do {
            let remote = try await AppUpdateChecker.fetchLatest()
            let newer = AppUpdateChecker.isRemoteNewer(version: remote.version, build: remote.build)
            NSLog("[ZEENO][update] 自动检查：本地 %@，远端 %@", AppUpdateChecker.currentDisplay, remote.versionDisplay)
            guard newer else { return }
            let key = "\(remote.version)-\(remote.build ?? "")"
            if defaults.string(forKey: promptedKey) == key { return }
            defaults.set(key, forKey: promptedKey)
            presentUpdateAlert(remote)
        } catch {
            NSLog("[ZEENO][update] 自动检查失败：%@", error.localizedDescription)
        }
    }

    /// 系统诊断里手动点「软件更新」。
    func checkManually() async -> ManualResult {
        do {
            let remote = try await AppUpdateChecker.fetchLatest()
            let newer = AppUpdateChecker.isRemoteNewer(version: remote.version, build: remote.build)
            DiagnosticsLog.shared.append("update",
                "检查更新：本地 \(AppUpdateChecker.currentDisplay)，远端 \(remote.versionDisplay)",
                tone: newer ? 2 : 1)
            if newer {
                presentUpdateAlert(remote)
                return .newer("有新版本 v\(remote.version)")
            } else {
                presentUpToDateAlert()
                return .upToDate("已是最新 \(AppUpdateChecker.currentVersion)")
            }
        } catch {
            DiagnosticsLog.shared.append("update", "检查更新失败：\(error.localizedDescription)", tone: 3)
            presentFailureAlert(error)
            return .failed("检查失败")
        }
    }

    // MARK: - 弹框

    private func presentUpdateAlert(_ info: AppUpdateInfo) {
        let msg = """
        当前版本：\(AppUpdateChecker.currentDisplay)
        最新版本：\(info.versionDisplay)

        IPA 下载地址：
        \(info.downloadURL.absoluteString)

        AltStore / SideStore 软件源：
        \(AppUpdateChecker.sourceURLString)
        在软件源页面点 + 粘贴上面的地址即可添加，之后可一键更新。
        """
        let alert = UIAlertController(title: "发现新版本 ZEENO \(info.version)", message: msg, preferredStyle: .alert)
        let downloadURL = info.downloadURL
        alert.addAction(UIAlertAction(title: "打开下载地址", style: .default) { _ in
            Task { @MainActor in UIApplication.shared.open(downloadURL) }
        })
        alert.addAction(UIAlertAction(title: "复制下载地址", style: .default) { _ in
            Task { @MainActor in self.copyToPasteboard(downloadURL.absoluteString, label: "下载地址") }
        })
        alert.addAction(UIAlertAction(title: "复制软件源", style: .default) { _ in
            Task { @MainActor in self.copyToPasteboard(AppUpdateChecker.sourceURLString, label: "软件源地址") }
        })
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        topViewController()?.present(alert, animated: true)
    }

    private func presentUpToDateAlert() {
        let msg = """
        当前版本：\(AppUpdateChecker.currentDisplay)
        已是最新版本。

        软件源：
        \(AppUpdateChecker.sourceURLString)
        在 AltStore / SideStore 的软件源页面点 + 粘贴上面的地址即可添加。
        """
        let alert = UIAlertController(title: "已是最新版本", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "复制软件源", style: .default) { _ in
            Task { @MainActor in self.copyToPasteboard(AppUpdateChecker.sourceURLString, label: "软件源地址") }
        })
        alert.addAction(UIAlertAction(title: "好", style: .cancel))
        topViewController()?.present(alert, animated: true)
    }

    private func presentFailureAlert(_ error: Error) {
        let msg = """
        检查更新失败：\(error.localizedDescription)

        可能是当前网络访问 GitHub 受限或超时。可以直接打开下载页，或在 AltStore / SideStore 里添加软件源：

        下载页：
        \(AppUpdateChecker.releasePageString)

        软件源：
        \(AppUpdateChecker.sourceURLString)
        """
        let alert = UIAlertController(title: "暂时连不上更新服务器", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "打开发布页", style: .default) { _ in
            Task { @MainActor in
                if let url = URL(string: AppUpdateChecker.releasePageString) {
                    UIApplication.shared.open(url)
                }
            }
        })
        alert.addAction(UIAlertAction(title: "复制软件源", style: .default) { _ in
            Task { @MainActor in self.copyToPasteboard(AppUpdateChecker.sourceURLString, label: "软件源地址") }
        })
        alert.addAction(UIAlertAction(title: "关闭", style: .cancel))
        topViewController()?.present(alert, animated: true)
    }

    private func copyToPasteboard(_ text: String, label: String) {
        UIPasteboard.general.string = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let alert = UIAlertController(title: "已复制\(label)", message: text, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .cancel))
                self.topViewController()?.present(alert, animated: true)
            }
        }
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        if let tab = top as? UITabBarController, let selected = tab.selectedViewController {
            return topViewController(from: selected)
        }
        if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
            return topViewController(from: visible)
        }
        return top
    }

    private func topViewController(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let presented = top.presentedViewController {
            top = presented
        }
        if let tab = top as? UITabBarController, let selected = tab.selectedViewController {
            return topViewController(from: selected)
        }
        if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
            return topViewController(from: visible)
        }
        return top
    }
}
