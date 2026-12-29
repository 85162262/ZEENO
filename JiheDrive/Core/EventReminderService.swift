import Foundation
import UserNotifications

/// 事件型提醒中心：把胎压低、充电完成、电量偏低、登录过期等离散事件记录下来，
/// 可选发本地通知；按天去重，避免轮询刷屏。
final class EventReminderService: ObservableObject {
    static let shared = EventReminderService()

    enum Kind: String, Codable {
        case tireLow
        case tireTemp
        case chargingComplete
        case lowBattery
        case sessionExpired
        case dtc
        case system

        var icon: String {
            switch self {
            case .tireLow: return "tirepressure"
            case .tireTemp: return "thermometer.high"
            case .chargingComplete: return "bolt.badge.checkmark.fill"
            case .lowBattery: return "battery.25"
            case .sessionExpired: return "person.crop.circle.badge.exclamationmark"
            case .dtc: return "wrench.and.screwdriver.fill"
            case .system: return "bell.badge.fill"
            }
        }
    }

    struct Event: Codable, Identifiable {
        let id: UUID
        let date: Date
        let kind: Kind
        let title: String
        let detail: String
        let level: Int // 0 info, 1 warn, 2 critical
    }

    private let eventsKey = "zeeno.events.v1"
    private let notifyKey = "zeeno.events.notify.v1"
    private let dedupeKey = "zeeno.events.dedupe.v1"

    @Published private(set) var events: [Event] = []
    @Published var notifyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notifyEnabled, forKey: notifyKey)
            if notifyEnabled { requestAuthorization() }
        }
    }
    @Published private(set) var authorized = false

    private var dedupe: [String: Date] = [:]

    private init() {
        notifyEnabled = UserDefaults.standard.object(forKey: notifyKey) as? Bool ?? true
        if let data = UserDefaults.standard.data(forKey: eventsKey),
           let decoded = try? JSONDecoder().decode([Event].self, from: data) {
            events = decoded
        }
        if let data = UserDefaults.standard.data(forKey: dedupeKey),
           let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
            dedupe = decoded
        }
        refreshAuthorization()
    }

    var unreadCount: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return events.filter { $0.date >= today && $0.level > 0 }.count
    }

    func refreshAuthorization() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { self.authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional }
        }
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                self.authorized = granted
                if !granted { self.notifyEnabled = false }
            }
        }
    }

    /// 记录事件；同 key 24 小时内只记录一次。
    func record(kind: Kind, title: String, detail: String, level: Int = 1, dedupeKey key: String? = nil) {
        let now = Date()
        let dedupeID = key ?? "\(kind.rawValue)|\(title)"
        if let last = dedupe[dedupeID], now.timeIntervalSince(last) < 24 * 3600 { return }
        let event = Event(id: UUID(), date: now, kind: kind, title: title, detail: detail, level: level)
        DispatchQueue.main.async {
            self.events.insert(event, at: 0)
            if self.events.count > 200 { self.events.removeLast(self.events.count - 200) }
            self.dedupe[dedupeID] = now
            self.persist()
            self.scheduleNotification(event, dedupeID: dedupeID, now: now)
        }
    }

    private func scheduleNotification(_ event: Event, dedupeID: String, now: Date) {
        guard notifyEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.detail
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.2, repeats: false)
        let request = UNNotificationRequest(identifier: "zeeno.event.\(dedupeID).\(Int(now.timeIntervalSince1970))", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    func sendTest() {
        record(kind: .system, title: "ZEENO 测试提醒", detail: "如果你看到这条通知，说明提醒中心工作正常。", level: 0, dedupeKey: "test|\(Int(Date().timeIntervalSince1970))")
    }

    func delete(_ event: Event) {
        events.removeAll { $0.id == event.id }
        persist()
    }

    func clearAll() {
        events.removeAll()
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: eventsKey)
        }
        if let data = try? JSONEncoder().encode(dedupe) {
            UserDefaults.standard.set(data, forKey: dedupeKey)
        }
    }
}
