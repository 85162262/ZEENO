import Foundation
import Combine
import QuartzCore

/// 投屏缓冲画像：在「低延迟 / 均衡 / 稳帧」三档之间管理目标帧率、码率与缓冲深度。
/// 支持依据实测丢帧率与编码耗时自动降级/恢复，避免发热和卡顿堆积。
final class CastBufferProfile: ObservableObject {
    static let shared = CastBufferProfile()

    enum Mode: String, CaseIterable, Codable, Identifiable {
        case lowLatency
        case balanced
        case smooth

        var id: String { rawValue }

        var title: String {
            switch self {
            case .lowLatency: return "低延迟"
            case .balanced: return "均衡"
            case .smooth: return "稳帧"
            }
        }

        var detail: String {
            switch self {
            case .lowLatency: return "30fps · 1 帧缓冲 · 优先跟手"
            case .balanced: return "25fps · 2 帧缓冲 · 日常推荐"
            case .smooth: return "20fps · 3 帧缓冲 · 弱网防卡顿"
            }
        }

        var targetFPS: Int {
            switch self {
            case .lowLatency: return 30
            case .balanced: return 25
            case .smooth: return 20
            }
        }

        var targetBitrateMbps: Double {
            switch self {
            case .lowLatency: return 3.2
            case .balanced: return 2.4
            case .smooth: return 1.8
            }
        }

        var bufferDepthFrames: Int {
            switch self {
            case .lowLatency: return 1
            case .balanced: return 2
            case .smooth: return 3
            }
        }
    }

    private enum Keys {
        static let mode = "zeenoCastBufferMode"
        static let autoAdapt = "zeenoCastAutoAdapt"
    }

    @Published var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            NaviFrameBudget.shared.updateTargetFPS(mode.targetFPS)
        }
    }

    @Published var autoAdapt: Bool {
        didSet {
            UserDefaults.standard.set(autoAdapt, forKey: Keys.autoAdapt)
        }
    }

    @Published private(set) var recentEncodeMs: Double = 0
    @Published private(set) var recentDropRate: Double = 0
    @Published private(set) var effectiveFPS: Int = 25

    private var frameCounter = 0
    private var droppedCounter = 0
    private var encodeSumMs = 0.0
    private var windowStart = CACurrentMediaTime()

    private init() {
        let saved = UserDefaults.standard.string(forKey: Keys.mode).flatMap(Mode.init(rawValue:)) ?? .balanced
        self.mode = saved
        if UserDefaults.standard.object(forKey: Keys.autoAdapt) != nil {
            self.autoAdapt = UserDefaults.standard.bool(forKey: Keys.autoAdapt)
        } else {
            self.autoAdapt = true
        }
        self.effectiveFPS = saved.targetFPS
        NaviFrameBudget.shared.updateTargetFPS(saved.targetFPS)
    }

    /// 记录一次编码/投屏帧完成情况，每秒刷新一次窗口统计。
    func recordFrame(encodeDurationMs: Double, dropped: Bool) {
        frameCounter += 1
        if dropped { droppedCounter += 1 }
        encodeSumMs += max(0, encodeDurationMs)

        let now = CACurrentMediaTime()
        let elapsed = now - windowStart
        guard elapsed >= 1.0 else { return }

        let total = max(1, frameCounter)
        let avgEncode = encodeSumMs / Double(total)
        let dropRate = Double(droppedCounter) / Double(total)
        let fps = Int((Double(frameCounter - droppedCounter) / elapsed).rounded())

        frameCounter = 0
        droppedCounter = 0
        encodeSumMs = 0
        windowStart = now

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recentEncodeMs = avgEncode
            self.recentDropRate = dropRate
            self.effectiveFPS = max(0, fps)
            if self.autoAdapt {
                self.adaptIfNeeded(avgEncodeMs: avgEncode, dropRate: dropRate)
            }
        }
    }

    private func adaptIfNeeded(avgEncodeMs: Double, dropRate: Double) {
        if dropRate > 0.25 || avgEncodeMs > 42 {
            if mode == .lowLatency {
                mode = .balanced
            } else if mode == .balanced {
                mode = .smooth
            }
        }
    }

    func summaryText() -> String {
        "模式: \(mode.title) (自动调节: \(autoAdapt ? "开" : "关")) | 目标: \(mode.targetFPS)fps / \(String(format: "%.1f", mode.targetBitrateMbps))Mbps | 实测: \(effectiveFPS)fps, 编码 \(String(format: "%.1f", recentEncodeMs))ms, 丢帧 \(String(format: "%.1f%%", recentDropRate * 100))"
    }
}

/// 帧预算控制器：防止高频刷新或后台解码堆积拖垮主线程与编码器。
final class NaviFrameBudget {
    static let shared = NaviFrameBudget()

    private let lock = NSLock()
    private var minFrameInterval: CFTimeInterval = 1.0 / 25.0
    private var lastAcceptedTime: CFTimeInterval = 0
    private(set) var skippedFrames: Int = 0
    private(set) var acceptedFrames: Int = 0

    private init() {}

    func updateTargetFPS(_ fps: Int) {
        let clamped = max(10, min(60, fps))
        lock.lock()
        minFrameInterval = 1.0 / Double(clamped)
        lock.unlock()
    }

    /// 判断当前时刻是否允许提交新的一帧。
    func shouldAcceptFrame(at hostTime: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if hostTime - lastAcceptedTime >= minFrameInterval * 0.92 {
            lastAcceptedTime = hostTime
            acceptedFrames += 1
            return true
        }
        skippedFrames += 1
        return false
    }

    func resetCounters() {
        lock.lock()
        skippedFrames = 0
        acceptedFrames = 0
        lock.unlock()
    }
}

/// 主线程渲染/任务耗时打点器，用于快速排查卡顿热点。
final class MainThreadMarks {
    static let shared = MainThreadMarks()

    struct Sample: Codable {
        let label: String
        let durationMs: Double
        let timestamp: Date
    }

    private let lock = NSLock()
    private var samples: [Sample] = []
    private let maxSamples = 200
    private(set) var jankCount = 0

    private init() {}

    func measure<T>(_ label: String, block: () -> T) -> T {
        let start = CACurrentMediaTime()
        let result = block()
        let ms = (CACurrentMediaTime() - start) * 1000.0
        record(label: label, durationMs: ms)
        return result
    }

    func record(label: String, durationMs: Double) {
        lock.lock()
        samples.append(Sample(label: label, durationMs: durationMs, timestamp: Date()))
        if samples.count > maxSamples {
            samples.removeFirst(samples.count - maxSamples)
        }
        if durationMs >= 33.3 {
            jankCount += 1
        }
        lock.unlock()
    }

    func snapshot() -> (count: Int, maxMs: Double, p95Ms: Double, jankCount: Int) {
        lock.lock()
        let list = samples.map(\.durationMs).sorted()
        let janks = jankCount
        lock.unlock()
        guard !list.isEmpty else { return (0, 0, 0, janks) }
        let p95Index = min(list.count - 1, Int(Double(list.count) * 0.95))
        return (list.count, list.last ?? 0, list[p95Index], janks)
    }

    func exportText() -> String {
        lock.lock()
        let copy = samples
        let janks = jankCount
        lock.unlock()
        let stats = snapshot()
        var lines = [
            "=== MainThreadMarks ===",
            "Samples: \(stats.count), P95: \(String(format: "%.2f", stats.p95Ms))ms, Max: \(String(format: "%.2f", stats.maxMs))ms, Jank(>33.3ms): \(janks)",
        ]
        for s in copy.suffix(40) {
            lines.append("[\(s.label)] \(String(format: "%.2f", s.durationMs))ms")
        }
        return lines.joined(separator: "\n")
    }
}
