import UIKit

/// 抖音作者头像的内存缓存：渲染线程只查缓存并触发异步下载，下载完成后在主线程回调刷新画面。
final class DouyinImageCache {
    static let shared = DouyinImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var loading = Set<String>()

    /// 新头像下载完成后在主线程调用（AppScreenHost 用来触发一次重绘）。
    var onImageLoaded: (() -> Void)?

    private init() {
        cache.countLimit = 96
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func cachedImage(_ rawURL: String?) -> UIImage? {
        guard let key = Self.normalizedURLString(rawURL) else { return nil }
        return cache.object(forKey: key as NSString)
    }

    /// 缓存未命中时发起一次异步下载；重复调用不会重复下载。
    func loadIfNeeded(_ rawURL: String?) {
        guard let key = Self.normalizedURLString(rawURL), let url = URL(string: key) else { return }
        if cache.object(forKey: key as NSString) != nil { return }

        lock.lock()
        if loading.contains(key) {
            lock.unlock()
            return
        }
        loading.insert(key)
        lock.unlock()

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.loading.remove(key)
                self.lock.unlock()
            }
            guard let data, let image = UIImage(data: data) else { return }
            let thumb = Self.downsample(image, maxSide: 180)
            self.cache.setObject(thumb, forKey: key as NSString, cost: data.count)
            DispatchQueue.main.async {
                self.onImageLoaded?()
            }
        }.resume()
    }

    private static func normalizedURLString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("http://") {
            return "https://" + trimmed.dropFirst("http://".count)
        }
        return trimmed
    }

    private static func downsample(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1, maxSide / max(size.width, size.height))
        guard scale < 1 else { return image }
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}