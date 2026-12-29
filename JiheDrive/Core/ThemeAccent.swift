import SwiftUI
import UIKit

/// 主题色预设：只覆盖 App 主强调色（Theme.brand），不改变语义色（绿/橙/红）。
enum ThemeAccent: String, CaseIterable, Identifiable {
    case zeenoBlue
    case electricCyan
    case auroraGreen
    case sunsetOrange
    case violet
    case rose
    case graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zeenoBlue: return "极核蓝"
        case .electricCyan: return "电光青"
        case .auroraGreen: return "极光绿"
        case .sunsetOrange: return "落日橙"
        case .violet: return "星云紫"
        case .rose: return "霓虹玫"
        case .graphite: return "石墨灰"
        }
    }

    func color(for scheme: ColorScheme) -> Color {
        switch self {
        case .zeenoBlue:
            return Color(uiColor: .systemBlue)
        case .electricCyan:
            return scheme == .dark ? Color(hex: 0x39D7FF) : Color(hex: 0x0097C7)
        case .auroraGreen:
            return scheme == .dark ? Color(hex: 0x4BE39A) : Color(hex: 0x00A86B)
        case .sunsetOrange:
            return scheme == .dark ? Color(hex: 0xFF9F45) : Color(hex: 0xE86A12)
        case .violet:
            return scheme == .dark ? Color(hex: 0xB79CFF) : Color(hex: 0x6C4DE6)
        case .rose:
            return scheme == .dark ? Color(hex: 0xFF7AB2) : Color(hex: 0xD6337A)
        case .graphite:
            return scheme == .dark ? Color(hex: 0xC7D0DC) : Color(hex: 0x3A4554)
        }
    }
}

final class AccentStore: ObservableObject {
    static let shared = AccentStore()

    private let key = "zeeno.accent.v1"

    @Published var accent: ThemeAccent {
        didSet {
            UserDefaults.standard.set(accent.rawValue, forKey: key)
            objectWillChange.send()
            NotificationCenter.default.post(name: .zeenoAccentChanged, object: nil)
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: key), let hit = ThemeAccent(rawValue: raw) {
            accent = hit
        } else {
            accent = .zeenoBlue
        }
    }

    var color: Color {
        let scheme: ColorScheme = UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
        return accent.color(for: scheme)
    }
}

extension Notification.Name {
    static let zeenoAccentChanged = Notification.Name("zeeno.accent.changed")
}
