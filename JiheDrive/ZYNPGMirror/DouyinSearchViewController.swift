import UIKit

/// 手机端抖音关键词搜索：搜索历史、结果列表、加载更多，点一条结果即把
/// 搜索结果队列投到仪表端抖音页播放；全部播主后仪表自动回到推荐流。
final class DouyinSearchViewController: UITableViewController, UISearchBarDelegate {
    private enum Row {
        case history(String)
        case clearHistory
        case info(String)
        case result(Int)
        case loadMore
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
    private var requestToken = UUID()
    private var activeAwemeIDs: Set<String> = []
    private var pendingKeywordAfterLogin: String?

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
        view.backgroundColor = .systemGroupedBackground
        tableView.keyboardDismissMode = .onDrag
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76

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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let header = tableView.tableHeaderView else { return }
        let targetWidth = tableView.bounds.width
        if abs(header.frame.width - targetWidth) > 0.5 {
            header.frame.size.width = targetWidth
            tableView.tableHeaderView = header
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
            } else if results.isEmpty {
                if rawCount > 0 {
                    rows = [.info("抖音返回了 \(rawCount) 条结果，但没有解析到可播放的视频流，换一个关键词或稍后重试。")]
                } else {
                    rows = [.info("抖音搜索接口返回 0 条结果，可能是搜索风控或接口没有返回内容。稍后重试一次，或重新登录抖音再试。")]
                }
            } else {
                header = "搜索结果 · \(results.count) 条"
                footer = "点一条结果：从这条开始依次播放搜索结果，全部播完自动回推荐流。"
                rows = results.indices.map { Row.result($0) }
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
        case .result(let index):
            let cell = tableView.dequeueReusableCell(withIdentifier: "result") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "result")
            let item = results[index]
            cell.textLabel?.text = item.title
            cell.textLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
            cell.textLabel?.numberOfLines = 2
            cell.textLabel?.textColor = .label
            var detail = subtitle(for: item)
            let isActive = item.awemeID.map { activeAwemeIDs.contains($0) } ?? false
            if isActive { detail = "正在投屏 · " + detail }
            cell.detailTextLabel?.text = detail
            cell.detailTextLabel?.font = .systemFont(ofSize: 12)
            cell.detailTextLabel?.textColor = isActive ? .systemPink : .secondaryLabel
            cell.detailTextLabel?.numberOfLines = 2
            cell.imageView?.image = UIImage(systemName: item.isLive == true ? "dot.radiowaves.left.and.right" : "play.rectangle.fill")
            cell.imageView?.tintColor = .systemPink
            cell.accessoryType = isActive ? .checkmark : .disclosureIndicator
            cell.selectionStyle = .default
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
        }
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
        case .result(let index):
            castResult(at: index)
        case .loadMore:
            loadMore()
        }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // 只响应用户主动拖到底部；表格 reload 调整 contentSize 时不能自动连翻多页，
        // 否则会瞬间打满抖音搜索配额并触发 verify_check。
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        guard !loading, !loadingMore, hasMore, errorMessage == nil, !results.isEmpty else { return }
        let maxOffset = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        if scrollView.contentOffset.y > maxOffset - 120 {
            loadMore()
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

    private func runSearch(_ rawKeyword: String) {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        guard ensureLoggedIn() else {
            pendingKeywordAfterLogin = keyword
            return
        }

        DouyinSearchQueueStore.shared.addHistory(keyword)
        AppDebugLog.shared.log(.douyin, "搜索开始：keyword=「\(keyword)」")
        currentKeyword = keyword
        searched = true
        loading = true
        loadingMore = false
        errorMessage = nil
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
        DouyinRestClient.shared.search(keyword: keyword, cursor: cursor, searchID: searchID, count: 10) { [weak self] result in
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
                    AppDebugLog.shared.log(.douyin, "搜索完成：keyword=「\(keyword)」source=\(page.source) raw=\(page.rawCount) items=\(page.items.count) nil=\(page.nilType.isEmpty ? "-" : page.nilType)/\(page.nilItem.isEmpty ? "-" : page.nilItem) has_more=\(page.hasMore)")
                    self.rebuildSections()
                case .failure(let error):
                    AppDebugLog.shared.log(.douyin, "搜索失败：keyword=「\(keyword)」错误=\(error.localizedDescription)")
                    self.errorMessage = error.localizedDescription
                    self.rebuildSections()
                    if let restError = error as? DouyinRestError, case .loginRequired = restError {
                        self.offerLogin(message: error.localizedDescription)
                    }
                }
            }
        }
    }

    private func loadMore() {
        guard !loading, !loadingMore, hasMore, !currentKeyword.isEmpty else { return }
        loadingMore = true
        rebuildSections()
        let token = requestToken
        let cursor = nextCursor
        let sid = searchID
        DouyinRestClient.shared.search(keyword: currentKeyword, cursor: cursor, searchID: sid, count: 10) { [weak self] result in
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
                    AppDebugLog.shared.log(.douyin, "加载更多：keyword=「\(self.currentKeyword)」source=\(page.source) raw=\(page.rawCount) items=\(page.items.count) 总=\(self.results.count)")
                    self.rebuildSections()
                case .failure(let error):
                    AppDebugLog.shared.log(.douyin, "加载更多失败：keyword=「\(self.currentKeyword)」错误=\(error.localizedDescription)")
                    self.rebuildSections()
                    self.presentAlert(title: "加载更多失败", message: error.localizedDescription)
                }
            }
        }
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
