import AppIntents
import Foundation

extension Notification.Name {
    static let zeenoShortcutStartCast = Notification.Name("zeeno.shortcut.startCast")
    static let zeenoShortcutOpenThemeDashboard = Notification.Name("zeeno.shortcut.openThemeDashboard")
}

/// 快捷指令：一键开始 CarPlay 投屏。
@available(iOS 16.0, *)
struct StartCarPlayCastIntent: AppIntent {
    static var title: LocalizedStringResource = "开始 CarPlay 投屏"
    static var description = IntentDescription("打开 ZEENO 并触发 CarPlay 投屏连接")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .zeenoShortcutStartCast, object: nil)
        return .result()
    }
}

/// 快捷指令：一键切换到主题仪表。
@available(iOS 16.0, *)
struct OpenThemeDashboardIntent: AppIntent {
    static var title: LocalizedStringResource = "切换主题仪表"
    static var description = IntentDescription("打开 ZEENO 并切换到全屏主题仪表")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .zeenoShortcutOpenThemeDashboard, object: nil)
        return .result()
    }
}

@available(iOS 16.0, *)
struct ZeenoAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
        AppShortcut(
            intent: StartCarPlayCastIntent(),
            phrases: [
                "用 \(.applicationName) 开始投屏",
                "打开 \(.applicationName) CarPlay",
            ],
            shortTitle: "开始投屏",
            systemImageName: "carplay"
        ),
        AppShortcut(
            intent: OpenThemeDashboardIntent(),
            phrases: [
                "用 \(.applicationName) 打开主题仪表",
                "切换 \(.applicationName) 主题仪表",
            ],
            shortTitle: "主题仪表",
            systemImageName: "speedometer"
        )
        ]
    }
}
