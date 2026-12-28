import CoreMotion
import Foundation
import Combine
import UserNotifications

extension Notification.Name {
    static let zeenoEdgeStrobeTrigger = Notification.Name("zeeno.automation.edgeStrobeTrigger")
}

/// 自动化规则模型：当遥测指标满足阈值条件时，执行本地通知、边缘爆闪或 Webhook。
struct AutomationRule: Codable, Identifiable, Equatable {
    enum Metric: String, CaseIterable, Codable, Identifiable, Hashable {
        case speed
        case soc
        case voltage
        case power
        case cellDelta
        case batteryTemp
        case tiltDegrees
        case gForce

        var id: String { rawValue }

        var title: String {
            switch self {
            case .speed: return "车速 (km/h)"
            case .soc: return "电量 (%)"
            case .voltage: return "总压 (V)"
            case .power: return "功率 (W)"
            case .cellDelta: return "压差 (mV)"
            case .batteryTemp: return "电池温度 (°C)"
            case .tiltDegrees: return "倾角 (°)"
            case .gForce: return "冲击加速度 (G)"
            }
        }
    }

    enum Operator: String, CaseIterable, Codable, Identifiable {
        case gt = ">"
        case gte = ">="
        case lt = "<"
        case lte = "<="

        var id: String { rawValue }

        func matches(_ lhs: Double, _ rhs: Double) -> Bool {
            switch self {
            case .gt: return lhs > rhs
            case .gte: return lhs >= rhs
            case .lt: return lhs < rhs
            case .lte: return lhs <= rhs
            }
        }
    }

    enum ActionKind: String, CaseIterable, Codable, Identifiable {
        case localNotification
        case edgeStrobe
        case webhook

        var id: String { rawValue }

        var title: String {
            switch self {
            case .localNotification: return "系统通知"
            case .edgeStrobe: return "边缘爆闪提醒"
            case .webhook: return "Webhook 推送"
            }
        }
    }

    let id: UUID
    var name: String
    var enabled: Bool
    var metric: Metric
    var op: Operator
    var threshold: Double
    var cooldownSeconds: TimeInterval
    var action: ActionKind
    var webhookURL: String?
    var messageTemplate: String

    static let defaults: [AutomationRule] = [
        AutomationRule(
            id: UUID(),
            name: "压差过高预警",
            enabled: true,
            metric: .cellDelta,
            op: .gte,
            threshold: 100,
            cooldownSeconds: 180,
            action: .localNotification,
            webhookURL: nil,
            messageTemplate: "电芯压差偏高，请注意电池均衡"
        ),
        AutomationRule(
            id: UUID(),
            name: "低电量提醒",
            enabled: true,
            metric: .soc,
            op: .lte,
            threshold: 20,
            cooldownSeconds: 300,
            action: .edgeStrobe,
            webhookURL: nil,
            messageTemplate: "电量已低于 20%，请规划补能"
        ),
        AutomationRule(
            id: UUID(),
            name: "异常倾角提醒",
            enabled: false,
            metric: .tiltDegrees,
            op: .gte,
            threshold: 50,
            cooldownSeconds: 60,
            action: .localNotification,
            webhookURL: nil,
            messageTemplate: "检测到车身倾角异常，请确认安全"
        ),
    ]
}

final class AutomationRuleEngine: ObservableObject {
    static let shared = AutomationRuleEngine()

    private enum Keys {
        static let rules = "zeeno.automation.rules"
        static let logs = "zeeno.automation.logs"
    }

    @Published var rules: [AutomationRule] = [] {
        didSet { saveRules() }
    }
    @Published private(set) var triggerLogs: [String] = []

    private var lastFiredAt: [UUID: Date] = [:]
    private let session = URLSession(configuration: .ephemeral)

    private init() {
        loadRules()
    }

    func evaluate(metrics: [AutomationRule.Metric: Double], now: Date = Date()) {
        for rule in rules where rule.enabled {
            guard let value = metrics[rule.metric], value.isFinite else { continue }
            guard rule.op.matches(value, rule.threshold) else { continue }
            if let last = lastFiredAt[rule.id], now.timeIntervalSince(last) < rule.cooldownSeconds {
                continue
            }
            lastFiredAt[rule.id] = now
            fire(rule: rule, value: value, at: now)
        }
    }

    func addRule(_ rule: AutomationRule) {
        rules.append(rule)
    }

    func removeRules(at offsets: IndexSet) {
        for idx in offsets.sorted(by: >) {
            rules.remove(at: idx)
        }
    }

    func toggleRule(id: UUID) {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].enabled.toggle()
    }

    private func fire(rule: AutomationRule, value: Double, at date: Date) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let msg = "\(rule.messageTemplate)（当前: \(String(format: "%.1f", value))）"
        let logLine = "[\(fmt.string(from: date))] \(rule.name) → \(msg)"

        DispatchQueue.main.async {
            self.triggerLogs.insert(logLine, at: 0)
            if self.triggerLogs.count > 50 {
                self.triggerLogs.removeLast(self.triggerLogs.count - 50)
            }
        }

        switch rule.action {
        case .localNotification:
            postLocalNotification(title: rule.name, body: msg)
        case .edgeStrobe:
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .zeenoEdgeStrobeTrigger,
                    object: nil,
                    userInfo: ["title": rule.name, "message": msg]
                )
            }
            DashboardNotificationBubble.shared.enqueue(title: rule.name, body: msg, style: .highContrast)
        case .webhook:
            if let urlStr = rule.webhookURL, let url = URL(string: urlStr) {
                dispatchWebhook(url: url, rule: rule, value: value, message: msg)
            }
        }
    }

    private func postLocalNotification(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(identifier: "zeeno.rule.\(UUID().uuidString)", content: content, trigger: nil)
            center.add(req, withCompletionHandler: nil)
        }
    }

    private func dispatchWebhook(url: URL, rule: AutomationRule, value: Double, message: String) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "rule": rule.name,
            "metric": rule.metric.rawValue,
            "value": value,
            "threshold": rule.threshold,
            "message": message,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        session.dataTask(with: req).resume()
    }

    private func loadRules() {
        guard let data = UserDefaults.standard.data(forKey: Keys.rules),
              let decoded = try? JSONDecoder().decode([AutomationRule].self, from: data),
              !decoded.isEmpty else {
            rules = AutomationRule.defaults
            return
        }
        rules = decoded
    }

    private func saveRules() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: Keys.rules)
    }
}

/// 手机 IMU 倾倒与冲击监测：基于 CoreMotion 输出当前倾角与峰值 G 值，并投喂给自动化规则引擎。
final class IMUTelemetryMonitor: ObservableObject {
    static let shared = IMUTelemetryMonitor()

    @Published private(set) var isRunning = false
    @Published private(set) var tiltDegrees: Double = 0
    @Published private(set) var gForce: Double = 1.0

    private let motionManager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "zeeno.imu.monitor"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private init() {}

    func start() {
        guard !isRunning, motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.25
        isRunning = true
        motionManager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let rollDeg = abs(motion.attitude.roll * 180.0 / .pi)
            let pitchDeg = abs(motion.attitude.pitch * 180.0 / .pi)
            let maxTilt = max(rollDeg, pitchDeg)
            let g = sqrt(
                pow(motion.gravity.x + motion.userAcceleration.x, 2) +
                pow(motion.gravity.y + motion.userAcceleration.y, 2) +
                pow(motion.gravity.z + motion.userAcceleration.z, 2)
            )
            DispatchQueue.main.async {
                self.tiltDegrees = maxTilt
                self.gForce = g
            }
            AutomationRuleEngine.shared.evaluate(metrics: [
                .tiltDegrees: maxTilt,
                .gForce: g,
            ])
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        isRunning = false
    }
}
