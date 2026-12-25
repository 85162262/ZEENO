import UIKit
import WebKit

/// 手机端内嵌抖音网页登录：抓取本机 WKWebView 的抖音 Cookie，注入进程内 Go 核心，
/// 让仪表端抖音页打开即播放登录账号的推荐流。
///
/// 说明：
/// - 使用与 Go 核心 `a_bogus` 一致的 Chrome/90 桌面 UA，登录页是桌面版抖音；
/// - 登录成功后定时轮询自动检测 `sessionid`，无需手动复制 Cookie；
/// - Cookie 只保存在本机钥匙串 + 本机 127.0.0.1 核心，不上传外部服务器。
final class DouyinLoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    var onFinished: (() -> Void)?

    private let webView: WKWebView
    private let hintLabel = UILabel()
    private let loadingView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let loadingLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var rightButton: UIBarButtonItem?
    private var pollTimer: Timer?
    private var syncing = false
    private var didAutoAttempt = false
    private let startURL = URL(string: "https://www.douyin.com/?recommend=1")!
    private let pageLoadStartedAt = Date()

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        pollTimer?.invalidate()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "登录抖音"
        view.backgroundColor = .systemBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "关闭", style: .plain, target: self, action: #selector(closeTapped))
        let right = UIBarButtonItem(title: "已登录 · 同步", style: .done, target: self, action: #selector(syncTapped))
        navigationItem.rightBarButtonItem = right
        rightButton = right

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = DouyinAccountStore.webUserAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.numberOfLines = 0
        hintLabel.font = .systemFont(ofSize: 12, weight: .regular)
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .center
        hintLabel.text = "在下方网页登录抖音（短信验证码或扫码均可）。\n检测到登录后会自动把登录态同步到本机核心；Cookie 只存钥匙串，不上传服务器。"
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let hintContainer = UIView()
        hintContainer.backgroundColor = .secondarySystemBackground
        hintContainer.translatesAutoresizingMaskIntoConstraints = false
        hintContainer.addSubview(hintLabel)
        view.addSubview(webView)
        view.addSubview(hintContainer)

        loadingView.translatesAutoresizingMaskIntoConstraints = false
        loadingView.layer.cornerRadius = 12
        loadingView.clipsToBounds = true

        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        loadingLabel.text = "正在加载抖音登录页…"
        loadingLabel.font = .systemFont(ofSize: 14, weight: .medium)
        loadingLabel.textColor = .secondaryLabel
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [spinner, loadingLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        loadingView.contentView.addSubview(stack)
        view.addSubview(loadingView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: hintContainer.topAnchor),

            hintContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hintContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hintContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            hintLabel.topAnchor.constraint(equalTo: hintContainer.topAnchor, constant: 8),
            hintLabel.leadingAnchor.constraint(equalTo: hintContainer.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: hintContainer.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),

            loadingView.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            loadingView.centerYAnchor.constraint(equalTo: webView.centerYAnchor),
            loadingView.widthAnchor.constraint(greaterThanOrEqualToConstant: 190),

            stack.topAnchor.constraint(equalTo: loadingView.contentView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: loadingView.contentView.bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: loadingView.contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: loadingView.contentView.trailingAnchor, constant: -20),
        ])

        webView.load(URLRequest(url: startURL))
        startPolling()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pollCookies(manual: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - 轮询与同步

    private func startPolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.pollCookies(manual: false)
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    @objc private func syncTapped() {
        pollCookies(manual: true)
    }

    @objc private func closeTapped() {
        guard !syncing else { return }
        dismiss(animated: true)
    }

    private func pollCookies(manual: Bool) {
        guard !syncing, isViewLoaded, view.window != nil else { return }
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            DispatchQueue.main.async {
                self?.handle(cookies: cookies, manual: manual)
            }
        }
    }

    private func handle(cookies: [HTTPCookie], manual: Bool) {
        guard !syncing else { return }
        let now = Date()
        let douyinCookies = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            guard domain.contains("douyin.com") else { return false }
            guard !cookie.value.isEmpty else { return false }
            if let expires = cookie.expiresDate, expires <= now { return false }
            return true
        }
        guard !douyinCookies.isEmpty else {
            if manual {
                presentAlert(title: "还没看到抖音登录信息", message: "请先在上方网页完成抖音登录（短信验证码、密码或扫码），登录成功后再点「已登录 · 同步」。")
            }
            return
        }

        let header = Self.buildCookieHeader(douyinCookies)
        guard DouyinAccountStore.hasLoginCredential(header) else {
            if manual {
                presentAlert(title: "尚未登录成功", message: "已读取到抖音网页 Cookie，但还没有登录凭证（sessionid）。请继续在网页里完成登录后再同步。")
            }
            return
        }
        if !manual && didAutoAttempt {
            return
        }
        // 等首页加载完成并留一点时间让抖音网页刷新 s_v_web_id / msToken 等 Cookie，
        // 否则搜索接口可能拿旧指纹返回 status 0 空结果（verify_check / need_login）。
        if !manual && (webView.isLoading || Date().timeIntervalSince(pageLoadStartedAt) < 2.5) {
            return
        }
        syncing = true
        didAutoAttempt = true
        setSyncingUI(true)
        let userAgent = DouyinAccountStore.webUserAgent
        AppDebugLog.shared.log(.douyin, "登录态抓取：\(Self.cookieSummary(header))")
        DouyinAccountStore.shared.saveCredential(cookie: header, userAgent: userAgent)
        syncToCore(cookie: header, userAgent: userAgent)
    }

    private func syncToCore(cookie: String, userAgent: String) {
        DouyinCoreBridge.shared.start { [weak self] state in
            guard let self else { return }
            guard state.isRunning else {
                self.finishSyncFailure("抖音核心未启动：\(state.detail)")
                return
            }
            DouyinRestClient.shared.syncSession(cookie: cookie, userAgent: userAgent) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .success(let info):
                        AppDebugLog.shared.log(.douyin, "登录态同步成功：uid=\(info.uid) nickname=\(info.nickname) cookies=\(cookie.split(separator: ";").count)")
                        DouyinAccountStore.shared.updateProfile(nickname: info.nickname, uid: info.uid, notify: false)
                        self.setSyncingUI(false)
                        self.syncing = false
                        self.onFinished?()
                        self.dismiss(animated: true)
                    case .failure(let error):
                        self.finishSyncFailure(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func finishSyncFailure(_ message: String) {
        AppDebugLog.shared.log(.douyin, "登录态同步失败：\(message)")
        setSyncingUI(false)
        syncing = false
        didAutoAttempt = true
        let alert = UIAlertController(
            title: "登录态已抓取，但同步失败",
            message: "\(message)\n\nCookie 已保存在本机钥匙串。可以点「重试同步」，或关闭后在设置页「抖音账号与推荐流」里点「同步登录态」。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "重试同步", style: .default) { [weak self] _ in
            guard let self else { return }
            self.syncing = true
            self.setSyncingUI(true)
            self.syncToCore(cookie: DouyinAccountStore.shared.cookie, userAgent: DouyinAccountStore.shared.userAgent)
        })
        alert.addAction(UIAlertAction(title: "知道了", style: .cancel))
        present(alert, animated: true)
    }

    private func setSyncingUI(_ syncing: Bool) {
        rightButton?.isEnabled = !syncing
        rightButton?.title = syncing ? "同步中…" : "已登录 · 同步"
        if syncing {
            loadingLabel.text = "正在同步登录态…"
            spinner.startAnimating()
            loadingView.isHidden = false
        } else {
            loadingView.isHidden = true
        }
    }

    /// 只记录 Cookie 名称是否齐全，不记录任何 Cookie 值。
    private static func cookieSummary(_ header: String) -> String {
        var names = Set<String>()
        for part in header.split(separator: ";") {
            let name = part.split(separator: "=", maxSplits: 1).first.map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty { names.insert(name) }
        }
        let check = ["sessionid", "s_v_web_id", "ttwid", "msToken", "UIFID", "passport_csrf_token"]
        let flags = check.map { "\($0)=\(names.contains($0) ? "有" : "无")" }.joined(separator: " ")
        return "cookies=\(names.count) \(flags)"
    }

    private static func buildCookieHeader(_ cookies: [HTTPCookie]) -> String {
        // 同名 Cookie 优先保留 .douyin.com 主域，再回退到具体子域。
        let sorted = cookies.sorted { lhs, rhs in
            let lp = domainPriority(lhs.domain)
            let rp = domainPriority(rhs.domain)
            if lp != rp { return lp < rp }
            return lhs.name < rhs.name
        }
        var seen = Set<String>()
        var parts: [String] = []
        for cookie in sorted {
            guard !seen.contains(cookie.name) else { continue }
            let name = cookie.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = cookie.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !value.isEmpty else { continue }
            seen.insert(name)
            parts.append("\(name)=\(value)")
            if parts.count >= 120 { break }
        }
        return parts.joined(separator: "; ")
    }

    private static func domainPriority(_ rawDomain: String) -> Int {
        let domain = rawDomain.lowercased()
        if domain == ".douyin.com" { return 0 }
        if domain == "www.douyin.com" { return 1 }
        if domain == "douyin.com" { return 2 }
        if domain.hasSuffix(".douyin.com") { return 3 }
        return 4
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    // MARK: - WKNavigationDelegate / WKUIDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !syncing {
            loadingLabel.text = "正在加载抖音登录页…"
            loadingView.isHidden = false
            spinner.startAnimating()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !syncing {
            loadingView.isHidden = true
            spinner.stopAnimating()
        }
        pollCookies(manual: false)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        didFailNavigation(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        didFailNavigation(error)
    }

    private func didFailNavigation(_ error: Error) {
        if syncing {
            loadingLabel.text = "正在同步登录态…"
            spinner.startAnimating()
            loadingView.isHidden = false
            return
        }
        spinner.stopAnimating()
        loadingLabel.text = "登录页加载失败，请检查手机网络后重新打开"
        loadingView.isHidden = false
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        presentAlert(title: "抖音网页提示", message: message)
        completionHandler()
    }
}