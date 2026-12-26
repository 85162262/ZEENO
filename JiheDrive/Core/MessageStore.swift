import Foundation
import UserNotifications
import SwiftUI
import UIKit

/// 消息收件箱：按几何面板口径替换。
/// - 列表/未读：`GET /v1.0/mine/cfmotoservermine/app/Message/list_v2?messageKind=3&page=1&pageSize=20&userId=`
/// - 一键已读：`GET /v1.0/mine/cfmotoservermine/app/Message/read?messageKind=3`
/// - 一键清除：`GET /v1.0/mine/cfmotoservermine/app/Message/delete?messageKind=3`
/// - 本地已读：`zeeho.msgread.v1`（按账号隔离，最多保留最近 500 条）
/// 前台约 2 分钟轮询一次，后台本地通知逻辑保留。
@MainActor
final class MessageStore: ObservableObject {
    @Published private(set) var items: [InboxMessage] = []
    @Published private(set) var loading = false
    @Published private(set) var noRead = 0
    @Published var error: String?
    @Published private(set) var lastActionError: String?

    private let legacySeenKey = "jihe.message.seen.ids"
    private let legacyReadKey = "jihe.message.local.read"
    private var seeded = false
    private var uidInUse = ""

    var unreadCount: Int {
        if noRead > 0 { return noRead }
        return items.filter { $0.unread && !isLocallyRead($0.id) }.count
    }

    func isLocallyRead(_ id: String) -> Bool {
        localRead().contains(id)
    }

    func refresh(notifyNew: Bool = true) async {
        guard ZeehoClient.shared.isLoggedIn else {
            items = []
            noRead = 0
            return
        }
        loading = true
        error = nil
        defer { loading = false }

        await hydrateUserId()
        let uid = ZeehoClient.shared.userId ?? ""
        uidInUse = uid

        let page = await fetchPage(userId: uid)
        switch page {
        case .success(let payload):
            let local = localRead()
            items = payload.list.map { item in
                var copy = item
                if local.contains(item.id) { copy.unread = false }
                return copy
            }
            noRead = payload.noRead
        case .cancelled:
            return
        case .failure(let message):
            error = message
        }

        if !seeded {
            // 首次拉取：所有消息直接记入 seen（含历史未读），只算角标、不弹通知。
            seedSeen(readSeenIDs().union(items.map(\.id)))
            seeded = true
        } else if notifyNew {
            await notifyFresh(items)
        }
        applyBadge()
    }

    /// 点击某条：仅本地记已读（与几何面板一致，不发单条 read 接口）。
    func open(_ item: InboxMessage) {
        markLocallyRead([item.id])
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].unread = false
        }
        applyBadge()
    }

    /// 一键已读：调用几何面板 `msg_read_all`，成功后把当前列表全部记入本地已读并刷新。
    @discardableResult
    func markAllRead() async -> Bool {
        await hydrateUserId()
        let uid = ZeehoClient.shared.userId ?? ""
        let response = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/app/Message/read",
            query: ["messageKind": "3"]
        )
        guard accepted(response) else {
            lastActionError = failureText(response, fallback: "请求失败")
            return false
        }
        let ids = items.map(\.id)
        if !ids.isEmpty { markLocallyRead(ids) }
        for index in items.indices { items[index].unread = false }
        noRead = 0
        await refresh(notifyNew: false)
        _ = uid
        lastActionError = nil
        return true
    }

    /// 关闭消息面板时的自动已读（几何面板 `_0x409d23`）。
    func markAllReadOnDismiss() async {
        guard !items.isEmpty else { return }
        _ = await markAllRead()
    }

    /// 一键清除：调用几何面板 `msg_del_all`，成功后清空本地已读与列表。
    @discardableResult
    func deleteAll() async -> Bool {
        await hydrateUserId()
        let response = try? await ZeehoClient.shared.get(
            "/v1.0/mine/cfmotoservermine/app/Message/delete",
            query: ["messageKind": "3"]
        )
        guard accepted(response) else {
            lastActionError = failureText(response, fallback: "请求失败")
            return false
        }
        items = []
        noRead = 0
        clearLocalRead()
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

    private func fetchPage(userId: String) async -> FetchResult {
        var query = [
            "messageKind": "3",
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

    private func notifyFresh(_ list: [InboxMessage]) async {
        let seen = readSeenIDs()
        let fresh = list.filter { !seen.contains($0.id) }
        guard !fresh.isEmpty else { return }
        seedSeen(seen.union(fresh.map(\.id)))
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }
        let incoming = fresh.filter { $0.unread && !$0.isSocial }
        let notify = incoming.isEmpty ? [] : Array(incoming.prefix(3))
        for item in notify {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.content.isEmpty ? item.kindLabel : item.content
            content.sound = .default
            content.badge = NSNumber(value: unreadCount)
            let request = UNNotificationRequest(
                identifier: "msg-\(item.id)",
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
        // 兼容旧版本地已读记录，避免升级后旧消息重新变未读
        ids.formUnion(UserDefaults.standard.stringArray(forKey: legacyReadKey) ?? [])
        return ids
    }

    private func markLocallyRead(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var current = Array(localRead())
        for id in ids where !current.contains(id) { current.append(id) }
        if current.count > 500 { current = Array(current.suffix(500)) }
        UserDefaults.standard.set(current, forKey: readStoreKey)
    }

    private func clearLocalRead() {
        UserDefaults.standard.removeObject(forKey: readStoreKey)
        UserDefaults.standard.removeObject(forKey: legacyReadKey)
    }
}