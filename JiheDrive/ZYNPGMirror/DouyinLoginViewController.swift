import UIKit
import WebKit

/// 手机端内嵌抖音网页登录：抓取本机 WKWebView 的抖音 Cookie，注入进程内 Go 核心，
/// 让仪表端抖音页打开即播放登录账号的推荐流。
///
/// 说明：
/// - 使用与 Go 核心 `a_bogus` 一致的 Chrome/90 桌面 UA，登录页是桌面版抖音；
/// - 登录成功后定时轮询自动检测 `sessionid`，无需手动复制 Cookie；
/// - Cookie 只保存在本机钥匙串 + 本机 127.0.0.1 核心，不上传外部服务器。
final class DouyinLoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    enum Mode {
        case login
        case verify(keyword: String)
    }

    var onFinished: (() -> Void)?
    var onCast: ((DouyinQueueItem) -> Void)?

    private let mode: Mode
    private let webView: WKWebView
    private let hintLabel = UILabel()
    private let loadingView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let loadingLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var rightButton: UIBarButtonItem?
    private var pollTimer: Timer?
    private var syncing = false
    private var didAutoAttempt = false
    private var scriptMessageProxy: DouyinScriptMessageProxy?
    private var lastWebCastID = ""
    private var lastWebCastAt = Date.distantPast
    private let pageLoadStartedAt = Date()

    private var isVerifyMode: Bool {
        if case .verify = mode { return true }
        return false
    }

    private var startURL: URL {
        switch mode {
        case .login:
            return URL(string: "https://www.douyin.com/?recommend=1")!
        case .verify(let keyword):
            let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return URL(string: "https://www.douyin.com/")! }
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/?#")
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
            return URL(string: "https://www.douyin.com/search/\(encoded)?type=video")
                ?? URL(string: "https://www.douyin.com/")!
        }
    }

    init(mode: Mode = .login) {
        self.mode = mode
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
        if isVerifyMode {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "douyinCast")
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = isVerifyMode ? "抖音搜索验证" : "登录抖音"
        view.backgroundColor = .systemBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "关闭", style: .plain, target: self, action: #selector(closeTapped))
        let rightTitle = isVerifyMode ? "验证完成 · 继续" : "已登录 · 同步"
        let right = UIBarButtonItem(title: rightTitle, style: .done, target: self, action: #selector(syncTapped))
        navigationItem.rightBarButtonItem = right
        rightButton = right

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = DouyinAccountStore.webUserAgent
        if isVerifyMode {
            let proxy = DouyinScriptMessageProxy(target: self)
            scriptMessageProxy = proxy
            let controller = webView.configuration.userContentController
            controller.add(proxy, name: "douyinCast")
            controller.addUserScript(WKUserScript(
                source: Self.webCastScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
            ))
        }
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.numberOfLines = 0
        hintLabel.font = .systemFont(ofSize: 12, weight: .regular)
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .center
        hintLabel.text = isVerifyMode
            ? "在上方抖音网页完成滑块/验证码验证；验证后可点右上角「验证完成 · 继续」自动重试搜索，也可以直接点任意视频卡片投到仪表。\nCookie 只存钥匙串，不上传服务器。"
            : "在下方网页登录抖音（短信验证码或扫码均可）。\n检测到登录后会自动把登录态同步到本机核心；Cookie 只存钥匙串，不上传服务器。"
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
        loadingLabel.text = isVerifyMode ? "正在加载抖音搜索验证页…" : "正在加载抖音登录页…"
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
        if !isVerifyMode {
            startPolling()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isVerifyMode {
            pollCookies(manual: false)
        }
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
        if isVerifyMode {
            syncVerification()
            return
        }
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
        guard !isVerifyMode else { return }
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

    private func syncVerification() {
        guard !syncing, isViewLoaded, view.window != nil else { return }
        syncing = true
        setSyncingUI(true)
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            DispatchQueue.main.async {
                self?.handleVerificationCookies(cookies)
            }
        }
    }

    private func handleVerificationCookies(_ cookies: [HTTPCookie]) {
        let now = Date()
        let douyinCookies = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            guard domain.contains("douyin.com") else { return false }
            guard !cookie.value.isEmpty else { return false }
            if let expires = cookie.expiresDate, expires <= now { return false }
            return true
        }
        guard !douyinCookies.isEmpty else {
            finishVerifyFailure("还没有读取到抖音网页 Cookie。请等待验证页加载完成、完成滑块/验证码后，再点「验证完成 · 继续」。")
            return
        }
        let header = Self.buildCookieHeader(douyinCookies)
        guard DouyinAccountStore.hasLoginCredential(header) else {
            finishVerifyFailure("当前网页没有抖音登录凭证（sessionid）。请先关闭本页重新登录抖音账号，再做搜索验证。")
            return
        }
        // 验证页沿用账号原来的 UA/核心会话，避免推荐流与搜索的 UA 指纹错配。
        let userAgent = DouyinAccountStore.shared.userAgent
        AppDebugLog.shared.log(.douyin, "搜索验证抓取：\(Self.cookieSummary(header))")
        DouyinAccountStore.shared.saveCredential(cookie: header, userAgent: userAgent)
        syncToCore(cookie: header, userAgent: userAgent)
    }

    private func finishVerifyFailure(_ message: String) {
        syncing = false
        setSyncingUI(false)
        AppDebugLog.shared.log(.douyin, "搜索验证未完成：\(message)")
        presentAlert(title: "还没完成抖音搜索验证", message: message)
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
                        let logPrefix = self.isVerifyMode ? "搜索验证同步成功" : "登录态同步成功"
                        AppDebugLog.shared.log(.douyin, "\(logPrefix)：uid=\(info.uid) nickname=\(info.nickname) cookies=\(cookie.split(separator: ";").count)")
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
        let idleTitle = isVerifyMode ? "验证完成 · 继续" : "已登录 · 同步"
        rightButton?.title = syncing ? "同步中…" : idleTitle
        if syncing {
            loadingLabel.text = isVerifyMode ? "正在同步验证结果…" : "正在同步登录态…"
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

    // MARK: - 网页结果直接投屏

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "douyinCast", let body = message.body as? [String: Any] else { return }
        handleWebCast(body)
    }

    private func handleWebCast(_ body: [String: Any]) {
        guard isVerifyMode else { return }
        let rawID = String(describing: body["awemeID"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let awemeID = String(rawID.prefix { $0.isNumber })
        guard awemeID.count >= 6 else { return }
        let now = Date()
        if awemeID == lastWebCastID, now.timeIntervalSince(lastWebCastAt) < 2.0 { return }
        lastWebCastID = awemeID
        lastWebCastAt = now

        let rawTitle = String(describing: body["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? "抖音视频" : rawTitle
        let rawCover = String(describing: body["coverURL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let coverURL = rawCover.isEmpty ? nil : rawCover
        let item = DouyinQueueItem(
            id: "web-\(awemeID)",
            title: title,
            kind: .video,
            input: "https://www.douyin.com/video/\(awemeID)",
            lastStreamURL: nil,
            lastReferer: "https://www.douyin.com/",
            lastCoverURL: coverURL,
            lastDescription: title,
            isLive: false,
            authorName: nil,
            authorAvatar: nil,
            awemeID: awemeID,
            isFeedItem: false,
            likeCount: nil,
            commentCount: nil,
            shareCount: nil,
            collectCount: nil,
            musicTitle: nil,
            durationMs: nil,
            isLiked: false,
            isSearchItem: true
        )
        AppDebugLog.shared.log(.douyin, "网页搜索投屏：aweme_id=\(awemeID) title=「\(title)」")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let callback = onCast
        dismiss(animated: true) {
            callback?(item)
        }
    }

    private static func videoID(from url: URL) -> String? {
        let comps = url.pathComponents
        if let idx = comps.firstIndex(of: "video"), idx + 1 < comps.count {
            let digits = comps[idx + 1].prefix { $0.isNumber }
            if digits.count >= 6 { return String(digits) }
        }
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for name in ["modal_id", "aweme_id"] {
                if let value = items.first(where: { $0.name == name })?.value {
                    let digits = value.prefix { $0.isNumber }
                    if digits.count >= 6 { return String(digits) }
                }
            }
        }
        return nil
    }

    // MARK: - WKNavigationDelegate / WKUIDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !syncing {
            loadingLabel.text = isVerifyMode ? "正在加载抖音搜索验证页…" : "正在加载抖音登录页…"
            loadingView.isHidden = false
            spinner.startAnimating()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !syncing {
            loadingView.isHidden = true
            spinner.stopAnimating()
        }
        if isVerifyMode {
            AppDebugLog.shared.log(.douyin, "搜索验证页加载完成：url=\(webView.url?.absoluteString ?? "-")")
        } else {
            pollCookies(manual: false)
        }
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
        loadingLabel.text = isVerifyMode ? "验证页加载失败，请检查手机网络后重新打开" : "登录页加载失败，请检查手机网络后重新打开"
        loadingView.isHidden = false
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if isVerifyMode,
           navigationAction.targetFrame?.isMainFrame != false,
           let url = navigationAction.request.url,
           let awemeID = Self.videoID(from: url) {
            decisionHandler(.cancel)
            handleWebCast(["awemeID": awemeID, "href": url.absoluteString, "title": "抖音视频"])
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if isVerifyMode, let url = navigationAction.request.url, let awemeID = Self.videoID(from: url) {
            handleWebCast(["awemeID": awemeID, "href": url.absoluteString, "title": "抖音视频"])
            return nil
        }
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


private final class DouyinScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

private extension DouyinLoginViewController {
    static let webCastScript = """
    (function() {
      if (window.__zeenoDouyinCastInstalled) { return; }
      window.__zeenoDouyinCastInstalled = true;
      function post(payload) {
        try { window.webkit.messageHandlers.douyinCast.postMessage(payload); } catch (e) {}
      }
      function videoIdFromUrl(raw) {
        if (!raw) { return ""; }
        var s = String(raw);
        var idx = s.indexOf("/video/");
        if (idx >= 0) {
          var rest = s.substring(idx + 7);
          var m = rest.match(/^[0-9]+/);
          if (m && m[0] && m[0].length >= 6) { return m[0]; }
        }
        try {
          var u = new URL(s, location.href);
          var mid = u.searchParams.get("modal_id") || u.searchParams.get("aweme_id");
          if (mid && /^[0-9]+$/.test(mid) && mid.length >= 6) { return mid; }
        } catch (e) {}
        return "";
      }
      function buildPayload(link) {
        var href = link && link.href ? link.href : "";
        var id = videoIdFromUrl(href);
        if (!id) { return null; }
        var card = link;
        for (var d = 0; card && d < 3; d++) {
          if (card.querySelector && card.querySelector("img")) { break; }
          card = card.parentElement;
        }
        if (!card || !card.querySelector) { card = link; }
        var img = card.querySelector("img") || (link.querySelector ? link.querySelector("img") : null);
        var title = "";
        if (img && img.alt) { title = String(img.alt).trim(); }
        if (!title) {
          var titled = card.querySelector ? card.querySelector("[title]") : null;
          if (titled) { title = String(titled.getAttribute("title") || "").trim(); }
        }
        if (!title && card.innerText) {
          var lines = String(card.innerText).split(String.fromCharCode(10));
          for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line) { title = line; break; }
          }
        }
        var cover = "";
        if (img) { cover = img.currentSrc || img.src || ""; }
        return { awemeID: id, href: href, title: title || "抖音视频", coverURL: cover };
      }
      function findVideoLink(target) {
        if (!target || !target.closest) { return null; }
        if (target.closest("input, textarea, button, [contenteditable=true]")) { return null; }
        var direct = target.closest("a[href]");
        if (direct && videoIdFromUrl(direct.href)) { return direct; }
        var el = target;
        for (var d = 0; el && d < 4; d++, el = el.parentElement) {
          if (!el.querySelectorAll) { continue; }
          var links = el.querySelectorAll("a[href]");
          var found = null;
          var count = 0;
          for (var i = 0; i < links.length; i++) {
            if (videoIdFromUrl(links[i].href)) {
              found = links[i];
              count += 1;
            }
          }
          if (count === 1) { return found; }
          if (count > 1) { return null; }
        }
        return null;
      }
      document.addEventListener("click", function(ev) {
        var link = findVideoLink(ev.target);
        if (!link) { return; }
        var payload = buildPayload(link);
        if (!payload) { return; }
        ev.preventDefault();
        ev.stopPropagation();
        post(payload);
      }, true);
      var originalOpen = window.open;
      window.open = function(url) {
        var href = "";
        if (typeof url === "string") { href = url; }
        var id = videoIdFromUrl(href);
        if (id) {
          post({ awemeID: id, href: href, title: "抖音视频", coverURL: "" });
          return null;
        }
        return originalOpen ? originalOpen.apply(window, arguments) : null;
      };
      var originalPushState = history.pushState;
      history.pushState = function(state, title, url) {
        var href = "";
        try { href = new URL(String(url), location.href).href; } catch (e) {}
        var id = videoIdFromUrl(href);
        if (id) {
          post({ awemeID: id, href: href, title: "抖音视频", coverURL: "" });
          return;
        }
        return originalPushState.apply(history, arguments);
      };
    })();
    """
}
