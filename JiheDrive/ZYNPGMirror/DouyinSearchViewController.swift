import UIKit

/// 手机端抖音关键词搜索：搜索历史、结果列表、加载更多，点一条结果即把
/// 搜索结果队列投到仪表端抖音页播放；全部播主后仪表自动回到推荐流。
final class DouyinSearchViewController: UITableViewController, UISearchBarDelegate {
    private enum Row {
        case history(String)
        case clearHistory
        case info(String)
        case grid
        case loadMore
        case verify
    }

    private enum VerifyRetry {
        case search(keyword: String, token: UUID)
        case loadMore(token: UUID)
    }

    private struct Section {
        let header: String?
        let footer: String?
        let rows: [Row]
    }

    private let searchBar = UISearchBar(frame: CGRect(x: 0, y: 0, width: 320, height: 56))
    private var sections: [Section] = []
    private var history: [String] = []
    private var results: [DouyinQueueItem] = []
    private var currentKeyword = ""
    private var nextCursor = "0"
    private var searchID = ""
    private var hasMore = false
    private var loading = false
    private var loadingMore = false
    private var searched = false
    private var rawCount = 0
    private var errorMessage: String?
    private var lastLoadMoreAt = Date.distantPast
    private var requestToken = UUID()
    private var activeAwemeIDs: Set<String> = []
    private var pendingKeywordAfterLogin: String?
    private var needsVerification = false
    private var pendingVerifyRetry: VerifyRetry?
    private var lastGridWidth: CGFloat = 0

    init() {
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "搜索抖音内容"
        navigationItem.largeTitleDisplayMode = .never
        // 这个页面既可能被 push 进设置导航栈，也可能作为 modal 根页面弹出；
        // 统一放一个左上角返回按钮，两种情况都能退出。
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "返回",
            style: .plain,
            target: self,
            action: #selector(handleBackTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "去验证",
            style: .plain,
            target: self,
            action: #selector(handleVerifyTapped)
        )
        view.backgroundColor = .systemGroupedBackground
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        tableView.refreshControl = refresh
        tableView.keyboardDismissMode = .onDrag
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.register(DouyinSearchGridCell.self, forCellReuseIdentifier: DouyinSearchGridCell.reuseID)

        searchBar.delegate = self
        searchBar.placeholder = "搜索抖音视频，例如：脑洞乌托邦"
        searchBar.searchTextField.autocapitalizationType = .none
        searchBar.searchTextField.autocorrectionType = .no
        searchBar.searchTextField.clearButtonMode = .whileEditing
        tableView.tableHeaderView = searchBar
        rebuildSections()
    }

    @objc private func handleBackTapped() {
        view.endEditing(true)
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else if let nav = navigationController, nav.presentingViewController != nil {
            nav.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleVerifyTapped() {
        let keyword = currentKeyword.isEmpty
            ? (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            : currentKeyword
        openVerification(keyword: keyword, retry: pendingVerifyRetry)
    }

    @objc private func handleRefresh() {
        let keyword = (currentKeyword.isEmpty
            ? (searchBar.text ?? "")
            : currentKeyword).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            tableView.refreshControl?.endRefreshing()
            return
        }
        searchBar.text = keyword
        runSearch(keyword, force: true)
        tableView.refreshControl?.endRefreshing()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let header = tableView.tableHeaderView else { return }
        let targetWidth = tableView.bounds.width
        if abs(header.frame.width - targetWidth) > 0.5 {
            header.frame.size.width = targetWidth
            tableView.tableHeaderView = header
        }
        if abs(lastGridWidth - targetWidth) > 0.5 {
            lastGridWidth = targetWidth
            if !results.isEmpty { tableView.reloadData() }
        }
    }

    // MARK: - 状态与列表

    private func rebuildSections() {
        history = DouyinSearchQueueStore.shared.loadHistory()
        if let active = DouyinSearchQueueStore.shared.loadActiveQueue(), active.keyword == currentKeyword {
            activeAwemeIDs = Set(active.items.compactMap(\.awemeID))
        } else {
            activeAwemeIDs = []
        }

        var built: [Section] = []
        let showsHistory = !searched && !loading && results.isEmpty && errorMessage == nil
        if showsHistory {
            if history.isEmpty {
                built.append(Section(
                    header: "搜索抖音",
                    footer: "搜索需要先在「抖音账号与推荐流」登录抖音。",
                    rows: [.info("输入关键词搜索你想看的抖音视频。")]
                ))
            } else {
                var rows = history.map { Row.history($0) }
                rows.append(.clearHistory)
                built.append(Section(
                    header: "搜索历史",
                    footer: "点历史词可重新搜索；记录只保存在本机。",
                    rows: rows
                ))
            }
        } else {
            var rows: [Row] = []
            var header: String?
            var footer: String?
            if loading && results.isEmpty {
                rows = [.info("正在搜索「\(currentKeyword)」…")]
            } else if let errorMessage, results.isEmpty {
                rows = [.info("搜索失败：\(errorMessage)")]
                if needsVerification { rows.append(.verify) }
            } else if results.isEmpty {
                if rawCount > 0 {
                    rows = [.info("抖音返回了 \(rawCount) 条结果，但没有解析到可播放的视频流，换一个关键词或稍后重试。")]
                } else {
                    rows = [.info("抖音搜索接口返回 0 条结果，可能是搜索风控或接口没有返回内容。稍后重试一次，或重新登录抖音再试。")]
                }
            } else {
                header = "搜索结果 · \(results.count) 条"
                footer = "点一条结果：从这条开始依次播放搜索结果，全部播完自动回推荐流。\n已加载结果会缓存在本机；下拉可强制重新搜索。"
                rows = [.grid]
                if needsVerification {
                    rows.append(.verify)
                }
                if hasMore {
                    rows.append(.loadMore)
                }
            }
            built.append(Section(header: header, footer: footer, rows: rows))
        }
        sections = built
        tableView.reloadData()
    }

    private func resetToIdle() {
        requestToken = UUID()
        currentKeyword = ""
        results = []
        nextCursor = "0"
        searchID = ""
        hasMore = false
        loading = false
        loadingMore = false
        searched = false
        rawCount = 0
        errorMessage = nil
        needsVerification = false
        pendingVerifyRetry = nil
        rebuildSections()
    }

    // MARK: - UITableView

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].header
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .history(let keyword):
            let cell = plainCell(tableView, id: "history")
            cell.textLabel?.text = keyword
            cell.textLabel?.font = .systemFont(ofSize: 15)
            cell.textLabel?.textColor = .label
            cell.imageView?.image = UIImage(systemName: "clock.arrow.circlepath")
            cell.imageView?.tintColor = .secondaryLabel
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            return cell
        case .clearHistory:
            let cell = plainCell(tableView, id: "clear")
            cell.textLabel?.text = "清空搜索历史"
            cell.textLabel?.font = .systemFont(ofSize: 15)
            cell.textLabel?.textColor = .systemRed
            cell.imageView?.image = nil
            cell.accessoryType = .none
            cell.selectionStyle = .default
            return cell
        case .info(let text):
            let cell = plainCell(tableView, id: "info")
            cell.textLabel?.text = text
            cell.textLabel?.font = .systemFont(ofSize: 14)
            cell.textLabel?.textColor = .secondaryLabel
            cell.textLabel?.numberOfLines = 0
            cell.imageView?.image = nil
            cell.accessoryType = .none
            cell.selectionStyle = .none
            return cell
        case .grid:
            let cell = tableView.dequeueReusableCell(withIdentifier: DouyinSearchGridCell.reuseID, for: indexPath) as! DouyinSearchGridCell
            cell.configure(items: results, activeAwemeIDs: activeAwemeIDs) { [weak self] index in
                self?.castResult(at: index)
            }
            cell.selectionStyle = .none
            cell.separatorInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 10000)
            return cell
        case .loadMore:
            let cell = plainCell(tableView, id: "more")
            cell.textLabel?.text = loadingMore ? "正在加载更多…" : "加载更多搜索结果"
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            cell.textLabel?.textColor = loadingMore ? .secondaryLabel : .systemPink
            cell.textLabel?.textAlignment = .center
            cell.imageView?.image = nil
            cell.accessoryType = .none
            cell.selectionStyle = loadingMore ? .none : .default
            return cell
        case .verify:
            let cell = plainCell(tableView, id: "verify")
            cell.textLabel?.text = "去抖音网页完成搜索验证"
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            cell.textLabel?.textColor = .systemOrange
            cell.textLabel?.textAlignment = .center
            cell.imageView?.image = nil
            cell.accessoryType = .none
            cell.selectionStyle = .default
            return cell
        }
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        let row = sections[indexPath.section].rows[indexPath.row]
        if case .grid = row {
            let cellWidth = max(1, tableView.bounds.width - 32)
            return DouyinSearchGridCell.preferredHeight(itemCount: results.count, containerWidth: cellWidth) + 4
        }
        return UITableView.automaticDimension
    }

    private func plainCell(_ tableView: UITableView, id: String) -> UITableViewCell {
        tableView.dequeueReusableCell(withIdentifier: id) ?? UITableViewCell(style: .default, reuseIdentifier: id)
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .history(let keyword):
            searchBar.text = keyword
            searchBar.resignFirstResponder()
            runSearch(keyword)
        case .clearHistory:
            DouyinSearchQueueStore.shared.clearHistory()
            rebuildSections()
        case .info:
            break
        case .grid:
            break
        case .loadMore:
            loadMore()
        case .verify:
            openVerification(keyword: currentKeyword, retry: pendingVerifyRetry)
        }
    }

    // MARK: - UISearchBarDelegate

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        runSearch(searchBar.text ?? "")
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, searched {
            resetToIdle()
        }
    }

    // MARK: - 搜索

    private func runSearch(_ rawKeyword: String, force: Bool = false) {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        guard ensureLoggedIn() else {
            pendingKeywordAfterLogin = keyword
            return
        }

        DouyinSearchQueueStore.shared.addHistory(keyword)

        if !force, let cached = DouyinSearchCacheStore.shared.load(keyword: keyword) {
            currentKeyword = keyword
            searched = true
            loading = false
            loadingMore = false
            errorMessage = nil
            needsVerification = false
            pendingVerifyRetry = nil
            results = cached.items
            nextCursor = cached.nextCursor
            searchID = cached.searchID
            hasMore = cached.hasMore
            rawCount = cached.rawCount
            requestToken = UUID()
            rebuildSections()
            AppDebugLog.shared.log(.douyin, "搜索缓存命中：keyword=「\(keyword)」items=\(cached.items.count) cursor=\(cached.nextCursor) has_more=\(cached.hasMore)")
            return
        }

        AppDebugLog.shared.log(.douyin, "搜索开始：keyword=「\(keyword)」\(force ? "（强制刷新）" : "")")
        currentKeyword = keyword
        searched = true
        loading = true
        loadingMore = false
        errorMessage = nil
        needsVerification = false
        pendingVerifyRetry = nil
        results = []
        nextCursor = "0"
        searchID = ""
        hasMore = false
        rawCount = 0
        requestToken = UUID()
        let token = requestToken
        rebuildSections()

        DouyinCoreBridge.shared.start { [weak self] coreState in
            DispatchQueue.main.async {
                guard let self, self.requestToken == token else { return }
                guard coreState.isRunning else {
                    self.loading = false
                    self.errorMessage = "抖音核心未启动：\(coreState.detail)"
                    self.rebuildSections()
                    return
                }
                self.performSearch(keyword: keyword, cursor: "0", searchID: "", token: token)
            }
        }
    }

    private func performSearch(keyword: String, cursor: String, searchID: String, token: UUID) {
        DouyinRestClient.shared.search(keyword: keyword, cursor: cursor, searchID: searchID, count: 20) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.requestToken == token else { return }
                self.loading = false
                self.loadingMore = false
                switch result {
                case .success(let page):
                    self.results = page.items
                    self.nextCursor = page.nextCursor
                    self.searchID = page.searchID
                    self.hasMore = page.hasMore && !page.items.isEmpty
                    self.rawCount = page.rawCount
                    self.errorMessage = nil
                    self.needsVerification = false
                    self.pendingVerifyRetry = nil
                    AppDebugLog.shared.log(.douyin, "搜索完成：keyword=「\(keyword)」source=\(page.source) raw=\(page.rawCount) items=\(page.items.count) nil=\(page.nilType.isEmpty ? "-" : page.nilType)/\(page.nilItem.isEmpty ? "-" : page.nilItem) has_more=\(page.hasMore)")
                    self.saveCurrentSearchCache()
                    self.rebuildSections()
                case .failure(let error):
                    AppDebugLog.shared.log(.douyin, "搜索失败：keyword=「\(keyword)」错误=\(error.localizedDescription)")
                    self.errorMessage = error.localizedDescription
                    if self.isSearchVerifyError(error) {
                        self.needsVerification = true
                        self.pendingVerifyRetry = .search(keyword: keyword, token: token)
                        self.rebuildSections()
                        self.presentVerifyAlert(
                            title: "搜索被抖音验证拦截",
                            message: error.localizedDescription,
                            keyword: keyword,
                            retry: self.pendingVerifyRetry
                        )
                    } else {
                        self.needsVerification = false
                        self.pendingVerifyRetry = nil
                        self.rebuildSections()
                        if let restError = error as? DouyinRestError, case .loginRequired = restError {
                            self.offerLogin(message: error.localizedDescription)
                        }
                    }
                }
            }
        }
    }

    private func loadMore() {
        // 只允许用户点击「加载更多搜索结果」触发；防止滚动/弹窗回调把同一页请求打几十次。
        guard presentedViewController == nil,
              Date().timeIntervalSince(lastLoadMoreAt) > 1.0,
              !loading, !loadingMore, hasMore, !currentKeyword.isEmpty else { return }
        lastLoadMoreAt = Date()
        loadingMore = true
        rebuildSections()
        let token = requestToken
        let cursor = nextCursor
        let sid = searchID
        DouyinRestClient.shared.search(keyword: currentKeyword, cursor: cursor, searchID: sid, count: 20) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.requestToken == token else { return }
                self.loadingMore = false
                switch result {
                case .success(let page):
                    let existing = Set(self.results.map(\.id))
                    self.results.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                    self.nextCursor = page.nextCursor
                    self.searchID = page.searchID
                    self.hasMore = page.hasMore && !page.items.isEmpty
                    self.needsVerification = false
                    self.pendingVerifyRetry = nil
                    AppDebugLog.shared.log(.douyin, "加载更多：keyword=「\(self.currentKeyword)」source=\(page.source) raw=\(page.rawCount) items=\(page.items.count) 总=\(self.results.count)")
                    self.saveCurrentSearchCache()
                    self.rebuildSections()
                case .failure(let error):
                    AppDebugLog.shared.log(.douyin, "加载更多失败：keyword=「\(self.currentKeyword)」错误=\(error.localizedDescription)")
                    if self.isSearchVerifyError(error) {
                        self.needsVerification = true
                        self.pendingVerifyRetry = .loadMore(token: token)
                        self.rebuildSections()
                        self.presentVerifyAlert(
                            title: "加载更多被抖音验证拦截",
                            message: error.localizedDescription,
                            keyword: self.currentKeyword,
                            retry: self.pendingVerifyRetry
                        )
                    } else {
                        self.rebuildSections()
                        self.presentAlert(title: "加载更多失败", message: error.localizedDescription)
                    }
                }
            }
        }
    }

    private func isSearchVerifyError(_ error: Error) -> Bool {
        let message = error.localizedDescription
        if message.contains("verify_check") || message.contains("需要验证") || message.contains("搜索验证") {
            return true
        }
        if let restError = error as? DouyinRestError, case .rateLimited(let msg) = restError {
            return msg.contains("verify") || msg.contains("验证")
        }
        return false
    }

    private func saveCurrentSearchCache() {
        guard !currentKeyword.isEmpty, !results.isEmpty else { return }
        DouyinSearchCacheStore.shared.save(
            keyword: currentKeyword,
            items: results,
            nextCursor: nextCursor,
            searchID: searchID,
            hasMore: hasMore,
            rawCount: rawCount
        )
    }

    // MARK: - 抖音搜索验证入口

    private func openVerification(keyword: String, retry: VerifyRetry?) {
        guard presentedViewController == nil else { return }
        let vc = DouyinLoginViewController(mode: .verify(keyword: keyword))
        vc.onFinished = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self?.handleVerificationFinished()
            }
        }
        vc.onCast = { [weak self] item in
            self?.castWebItem(item)
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func presentVerifyAlert(title: String, message: String, keyword: String, retry: VerifyRetry?) {
        let alert = UIAlertController(
            title: title,
            message: message + "\n\n可以打开抖音网页完成滑块/验证码，完成后会自动同步并重试当前操作。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "去验证", style: .default) { [weak self] _ in
            DispatchQueue.main.async {
                self?.openVerification(keyword: keyword, retry: retry)
            }
        })
        present(alert, animated: true)
    }

    private func handleVerificationFinished() {
        let retry = pendingVerifyRetry
        pendingVerifyRetry = nil
        needsVerification = false
        guard presentedViewController == nil else { return }
        rebuildSections()
        if let retry = retry {
            switch retry {
            case .search(let keyword, let token):
                guard token == requestToken, keyword == currentKeyword, !keyword.isEmpty else { return }
                searchBar.text = keyword
                runSearch(keyword, force: true)
            case .loadMore(let token):
                guard token == requestToken else { return }
                lastLoadMoreAt = .distantPast
                loadMore()
            }
        } else if searched && results.isEmpty && !currentKeyword.isEmpty {
            searchBar.text = currentKeyword
            runSearch(currentKeyword, force: true)
        }
    }

    private func castWebItem(_ item: DouyinQueueItem) {
        guard let queue = DouyinSearchQueueStore.shared.saveActiveQueue(
            keyword: "抖音网页搜索",
            items: [item],
            startIndex: 0
        ) else { return }
        AppDebugLog.shared.log(.douyin, "抖音网页搜索：选择「\(item.title)」投到仪表（1/1）")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AppScreenHost.shared.openEntry(.douyin)
        navigationController?.dismiss(animated: true)
    }

    private func castResult(at index: Int) {
        guard results.indices.contains(index) else { return }
        let item = results[index]
        guard let queue = DouyinSearchQueueStore.shared.saveActiveQueue(
            keyword: currentKeyword,
            items: results,
            startIndex: index
        ) else { return }
        AppDebugLog.shared.log(.douyin, "抖音搜索：手机选择「\(item.title)」投到仪表（\(index + 1)/\(queue.items.count)）")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AppScreenHost.shared.openEntry(.douyin)
        navigationController?.dismiss(animated: true)
    }

    // MARK: - 登录

    private func ensureLoggedIn() -> Bool {
        if DouyinAccountStore.shared.hasSession { return true }
        offerLogin(message: "搜索需要抖音登录态。请先在内嵌网页登录抖音，Cookie 只保存在本机，不上传服务器。")
        return false
    }

    private func offerLogin(message: String) {
        let alert = UIAlertController(title: "需要刷新抖音登录态", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "去登录", style: .default) { [weak self] _ in
            self?.presentLoginController()
        })
        present(alert, animated: true)
    }

    private func presentLoginController() {
        let vc = DouyinLoginViewController()
        vc.onFinished = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self else { return }
                let keyword = self.pendingKeywordAfterLogin
                    ?? ((self.searched && self.results.isEmpty) ? self.currentKeyword : "")
                self.pendingKeywordAfterLogin = nil
                self.rebuildSections()
                if !keyword.isEmpty {
                    self.searchBar.text = keyword
                    self.runSearch(keyword)
                }
            }
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - 展示辅助

    private func subtitle(for item: DouyinQueueItem) -> String {
        var parts: [String] = []
        if let name = item.authorName, !name.isEmpty { parts.append("@\(name)") }
        if let likes = item.likeCount, likes > 0 { parts.append("赞 \(formatCount(likes))") }
        if let comments = item.commentCount, comments > 0 { parts.append("评论 \(formatCount(comments))") }
        if let duration = item.durationMs, duration > 0 { parts.append(formatDuration(duration)) }
        return parts.isEmpty ? "点击投到仪表播放" : parts.joined(separator: " · ")
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 10000 {
            return String(format: "%.1f万", Double(n) / 10000.0)
        }
        return "\(n)"
    }

    private func formatDuration(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }
}


// MARK: - 三列预览图搜索结果

private final class DouyinSearchVideoCell: UICollectionViewCell {
    static let reuseID = "DouyinSearchVideoCell"

    private let coverView = UIImageView()
    private let durationLabel = UILabel()
    private let playingLabel = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private var coverURL: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        coverView.backgroundColor = .secondarySystemFill
        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 8
        coverView.layer.borderColor = UIColor.systemPink.cgColor
        contentView.addSubview(coverView)

        durationLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        durationLabel.textColor = .white
        durationLabel.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        durationLabel.textAlignment = .center
        durationLabel.layer.cornerRadius = 3
        durationLabel.clipsToBounds = true
        coverView.addSubview(durationLabel)

        playingLabel.text = " 投屏中 "
        playingLabel.font = .systemFont(ofSize: 9, weight: .semibold)
        playingLabel.textColor = .white
        playingLabel.backgroundColor = .systemPink
        playingLabel.layer.cornerRadius = 3
        playingLabel.clipsToBounds = true
        coverView.addSubview(playingLabel)

        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        authorLabel.font = .systemFont(ofSize: 10)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(authorLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        coverURL = nil
        coverView.image = nil
        playingLabel.isHidden = true
    }

    func configure(item: DouyinQueueItem, active: Bool) {
        coverURL = item.lastCoverURL
        if let cached = DouyinCoverImageCache.shared.cachedImage(item.lastCoverURL) {
            coverView.image = cached
        } else {
            coverView.image = nil
            DouyinCoverImageCache.shared.load(item.lastCoverURL) { [weak self] image in
                guard let self, self.coverURL == item.lastCoverURL else { return }
                if let image { self.coverView.image = image }
            }
        }
        if let ms = item.durationMs, ms > 0 {
            let seconds = max(0, ms / 1000)
            durationLabel.text = " \(String(format: "%02d:%02d", seconds / 60, seconds % 60)) "
            durationLabel.isHidden = false
            coverView.bringSubviewToFront(durationLabel)
        } else {
            durationLabel.isHidden = true
        }
        playingLabel.isHidden = !active
        if active { coverView.bringSubviewToFront(playingLabel) }
        coverView.layer.borderWidth = active ? 2 : 0
        titleLabel.text = item.title
        var detail = ""
        if let name = item.authorName, !name.isEmpty { detail = "@\(name)" }
        if let likes = item.likeCount, likes > 0 {
            detail += (detail.isEmpty ? "" : " · ") + "赞 \(Self.formatCount(likes))"
        }
        if detail.isEmpty { detail = item.isLive == true ? "直播" : "抖音视频" }
        authorLabel.text = detail
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(1, bounds.width)
        let coverHeight = floor(width * 1.32)
        coverView.frame = CGRect(x: 0, y: 0, width: width, height: coverHeight)

        durationLabel.sizeToFit()
        let durationSize = durationLabel.intrinsicContentSize
        durationLabel.frame = CGRect(
            x: max(2, width - durationSize.width - 5),
            y: max(2, coverHeight - durationSize.height - 5),
            width: durationSize.width,
            height: durationSize.height
        )
        playingLabel.sizeToFit()
        playingLabel.frame = CGRect(x: 5, y: 5, width: playingLabel.intrinsicContentSize.width, height: playingLabel.intrinsicContentSize.height)
        titleLabel.frame = CGRect(x: 0, y: coverHeight + 6, width: width, height: 32)
        authorLabel.frame = CGRect(x: 0, y: coverHeight + 6 + 32 + 3, width: width, height: 14)
    }

    private static func formatCount(_ n: Int) -> String {
        if n >= 10000 { return String(format: "%.1f万", Double(n) / 10000.0) }
        return "\(n)"
    }
}

private final class DouyinSearchGridCell: UITableViewCell, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    static let reuseID = "DouyinSearchGridCell"
    private static let columns = 3
    private static let horizontalInset: CGFloat = 10
    private static let interItemSpacing: CGFloat = 6
    private static let lineSpacing: CGFloat = 12
    private static let verticalInset: CGFloat = 8
    private static let labelHeight: CGFloat = 58

    private let layout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var items: [DouyinQueueItem] = []
    private var activeAwemeIDs: Set<String> = []
    private var onSelect: ((Int) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        layout.minimumInteritemSpacing = Self.interItemSpacing
        layout.minimumLineSpacing = Self.lineSpacing
        layout.sectionInset = UIEdgeInsets(
            top: Self.verticalInset,
            left: Self.horizontalInset,
            bottom: Self.verticalInset,
            right: Self.horizontalInset
        )
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.isScrollEnabled = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(DouyinSearchVideoCell.self, forCellWithReuseIdentifier: DouyinSearchVideoCell.reuseID)
        contentView.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: contentView.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(items: [DouyinQueueItem], activeAwemeIDs: Set<String>, onSelect: @escaping (Int) -> Void) {
        self.items = items
        self.activeAwemeIDs = activeAwemeIDs
        self.onSelect = onSelect
        let width = contentView.bounds.width > 0 ? contentView.bounds.width : bounds.width
        if width > 0 {
            layout.itemSize = Self.itemSize(for: width)
        }
        collectionView.reloadData()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 不能读 collectionView.bounds.width：首次布局时内部 collectionView 还没拿到宽度，
        // 会算出 1pt 宽的列，导致 85 条结果被压成一排排小点。
        let width = contentView.bounds.width > 0 ? contentView.bounds.width : bounds.width
        guard width > 0 else { return }
        let size = Self.itemSize(for: width)
        if abs(layout.itemSize.width - size.width) > 0.5 || abs(layout.itemSize.height - size.height) > 0.5 {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    static func preferredHeight(itemCount: Int, containerWidth: CGFloat) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        let size = itemSize(for: containerWidth)
        let rows = (itemCount + columns - 1) / columns
        return verticalInset * 2
            + CGFloat(rows) * size.height
            + CGFloat(max(0, rows - 1)) * lineSpacing
    }

    private static func itemSize(for width: CGFloat) -> CGSize {
        let inner = max(1, width - horizontalInset * 2 - interItemSpacing * CGFloat(columns - 1))
        let columnWidth = max(1, floor(inner / CGFloat(columns)))
        let coverHeight = floor(columnWidth * 1.32)
        return CGSize(width: columnWidth, height: coverHeight + labelHeight)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: DouyinSearchVideoCell.reuseID,
            for: indexPath
        ) as! DouyinSearchVideoCell
        let item = items[indexPath.item]
        let active = item.awemeID.map { activeAwemeIDs.contains($0) } ?? false
        cell.configure(item: item, active: active)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onSelect?(indexPath.item)
    }
}
