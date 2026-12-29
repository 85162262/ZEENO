import UIKit
import Vision
import CoreImage

/// 自定义车图：保存为带透明通道的 PNG，供首页车辆卡片展示。
enum CarPhotoStore {
    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = docs.appendingPathComponent("CustomCarPhoto", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var fileURL: URL { directory.appendingPathComponent("car-photo.png") }

    static func hasPhoto: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func load() -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return UIImage(data: data)
    }

    @discardableResult
    static func save(_ image: UIImage) -> Bool {
        let scaled = image.scaledToMaxSide(1600)
        guard let data = scaled.pngData() else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    struct CutoutResult {
        let image: UIImage
        let usedSystemCutout: Bool
    }

    /// 优先用 iOS 17 Vision 前景实例分割生成透明车图；低版本或失败时回退为原图（提示用户）。
    static func cutout(_ image: UIImage) async -> CutoutResult {
        guard #available(iOS 17.0, *) else {
            return CutoutResult(image: image, usedSystemCutout: false)
        }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        guard let cgImage = image.cgImage else {
            return CutoutResult(image: image, usedSystemCutout: false)
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                    let request = VNGenerateForegroundInstanceMaskRequest()
                    try handler.perform([request])
                    guard let observation = request.results?.first else {
                        continuation.resume(returning: CutoutResult(image: image, usedSystemCutout: false))
                        return
                    }
                    let maskBuffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
                    let maskCI = CIImage(cvPixelBuffer: maskBuffer)
                    var original = CIImage(cgImage: cgImage)
                    if let oriented = original.oriented(orientation, options: [.applyOrientationProperty: false]) as CIImage? {
                        original = oriented
                    }
                    // 统一按原始图 extent 对齐
                    let extent = original.extent
                    let clear = CIImage(color: .clear).cropped(to: extent)
                    let filter = CIFilter(name: "CIBlendWithMask")!
                    filter.setValue(original, forKey: kCIInputImageKey)
                    filter.setValue(clear, forKey: kCIInputBackgroundImageKey)
                    filter.setValue(maskCI.cropped(to: extent), forKey: kCIInputMaskImageKey)
                    guard let output = filter.outputImage,
                          let cg = CIContext().createCGImage(output, from: extent) else {
                        continuation.resume(returning: CutoutResult(image: image, usedSystemCutout: false))
                        return
                    }
                    let result = UIImage(cgImage: cg, scale: image.scale, orientation: .up)
                    continuation.resume(returning: CutoutResult(image: result, usedSystemCutout: true))
                } catch {
                    continuation.resume(returning: CutoutResult(image: image, usedSystemCutout: false))
                }
            }
        }
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
