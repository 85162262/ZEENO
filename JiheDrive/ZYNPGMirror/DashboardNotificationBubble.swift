import CoreGraphics
import Combine
import Foundation
import SwiftUI
import UIKit

/// 仪表通知气泡样式：可在融合/主题仪表顶部或底部叠加短时消息提醒。
enum DashboardNotificationStyle: String, CaseIterable, Codable, Identifiable {
    case compact
    case standard
    case highContrast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .highContrast: return "高对比警告"
        }
    }
}

enum DashboardNotificationPosition: String, CaseIterable, Codable, Identifiable {
    case top
    case bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: return "顶部居中"
        case .bottom: return "底部居中"
        }
    }
}

struct DashboardBubbleItem: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let body: String
    let style: DashboardNotificationStyle
    let createdAt: Date
    let duration: TimeInterval
}

final class DashboardNotificationBubble: ObservableObject {
    static let shared = DashboardNotificationBubble()

    private enum Keys {
        static let enabled = "zeeno.hudBubble.enabled"
        static let defaultStyle = "zeeno.hudBubble.style"
        static let position = "zeeno.hudBubble.position"
        static let duration = "zeeno.hudBubble.duration"
    }

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled) }
    }

    @Published var defaultStyle: DashboardNotificationStyle {
        didSet { UserDefaults.standard.set(defaultStyle.rawValue, forKey: Keys.defaultStyle) }
    }

    @Published var position: DashboardNotificationPosition {
        didSet { UserDefaults.standard.set(position.rawValue, forKey: Keys.position) }
    }

    @Published var displayDuration: TimeInterval {
        didSet { UserDefaults.standard.set(displayDuration, forKey: Keys.duration) }
    }

    @Published private(set) var current: DashboardBubbleItem?
    private var queue: [DashboardBubbleItem] = []
    private var dismissWork: DispatchWorkItem?

    private init() {
        if UserDefaults.standard.object(forKey: Keys.enabled) != nil {
            self.enabled = UserDefaults.standard.bool(forKey: Keys.enabled)
        } else {
            self.enabled = true
        }
        self.defaultStyle = UserDefaults.standard.string(forKey: Keys.defaultStyle)
            .flatMap(DashboardNotificationStyle.init(rawValue:)) ?? .standard
        self.position = UserDefaults.standard.string(forKey: Keys.position)
            .flatMap(DashboardNotificationPosition.init(rawValue:)) ?? .top
        let d = UserDefaults.standard.double(forKey: Keys.duration)
        self.displayDuration = d >= 2 ? min(12, d) : 4.5
    }

    func enqueue(title: String, body: String, style: DashboardNotificationStyle? = nil, duration: TimeInterval? = nil) {
        guard enabled else { return }
        let item = DashboardBubbleItem(
            title: title,
            body: body,
            style: style ?? defaultStyle,
            createdAt: Date(),
            duration: duration ?? displayDuration
        )
        DispatchQueue.main.async {
            if self.current == nil {
                self.show(item)
            } else {
                self.queue.append(item)
                if self.queue.count > 10 {
                    self.queue.removeFirst(self.queue.count - 10)
                }
            }
        }
    }

    func dismissCurrent() {
        dismissWork?.cancel()
        dismissWork = nil
        current = nil
        if !queue.isEmpty {
            let next = queue.removeFirst()
            show(next)
        }
    }

    private func show(_ item: DashboardBubbleItem) {
        current = item
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.dismissCurrent()
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + item.duration, execute: work)
    }

    /// 供 CoreGraphics 仪表渲染器直接叠加绘制通知气泡。
    func drawIfNeeded(in ctx: CGContext, canvasSize: CGSize) {
        guard enabled, let item = current else { return }
        let width = min(canvasSize.width * 0.68, 560)
        let height: CGFloat = item.style == .compact ? 48 : 64
        let x = (canvasSize.width - width) / 2
        let y = position == .top ? 18 : (canvasSize.height - height - 22)
        let rect = CGRect(x: x, y: y, width: width, height: height)

        ctx.saveGState()
        let bgPath = UIBezierPath(roundedRect: rect, cornerRadius: height / 2).cgPath
        let bgColor: UIColor = item.style == .highContrast
            ? UIColor(red: 0.90, green: 0.25, blue: 0.16, alpha: 0.92)
            : UIColor(white: 0.08, alpha: 0.86)
        ctx.addPath(bgPath)
        ctx.setFillColor(bgColor.cgColor)
        ctx.fillPath()

        ctx.addPath(bgPath)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        UIGraphicsPushContext(ctx)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: item.style == .compact ? 14 : 16, weight: .semibold),
            .foregroundColor: UIColor.white,
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: UIColor.white.withAlphaComponent(0.90),
        ]
        if item.style == .compact {
            let combined = "\(item.title) · \(item.body)"
            let textRect = rect.insetBy(dx: 20, dy: 14)
            (combined as NSString).draw(in: textRect, withAttributes: titleAttrs)
        } else {
            let titleRect = CGRect(x: rect.minX + 22, y: rect.minY + 11, width: rect.width - 44, height: 22)
            let bodyRect = CGRect(x: rect.minX + 22, y: rect.minY + 34, width: rect.width - 44, height: 20)
            (item.title as NSString).draw(in: titleRect, withAttributes: titleAttrs)
            (item.body as NSString).draw(in: bodyRect, withAttributes: bodyAttrs)
        }
        UIGraphicsPopContext()
        ctx.restoreGState()
    }
}
