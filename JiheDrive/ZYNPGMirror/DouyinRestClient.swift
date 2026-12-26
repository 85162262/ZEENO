import AVFoundation
import CoreVideo
import Foundation
import UIKit

// MARK: - 抖音自建 REST API 配置与播放列表

struct DouyinQueueItem: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case video
        case live
    }

    let id: String
    var title: String
    var kind: Kind
    var input: String          // 分享链接 / aweme_id / live url / room_id
    var lastStreamURL: String?
    var lastReferer: String?
    var lastCoverURL: String?
    var lastDescription: String?
    var isLive: Bool?
    var authorName: String? = nil
    var authorAvatar: String? = nil
    // 推荐流条目字段（手机端登录后由 Go 核心 /api/v1/douyin/feed 返回）。
    var awemeID: String? = nil
    var isFeedItem: Bool? = nil
    var likeCount: Int? = nil
    var commentCount: Int? = nil
    var shareCount: Int? = nil
    var collectCount: Int? = nil
    var musicTitle: String? = nil
    var durationMs: Int? = nil
    var isLiked: Bool? = nil
    /// 手机关键词搜索结果的标记；这类条目播完后按搜索队列继续，队列结束回推荐流。
    var isSearchItem: Bool? = nil
}

struct DouyinSearchQueue: Codable, Equatable {
    var keyword: String
    var items: [DouyinQueueItem]
    var startIndex: Int
    var createdAt: Date
}

final class DouyinSearchQueueStore {
    static let shared = DouyinSearchQueueStore()

    private let activeKey = "douyinSearchActiveQueueV1"
    private let historyKey = "douyinSearchHistoryV1"
    private let maxHistoryCount = 20

    private init() {}

    func loadActiveQueue() -> DouyinSearchQueue? {
        guard let data = UserDefaults.standard.data(forKey: activeKey),
              let queue = try? JSONDecoder().decode(DouyinSearchQueue.self, from: data),
              !queue.items.isEmpty else { return nil }
        return queue
    }

    @discardableResult
    func saveActiveQueue(keyword: String, items: [DouyinQueueItem], startIndex: Int) -> DouyinSearchQueue? {
        guard !items.isEmpty else { return nil }
        let clamped = min(max(0, startIndex), items.count - 1)
        let queue = DouyinSearchQueue(keyword: keyword, items: items, startIndex: clamped, createdAt: Date())
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: activeKey)
        }
        return queue
    }

    func updateActiveStartIndex(_ index: Int) {
        guard var queue = loadActiveQueue(), queue.items.indices.contains(index), queue.startIndex != index else { return }
        queue.startIndex = index
        if let data = try? JSONEncoder().encode(queue) {
            UserDefaults.standard.set(data, forKey: activeKey)
        }
    }

    func clearActiveQueue() {
        UserDefaults.standard.removeObject(forKey: activeKey)
    }

    func loadHistory() -> [String] {
        UserDefaults.standard.stringArray(forKey: historyKey) ?? []
    }

    func addHistory(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var history = loadHistory().filter { $0 != trimmed }
        history.insert(trimmed, at: 0)
        if history.count > maxHistoryCount { history = Array(history.prefix(maxHistoryCount)) }
        UserDefaults.standard.set(history, forKey: historyKey)
    }

    func clearHistory() {
        UserDefaults.standard.removeObject(forKey: historyKey)
    }
}

/// 搜索结果本地缓存：同一个关键词再次搜索时直接显示上次已加载的结果，
/// 不重复请求抖音；下拉刷新可强制重新拉取并覆盖缓存。
struct DouyinSearchCacheEntry: Codable {
    let keyword: String
    let items: [DouyinQueueItem]
    let nextCursor: String
    let searchID: String
    let hasMore: Bool
    let rawCount: Int
    let updatedAt: Date
}

final class DouyinSearchCacheStore {
    static let shared = DouyinSearchCacheStore()

    private let storageKey = "douyinSearchResultCacheV1"
    private let maxEntries = 20
    private let maxItems = 200

    private init() {}

    private func storageKey(for keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func loadAll() -> [String: DouyinSearchCacheEntry] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let map = try? JSONDecoder().decode([String: DouyinSearchCacheEntry].self, from: data) else {
            return [:]
        }
        return map
    }

    private func saveAll(_ map: [String: DouyinSearchCacheEntry]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    func load(keyword: String) -> DouyinSearchCacheEntry? {
        let key = storageKey(for: keyword)
        guard !key.isEmpty else { return nil }
        return loadAll()[key]
    }

    func save(keyword: String, items: [DouyinQueueItem], nextCursor: String,
              searchID: String, hasMore: Bool, rawCount: Int) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = storageKey(for: trimmed)
        guard !key.isEmpty, !items.isEmpty else { return }
        var all = loadAll()
        all[key] = DouyinSearchCacheEntry(
            keyword: trimmed,
            items: Array(items.prefix(maxItems)),
            nextCursor: nextCursor,
            searchID: searchID,
            hasMore: hasMore,
            rawCount: rawCount,
            updatedAt: Date()
        )
        if all.count > maxEntries {
            let kept = all.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(maxEntries)
            all = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        saveAll(all)
    }

    func remove(keyword: String) {
        let key = storageKey(for: keyword)
        guard !key.isEmpty else { return }
        var all = loadAll()
        all.removeValue(forKey: key)
        saveAll(all)
    }
}

struct DouyinSearchPage {
    let items: [DouyinQueueItem]
    let nextCursor: String
    let searchID: String
    let hasMore: Bool
    let rawCount: Int
    let source: String
    let nilType: String
    let nilItem: String
}

final class DouyinRestConfig {
    static let shared = DouyinRestConfig()

    private enum Keys {
        static let baseURL = "douyinRestBaseURL"
        static let apiKey = "douyinRestAPIKey"
        static let items = "douyinRestQueueItems"
    }

    private init() {}

    var baseURL: String {
        get {
            let v = UserDefaults.standard.string(forKey: Keys.baseURL)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? "http://127.0.0.1:8000" : v
        }
        set {
            let cleaned = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            UserDefaults.standard.set(cleaned, forKey: Keys.baseURL)
        }
    }

    /// 进程内 DouyinCore.a 已启动时优先走本机回环端口；未链接/未启动则回退到外部 REST 地址。
    var effectiveBaseURL: String {
        if let local = DouyinCoreBridge.shared.baseURL?.absoluteString {
            return local
        }
        return baseURL
    }

    var apiKey: String {
        get { UserDefaults.standard.string(forKey: Keys.apiKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.apiKey) }
    }

    func loadQueue() -> [DouyinQueueItem] {
        guard let data = UserDefaults.standard.data(forKey: Keys.items),
              let list = try? JSONDecoder().decode([DouyinQueueItem].self, from: data) else {
            return []
        }
        return list
    }

    func saveQueue(_ items: [DouyinQueueItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: Keys.items)
    }

    func addItem(input raw: String, title: String? = nil, kind: DouyinQueueItem.Kind? = nil) -> [DouyinQueueItem] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return loadQueue() }
        let inferredKind: DouyinQueueItem.Kind = kind ?? (trimmed.localizedCaseInsensitiveContains("live.douyin.com") ? .live : .video)
        var list = loadQueue()
        if let idx = list.firstIndex(where: { $0.input == trimmed }) {
            let existing = list.remove(at: idx)
            list.insert(existing, at: 0)
        } else {
            let displayTitle = (title?.isEmpty == false) ? title! : (inferredKind == .live ? "直播间 · \(trimmed.prefix(18))" : "抖音作品 · \(trimmed.prefix(18))")
            list.insert(DouyinQueueItem(id: UUID().uuidString, title: displayTitle, kind: inferredKind, input: trimmed), at: 0)
        }
        if list.count > 50 { list.removeLast(list.count - 50) }
        saveQueue(list)
        return list
    }

    func updateItem(_ updated: DouyinQueueItem) {
        var list = loadQueue()
        if let idx = list.firstIndex(where: { $0.id == updated.id }) {
            list[idx] = updated
            saveQueue(list)
        }
    }
}

// MARK: - 响应模型

struct DouyinMediaResult {
    let title: String
    let descriptionText: String
    let coverURL: String?
    let streamURL: URL
    let referer: String?
    let isLive: Bool
    let quality: String?
    let authorName: String?
    let authorAvatar: String?
}

struct DouyinSessionInfo {
    let loggedIn: Bool
    let verified: Bool
    let uid: String
    let nickname: String
}

struct DouyinFeedPage {
    let items: [DouyinQueueItem]
    let nextRefreshIndex: Int
    let hasMore: Bool
}

enum DouyinRestError: LocalizedError {
    case invalidBaseURL
    case badResponse(Int, String)
    case missingStream(String)
    case taskTimeout
    case loginRequired(String)
    case rateLimited(String)
    case coreUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL: return "未连接抖音核心，请在手机端检查设置"
        case .badResponse(let code, let msg): return "接口错误(\(code))：\(msg)"
        case .missingStream(let msg): return msg
        case .taskTimeout: return "任务轮询超时，请稍后重试"
        case .loginRequired(let msg): return msg
        case .rateLimited(let msg): return msg
        case .coreUnavailable: return "抖音核心未启动，请稍后重试"
        }
    }
}

// MARK: - 自建 REST 客户端（支持长轮询 wait=30 及 202 任务轮询）

final class DouyinRestClient {
    static let shared = DouyinRestClient()

    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 50
        self.session = URLSession(configuration: cfg)
    }

    func resolve(item: DouyinQueueItem, completion: @escaping (Result<DouyinMediaResult, Error>) -> Void) {
        switch item.kind {
        case .video:
            fetchVideo(input: item.input, completion: completion)
        case .live:
            fetchLive(input: item.input, completion: completion)
        }
    }

    func fetchVideo(input: String, completion: @escaping (Result<DouyinMediaResult, Error>) -> Void) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = Self.extractFirstURL(from: trimmed) ?? trimmed
        let isID = !link.contains("http") && link.allSatisfy(\.isNumber)
        var query = [URLQueryItem(name: "wait", value: "30")]
        if isID {
            query.append(URLQueryItem(name: "aweme_id", value: link))
        } else {
            query.append(URLQueryItem(name: "url", value: link))
        }
        request(path: "/api/v1/douyin/video", query: query) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let data):
                completion(Self.parseVideoData(data))
            }
        }
    }

    func fetchLive(input: String, completion: @escaping (Result<DouyinMediaResult, Error>) -> Void) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = Self.extractFirstURL(from: trimmed) ?? trimmed
        var query = [URLQueryItem(name: "wait", value: "30")]
        if link.lowercased().hasPrefix("http") {
            query.append(URLQueryItem(name: "url", value: link))
        } else {
            query.append(URLQueryItem(name: "room_id", value: link))
        }
        request(path: "/api/v1/douyin/live", query: query) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let data):
                completion(Self.parseLiveData(data))
            }
        }
    }

    // MARK: - 抖音登录态与本机推荐流

    func fetchSession(completion: @escaping (Result<DouyinSessionInfo, Error>) -> Void) {
        guard DouyinCoreBridge.shared.baseURL != nil else {
            completion(.failure(DouyinRestError.coreUnavailable))
            return
        }
        request(path: "/api/v1/douyin/session", query: []) { result in
            switch result {
            case .failure(let err): completion(.failure(err))
            case .success(let data): completion(.success(Self.parseSessionInfo(data)))
            }
        }
    }

    func syncSession(cookie: String, userAgent: String,
                     completion: @escaping (Result<DouyinSessionInfo, Error>) -> Void) {
        guard DouyinCoreBridge.shared.baseURL != nil else {
            completion(.failure(DouyinRestError.coreUnavailable))
            return
        }
        let payload: [String: Any] = ["cookie": cookie, "user_agent": userAgent]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            completion(.failure(DouyinRestError.badResponse(0, "登录态数据无法编码")))
            return
        }
        request(path: "/api/v1/douyin/session", method: "POST", body: body) { result in
            switch result {
            case .failure(let err): completion(.failure(err))
            case .success(let data): completion(.success(Self.parseSessionInfo(data)))
            }
        }
    }

    func clearSession(completion: @escaping (Result<DouyinSessionInfo, Error>) -> Void) {
        guard DouyinCoreBridge.shared.baseURL != nil else {
            completion(.failure(DouyinRestError.coreUnavailable))
            return
        }
        request(path: "/api/v1/douyin/session", method: "DELETE") { result in
            switch result {
            case .failure(let err): completion(.failure(err))
            case .success(let data): completion(.success(Self.parseSessionInfo(data)))
            }
        }
    }

    func fetchFeed(count: Int = 10, refreshIndex: Int,
                   completion: @escaping (Result<DouyinFeedPage, Error>) -> Void) {
        let query = [
            URLQueryItem(name: "count", value: String(max(1, min(20, count)))),
            URLQueryItem(name: "refresh_index", value: String(max(0, refreshIndex))),
        ]
        request(path: "/api/v1/douyin/feed", query: query) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let data):
                let rawItems = (data["items"] as? [[String: Any]]) ?? []
                let items = rawItems.compactMap { Self.parseFeedItem($0) }
                let next = Self.intValue(data["next_refresh_index"]) ?? (refreshIndex + 1)
                let hasMore = Self.boolValue(data["has_more"]) ?? !items.isEmpty
                completion(.success(DouyinFeedPage(items: items, nextRefreshIndex: max(refreshIndex + 1, next), hasMore: hasMore)))
            }
        }
    }

    /// 关键词搜索抖音视频。第一页 cursor 传 "0"、search_id 传空；续页带回上一页的 cursor/search_id。
    func search(keyword: String, cursor: String = "0", searchID: String = "", count: Int = 20,
                completion: @escaping (Result<DouyinSearchPage, Error>) -> Void) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(.failure(DouyinRestError.badResponse(0, "搜索关键词不能为空")))
            return
        }
        var query = [
            URLQueryItem(name: "keyword", value: trimmed),
            URLQueryItem(name: "cursor", value: cursor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "0" : cursor),
            URLQueryItem(name: "count", value: String(max(1, min(20, count)))),
        ]
        if !searchID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            query.append(URLQueryItem(name: "search_id", value: searchID))
        }
        AppDebugLog.shared.log(.douyin, "搜索请求：keyword=「\(trimmed)」cursor=\(cursor) search_id=\(searchID.isEmpty ? "-" : searchID) count=\(max(1, min(20, count)))")
        request(path: "/api/v1/douyin/search", query: query) { result in
            switch result {
            case .failure(let err):
                AppDebugLog.shared.log(.douyin, "搜索接口失败：keyword=「\(trimmed)」错误=\(err.localizedDescription)")
                completion(.failure(err))
            case .success(let data):
                let rawItems = (data["items"] as? [[String: Any]]) ?? []
                let items = rawItems.compactMap { Self.parseFeedItem($0, idPrefix: "search-", isSearchItem: true) }
                let nextCursor = Self.stringValue(data["cursor"])
                let nextSearchID = Self.stringValue(data["search_id"])
                let hasMore = Self.boolValue(data["has_more"]) ?? false
                AppDebugLog.shared.log(.douyin, "搜索接口返回：raw=\(Self.intValue(data["raw_count"]) ?? 0) 解析可播=\(items.count) source=\(Self.stringValue(data["source"])) has_more=\(hasMore) cursor=\(nextCursor)")
                completion(.success(DouyinSearchPage(
                    items: items,
                    nextCursor: nextCursor.isEmpty ? "0" : nextCursor,
                    searchID: nextSearchID,
                    hasMore: hasMore,
                    rawCount: Self.intValue(data["raw_count"]) ?? 0,
                    source: Self.stringValue(data["source"]),
                    nilType: Self.stringValue(data["nil_type"]),
                    nilItem: Self.stringValue(data["nil_item"])
                )))
            }
        }
    }

    private static func parseSessionInfo(_ data: [String: Any]) -> DouyinSessionInfo {
        DouyinSessionInfo(
            loggedIn: boolValue(data["logged_in"]) ?? false,
            verified: boolValue(data["verified"]) ?? false,
            uid: stringValue(data["uid"]),
            nickname: stringValue(data["nickname"])
        )
    }

    private static func parseFeedItem(_ data: [String: Any], idPrefix: String = "feed-",
                                      isSearchItem: Bool? = nil) -> DouyinQueueItem? {
        let awemeID = stringValue(data["id"])
        let stream = stringValue(data["stream_url"])
        // 搜索结果卡片有时不直接带 mp4 直链，只要 awemeID 存在就保留，播放时走详情解析取流。
        guard !awemeID.isEmpty, !stream.isEmpty || isSearchItem == true else { return nil }
        let title = stringValue(data["title"]).isEmpty ? "抖音视频" : stringValue(data["title"])
        let description = stringValue(data["description"]).isEmpty ? title : stringValue(data["description"])
        let authorName = stringValue(data["author_name"])
        let authorAvatar = stringValue(data["author_avatar"])
        let coverURL = stringValue(data["cover_url"])
        let referer = stringValue(data["referer"]).isEmpty ? "https://www.douyin.com/" : stringValue(data["referer"])
        let musicTitle = stringValue(data["music_title"])
        return DouyinQueueItem(
            id: "\(idPrefix)\(awemeID)",
            title: title,
            kind: .video,
            input: "https://www.douyin.com/video/\(awemeID)",
            lastStreamURL: stream.isEmpty ? nil : stream,
            lastReferer: referer,
            lastCoverURL: coverURL.isEmpty ? nil : coverURL,
            lastDescription: description,
            isLive: false,
            authorName: authorName.isEmpty ? nil : authorName,
            authorAvatar: authorAvatar.isEmpty ? nil : authorAvatar,
            awemeID: awemeID,
            isFeedItem: true,
            likeCount: intValue(data["like_count"]) ?? 0,
            commentCount: intValue(data["comment_count"]) ?? 0,
            shareCount: intValue(data["share_count"]) ?? 0,
            collectCount: intValue(data["collect_count"]) ?? 0,
            musicTitle: musicTitle.isEmpty ? nil : musicTitle,
            durationMs: intValue(data["duration_ms"]),
            isLiked: boolValue(data["is_liked"]) ?? false,
            isSearchItem: isSearchItem
        )
    }

    private static func stringValue(_ raw: Any?) -> String {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return ""
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        if let s = raw as? String {
            switch s.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private static func extractFirstURL(from text: String) -> String? {
        guard let range = text.range(of: #"https?://[^\s，。！？、；：""'<>]+"#, options: .regularExpression) else {
            return nil
        }
        let raw = String(text[range])
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: ").,;!?"))
    }

    private func buildURL(path: String, query: [URLQueryItem] = []) -> URL? {
        let root = DouyinRestConfig.shared.effectiveBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var comps = URLComponents(string: root + path) else { return nil }
        if !query.isEmpty { comps.queryItems = query }
        return comps.url
    }

    private func request(path: String, query: [URLQueryItem] = [], method: String = "GET",
                         body: Data? = nil,
                         completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard let url = buildURL(path: path, query: query) else {
            completion(.failure(DouyinRestError.invalidBaseURL))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        let key = DouyinRestConfig.shared.apiKey
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        session.dataTask(with: req) { [weak self] responseBody, resp, err in
            if let err {
                completion(.failure(err))
                return
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard let responseBody,
                  let obj = try? JSONSerialization.jsonObject(with: responseBody) as? [String: Any] else {
                completion(.failure(DouyinRestError.badResponse(status, "响应不是有效 JSON")))
                return
            }
            // 202 异步任务轮询
            if status == 202 {
                let dataDict = (obj["data"] as? [String: Any]) ?? obj
                if let taskID = dataDict["task_id"] as? String, !taskID.isEmpty {
                    self?.pollTask(taskID: taskID, attempt: 0, completion: completion)
                    return
                }
            }
            let success = obj["success"] as? Bool ?? (status >= 200 && status < 300)
            guard success, let data = obj["data"] as? [String: Any] else {
                let errMsg = Self.extractErrorMessage(obj["error"])
                    ?? Self.extractErrorMessage(obj["message"])
                    ?? "请求失败"
                if status == 401 || Self.intValue(obj["code"]) == 401 {
                    completion(.failure(DouyinRestError.loginRequired(errMsg)))
                } else if status == 429 || Self.intValue(obj["code"]) == 429 {
                    completion(.failure(DouyinRestError.rateLimited(errMsg)))
                } else {
                    completion(.failure(DouyinRestError.badResponse(status, errMsg)))
                }
                return
            }
            completion(.success(data))
        }.resume()
    }

    private func pollTask(taskID: String, attempt: Int, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard attempt < 25 else {
            completion(.failure(DouyinRestError.taskTimeout))
            return
        }
        guard let url = buildURL(path: "/api/v1/tasks/\(taskID)") else {
            completion(.failure(DouyinRestError.invalidBaseURL))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        let key = DouyinRestConfig.shared.apiKey
        if !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.session.dataTask(with: req) { body, resp, err in
                if let err {
                    completion(.failure(err))
                    return
                }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let body,
                      let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                    completion(.failure(DouyinRestError.badResponse(status, "轮询响应无效")))
                    return
                }
                let data = (obj["data"] as? [String: Any]) ?? obj
                let state = (data["state"] as? String ?? "").lowercased()
                if state == "pending" || state == "queued" || state == "running" || state == "processing" {
                    self?.pollTask(taskID: taskID, attempt: attempt + 1, completion: completion)
                    return
                }
                if state == "failed" || state == "error" || (obj["success"] as? Bool == false) {
                    let msg = Self.extractErrorMessage(obj["error"] ?? data["error"]) ?? "任务执行失败"
                    completion(.failure(DouyinRestError.badResponse(status, msg)))
                    return
                }
                let payload: [String: Any]
                if let result = data["result"] as? [String: Any] {
                    payload = result
                } else if let nested = data["data"] as? [String: Any] {
                    // v5 `/api/v1/tasks/{id}` 完成时把结果放在 task.data 里。
                    payload = nested
                } else {
                    payload = data
                }
                completion(.success(payload))
            }.resume()
        }
    }

    private static func extractErrorMessage(_ raw: Any?) -> String? {
        if let s = raw as? String, !s.isEmpty { return s }
        if let d = raw as? [String: Any] {
            if let m = d["message"] as? String, !m.isEmpty { return m }
            if let m = d["detail"] as? String, !m.isEmpty { return m }
        }
        return nil
    }

    private static func parseVideoData(_ data: [String: Any]) -> Result<DouyinMediaResult, Error> {
        let title = (data["title"] as? String) ?? "抖音视频"
        let desc = (data["description"] as? String) ?? ""
        let media = data["media"] as? [String: Any]
        let video = media?["video"] as? [String: Any]
        let streams = (media?["streams"] as? [[String: Any]]) ?? []
        let access = media?["access"] as? [String: Any]
        let referer = access?["referer"] as? String
        let author = data["author"] as? [String: Any]
        let authorName = (author?["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let authorAvatar = author?["avatar"] as? String

        var coverURL: String?
        if let covers = media?["covers"] as? [[String: Any]], let first = covers.first {
            coverURL = first["url"] as? String ?? (first["urls"] as? [String])?.first
        }

        let primaryStr = (video?["url"] as? String)
            ?? streams.compactMap({ $0["url"] as? String }).first
        guard let primaryStr, let streamURL = URL(string: primaryStr) else {
            return .failure(DouyinRestError.missingStream("未获取到可用的 mp4 直链"))
        }
        return .success(DouyinMediaResult(
            title: title,
            descriptionText: desc,
            coverURL: coverURL,
            streamURL: streamURL,
            referer: referer,
            isLive: false,
            quality: nil,
            authorName: (authorName?.isEmpty == false) ? authorName : nil,
            authorAvatar: (authorAvatar?.isEmpty == false) ? authorAvatar : nil
        ))
    }

    private static func parseLiveData(_ data: [String: Any]) -> Result<DouyinMediaResult, Error> {
        let title = (data["title"] as? String) ?? "抖音直播"
        let isLive = (data["is_live"] as? Bool) ?? false
        let coverURL = (data["cover"] as? [String: Any])?["url"] as? String
        let referer = (data["access"] as? [String: Any])?["referer"] as? String
        let author = data["author"] as? [String: Any]
        let authorName = (author?["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let authorAvatar = author?["avatar"] as? String
        let streams = (data["streams"] as? [[String: Any]]) ?? []

        // AVPlayer 原生支持 HLS (m3u8)，不支持直接播 flv
        let hlsStreams = streams.filter { (($0["format"] as? String) ?? "").lowercased() == "hls" }
        let ordered = hlsStreams.sorted { a, b in
            let qa = (a["quality"] as? String ?? "").uppercased()
            let qb = (b["quality"] as? String ?? "").uppercased()
            return qualityRank(qa) < qualityRank(qb)
        }
        let chosen = ordered.first
        guard let urlStr = chosen?["url"] as? String, let streamURL = URL(string: urlStr) else {
            let hint = isLive ? "直播间未返回 AVPlayer 可播的 HLS(m3u8) 流" : "当前直播间未开播"
            return .failure(DouyinRestError.missingStream(hint))
        }
        return .success(DouyinMediaResult(
            title: title,
            descriptionText: isLive ? "正在直播" : "未开播",
            coverURL: coverURL,
            streamURL: streamURL,
            referer: referer,
            isLive: isLive,
            quality: chosen?["quality"] as? String,
            authorName: (authorName?.isEmpty == false) ? authorName : nil,
            authorAvatar: (authorAvatar?.isEmpty == false) ? authorAvatar : nil
        ))
    }

    private static func qualityRank(_ q: String) -> Int {
        switch q {
        case "FULL_HD1": return 0
        case "HD1": return 1
        case "SD1": return 2
        case "SD2": return 3
        default: return 10
        }
    }
}

// MARK: - 原生 AVPlayer 播放器（支持 Referer 头与 CVPixelBuffer 拉帧投仪表）

final class DouyinNativePlayer {
    private let player = AVPlayer()
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    private var item: AVPlayerItem?
    private var currentURL: URL?
    /// 预热接下来的 1～2 条推荐视频，切下一条时直接复用 AVPlayerItem。
    private var preloadedItems: [String: AVPlayerItem] = [:]
    private var preloadOrder: [String] = []
    private var lastFrame: CVPixelBuffer?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private(set) var isPlaying = false
    private var didLogAudioSession = false

    var onEnded: (() -> Void)?
    var onFailed: ((String) -> Void)?
    var onLog: ((String) -> Void)?

    init() {
        player.actionAtItemEnd = .pause
        // 关闭起播前长时间等待，有首帧即可秒开。
        player.automaticallyWaitsToMinimizeStalling = false
        player.isMuted = false
        player.volume = 1.0
    }

    /// 抖音视频的 AVPlayer 不会自动把共享音频会话从 `.ambient` 切到 `.playback`，
    /// 手机静音键打开时声音会被系统静音；每次起播/恢复前显式激活播放会话。
    private func prepareAudioSession() {
        player.isMuted = false
        player.volume = 1.0
        let result = MediaAudioSession.activatePlayback()
        if !didLogAudioSession || result.hasPrefix("失败") {
            didLogAudioSession = true
            onLog?("播放音频会话：\(result)")
        }
    }

    func preload(url: URL, referer: String?) {
        let key = url.absoluteString
        if currentURL?.absoluteString == key || preloadedItems[key] != nil { return }
        let asset = Self.makeAsset(url: url, referer: referer)
        let candidate = AVPlayerItem(asset: asset)
        candidate.preferredForwardBufferDuration = 2.0
        preloadedItems[key] = candidate
        preloadOrder.append(key)
        while preloadOrder.count > 2 {
            let dropped = preloadOrder.removeFirst()
            preloadedItems.removeValue(forKey: dropped)
        }
        asset.loadValuesAsynchronously(forKeys: ["playable", "tracks", "duration"], completionHandler: nil)
    }

    func clearPreload() {
        preloadedItems.removeAll()
        preloadOrder.removeAll()
    }

    private static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.212 Safari/537.36"

    private static func makeAsset(url: URL, referer: String?) -> AVURLAsset {
        // 优先走本机 Go 核心的媒体代理：由核心带浏览器 UA + Referer 去 CDN 取流，
        // 避免 AVPlayer 默认 AppleCoreMedia UA 被抖音 CDN 拒绝（403/无法打开），
        // 同时保留 Range，拖动进度和预加载都正常。核心未启动时回退直连。
        let targetURL = mediaProxyURL(for: url) ?? url
        var headers: [String: String] = [
            "User-Agent": webUserAgent,
            "Accept": "*/*",
            "Accept-Language": "zh-CN,zh;q=0.9",
        ]
        if let referer, !referer.isEmpty {
            headers["Referer"] = referer
        } else {
            headers["Referer"] = "https://www.douyin.com/"
        }
        return AVURLAsset(url: targetURL, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
    }

    private static func mediaProxyURL(for url: URL) -> URL? {
        guard let base = DouyinCoreBridge.shared.baseURL else { return nil }
        var comps = URLComponents(
            url: base.appendingPathComponent("api/v1/douyin/media"),
            resolvingAgainstBaseURL: false
        )
        comps?.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        return comps?.url
    }

    func load(url: URL, referer: String?, autoplay: Bool = true) {
        let key = url.absoluteString
        let reused = preloadedItems.removeValue(forKey: key)
        preloadOrder.removeAll { $0 == key }
        stop(keepPreload: true)
        currentURL = url
        let newItem: AVPlayerItem
        if let reused {
            newItem = reused
        } else {
            newItem = AVPlayerItem(asset: Self.makeAsset(url: url, referer: referer))
        }
        newItem.preferredForwardBufferDuration = 2.0
        newItem.add(output)
        item = newItem
        prepareAudioSession()
        player.replaceCurrentItem(with: newItem)

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: newItem, queue: .main
        ) { [weak self] _ in
            self?.isPlaying = false
            self?.onEnded?()
        }
        statusObserver = newItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let message = observed.error?.localizedDescription ?? "未知播放错误"
            DispatchQueue.main.async {
                guard let self, self.item === observed else { return }
                self.isPlaying = false
                self.onFailed?(message)
            }
        }
        if autoplay {
            player.play()
            isPlaying = true
        }
    }

    func togglePlayPause() -> Bool {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            prepareAudioSession()
            player.play()
            isPlaying = true
        }
        return isPlaying
    }

    /// 播放结束后像抖音一样从头循环。
    func replay() {
        guard item != nil else { return }
        prepareAudioSession()
        player.seek(to: .zero)
        player.play()
        isPlaying = true
    }

    /// 0…1 播放进度；直播或时长未知时返回 0，界面据此隐藏进度条。
    func playbackProgress() -> Double {
        guard let item else { return 0 }
        let duration = item.duration.seconds
        let current = player.currentTime().seconds
        guard duration.isFinite, duration > 0, current.isFinite, current >= 0 else { return 0 }
        return min(1, max(0, current / duration))
    }

    func copyFrame() -> CVPixelBuffer? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        if time.isValid, output.hasNewPixelBuffer(forItemTime: time),
           let buf = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
            lastFrame = buf
            return buf
        }
        return lastFrame
    }

    func stop(keepPreload: Bool = false) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        statusObserver?.invalidate()
        statusObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        item = nil
        currentURL = nil
        lastFrame = nil
        isPlaying = false
        if !keepPreload {
            clearPreload()
        }
    }
}
