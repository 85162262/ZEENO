import Foundation

/// 社区任务：发帖 → 点赞 → 评论 → 分享 → 删帖（对齐小程序 communityTask.js）
/// 发帖只允许手动点一次；今日已发过就不再 create；临时动态尽量当天/次日自动清理。
enum CommunityTask {
    private static let base = "/v1.0/social/cfmotoserversocial"
    private static let mine = "/v1.0/mine/cfmotoservermine"
    private static let lock = CommunityTaskLock()

    private static let beijingDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let beijingMinuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func todayKey() -> String {
        beijingDayFormatter.string(from: Date())
    }

    static func isDoneToday(userId: String?) -> Bool {
        guard let userId, !userId.isEmpty else { return false }
        let key = markKey(userId)
        if UserDefaults.standard.bool(forKey: key) { return true }
        return UserDefaults(suiteName: WidgetSnapshot.suiteName)?.bool(forKey: key) ?? false
    }

    static func markDone(userId: String) {
        let key = markKey(userId)
        UserDefaults.standard.set(true, forKey: key)
        let defaults = UserDefaults(suiteName: WidgetSnapshot.suiteName)
        defaults?.set(true, forKey: key)
        defaults?.synchronize()
    }

    /// 今日社区是否完成：本地日期标记或积分明细显示四项已拿满。
    /// 仅“今天有帖”不算完成，否则会跳过点赞/评论/分享。
    static func resolveDone(userId: String) async -> Bool {
        if isDoneToday(userId: userId) { return true }
        if await doneFromIntegral(userId: userId) {
            markDone(userId: userId)
            return true
        }
        return false
    }

    static func dayKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let num = Double(trimmed), num > 1_000_000_000 {
            let seconds = num > 10_000_000_000 ? num / 1000.0 : num
            return beijingDayFormatter.string(from: Date(timeIntervalSince1970: seconds))
        }
        let normalized = trimmed
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: "/", with: "-")
        guard let match = normalized.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else {
            return nil
        }
        return String(normalized[match])
    }

    private static func markKey(_ userId: String) -> String {
        "jihe.community.done.\(userId).\(todayKey())"
    }

    struct Result: Sendable {
        var success: Bool
        var summary: String
        var targetId: String? = nil
        var cleanupArticleId: String? = nil
        var cleanupArticleIds: [String] = []
    }

    struct CleanupOutcome: Sendable {
        var deleted: Bool
        var locatedId: String?
        var deletedId: String?
        var detail: String
    }

    struct HistoryPost: Identifiable, Sendable, Equatable {
        let id: String
        let candidateIds: [String]
        let postType: String?
        let content: String
        let createdAt: String
        let dayKey: String?
        let imageCount: Int
        let likeCount: Int
        let commentCount: Int
        let isCheckInLike: Bool
    }

    static func run(userId: String) async -> Result {
        await lock.run {
            await runLocked(userId: userId)
        }
    }

    private static func runLocked(userId: String) async -> Result {
        // 先把前几天的临时动态清掉，再判断今日任务，避免旧帖占位。
        await cleanupOldTemporaryPosts(userId: userId)
        let doneByPoints = await doneFromIntegral(userId: userId)
        if isDoneToday(userId: userId) || doneByPoints {
            markDone(userId: userId)
            return Result(success: true, summary: "今日社区已完成")
        }

        var steps: [String] = []
        do {
            var existing = await todayPost(userId: userId)
            var postId = existing?.id
            var articleId = existing?.articleId ?? postId

            if postId == nil {
                let content = temporaryContent()
                let create = try await ZeehoClient.shared.post(
                    "\(base)/commonArticle",
                    body: [
                        "postSubInfo": ["topicList": []],
                        "topicid": "",
                        "postcontent": content,
                    ]
                )
                let createCode = ZeehoClient.codeString(create["code"])
                let createMsg = "\(create["message"] ?? create["msg"] ?? "")"
                let createOK = createCode == "10000"
                let createAlready = createMsg.contains("重复")
                    || createMsg.contains("上限")
                    || createMsg.contains("已发")
                    || createMsg.contains("已完成")
                    || createMsg.contains("频繁")
                    || createMsg.contains("过多")
                    || createMsg.contains("次数")
                steps.append(createOK ? "发帖:OK" : (createAlready ? "发帖:已做" : "发帖:FAIL"))
                if createOK || createAlready {
                    // 先记 pending，删除失败/中途退出时下次继续清理
                    if let created = firstID(create["data"]) ?? postId {
                        addPending(created, userId: userId)
                    }
                }
                if !createOK, !createAlready {
                    return Result(success: false, summary: steps.joined(separator: " | "))
                }
                if createOK {
                    postId = firstID(create["data"])
                }
                if postId == nil {
                    existing = await todayPost(userId: userId)
                    postId = existing?.id
                    articleId = existing?.articleId ?? postId
                }
            } else {
                steps.append("发帖:今日已有")
            }

            guard let postId else {
                return Result(success: false, summary: steps.joined(separator: " | "))
            }
            articleId = articleId ?? postId
            addPending(articleId ?? postId, userId: userId)

            try await Task.sleep(nanoseconds: 300_000_000)
            let like = try await ZeehoClient.shared.post(
                "\(base)/socialCommu/likeFavoriteInfo",
                body: ["postId": postId, "kindFlag": "0"]
            )
            let likeOK = ZeehoClient.codeString(like["code"]) == "10000"
            steps.append(likeOK ? "点赞:OK" : "点赞:FAIL")

            try await Task.sleep(nanoseconds: 250_000_000)
            let comment = try await ZeehoClient.shared.post(
                "\(base)/commentInfo",
                body: [
                    "postid": postId,
                    "userId": userId,
                    "comments": commentText(),
                    "sendTos": "[\n\n]",
                ]
            )
            let commentOK = ZeehoClient.codeString(comment["code"]) == "10000"
            steps.append(commentOK ? "评论:OK" : "评论:FAIL")

            try await Task.sleep(nanoseconds: 250_000_000)
            let share = try await ZeehoClient.shared.put("\(base)/article/share/\(postId)")
            let shareOK = ZeehoClient.codeString(share["code"]) == "10000"
            steps.append(shareOK ? "分享:OK" : "分享:FAIL")
            _ = try? await ZeehoClient.shared.get("\(mine)/integral/adjustByShare")

            if likeOK, commentOK, shareOK {
                let deletionIDs = [articleId, postId].compactMap { $0 }.filter { !$0.isEmpty }
                if !deletionIDs.isEmpty {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    let deletedID = await deleteArticleCandidates(deletionIDs)
                    if let deletedID {
                        for id in deletionIDs { removePending(id, userId: userId) }
                        removePending(deletedID, userId: userId)
                        steps.append("删除:OK")
                    } else {
                        steps.append("删除:稍后重试")
                    }
                }
                markDone(userId: userId)
            } else {
                steps.append("任务未完成，临时动态保留到下次")
            }
            await cleanupOldTemporaryPosts(userId: userId)
            return Result(success: likeOK && commentOK && shareOK, summary: steps.joined(separator: " | "))
        } catch {
            steps.append(error.localizedDescription)
            return Result(success: false, summary: steps.joined(separator: " | "))
        }
    }

    private static func temporaryContent() -> String {
        "今日签到打卡 \(todayKey())，稍后自动清理。"
    }

    private static func commentText() -> String {
        "今日签到完成，安全骑行。"
    }

    private static func deleteArticle(_ articleId: String) async -> Bool {
        await deleteArticleCandidates([articleId]) != nil
    }

    /// 尝试所有候选 ID（postId / articleId / tuuid / uuid / id）与两种 postType。
    /// 发帖接口与 mineArticleInfo 返回的 ID 字段并不总是一致，旧版只取 articleId 会导致删帖失败。
    private static func deleteArticleCandidatesDetailed(
        _ ids: [String],
        preferredPostType: String? = nil
    ) async -> (deletedId: String?, lastError: String?) {
        var seen = Set<String>()
        let unique = ids.filter { !$0.isEmpty && $0 != "<null>" && $0 != "null" && seen.insert($0).inserted }
        var types: [String] = []
        if let preferredPostType, !preferredPostType.isEmpty, preferredPostType != "<null>" {
            types.append(preferredPostType)
        }
        for t in ["1", "0"] where !types.contains(t) {
            types.append(t)
        }
        var lastError: String? = nil
        for id in unique {
            for type in types {
                do {
                    let res = try await ZeehoClient.shared.delete(
                        "\(base)/commonArticle/deleteArticle",
                        query: ["articleId": id, "postType": type]
                    )
                    let code = ZeehoClient.codeString(res["code"])
                    if code == "10000" {
                        return (id, nil)
                    }
                    let msg = ZeehoClient.errorText(res) ?? "\(res["message"] ?? res["msg"] ?? "")"
                    lastError = "code=\(code.isEmpty ? "?" : code) \(msg)".trimmingCharacters(in: .whitespaces)
                } catch {
                    lastError = error.localizedDescription
                }
            }
        }
        return (nil, lastError)
    }

    private static func deleteArticleCandidates(_ ids: [String], preferredPostType: String? = nil) async -> String? {
        await deleteArticleCandidatesDetailed(ids, preferredPostType: preferredPostType).deletedId
    }

    private struct ExistingPost {
        var id: String
        var articleId: String?
        var candidateIds: [String] = []
        var postType: String? = nil
    }

    private static func articleList(_ data: Any?) -> [[String: Any]] {
        if let list = data as? [[String: Any]] { return list }
        guard let map = data as? [String: Any] else { return [] }
        return (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
    }

    private static func idOf(_ item: [String: Any], keys: [String] = ["postId", "postid", "uuid", "tuuid", "id", "articleId"]) -> String? {
        for key in keys {
            let text = "\(item[key] ?? "")".trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != "<null>" { return text }
        }
        return nil
    }

    private static func postIDCandidates(from item: [String: Any]) -> [String] {
        var result: [String] = []
        let keys = ["articleId", "articleID", "postId", "postid", "tuuid", "uuid", "id"]
        for key in keys {
            guard let raw = item[key], !(raw is NSNull) else { continue }
            let text = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != "<null>", text != "null", !result.contains(text) {
                result.append(text)
            }
        }
        return result
    }

    private static func todayPost(userId: String, expectedContent: String? = nil) async -> ExistingPost? {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "20"]
        ) else { return nil }
        let today = todayKey()
        let expected = expectedContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let list = articleList(res["data"])

        // 优先匹配内容完全一致的今天动态
        if !expected.isEmpty {
            for item in list {
                let text = "\(item["postcontent"] ?? item["content"] ?? item["postContent"] ?? "")"
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
                let isTodayOrUndated = dayKey(when) == nil || dayKey(when) == today
                guard isTodayOrUndated, text == expected || text.contains(expected) else { continue }
                let candidates = postIDCandidates(from: item)
                if let id = candidates.first {
                    let pt = "\(item["postType"] ?? item["posttype"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
                    return ExistingPost(
                        id: id,
                        articleId: idOf(item, keys: ["articleId", "articleID", "tuuid", "uuid", "postId", "id"]),
                        candidateIds: candidates,
                        postType: (pt.isEmpty || pt == "<null>") ? nil : pt
                    )
                }
            }
        }

        // 回退匹配今天的任意一条最新动态
        for item in list {
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) == today else { continue }
            let candidates = postIDCandidates(from: item)
            guard let id = candidates.first else { continue }
            let pt = "\(item["postType"] ?? item["posttype"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            return ExistingPost(
                id: id,
                articleId: idOf(item, keys: ["articleId", "articleID", "tuuid", "uuid", "postId", "id"]),
                candidateIds: candidates,
                postType: (pt.isEmpty || pt == "<null>") ? nil : pt
            )
        }
        return nil
    }

    private static func pendingKey(_ userId: String) -> String {
        "jihe.community.pendingDelete.\(userId)"
    }

    private static func pendingIDs(_ userId: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: pendingKey(userId)) ?? []
    }

    private static func addPending(_ id: String, userId: String) {
        var ids = pendingIDs(userId)
        let entry = "\(id)|\(todayKey())"
        guard !ids.contains(where: { $0 == entry || $0.hasPrefix("\(id)|") }) else { return }
        ids.append(entry)
        if ids.count > 20 { ids = Array(ids.suffix(20)) }
        UserDefaults.standard.set(ids, forKey: pendingKey(userId))
    }

    private static func removePending(_ id: String, userId: String) {
        var ids = pendingIDs(userId)
        ids.removeAll { $0 == id || $0.hasPrefix("\(id)|") }
        UserDefaults.standard.set(ids, forKey: pendingKey(userId))
    }

    /// 只清“稍后自动清理”的旧帖，最多 5 条；今天刚发的留到任务结束再删。
    private static func cleanupOldTemporaryPosts(userId: String) async {
        var deleted = 0
        let today = todayKey()
        for entry in pendingIDs(userId) {
            guard deleted < 5 else { break }
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            guard let id = parts.first, !id.isEmpty else { continue }
            if parts.count > 1, parts[1] == today { continue }
            if await deleteArticle(id) {
                removePending(id, userId: userId)
                deleted += 1
            }
        }
        guard deleted < 5 else { return }
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "20"]
        ) else { return }
        for item in articleList(res["data"]) {
            guard deleted < 5 else { break }
            let text = "\(item["postcontent"] ?? item["content"] ?? item["postContent"] ?? "")"
            guard text.contains("稍后自动清理") else { continue }
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) != today else { continue }
            guard let id = idOf(item, keys: ["articleId", "articleID", "tuuid", "uuid", "postId", "id"]) else { continue }
            if await deleteArticle(id) {
                removePending(id, userId: userId)
                deleted += 1
            }
        }
    }

    static func doneFromIntegral(userId: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(mine)/integral/getByUserId",
            query: ["userId": userId, "page": "1", "pageSize": "30"]
        ) else { return false }
        let list = integralList(res["data"])
        let today = todayKey()
        var post = false, like = false, share = false
        for item in list {
            let code = "\(item["code"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            let completeFlag = "\(item["completeFlag"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            let name = "\(item["name"] ?? item["integralName"] ?? item["ruleName"] ?? item["title"] ?? "")"
            let remarks = "\(item["remarks"] ?? "")"
            if (name + remarks).contains("社区任务") { return true }
            let when = "\(item["createDate"] ?? item["updateDate"] ?? item["createTime"] ?? "")"
            let key = dayKey(when)
            let isItemDone = completeFlag == "0" || quotaFull(remarks)
            let todayHit = key == today || (isItemDone && (key == nil || key == today))
            guard todayHit else { continue }
            if code == "1023" || name.contains("发帖") || name.contains("帖子") || name.contains("发布") {
                if completeFlag.isEmpty || isItemDone { post = true }
            } else if code == "1026" || name.contains("点赞") {
                if completeFlag.isEmpty || isItemDone { like = true }
            } else if code == "1024" || name.contains("分享") {
                if completeFlag.isEmpty || isItemDone { share = true }
            }
        }
        // 只有发帖/点赞/分享三项都完成（或至少发帖与互动都完成）才算整套社区任务完成，避免其它任务满额误标发帖已完成
        return post && like && share
    }

    /// 我的帖子里今天已经有文，同样视为已发过
    static func postedToday(userId: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/mineArticleInfo",
            query: ["userId": userId, "page": "1", "pageSize": "10"]
        ) else { return false }
        let list: [[String: Any]]
        if let arr = res["data"] as? [[String: Any]] {
            list = arr
        } else if let map = res["data"] as? [String: Any] {
            list = (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
        } else {
            list = []
        }
        let today = todayKey()
        return list.contains { item in
            let when = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
            guard dayKey(when) == today else { return false }
            let text = "\(item["postcontent"] ?? item["content"] ?? item["postContent"] ?? "")"
            return text.contains("生尽欢") || text.isEmpty == false
        }
    }

    /// remarks 形如「每日上限1次  (1/1)」表示今日额度已用完
    private static func quotaFull(_ remarks: String) -> Bool {
        guard let match = remarks.range(of: #"\(\s*(\d+)\s*/\s*(\d+)\s*\)"#, options: .regularExpression) else {
            return false
        }
        let inner = String(remarks[match]).filter { $0.isNumber || $0 == "/" }
        let parts = inner.split(separator: "/")
        guard parts.count == 2, let used = Int(parts[0]), let cap = Int(parts[1]), cap > 0 else {
            return false
        }
        return used >= cap
    }

    private static func integralList(_ data: Any?) -> [[String: Any]] {
        if let list = data as? [[String: Any]] { return list }
        guard let map = data as? [String: Any] else { return [] }
        if let list = map["list"] as? [[String: Any]] { return list }
        for value in map.values {
            guard let list = value as? [[String: Any]], let first = list.first else { continue }
            if first["integralNumber"] != nil || first["remarks"] != nil || first["integralType"] != nil {
                return list
            }
        }
        return []
    }

    private static func firstID(_ data: Any?, keys: [String] = ["postId", "postid", "uuid", "tuuid", "id", "articleId"]) -> String? {
        if let text = data as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "<null>", trimmed != "null" { return trimmed }
        }
        if let number = data as? NSNumber {
            return "\(number.int64Value)"
        }
        let item: [String: Any]?
        if let list = data as? [[String: Any]] {
            item = list.first
        } else if let map = data as? [String: Any] {
            if let list = map["list"] as? [[String: Any]] ?? map["records"] as? [[String: Any]] {
                item = list.first
            } else {
                item = map
            }
        } else {
            item = nil
        }
        guard let item else { return nil }
        for key in keys {
            let text = "\(item[key] ?? "")".trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != "<null>" { return text }
        }
        return nil
    }

    private static func idCandidates(_ data: Any?, keys: [String] = ["postId", "postid", "id", "articleId", "articleID", "tuuid", "uuid"]) -> [String] {
        var result: [String] = []
        func append(_ value: Any?) {
            guard let value, !(value is NSNull) else { return }
            let text = "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != "<null>", text != "null", !result.contains(text) { result.append(text) }
        }
        if let text = data as? String {
            append(text)
            return result
        }
        if let number = data as? NSNumber {
            append(number.int64Value)
            return result
        }
        let item: [String: Any]?
        if let list = data as? [[String: Any]] {
            item = list.first
        } else if let map = data as? [String: Any] {
            if let list = map["list"] as? [[String: Any]] ?? map["records"] as? [[String: Any]] {
                item = list.first
            } else {
                item = map
            }
        } else {
            item = nil
        }
        guard let item else { return [] }
        for key in keys { append(item[key]) }
        return result
    }

    private static func ownPostID(_ data: Any?, userId: String) -> String? {
        let list: [[String: Any]]
        if let array = data as? [[String: Any]] {
            list = array
        } else if let map = data as? [String: Any] {
            list = (map["list"] as? [[String: Any]]) ?? (map["records"] as? [[String: Any]]) ?? []
        } else {
            list = []
        }
        let own = list.first { item in
            let uid = "\(item["userId"] ?? item["createBy"] ?? item["uid"] ?? "")"
            return uid == userId
        }
        return firstID(own)
    }

    // MARK: - 单条主动任务（对齐新版 CouiTaskSingleRunner）
    // 1023 发帖 / 1026 点赞 / 1024 分享；其余任务没有可调用的完成接口，页面不给执行入口。

    /// 广场最新帖：点赞/分享都拿它当目标。
    static func squarePostId() async -> String? {
        guard let res = try? await ZeehoClient.shared.get(
            "\(base)/community/qbTzInfoNewV2",
            query: ["postModule": "1", "slidingType": "0", "page": "1", "pageSize": "20"]
        ) else { return nil }
        let code = ZeehoClient.codeString(res["code"])
        guard code.isEmpty || code == "10000" else { return nil }
        for item in articleList(res["data"]) {
            if let id = idOf(item) { return id }
        }
        return nil
    }

    /// 点赞内容：广场最新帖 → likeFavoriteInfo。
    static func likeFromSquare() async -> Result {
        await lock.run {
            guard let postId = await squarePostId() else {
                return Result(success: false, summary: "点赞:广场没有可用的帖子")
            }
            do {
                let res = try await ZeehoClient.shared.post(
                    "\(base)/socialCommu/likeFavoriteInfo",
                    body: ["postId": postId, "kindFlag": "0"]
                )
                let ok = ZeehoClient.codeString(res["code"]) == "10000"
                return Result(
                    success: ok,
                    summary: ok ? "已点赞广场动态 \(postId)" : "点赞:\(ZeehoClient.errorText(res) ?? "FAIL")",
                    targetId: ok ? postId : nil
                )
            } catch {
                return Result(success: false, summary: "点赞:\(error.localizedDescription)")
            }
        }
    }

    /// 分享内容：广场最新帖 → article/share/{id} + integral/adjustByShare。
    static func shareFromSquare() async -> Result {
        await lock.run {
            guard let postId = await squarePostId() else {
                return Result(success: false, summary: "分享:广场没有可用的帖子")
            }
            do {
                let res = try await ZeehoClient.shared.put("\(base)/article/share/\(postId)")
                guard ZeehoClient.codeString(res["code"]) == "10000" else {
                    return Result(success: false, summary: "分享:\(ZeehoClient.errorText(res) ?? "FAIL")")
                }
                _ = try? await ZeehoClient.shared.get("\(mine)/integral/adjustByShare")
                return Result(
                    success: true,
                    summary: "已分享广场动态 \(postId)",
                    targetId: postId
                )
            } catch {
                return Result(success: false, summary: "分享:\(error.localizedDescription)")
            }
        }
    }

    /// 每日首次发帖：先核对服务端 1023 任务是否已完成；未完成时真实发帖，并把待删帖 ID 交给上层在复核完成后清理。
    static func publish(content: String, userId: String, deleteAfter: Bool) async -> Result {
        await lock.run {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return Result(success: false, summary: "发帖:文案为空")
            }
            if await isTaskDoneOnServer(code: "1023", userId: userId) {
                return Result(success: true, summary: "发帖:今日已完成")
            }
            do {
                let create = try await ZeehoClient.shared.post(
                    "\(base)/commonArticle",
                    body: [
                        "postSubInfo": ["topicList": []],
                        "topicid": "",
                        "postcontent": trimmed,
                    ]
                )
                let code = ZeehoClient.codeString(create["code"])
                guard code == "10000" else {
                    return Result(success: false, summary: "发帖:\(ZeehoClient.errorText(create) ?? code)")
                }
                var candidates = idCandidates(create["data"])
                if candidates.isEmpty {
                    for delayNs: UInt64 in [400_000_000, 800_000_000, 1_200_000_000] {
                        try? await Task.sleep(nanoseconds: delayNs)
                        if let existing = await todayPost(userId: userId, expectedContent: trimmed) {
                            candidates = existing.candidateIds
                            if candidates.isEmpty {
                                candidates = [existing.id, existing.articleId].compactMap { $0 }.reduce(into: []) { acc, value in
                                    if !acc.contains(value) { acc.append(value) }
                                }
                            }
                            if !candidates.isEmpty { break }
                        }
                    }
                }
                if let primary = candidates.first {
                    addPending(primary, userId: userId)
                }
                return Result(
                    success: true,
                    summary: "发帖:OK",
                    targetId: candidates.first,
                    cleanupArticleId: deleteAfter ? candidates.first : nil,
                    cleanupArticleIds: deleteAfter ? candidates : []
                )
            } catch {
                return Result(success: false, summary: "发帖:\(error.localizedDescription)")
            }
        }
    }

    /// 复核 1023 完成后再清理本次临时动态，避免未计分前就删帖。
    /// 多 ID 回退 + 服务端短暂延迟重试，避免只拿错字段导致动态一直留在社区。
    static func cleanupPublishedPost(articleIds: [String], userId: String) async -> Bool {
        await cleanupPublishedPostDetailed(articleIds: articleIds, expectedContent: nil, userId: userId).deleted
    }

    static func cleanupPublishedPostDetailed(
        articleIds: [String],
        expectedContent: String?,
        userId: String
    ) async -> CleanupOutcome {
        var candidates = articleIds.filter { !$0.isEmpty }
        var preferredType: String? = nil
        var lastError: String? = nil

        // 最多 4 次重试（含短暂退避），解决发帖后 mineArticleInfo 延迟可见或删帖接口短暂失败的问题。
        let delays: [UInt64] = [0, 700_000_000, 1_200_000_000, 1_800_000_000]
        for delay in delays {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            if let existing = await todayPost(userId: userId, expectedContent: expectedContent) {
                if preferredType == nil { preferredType = existing.postType }
                let allIds = existing.candidateIds.isEmpty
                    ? [existing.articleId, existing.id].compactMap { $0 }
                    : existing.candidateIds
                for id in allIds where !id.isEmpty && !candidates.contains(id) {
                    candidates.append(id)
                }
            }
            guard !candidates.isEmpty else { continue }
            let attempt = await deleteArticleCandidatesDetailed(candidates, preferredPostType: preferredType)
            if let deletedID = attempt.deletedId {
                for id in candidates { removePending(id, userId: userId) }
                removePending(deletedID, userId: userId)
                return CleanupOutcome(
                    deleted: true,
                    locatedId: candidates.first,
                    deletedId: deletedID,
                    detail: "已删除本次发布的动态 \(deletedID)"
                )
            }
            lastError = attempt.lastError
        }
        let located = candidates.first
        let errSuffix = lastError.map { "：\($0)" } ?? ""
        return CleanupOutcome(
            deleted: false,
            locatedId: located,
            deletedId: nil,
            detail: located != nil ? "已定位动态 \(located!)，但删除失败\(errSuffix)" : "未定位到本次发布的动态（可在历史发帖清理中手动扫描）"
        )
    }

    // MARK: - 历史发帖扫描与选择性删除

    static func fetchHistoryPosts(
        userId: String,
        maxPages: Int = 10,
        pageSize: Int = 20
    ) async -> (posts: [HistoryPost], error: String?) {
        var collected: [HistoryPost] = []
        var seen = Set<String>()
        var lastError: String? = nil

        for page in 1...max(1, maxPages) {
            do {
                let res = try await ZeehoClient.shared.get(
                    "\(base)/community/mineArticleInfo",
                    query: ["userId": userId, "page": "\(page)", "pageSize": "\(pageSize)"]
                )
                let code = ZeehoClient.codeString(res["code"])
                guard code.isEmpty || code == "10000" else {
                    lastError = ZeehoClient.errorText(res) ?? "历史发帖读取失败（\(code)）"
                    break
                }
                let rows = articleList(res["data"])
                guard !rows.isEmpty else { break }

                var addedThisPage = 0
                for item in rows {
                    let candidates = postIDCandidates(from: item)
                    guard let primaryId = candidates.first, seen.insert(primaryId).inserted else { continue }
                    let content = extractPostContent(item)
                    let createdRaw = "\(item["createDate"] ?? item["createTime"] ?? item["updateDate"] ?? "")"
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let createdAt = formatPostTimestamp(createdRaw)
                    let ptRaw = "\(item["postType"] ?? item["posttype"] ?? "")"
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let postType = (ptRaw.isEmpty || ptRaw == "<null>" || ptRaw == "null") ? nil : ptRaw
                    let imgCount = extractImageCount(item)
                    let likes = intValue(item["likeNum"] ?? item["likeCount"] ?? item["likes"] ?? item["praiseNum"] ?? item["praiseCount"] ?? item["fabulousNum"] ?? item["goodNum"])
                    let comments = intValue(item["commentNum"] ?? item["commentCount"] ?? item["comments"] ?? item["replyNum"] ?? item["replyCount"])
                    let isCheckIn = isLikelyCheckInPost(content)

                    collected.append(HistoryPost(
                        id: primaryId,
                        candidateIds: candidates,
                        postType: postType,
                        content: content.isEmpty ? "（无文字内容）" : content,
                        createdAt: createdAt,
                        dayKey: dayKey(createdRaw),
                        imageCount: imgCount,
                        likeCount: likes,
                        commentCount: comments,
                        isCheckInLike: isCheckIn
                    ))
                    addedThisPage += 1
                }
                if rows.count < pageSize || addedThisPage == 0 { break }
                try? await Task.sleep(nanoseconds: 150_000_000)
            } catch {
                lastError = error.localizedDescription
                break
            }
        }
        return (collected, collected.isEmpty ? lastError : nil)
    }

    static func deleteHistoryPost(_ post: HistoryPost, userId: String) async -> (ok: Bool, deletedId: String?, error: String?) {
        let attempt = await deleteArticleCandidatesDetailed(post.candidateIds, preferredPostType: post.postType)
        if let deletedID = attempt.deletedId {
            for id in post.candidateIds { removePending(id, userId: userId) }
            removePending(deletedID, userId: userId)
            return (true, deletedID, nil)
        }
        return (false, nil, attempt.lastError)
    }

    private static func extractPostContent(_ item: [String: Any]) -> String {
        let directKeys = [
            "postcontent", "postContent", "content", "articleContent",
            "dynamicContent", "contentText", "postDesc", "articleDesc",
            "summary", "digest", "brief", "postTitle", "articleTitle",
            "title", "text", "body", "description", "remark", "remarks"
        ]
        for key in directKeys {
            guard let raw = item[key], !(raw is NSNull) else { continue }
            let text = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, text != "<null>", text != "null" {
                return text
            }
        }
        for nestedKey in ["postSubInfo", "articleInfo", "contentInfo", "dynamicInfo"] {
            if let sub = item[nestedKey] as? [String: Any] {
                let nested = extractPostContent(sub)
                if !nested.isEmpty { return nested }
            }
        }
        return ""
    }

    private static func isLikelyCheckInPost(_ content: String) -> Bool {
        let lower = content.lowercased()
        return lower.contains("打卡")
            || lower.contains("稍后自动清理")
            || lower.contains("签到")
            || lower.contains("生尽欢")
    }

    private static func intValue(_ raw: Any?) -> Int {
        guard let raw, !(raw is NSNull) else { return 0 }
        if let n = raw as? Int { return n }
        if let n = raw as? NSNumber { return n.intValue }
        return Int("\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private static func extractImageCount(_ item: [String: Any]) -> Int {
        for key in ["imgList", "imageList", "images", "picList", "pics", "mediaList"] {
            if let arr = item[key] as? [Any] { return arr.count }
            if let str = item[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed != "<null>", trimmed != "null", trimmed != "[]" {
                    return trimmed.split(separator: ",").count
                }
            }
        }
        return 0
    }

    private static func formatPostTimestamp(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "<null>", trimmed != "null" else { return "未知时间" }
        if let num = Double(trimmed), num > 1_000_000_000 {
            let seconds = num > 10_000_000_000 ? num / 1000.0 : num
            return beijingMinuteFormatter.string(from: Date(timeIntervalSince1970: seconds))
        }
        return String(trimmed.prefix(16))
    }

    private static func isTaskDoneOnServer(code targetCode: String, userId: String) async -> Bool {
        guard let res = try? await ZeehoClient.shared.get(
            "\(mine)/integral/getByUserId",
            query: ["userId": userId, "page": "1", "pageSize": "30"]
        ) else { return false }
        let list = integralList(res["data"])
        return list.contains { item in
            let code = "\(item["code"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            let flag = "\(item["completeFlag"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            return code == targetCode && flag == "0"
        }
    }
}

/// 串行执行发帖，避免小组件刷新和页面同步同时 create
private actor CommunityTaskLock {
    func run(_ body: @Sendable () async -> CommunityTask.Result) async -> CommunityTask.Result {
        await body()
    }
}
