import AVFoundation

/// 统一的媒体播放音频会话。
///
/// 首页背景循环视频会把共享会话设成 `.ambient`（跟随静音键静音）；红果/抖音的
/// AVPlayer 之前没有主动把会话切回 `.playback`，静音键打开时就会出现“画面在播、
/// 完全没有声音”。这里在每次真正起播前把会话切到 `.playback` + `.mixWithOthers`，
/// 既能绕过静音键，也不会打断后台保活的静音循环和车机蓝牙路由。
enum MediaAudioSession {
    @discardableResult
    static func activatePlayback() -> String {
        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playback ||
                session.mode != .default ||
                !session.categoryOptions.contains(.mixWithOthers) {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(true)
            let route = session.currentRoute.outputs
                .map { "\($0.portType.rawValue):\($0.portName)" }
                .joined(separator: ",")
            return "ok category=\(session.category.rawValue) mode=\(session.mode.rawValue) route=\(route)"
        } catch {
            return "失败 category=\(session.category.rawValue) mode=\(session.mode.rawValue) error=\(error.localizedDescription)"
        }
    }
}