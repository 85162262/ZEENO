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

    static func normalizedURLString(_ raw: String?) -> String? {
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

/// 抖音搜索结果封面缓存：三列网格里的 3:4 封面需要比头像更大的图，
/// 单独用一套 480px 缩略图缓存，避免头像缓存被封面挤占。
final class DouyinCoverImageCache {
    static let shared = DouyinCoverImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var loading: [String: [(UIImage?) -> Void]] = [:]

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func cachedImage(_ rawURL: String?) -> UIImage? {
        guard let key = DouyinImageCache.normalizedURLString(rawURL) else { return nil }
        return cache.object(forKey: key as NSString)
    }

    func load(_ rawURL: String?, completion: @escaping (UIImage?) -> Void) {
        guard let key = DouyinImageCache.normalizedURLString(rawURL), let url = URL(string: key) else {
            completion(nil)
            return
        }
        if let cached = cache.object(forKey: key as NSString) {
            completion(cached)
            return
        }
        lock.lock()
        if loading[key] != nil {
            loading[key]?.append(completion)
            lock.unlock()
            return
        }
        loading[key] = [completion]
        lock.unlock()

        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            let image: UIImage?
            if let data, let raw = UIImage(data: data) {
                image = Self.downsample(raw, maxSide: 480)
                self.cache.setObject(image!, forKey: key as NSString, cost: data.count)
            } else {
                image = nil
            }
            self.lock.lock()
            let waiters = self.loading.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                waiters.forEach { $0(image) }
            }
        }.resume()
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
