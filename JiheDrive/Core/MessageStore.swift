import Foundation
import UserNotifications
import SwiftUI
import UIKit

/// 官方消息分类：`list_v2` 用 `messageKind` 区分四类。
/// 1 系统消息 / 2 互动消息 / 3 车辆消息 / 4 交易消息（官方 App SCMessageCenterVC）
enum MessageCategory: Int, CaseIterable, Identifiable {
    case system = 1
    case interaction = 2
    case vehicle = 3
    case trade = 4

    var id: Int { rawValue }

    /// 页面展示顺序：车辆消息、系统消息、互动消息、交易消息
    static let displayOrder: [MessageCategory] = [.vehicle, .system, .interaction, .trade]

    var title: String {
        switch self {
        case .system: return "系统消息"
        case .interaction: return "互动消息"
        case .vehicle: return "车辆消息"
        case .trade: return "交易消息"
        }
    }

    var icon: String {
        switch self {
        case .system: return "envelope.fill"
        case .interaction: return "bubble.left.and.bubble.right.fill"
        case .vehicle: return "bell.fill"
        case .trade: return "shippingbox.fill"
        }
    }
}

/// 消息收件箱：按官方 App 四类消息口径实现（几何面板的车辆消息为其中第 3 类）。
/// - 列表/未读：`GET /v1.0/mine/cfmotoservermine/app/Message/list_v2?messageKind=<1|2|3|4>&page=1&pageSize=20&userId=`
/// - 一键已读：`GET /v1.0/mine/cfmotoservermine/app/Message/read?messageKind=<kind>`
/// - 一键清除：`GET /v1.0/mine/cfmotoservermine/app/Message/delete?messageKind=<kind>`
/// - 本地已读：`zeeho.msgread.v1.<uid>`（按账号隔离，最多保留最近 500 条）
@MainActor
final class MessageStore: ObservableObject {
    @Published private(set) var itemsByKind: [Int: [InboxMessage]] = [:]
    @Published private(set) var noReadByKind: [Int: Int] = [:]
    @Published private(set) var selected: MessageCategory = .vehicle
    @Published private(set) var loading = false
    @Published var error: String?
    @Published private(set) var lastActionError: String?

    private let legacySeenKey = "jihe.message.seen.ids"
    private let legacyReadKey = "jihe.message.local.read"
    private var seeded = false
    private var uidInUse = ""

    /// 当前分类的列表
    var items: [InboxMessage] { itemsByKind[selected.rawValue] ?? [] }
    /// 当前分类的服务端未读数
    var noRead: Int { noReadByKind[selected.rawValue] ?? 0 }
    var totalUnread: Int {
        MessageCategory.displayOrder.reduce(0) { sum, category in
            sum + noRead(for: category)
        }
    }
    var unreadCount: Int {
        let total = totalUnread
        if total > 0 { return total }
        return items.filter { $0.unread && !isLocallyRead($0.id) }.count
    }

    func items(for category: MessageCategory) -> [InboxMessage] {
        itemsByKind[category.rawValue] ?? []
    }

    func noRead(for category: MessageCategory) -> Int {
        if let value = noReadByKind[category.rawValue] { return value }
        return items(for: category).filter { $0.unread && !isLocallyRead($0.id) }.count
    }

    func isLocallyRead(_ id: String) -> Bool {
        localRead().contains(id)
    }

    func refresh(notifyNew: Bool = true) async {
        guard ZeehoClient.shared.isLoggedIn else {
            itemsByKind = [:]
            noReadByKind = [:]
            return
        }
        loading = true
        error = nil
        defer { loading = false }

        await hydrateUserId()
        let uid = ZeehoClient.shared.userId ?? ""
        uidInUse = uid

        async let systemTask = fetchPage(category: .system, userId: uid)
        async let interactionTask = fetchPage(category: .interaction, userId: uid)
        async let vehicleTask = fetchPage(category: .vehicle, userId: uid)
        async let tradeTask = fetchPage(category: .trade, userId: uid)
        let results = await (systemTask, interactionTask, vehicleTask, tradeTask)

        let local = localRead()
        var freshItems: [(MessageCategory, InboxMessage)] = []
        var firstError: String?
        let pairs: [(MessageCategory, FetchResult)] = [
            (.system, results.0), (.interaction, results.1), (.vehicle, results.2), (.trade, results.3)
        ]
        for (category, result) in pairs {
            switch result {
            case .success(let payload):
                var mapped: [InboxMessage] = []
                var localOverride = 0
                for item in payload.list {
                    var copy = item
                    if local.contains(item.id) {
                        if item.unread { localOverride += 1 }
                        copy.unread = false
                    }
                    mapped.append(copy)
                    freshItems.append((category, copy))
                }
                itemsByKind[category.rawValue] = mapped
                noReadByKind[category.rawValue] = max(0, payload.noRead - localOverride)
            case .cancelled:
                break
            case .failure(let message):
                if firstError == nil { firstError = message }
            }
        }
        if let firstError { error = firstError }

        if !seeded {
            seedSeen(readSeenIDs().union(freshItems.map { $0.1.id }))
            seeded = true
        } else if notifyNew {
            await notifyFresh(freshItems)
        }
        applyBadge()
    }

    /// 切换分类：与官方 App 一致，离开当前分类时把该分类调成一键已读。
    func select(_ category: MessageCategory) {
        guard category != selected else { return }
        let old = selected
        selected = category
        let hasUnread = noRead(for: old) > 0 || items(for: old).contains { $0.unread && !isLocallyRead($0.id) }
        if hasUnread {
            Task { _ = await markAllRead(kind: old) }
        }
    }

    /// 点击某条：仅本地记已读（与几何面板一致，不发单条 read 接口）。
    func open(_ item: InboxMessage) {
        markLocallyRead([item.id])
        if var list = itemsByKind[selected.rawValue],
           let index = list.firstIndex(where: { $0.id == item.id }) {
            list[index].unread = false
            itemsByKind[selected.rawValue] = list
        }
        let kind = selected
        let remaining = (itemsByKind[kind.rawValue] ?? []).filter { $0.unread && !isLocallyRead($0.id) }.count
        noReadByKind[kind.rawValue] = max(remaining, max(0, noRead(for: kind) - 1))
        applyBadge()
    }

    /// 一键已读：调用 `msg_read_all` 对应接口，成功后把当前分类列表全部记入本地已读并刷新。
    @discardableResult
    func markAllRead(kind: MessageCategory? = nil) async -> Bool {
        let target = kind ?? selected
        await hydrateUserId()
        let response = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/app/Message/read",
            query: ["messageKind": "\(target.rawValue)"]
        )
        guard accepted(response) else {
            lastActionError = failureText(response, fallback: "请求失败")
            return false
        }
        let ids = items(for: target).map(\.id)
        if !ids.isEmpty { markLocallyRead(ids) }
        if var list = itemsByKind[target.rawValue] {
            for index in list.indices { list[index].unread = false }
            itemsByKind[target.rawValue] = list
        }
        noReadByKind[target.rawValue] = 0
        await refresh(notifyNew: false)
        lastActionError = nil
        return true
    }

    /// 关闭消息面板时的自动已读（当前分类）。
    func markAllReadOnDismiss() async {
        let target = selected
        guard !items(for: target).isEmpty || noRead(for: target) > 0 else { return }
        _ = await markAllRead(kind: target)
    }

    /// 一键清除：调用 `msg_del_all` 对应接口，成功后清空当前分类本地已读与列表。
    @discardableResult
    func deleteAll(kind: MessageCategory? = nil) async -> Bool {
        let target = kind ?? selected
        await hydrateUserId()
        let response = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/app/Message/delete",
            query: ["messageKind": "\(target.rawValue)"]
        )
        guard accepted(response) else {
            lastActionError = failureText(response, fallback: "请求失败")
            return false
        }
        let deletedIDs = Set(items(for: target).map(\.id))
        itemsByKind[target.rawValue] = []
        noReadByKind[target.rawValue] = 0
        removeLocallyRead(deletedIDs)
        lastActionError = nil
        applyBadge()
        await refresh(notifyNew: false)
        return true
    }

    func requestPermission() async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    // MARK: - Network

    private struct FetchPayload {
        let list: [InboxMessage]
        let noRead: Int
    }

    private enum FetchResult {
        case success(FetchPayload)
        case cancelled
        case failure(String)
    }

    private func hydrateUserId() async {
        if let uid = ZeehoClient.shared.userId, !uid.isEmpty { return }
        guard let res = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/baseInfo",
            query: ["server_name": "SMART"]
        ) else { return }
        let data = res["data"] as? [String: Any]
        let uid = "\(data?["id"] ?? data?["userId"] ?? "")"
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !uid.isEmpty, uid != "<null>" {
            ZeehoClient.shared.userId = uid
        }
    }

    private func fetchPage(category: MessageCategory, userId: String) async -> FetchResult {
        var query = [
            "messageKind": "\(category.rawValue)",
            "page": "1",
            "pageSize": "20"
        ]
        if !userId.isEmpty { query["userId"] = userId }
        do {
            let res = try await ZeehoClient.shared.get(
                "/v1.0/mine/cfmotoservermine/app/Message/list_v2",
                query: query
            )
            let code = ZeehoClient.codeString(res["code"])
            if !code.isEmpty, code != "10000" {
                return .failure(ZeehoClient.errorText(res) ?? "消息加载失败 (\(code))")
            }
            let list = InboxMessage.parseList(res)
            let noRead = InboxMessage.parseNoRead(res)
            return .success(FetchPayload(list: list, noRead: noRead))
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func accepted(_ response: [String: Any]?) -> Bool {
        guard let response else { return false }
        let code = ZeehoClient.codeString(response["code"])
        return code.isEmpty || code == "10000"
    }

    private func failureText(_ response: [String: Any]?, fallback: String) -> String {
        if let response, let text = ZeehoClient.errorText(response) { return text }
        return fallback
    }

    // MARK: - Seen / notify

    private func notifyFresh(_ fresh: [(MessageCategory, InboxMessage)]) async {
        let seen = readSeenIDs()
        let unseen = fresh.filter { !seen.contains($0.1.id) }
        guard !unseen.isEmpty else { return }
        seedSeen(seen.union(unseen.map { $0.1.id }))
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }
        let incoming = unseen.filter { $0.1.unread }
        let notify = incoming.isEmpty ? [] : Array(incoming.prefix(3))
        for (category, item) in notify {
            let content = UNMutableNotificationContent()
            content.title = item.title.isEmpty ? category.title : item.title
            content.body = item.content.isEmpty || item.content == item.title ? category.title : item.content
            content.sound = .default
            content.badge = NSNumber(value: unreadCount)
            let request = UNNotificationRequest(
                identifier: "msg-\(category.rawValue)-\(item.id)",
                content: content,
                trigger: nil
            )
            try? await center.add(request)
        }
    }

    private func applyBadge() {
        let count = unreadCount
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
        UIApplication.shared.applicationIconBadgeNumber = count
        WidgetSnapshot.updateUnread(count)
    }

    private func seedSeen(_ ids: some Collection<String>) {
        UserDefaults.standard.set(Array(Set(ids)), forKey: legacySeenKey)
    }

    private func readSeenIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: legacySeenKey) ?? [])
    }

    // MARK: - Local read (zeeho.msgread.v1)

    private var readStoreKey: String {
        let uid = uidInUse.isEmpty ? (ZeehoClient.shared.userId ?? "") : uidInUse
        return uid.isEmpty ? "zeeho.msgread.v1" : "zeeho.msgread.v1.\(uid)"
    }

    private func localRead() -> Set<String> {
        var ids = Set(UserDefaults.standard.stringArray(forKey: readStoreKey) ?? [])
        ids.formUnion(UserDefaults.standard.stringArray(forKey: legacyReadKey) ?? [])
        return ids
    }

    private func markLocallyRead(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var current = Array(localRead())
        let existing = Set(current)
        for id in ids where !existing.contains(id) { current.append(id) }
        if current.count > 500 { current = Array(current.suffix(500)) }
        UserDefaults.standard.set(current, forKey: readStoreKey)
    }

    private func removeLocallyRead(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var current = localRead()
        current.subtract(ids)
        UserDefaults.standard.set(Array(current.suffix(500)), forKey: readStoreKey)
        var legacy = Set(UserDefaults.standard.stringArray(forKey: legacyReadKey) ?? [])
        legacy.subtract(ids)
        UserDefaults.standard.set(Array(legacy), forKey: legacyReadKey)
    }

    private func clearLocalRead() {
        UserDefaults.standard.removeObject(forKey: readStoreKey)
        UserDefaults.standard.removeObject(forKey: legacyReadKey)
    }
}