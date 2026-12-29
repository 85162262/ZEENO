import CoreImage
import CoreVideo
import MapKit
import UIKit

/// 导航投屏到车机：使用系统 MapKit 规划路线，把路线/指引渲染成 1024×600 画面，
/// 通过现有 ZeehoOutput 的整屏通道推给仪表（无需高德 SDK）。
final class NavigationCastHost {
    static let shared = NavigationCastHost()

    private let lock = NSLock()
    private var active = false
    private var frame: CVPixelBuffer?
    private var timer: Timer?
    private var snapshotter: MKMapSnapshotter?
    private var route: MKRoute?
    private var destinationName = ""
    private var routeRevision = 0
    private var lastRenderAt = Date.distantPast
    private var lastError: String?

    var isActive: Bool {
        lock.withLock { active }
    }

    var lastErrorText: String? {
        lock.withLock { lastError }
    }

    private init() {}

    func start(route: MKRoute, destinationName: String) {
        lock.withLock {
            self.route = route
            self.destinationName = destinationName
            self.active = true
            self.lastError = nil
            self.routeRevision += 1
        }
        DispatchQueue.main.async { [weak self] in
            self?.timer?.invalidate()
            self?.timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
                self?.renderIfNeeded()
            }
            self?.timer?.fire()
        }
    }

    func stop() {
        lock.withLock {
            active = false
            frame = nil
            route = nil
            destinationName = ""
            routeRevision += 1
        }
        DispatchQueue.main.async { [weak self] in
            self?.timer?.invalidate()
            self?.timer = nil
            self?.snapshotter?.cancel()
            self?.snapshotter = nil
        }
    }

    func currentFrame() -> CVPixelBuffer? {
        lock.withLock { frame }
    }

    private func renderIfNeeded() {
        let now = Date()
        let (route, name, rev): (MKRoute?, String, Int) = lock.withLock {
            (self.route, destinationName, routeRevision)
        }
        guard let route, let first = route.steps.first, now.timeIntervalSince(lastRenderAt) >= 0.8 else { return }
        lastRenderAt = now
        let size = CGSize(width: ZeehoOutput.width, height: ZeehoOutput.height)
        let coords = route.polyline.coordinates
        guard !coords.isEmpty else { return }
        let rect = route.polyline.boundingMapRect
        let region = MKCoordinateRegion(rect: rect)
        let expanded = MKCoordinateRegion(
            center: region.center,
            span: MKCoordinateSpan(latitudeDelta: max(region.span.latitudeDelta * 1.45, 0.006),
                                   longitudeDelta: max(region.span.longitudeDelta * 1.45, 0.006))
        )
        let options = MKMapSnapshotter.Options()
        options.region = expanded
        options.size = size
        options.scale = 1
        options.mapType = .standard
        options.showsBuildings = true
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        snapshotter?.cancel()
        let snap = MKMapSnapshotter(options: options)
        snapshotter = snap
        let stepText = Self.instructions(first.instruction)
        let distText = Self.distanceText(route.distance)
        let etaText = Self.durationText(route.expectedTravelTime)
        let destination = name
        snap.start { [weak self] result in
            guard let self else { return }
            guard case .success(let snapshot) = result else { return }
            let image = Self.compose(
                snapshot: snapshot,
                route: route,
                size: size,
                stepText: stepText,
                distanceText: distText,
                etaText: etaText,
                destination: destination
            )
            guard let cg = image.cgImage, let buffer = Self.pixelBuffer(from: cg, size: size) else { return }
            self.lock.withLock {
                if self.routeRevision == rev && self.active {
                    self.frame = buffer
                }
            }
        }
    }

    private static func compose(snapshot: MKMapSnapshotter.Snapshot, route: MKRoute, size: CGSize,
                                stepText: String, distanceText: String, etaText: String, destination: String) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            // 暗色渐变压暗地图，保证 HUD 可读
            let cg = ctx.cgContext
            let topGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [UIColor.black.withAlphaComponent(0.72).cgColor, UIColor.clear.cgColor] as CFArray,
                                         locations: [0, 1])!
            cg.drawLinearGradient(topGradient, start: .zero, end: CGPoint(x: 0, y: 150), options: [])
            let bottomGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.86).cgColor] as CFArray,
                                            locations: [0, 1])!
            cg.drawLinearGradient(bottomGradient, start: CGPoint(x: 0, y: size.height - 150), end: CGPoint(x: 0, y: size.height), options: [])

            // 路线
            let points = route.polyline.coordinates.map { snapshot.point(for: $0) }
            if points.count >= 2 {
                let path = UIBezierPath()
                path.move(to: points[0])
                for p in points.dropFirst() { path.addLine(to: p) }
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                UIColor(red: 0.12, green: 0.56, blue: 1, alpha: 0.35).setStroke()
                path.lineWidth = 18
                path.stroke()
                UIColor(red: 0.30, green: 0.72, blue: 1, alpha: 1).setStroke()
                path.lineWidth = 8
                path.stroke()
                // 终点气泡
                if let end = points.last {
                    let bubble = UIBezierPath(ovalIn: CGRect(x: end.x - 12, y: end.y - 12, width: 24, height: 24))
                    UIColor.systemGreen.setFill()
                    bubble.fill()
                    UIColor.white.setStroke()
                    bubble.lineWidth = 3
                    bubble.stroke()
                }
                // 起点小车
                if let start = points.first {
                    let dot = UIBezierPath(ovalIn: CGRect(x: start.x - 9, y: start.y - 9, width: 18, height: 18))
                    UIColor.white.setFill(); dot.fill()
                    UIColor.systemBlue.setStroke(); dot.lineWidth = 5; dot.stroke()
                }
            }

            // 顶栏
            let topBg = UIBezierPath(roundedRect: CGRect(x: 18, y: 14, width: size.width - 36, height: 62), cornerRadius: 16)
            UIColor.black.withAlphaComponent(0.62).setFill(); topBg.fill()
            draw("导航投屏", at: CGPoint(x: 38, y: 24), font: .systemFont(ofSize: 17, weight: .heavy), color: .white)
            draw(destination, at: CGPoint(x: 38, y: 47), font: .systemFont(ofSize: 14, weight: .medium), color: UIColor.white.withAlphaComponent(0.85), maxWidth: size.width - 300)
            draw("ZEENO · MapKit", at: CGPoint(x: size.width - 38, y: 34), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor(red: 0.42, green: 0.78, blue: 1, alpha: 1), alignRight: true)

            // 底部指引卡
            let card = CGRect(x: 18, y: size.height - 132, width: size.width - 36, height: 114)
            let cardPath = UIBezierPath(roundedRect: card, cornerRadius: 20)
            UIColor(red: 0.06, green: 0.11, blue: 0.19, alpha: 0.90).setFill(); cardPath.fill()
            UIColor.white.withAlphaComponent(0.14).setStroke(); cardPath.lineWidth = 1.5; cardPath.stroke()
            let arrow = UIBezierPath(roundedRect: CGRect(x: 34, y: size.height - 114, width: 46, height: 78), cornerRadius: 12)
            UIColor(red: 0.12, green: 0.56, blue: 1, alpha: 0.26).setFill(); arrow.fill()
            draw("↑", at: CGPoint(x: 57, y: size.height - 96), font: .systemFont(ofSize: 34, weight: .heavy), color: UIColor(red: 0.42, green: 0.78, blue: 1, alpha: 1), centered: true)
            draw(stepText, at: CGPoint(x: 96, y: size.height - 112), font: .systemFont(ofSize: 20, weight: .bold), color: .white, maxWidth: size.width - 330)
            draw("剩余 \(distanceText)", at: CGPoint(x: 96, y: size.height - 62), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor.white.withAlphaComponent(0.72))
            draw("约 \(etaText)", at: CGPoint(x: 96, y: size.height - 40), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor.white.withAlphaComponent(0.72))
            draw(distanceText, at: CGPoint(x: size.width - 42, y: size.height - 96), font: .systemFont(ofSize: 34, weight: .heavy), color: .white, alignRight: true)
            draw("预计到达", at: CGPoint(x: size.width - 42, y: size.height - 52), font: .systemFont(ofSize: 12, weight: .medium), color: UIColor.white.withAlphaComponent(0.6), alignRight: true)
        }
    }

    private static func draw(_ text: String, at point: CGPoint, font: UIFont, color: UIColor,
                             maxWidth: CGFloat? = nil, alignRight: Bool = false, centered: Bool = false) {
        let paragraph = NSMutableParagraphStyle()
        if alignRight { paragraph.alignment = .right }
        if centered { paragraph.alignment = .center }
        if let maxWidth { paragraph.lineBreakMode = .byTruncatingTail }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        let width = maxWidth ?? 600
        let rect = CGRect(x: point.x, y: point.y, width: alignRight ? width : (centered ? width : width), height: font.lineHeight + 4)
        let drawRect: CGRect
        if alignRight {
            drawRect = CGRect(x: point.x - width, y: point.y, width: width, height: rect.height)
        } else if centered {
            drawRect = CGRect(x: point.x - width / 2, y: point.y, width: width, height: rect.height)
        } else {
            drawRect = rect
        }
        (text as NSString).draw(in: drawRect, withAttributes: attrs)
    }

    private static func pixelBuffer(from cgImage: CGImage, size: CGSize) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferWidthKey: Int(size.width),
            kCVPixelBufferHeightKey: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                                  kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        let ci = CIImage(cgImage: cgImage)
        CIContext().render(ci, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpaceCreateDeviceRGB())
        return buffer
    }

    private static func instructions(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "沿路线继续行驶" : t
    }

    private static func distanceText(_ meters: Double) -> String {
        if meters >= 1000 { return String(format: "%.1f km", meters / 1000) }
        return String(format: "%.0f m", max(0, meters))
    }

    private static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(max(1, m)) 分钟"
    }
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var result = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        result.withUnsafeMutableBufferPointer { buffer in
            if let base = buffer.baseAddress {
                getCoordinates(base, range: NSRange(location: 0, length: pointCount))
            }
        }
        return result
    }
}
