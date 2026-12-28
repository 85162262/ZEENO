import CoreGraphics
import Foundation
import UIKit

/// 把 ZEEWHO 主题脚本录制的扁平绘制命令（packed 数组）还原到 CoreGraphics 画布。
/// 坐标与 ZEEWHO 一致：左上角原点，y 向下，逻辑尺寸默认 1024×600。
final class ExternalThemeCommandRenderer {
    private let package: ExternalThemePackage
    private let canvasSize: CGSize

    init(package: ExternalThemePackage, canvasSize: CGSize = CGSize(width: 1024, height: 600)) {
        self.package = package
        self.canvasSize = canvasSize
    }

    static func render(packedJSON: String, package: ExternalThemePackage, canvasSize: CGSize) -> CGImage? {
        guard let data = packedJSON.data(using: .utf8),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return nil
        }
        return ExternalThemeCommandRenderer(package: package, canvasSize: canvasSize).render(packed: array)
    }

    func render(packed array: [Any]) -> CGImage? {
        let width = Int(canvasSize.width.rounded())
        let height = Int(canvasSize.height.rounded())
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let cg = CGContext(data: nil, width: width, height: height,
                                 bitsPerComponent: 8, bytesPerRow: width * 4,
                                 space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
        cg.interpolationQuality = .high
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }

        let state = DrawingState(cg: cg, canvasSize: canvasSize, package: package)
        var i = 0
        while i < array.count {
            guard let codeNumber = array[i] as? NSNumber else {
                i += 1
                continue
            }
            i += 1
            let code = codeNumber.intValue
            switch code {
            case 0: state.saveState()
            case 1: state.restoreState()
            case 2:
                guard let dx = num(array, &i), let dy = num(array, &i) else { break }
                state.cg.translateBy(x: dx, y: dy)
            case 3:
                guard let sx = num(array, &i), let sy = num(array, &i) else { break }
                state.cg.scaleBy(x: sx, y: sy)
            case 4:
                guard let deg = num(array, &i) else { break }
                state.cg.rotate(by: deg * .pi / 180.0)
            case 5:
                guard let alpha = num(array, &i) else { break }
                state.setAlpha(alpha)
            case 6:
                guard let blur = num(array, &i), let color = str(array, &i),
                      let ox = num(array, &i), let oy = num(array, &i) else { break }
                state.cg.setShadow(offset: CGSize(width: ox, height: oy),
                                   blur: blur,
                                   color: ThemeColor.parse(color).cgColor)
            case 7:
                state.cg.setShadow(offset: .zero, blur: 0, color: UIColor.clear.cgColor)
            case 8:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i),
                      let radius = num(array, &i) else { break }
                state.clipRect(x: x, y: y, w: w, h: h, radius: radius)
            case 9:
                guard let color = str(array, &i) else { break }
                state.clear(color: ThemeColor.parse(color))
            case 10:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i),
                      let color = str(array, &i), let radius = num(array, &i) else { break }
                state.fillRect(x: x, y: y, w: w, h: h, color: ThemeColor.parse(color), radius: radius)
            case 11:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i),
                      let color = str(array, &i), let lw = num(array, &i),
                      let radius = num(array, &i) else { break }
                state.strokeRect(x: x, y: y, w: w, h: h, color: ThemeColor.parse(color), lineWidth: lw, radius: radius)
            case 12:
                guard let cx = num(array, &i), let cy = num(array, &i),
                      let r = num(array, &i), let color = str(array, &i) else { break }
                state.fillCircle(cx: cx, cy: cy, r: r, color: ThemeColor.parse(color))
            case 13:
                guard let cx = num(array, &i), let cy = num(array, &i),
                      let r = num(array, &i), let color = str(array, &i),
                      let lw = num(array, &i) else { break }
                state.strokeCircle(cx: cx, cy: cy, r: r, color: ThemeColor.parse(color), lineWidth: lw)
            case 14:
                guard let x1 = num(array, &i), let y1 = num(array, &i),
                      let x2 = num(array, &i), let y2 = num(array, &i),
                      let color = str(array, &i), let lw = num(array, &i),
                      let cap = str(array, &i) else { break }
                state.drawLine(x1: x1, y1: y1, x2: x2, y2: y2, color: ThemeColor.parse(color), lineWidth: lw, cap: cap)
            case 15:
                guard let cx = num(array, &i), let cy = num(array, &i),
                      let r = num(array, &i), let start = num(array, &i),
                      let end = num(array, &i), let color = str(array, &i),
                      let lw = num(array, &i), let cap = str(array, &i) else { break }
                state.drawArc(cx: cx, cy: cy, r: r, startDeg: start, endDeg: end,
                              color: ThemeColor.parse(color), lineWidth: lw, cap: cap)
            case 16:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i),
                      let x1 = num(array, &i), let y1 = num(array, &i),
                      let x2 = num(array, &i), let y2 = num(array, &i),
                      let colors = value(array, at: &i) as? [Any],
                      let locations = value(array, at: &i) as? [Any],
                      let radius = num(array, &i) else { break }
                state.fillLinearGradient(x: x, y: y, w: w, h: h,
                                         x1: x1, y1: y1, x2: x2, y2: y2,
                                         colors: colors.compactMap { $0 as? String },
                                         locations: locations.compactMap { ($0 as? NSNumber)?.doubleValue },
                                         radius: radius)
            case 17:
                guard let cx = num(array, &i), let cy = num(array, &i),
                      let r = num(array, &i), let inner = str(array, &i),
                      let outer = str(array, &i) else { break }
                state.drawRadialGlow(cx: cx, cy: cy, r: r,
                                     inner: ThemeColor.parse(inner), outer: ThemeColor.parse(outer))
            case 18:
                state.beginPath()
            case 19:
                guard let x = num(array, &i), let y = num(array, &i) else { break }
                state.moveTo(x: x, y: y)
            case 20:
                guard let x = num(array, &i), let y = num(array, &i) else { break }
                state.lineTo(x: x, y: y)
            case 21:
                guard let cpx = num(array, &i), let cpy = num(array, &i),
                      let x = num(array, &i), let y = num(array, &i) else { break }
                state.quadTo(cpx: cpx, cpy: cpy, x: x, y: y)
            case 22:
                guard let cx = num(array, &i), let cy = num(array, &i),
                      let r = num(array, &i), let start = num(array, &i),
                      let end = num(array, &i), let antiNum = num(array, &i) else { break }
                state.pathArc(cx: cx, cy: cy, r: r, startDeg: start, endDeg: end, anticlockwise: antiNum != 0)
            case 23:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i),
                      let radius = num(array, &i) else { break }
                state.pathRect(x: x, y: y, w: w, h: h, radius: radius)
            case 24:
                state.closePath()
            case 25:
                guard let color = str(array, &i), let evenOdd = num(array, &i) else { break }
                state.fillPath(color: ThemeColor.parse(color), evenOdd: evenOdd != 0)
            case 26:
                guard let color = str(array, &i), let lw = num(array, &i),
                      let cap = str(array, &i), let join = str(array, &i),
                      let dashArray = value(array, at: &i) as? [Any] else { break }
                state.strokePath(color: ThemeColor.parse(color), lineWidth: lw, cap: cap, join: join,
                                 dash: dashArray.compactMap { ($0 as? NSNumber)?.doubleValue })
            case 27:
                guard let evenOdd = num(array, &i) else { break }
                state.clipPath(evenOdd: evenOdd != 0)
            case 28:
                guard let text = str(array, &i), let x = num(array, &i),
                      let y = num(array, &i), let style = value(array, at: &i) as? [String: Any] else { break }
                state.drawText(text: text, x: x, y: y, style: style)
            case 29:
                guard let text = str(array, &i), let x = num(array, &i),
                      let y = num(array, &i), let colors = value(array, at: &i) as? [Any],
                      let style = value(array, at: &i) as? [String: Any] else { break }
                state.drawGradientText(text: text, x: x, y: y,
                                       colors: colors.compactMap { $0 as? String }, style: style)
            case 30:
                guard let path = str(array, &i), let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i) else { break }
                let opts = value(array, at: &i) as? [String: Any] ?? [:]
                state.drawImage(path: path, x: x, y: y, w: w, h: h, opts: opts)
            case 31:
                guard let path = str(array, &i), let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i) else { break }
                let opts = value(array, at: &i) as? [String: Any] ?? [:]
                state.drawMedia(path: path, x: x, y: y, w: w, h: h, opts: opts)
            case 32:
                guard let x = num(array, &i), let y = num(array, &i),
                      let w = num(array, &i), let h = num(array, &i) else { break }
                let opts = value(array, at: &i) as? [String: Any] ?? [:]
                state.drawNavPlaceholder(x: x, y: y, w: w, h: h, opts: opts)
            case 33:
                _ = str(array, &i)
                _ = value(array, at: &i)
            default:
                break
            }
        }
        return cg.makeImage()
    }

    private func num(_ array: [Any], _ index: inout Int) -> CGFloat? {
        guard index < array.count else { return nil }
        let value = array[index]
        index += 1
        if let n = value as? NSNumber { return CGFloat(n.doubleValue) }
        return nil
    }

    private func str(_ array: [Any], _ index: inout Int) -> String? {
        guard index < array.count else { return nil }
        let value = array[index]
        index += 1
        return value as? String
    }

    private func value(_ array: [Any], at index: inout Int) -> Any? {
        guard index < array.count else { return nil }
        let value = array[index]
        index += 1
        return value
    }
}

// MARK: - 绘制状态

private final class DrawingState {
    let cg: CGContext
    let canvasSize: CGSize
    let package: ExternalThemePackage
    private var path = UIBezierPath()
    private let fontCache = NSCache<NSString, UIFont>()
    private var currentAlpha: CGFloat = 1
    private var alphaStack: [CGFloat] = []

    func saveState() {
        cg.saveGState()
        alphaStack.append(currentAlpha)
    }

    func restoreState() {
        cg.restoreGState()
        if let previous = alphaStack.popLast() {
            currentAlpha = previous
        }
    }

    func setAlpha(_ alpha: CGFloat) {
        let clamped = max(0, min(1, alpha))
        currentAlpha = clamped
        cg.setAlpha(clamped)
    }

    init(cg: CGContext, canvasSize: CGSize, package: ExternalThemePackage) {
        self.cg = cg
        self.canvasSize = canvasSize
        self.package = package
    }

    // MARK: 基础形状

    func clear(color: UIColor) {
        cg.saveGState()
        cg.concatenate(cg.ctm.inverted())
        cg.setBlendMode(.copy)
        cg.setFillColor(color.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: canvasSize.width, height: canvasSize.height))
        cg.restoreGState()
    }

    func clipRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, radius: CGFloat) {
        let rect = CGRect(x: x, y: y, width: max(0, w), height: max(0, h))
        let p = roundedPath(rect: rect, radius: radius)
        p.addClip()
    }

    func fillRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, color: UIColor, radius: CGFloat) {
        guard w > 0, h > 0 else { return }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let p = roundedPath(rect: rect, radius: radius)
        color.setFill()
        p.fill()
    }

    func strokeRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, color: UIColor, lineWidth: CGFloat, radius: CGFloat) {
        guard w > 0, h > 0, lineWidth > 0 else { return }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let p = roundedPath(rect: rect, radius: radius)
        p.lineWidth = max(0.2, lineWidth)
        color.setStroke()
        p.stroke()
    }

    func fillCircle(cx: CGFloat, cy: CGFloat, r: CGFloat, color: UIColor) {
        guard r > 0 else { return }
        color.setFill()
        UIBezierPath(ovalIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)).fill()
    }

    func strokeCircle(cx: CGFloat, cy: CGFloat, r: CGFloat, color: UIColor, lineWidth: CGFloat) {
        guard r > 0, lineWidth > 0 else { return }
        let p = UIBezierPath(ovalIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        p.lineWidth = max(0.2, lineWidth)
        color.setStroke()
        p.stroke()
    }

    func drawLine(x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat,
                  color: UIColor, lineWidth: CGFloat, cap: String) {
        guard lineWidth > 0 else { return }
        let p = UIBezierPath()
        p.move(to: CGPoint(x: x1, y: y1))
        p.addLine(to: CGPoint(x: x2, y: y2))
        p.lineWidth = max(0.2, lineWidth)
        p.lineCapStyle = lineCap(cap)
        color.setStroke()
        p.stroke()
    }

    func drawArc(cx: CGFloat, cy: CGFloat, r: CGFloat, startDeg: CGFloat, endDeg: CGFloat,
                 color: UIColor, lineWidth: CGFloat, cap: String) {
        guard r > 0, lineWidth > 0 else { return }
        var start = startDeg
        var end = endDeg
        if abs(end - start) < 0.01 { return }
        var clockwise = end > start
        if end < start {
            // 在 Canvas 习惯里，反向圆弧往往表示逆时针；保持角度方向。
            clockwise = false
        }
        if abs(end - start) >= 359.5 {
            start = 0
            end = 360
            clockwise = true
        }
        let p = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: r,
                             startAngle: start * .pi / 180.0,
                             endAngle: end * .pi / 180.0,
                             clockwise: clockwise)
        p.lineWidth = max(0.2, lineWidth)
        p.lineCapStyle = lineCap(cap)
        color.setStroke()
        p.stroke()
    }

    // MARK: 渐变

    func fillLinearGradient(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat,
                            x1: CGFloat, y1: CGFloat, x2: CGFloat, y2: CGFloat,
                            colors: [String], locations: [Double], radius: CGFloat) {
        guard w > 0, h > 0, colors.count >= 2 else { return }
        let cgColors = colors.map { ThemeColor.parse($0).cgColor } as CFArray
        let locs: [CGFloat]? = locations.count == colors.count ? locations.map { CGFloat($0) } : nil
        guard let gradient = makeGradient(colors: cgColors, locations: locs) else { return }
        cg.saveGState()
        roundedPath(rect: CGRect(x: x, y: y, width: w, height: h), radius: radius).addClip()
        cg.drawLinearGradient(gradient,
                              start: CGPoint(x: x1, y: y1),
                              end: CGPoint(x: x2, y: y2),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        cg.restoreGState()
    }

    func drawRadialGlow(cx: CGFloat, cy: CGFloat, r: CGFloat, inner: UIColor, outer: UIColor) {
        guard r > 0 else { return }
        let colors = [inner.cgColor, outer.cgColor] as CFArray
        var locs: [CGFloat] = [0, 1]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locs) else { return }
        let center = CGPoint(x: cx, y: cy)
        cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                              endCenter: center, endRadius: r,
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private func makeGradient(colors: CFArray, locations: [CGFloat]?) -> CGGradient? {
        if let locations, !locations.isEmpty {
            var locs = locations
            return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locs)
        }
        return CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)
    }

    // MARK: 路径

    func beginPath() {
        path = UIBezierPath()
    }

    func moveTo(x: CGFloat, y: CGFloat) {
        path.move(to: CGPoint(x: x, y: y))
    }

    func lineTo(x: CGFloat, y: CGFloat) {
        path.addLine(to: CGPoint(x: x, y: y))
    }

    func quadTo(cpx: CGFloat, cpy: CGFloat, x: CGFloat, y: CGFloat) {
        path.addQuadCurve(to: CGPoint(x: x, y: y), controlPoint: CGPoint(x: cpx, y: cpy))
    }

    func pathArc(cx: CGFloat, cy: CGFloat, r: CGFloat, startDeg: CGFloat, endDeg: CGFloat, anticlockwise: Bool) {
        guard r > 0 else { return }
        let arc = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: r,
                               startAngle: startDeg * .pi / 180.0,
                               endAngle: endDeg * .pi / 180.0,
                               clockwise: !anticlockwise)
        path.append(arc)
    }

    func pathRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, radius: CGFloat) {
        guard w > 0, h > 0 else { return }
        path.append(roundedPath(rect: CGRect(x: x, y: y, width: w, height: h), radius: radius))
    }

    func closePath() {
        path.close()
    }

    func fillPath(color: UIColor, evenOdd: Bool) {
        path.usesEvenOddFillRule = evenOdd
        color.setFill()
        path.fill()
    }

    func strokePath(color: UIColor, lineWidth: CGFloat, cap: String, join: String, dash: [Double]) {
        guard lineWidth > 0 else { return }
        path.lineWidth = max(0.2, lineWidth)
        path.lineCapStyle = lineCap(cap)
        path.lineJoinStyle = lineJoin(join)
        let pattern = dash.map { CGFloat(max(0, $0)) }
        if pattern.isEmpty {
            path.setLineDash(nil, count: 0, phase: 0)
        } else {
            pattern.withUnsafeBufferPointer { buffer in
                path.setLineDash(buffer.baseAddress, count: pattern.count, phase: 0)
            }
        }
        color.setStroke()
        path.stroke()
    }

    func clipPath(evenOdd: Bool) {
        path.usesEvenOddFillRule = evenOdd
        path.addClip()
    }

    // MARK: 文本

    func drawText(text: String, x: CGFloat, y: CGFloat, style: [String: Any]) {
        drawTextInternal(text: text, x: x, y: y, style: style, gradientColors: nil)
    }

    func drawGradientText(text: String, x: CGFloat, y: CGFloat, colors: [String], style: [String: Any]) {
        guard !colors.isEmpty else {
            drawText(text: text, x: x, y: y, style: style)
            return
        }
        drawTextInternal(text: text, x: x, y: y, style: style, gradientColors: colors)
    }

    private func drawTextInternal(text: String, x: CGFloat, y: CGFloat, style: [String: Any], gradientColors: [String]?) {
        guard !text.isEmpty else { return }
        let metrics = textMetrics(text: text, style: style)
        let fontSize = metrics.fontSize
        let font = metrics.font
        let width = metrics.width
        let height = metrics.height
        let align = (style["align"] as? String)?.lowercased() ?? "left"
        let baseline = (style["baseline"] as? String)?.lowercased() ?? "alphabetic"
        let originX: CGFloat
        switch align {
        case "center": originX = x - width * 0.5
        case "right", "end": originX = x - width
        default: originX = x
        }
        let originY: CGFloat
        switch baseline {
        case "middle": originY = y - height * 0.5
        case "bottom", "ideographic": originY = y - height
        default: originY = y
        }
        let skew = (style["skew"] as? NSNumber)?.doubleValue ?? 0
        let textAlpha = CGFloat((style["alpha"] as? NSNumber)?.doubleValue ?? 1.0)
        let fillColor = ThemeColor.parse(style["color"] as? String)
        let strokeColor = (style["strokeColor"] as? String).flatMap { ThemeColor.parse($0) }
        let strokeWidth = CGFloat((style["strokeWidth"] as? NSNumber)?.doubleValue ?? 0)
        let glowColor = (style["glowColor"] as? String).flatMap { ThemeColor.parse($0) }
        let kern = CGFloat((style["kern"] as? NSNumber)?.doubleValue ?? 0)

        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if kern != 0 { attrs[.kern] = kern }
        if let glowColor {
            let shadow = NSShadow()
            shadow.shadowColor = glowColor
            shadow.shadowBlurRadius = max(3, fontSize * 0.16)
            shadow.shadowOffset = .zero
            attrs[.shadow] = shadow
        }

        cg.saveGState()
        cg.setAlpha(max(0, min(1, currentAlpha * textAlpha)))
        if abs(skew) > 0.001 {
            cg.translateBy(x: x, y: y)
            cg.concatenate(CGAffineTransform(a: 1, b: 0, c: CGFloat(skew), d: 1, tx: 0, ty: 0))
            cg.translateBy(x: -x, y: -y)
        }

        if let gradientColors, gradientColors.count >= 2 {
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            var solidAttrs = attrs
            solidAttrs[.foregroundColor] = UIColor.white
            solidAttrs[.shadow] = nil
            let ns = text as NSString
            if fillColor.cgColor.alpha > 0.001, strokeWidth > 0, let strokeColor {
                var strokeAttrs = solidAttrs
                strokeAttrs[.strokeColor] = strokeColor
                strokeAttrs[.strokeWidth] = strokeWidth / max(1, fontSize) * 100.0
                strokeAttrs[.foregroundColor] = UIColor.clear
                ns.draw(at: CGPoint(x: originX, y: originY), withAttributes: strokeAttrs)
            }
            ns.draw(at: CGPoint(x: originX, y: originY), withAttributes: solidAttrs)

            if let gradient = makeGradient(colors: gradientColors.map { ThemeColor.parse($0).cgColor } as CFArray, locations: nil) {
                cg.setBlendMode(.sourceIn)
                let top = originY
                let bottom = originY + max(1, height)
                cg.drawLinearGradient(gradient,
                                      start: CGPoint(x: x, y: top),
                                      end: CGPoint(x: x, y: bottom),
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            cg.endTransparencyLayer()
        } else {
            let ns = text as NSString
            if fillColor.cgColor.alpha > 0.001 {
                var fillAttrs = attrs
                fillAttrs[.foregroundColor] = fillColor
                ns.draw(at: CGPoint(x: originX, y: originY), withAttributes: fillAttrs)
            }
            if strokeWidth > 0, let strokeColor, strokeColor.cgColor.alpha > 0.001 {
                var strokeAttrs = attrs
                strokeAttrs[.foregroundColor] = UIColor.clear
                strokeAttrs[.strokeColor] = strokeColor
                strokeAttrs[.strokeWidth] = strokeWidth / max(1, fontSize) * 100.0
                ns.draw(at: CGPoint(x: originX, y: originY), withAttributes: strokeAttrs)
            }
        }
        cg.restoreGState()
    }

    private struct TextMetrics {
        let font: UIFont
        let fontSize: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    private func textMetrics(text: String, style: [String: Any]) -> TextMetrics {
        var size = CGFloat((style["size"] as? NSNumber)?.doubleValue ?? 20)
        size = max(6, min(420, size))
        let maxWidth = CGFloat((style["maxWidth"] as? NSNumber)?.doubleValue ?? 0)
        let kern = CGFloat((style["kern"] as? NSNumber)?.doubleValue ?? 0)
        var font = resolveFont(size: size, style: style, text: text)
        var width = measureWidth(text: text, font: font, kern: kern)
        if maxWidth > 0, width > maxWidth, width > 0 {
            let scale = max(0.15, maxWidth / width)
            size = max(6, size * scale)
            font = resolveFont(size: size, style: style, text: text)
            width = measureWidth(text: text, font: font, kern: kern)
        }
        let height = max(size * 1.08, font.lineHeight)
        return TextMetrics(font: font, fontSize: size, width: width, height: height)
    }

    private func measureWidth(text: String, font: UIFont, kern: CGFloat) -> CGFloat {
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if kern != 0 { attrs[.kern] = kern }
        return (text as NSString).size(withAttributes: attrs).width
    }

    private func resolveFont(size: CGFloat, style: [String: Any], text: String) -> UIFont {
        let weightRaw = (style["weight"] as? String)?.lowercased() ?? "bold"
        let weight: UIFont.Weight
        switch weightRaw {
        case "medium": weight = .medium
        case "semibold": weight = .semibold
        case "heavy": weight = .heavy
        case "bold": weight = .bold
        default: weight = .regular
        }
        let family = (style["font"] as? String)?.lowercased() ?? "system"
        let hasCJK = text.unicodeScalars.contains { $0.value > 0x2E7F }
        let monoDigits = (style["monoDigits"] as? Bool) ?? false
        if (family == "din" || family == "dinalternate"), !hasCJK {
            let key = "din-\(Int(size * 10))" as NSString
            if let cached = fontCache.object(forKey: key) { return cached }
            let font = UIFont(name: "DINAlternate-Bold", size: size)
                ?? UIFont(name: "DINCondensed-Bold", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
            fontCache.setObject(font, forKey: key)
            return font
        }
        if monoDigits {
            return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        }
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    // MARK: 图片与媒体

    func drawMedia(path: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, opts: [String: Any]) {
        guard w > 0, h > 0, let image = loadImage(path: path) else { return }
        let alpha = CGFloat((opts["alpha"] as? NSNumber)?.doubleValue ?? 1.0)
        guard alpha > 0.001 else { return }
        let scaleMode = (opts["scaleMode"] as? String)?.lowercased() ?? "stretch"
        let rect = CGRect(x: x, y: y, width: w, height: h)
        cg.saveGState()
        if scaleMode == "fill" {
            UIBezierPath(rect: rect).addClip()
        }
        let target: CGRect
        if scaleMode == "fit" {
            target = aspectFitRect(imageSize: image.size, in: rect)
        } else if scaleMode == "fill" {
            target = aspectFillRect(imageSize: image.size, in: rect)
        } else {
            target = rect
        }
        image.draw(in: target, blendMode: .normal, alpha: alpha)
        cg.restoreGState()
    }

    func drawImage(path: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, opts: [String: Any]) {
        guard w > 0, h > 0, let image = loadImage(path: path) else { return }
        let alpha = CGFloat((opts["alpha"] as? NSNumber)?.doubleValue ?? 1.0)
        guard alpha > 0.001 else { return }
        let anchorX = CGFloat((opts["anchorX"] as? NSNumber)?.doubleValue ?? 0.5)
        let anchorY = CGFloat((opts["anchorY"] as? NSNumber)?.doubleValue ?? 0.5)
        let rotation = CGFloat((opts["rotationDeg"] as? NSNumber)?.doubleValue ?? 0)
        let scaleX = CGFloat((opts["scaleX"] as? NSNumber)?.doubleValue ?? 1.0)
        let scaleY = CGFloat((opts["scaleY"] as? NSNumber)?.doubleValue ?? 1.0)
        let additive = (opts["additive"] as? Bool) ?? false

        cg.saveGState()
        cg.translateBy(x: x, y: y)
        if abs(rotation) > 0.001 { cg.rotate(by: rotation * .pi / 180.0) }
        if abs(scaleX - 1) > 0.001 || abs(scaleY - 1) > 0.001 { cg.scaleBy(x: scaleX, y: scaleY) }
        let rect = CGRect(x: -w * anchorX, y: -h * anchorY, width: w, height: h)
        image.draw(in: rect, blendMode: additive ? .plusLighter : .normal, alpha: alpha)
        cg.restoreGState()
    }

    func drawNavPlaceholder(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, opts: [String: Any]) {
        guard w > 4, h > 4 else { return }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        cg.saveGState()
        let p = UIBezierPath(roundedRect: rect, cornerRadius: min(18, min(w, h) * 0.08))
        p.addClip()
        UIColor(red: 0.035, green: 0.055, blue: 0.075, alpha: 1).setFill()
        UIRectFill(rect)
        UIColor(red: 0.11, green: 0.16, blue: 0.20, alpha: 1).setStroke()
        let strideX = max(28, w / 8)
        let strideY = max(28, h / 6)
        var gx = x
        while gx <= x + w {
            let line = UIBezierPath()
            line.move(to: CGPoint(x: gx, y: y))
            line.addLine(to: CGPoint(x: gx, y: y + h))
            line.lineWidth = 1
            line.stroke()
            gx += strideX
        }
        var gy = y
        while gy <= y + h {
            let line = UIBezierPath()
            line.move(to: CGPoint(x: x, y: gy))
            line.addLine(to: CGPoint(x: x + w, y: gy))
            line.lineWidth = 1
            line.stroke()
            gy += strideY
        }
        UIColor(red: 0.22, green: 0.78, blue: 0.95, alpha: 0.55).setStroke()
        let route = UIBezierPath()
        route.move(to: CGPoint(x: x + w * 0.18, y: y + h * 0.78))
        route.addLine(to: CGPoint(x: x + w * 0.42, y: y + h * 0.52))
        route.addLine(to: CGPoint(x: x + w * 0.60, y: y + h * 0.58))
        route.addLine(to: CGPoint(x: x + w * 0.82, y: y + h * 0.24))
        route.lineWidth = max(2, min(w, h) * 0.012)
        route.lineCapStyle = .round
        route.lineJoinStyle = .round
        route.stroke()
        let label = "导航待连接"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(10, min(16, h * 0.09)), weight: .semibold),
            .foregroundColor: UIColor(white: 0.72, alpha: 0.86)
        ]
        let ts = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: CGPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2),
                                 withAttributes: attrs)
        cg.restoreGState()
    }

    private func loadImage(path: String) -> UIImage? {
        let cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let url: URL
        if cleaned.hasPrefix("file://"), let fileURL = URL(string: cleaned) {
            url = fileURL.standardizedFileURL
        } else if cleaned.hasPrefix("/") {
            url = URL(fileURLWithPath: cleaned).standardizedFileURL
        } else {
            url = package.rootURL.appendingPathComponent(cleaned).standardizedFileURL
        }
        let rootPath = package.rootURL.standardizedFileURL.path
        guard url.path.hasPrefix(rootPath + "/") || url.path == rootPath else { return nil }
        return ExternalThemeImageCache.shared.image(at: url)
    }

    private func aspectFitRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: rect.midX - w * 0.5, y: rect.midY - h * 0.5, width: w, height: h)
    }

    private func aspectFillRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: rect.midX - w * 0.5, y: rect.midY - h * 0.5, width: w, height: h)
    }

    private func roundedPath(rect: CGRect, radius: CGFloat) -> UIBezierPath {
        let r = max(0, min(radius, min(rect.width, rect.height) * 0.5))
        return r > 0.01 ? UIBezierPath(roundedRect: rect, cornerRadius: r) : UIBezierPath(rect: rect)
    }

    private func lineCap(_ raw: String) -> CGLineCap {
        switch raw.lowercased() {
        case "round": return .round
        case "square": return .square
        default: return .butt
        }
    }

    private func lineJoin(_ raw: String) -> CGLineJoin {
        switch raw.lowercased() {
        case "round": return .round
        case "bevel": return .bevel
        default: return .miter
        }
    }
}

// MARK: - 资源图片缓存

final class ExternalThemeImageCache {
    static let shared = ExternalThemeImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 96
    }

    func image(at url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - CSS 颜色解析

enum ThemeColor {
    private static let cache = NSCache<NSString, UIColor>()

    static func parse(_ raw: String?, fallback: UIColor = .white) -> UIColor {
        guard let raw else { return fallback }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return fallback }
        let key = value.lowercased() as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let color = parseUncached(value) ?? fallback
        cache.setObject(color, forKey: key)
        return color
    }

    private static func parseUncached(_ raw: String) -> UIColor? {
        let lower = raw.lowercased()
        switch lower {
        case "white": return .white
        case "black": return .black
        case "clear", "transparent": return .clear
        case "red": return UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        case "green": return UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        case "blue": return UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        case "yellow": return UIColor(red: 1, green: 1, blue: 0, alpha: 1)
        case "orange": return UIColor(red: 1, green: 0.58, blue: 0, alpha: 1)
        case "cyan": return UIColor(red: 0, green: 1, blue: 1, alpha: 1)
        case "gray", "grey": return UIColor(white: 0.5, alpha: 1)
        default: break
        }

        if lower.hasPrefix("#") {
            let hex = String(lower.dropFirst())
            guard let parsed = parseHex(hex) else { return nil }
            return parsed
        }
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            let inner = lower
                .replacingOccurrences(of: "rgba(", with: "")
                .replacingOccurrences(of: "rgb(", with: "")
                .replacingOccurrences(of: ")", with: "")
            let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 3 else { return nil }
            let r = clamp01(parts[0] > 1 || parts[0].isNaN ? parts[0] / 255.0 : parts[0])
            let g = clamp01(parts[1] > 1 || parts[1].isNaN ? parts[1] / 255.0 : parts[1])
            let b = clamp01(parts[2] > 1 || parts[2].isNaN ? parts[2] / 255.0 : parts[2])
            let a = parts.count >= 4 ? clamp01(parts[3]) : 1
            return UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
        }
        return nil
    }

    private static func parseHex(_ hex: String) -> UIColor? {
        guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
        switch hex.count {
        case 3:
            let r = CGFloat((value >> 8) & 0xF) / 15
            let g = CGFloat((value >> 4) & 0xF) / 15
            let b = CGFloat(value & 0xF) / 15
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        case 4:
            let r = CGFloat((value >> 12) & 0xF) / 15
            let g = CGFloat((value >> 8) & 0xF) / 15
            let b = CGFloat((value >> 4) & 0xF) / 15
            let a = CGFloat(value & 0xF) / 15
            return UIColor(red: r, green: g, blue: b, alpha: a)
        case 6:
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255,
                           alpha: 1)
        case 8:
            return UIColor(red: CGFloat((value >> 24) & 0xFF) / 255,
                           green: CGFloat((value >> 16) & 0xFF) / 255,
                           blue: CGFloat((value >> 8) & 0xFF) / 255,
                           alpha: CGFloat(value & 0xFF) / 255)
        default:
            return nil
        }
    }

    private static func clamp01(_ v: Double) -> Double {
        max(0, min(1, v))
    }
}