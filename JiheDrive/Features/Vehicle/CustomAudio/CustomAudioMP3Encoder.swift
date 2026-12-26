import AVFoundation
import AudioToolbox
import Foundation

/// 把任意音频/视频片段转成仪表要求的 MP3：11025 Hz / 双声道，内置 Shine 编码。
/// 参考仓库：裁剪最长 60 秒；上传 ≤200KB；BLE 单帧 2 字节长度上限 65530 字节，因此按码率回退直到装得下。
enum CustomAudioMP3Encoder {
    static let targetSampleRate = 11025
    static let targetChannels = 2
    static let maxDuration: TimeInterval = 60.0
    static let uploadLimit = 200_000
    static let frameLimit = 0xFFFF - 5
    static let candidateBitrates: [Int] = [32, 24, 16, 8]

    static func audioDuration(of url: URL) async -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard !tracks.isEmpty else { return 0 }
        let total = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)
        return total.isFinite && total > 0 ? total : 0
    }

    /// 逐级降低码率，返回满足 maxBytes 的最短 MP3 数据。
    static func encodeFit(
        sourceURL: URL,
        start: TimeInterval,
        duration: TimeInterval,
        maxBytes: Int = frameLimit
    ) async throws -> Data {
        let limit = min(maxBytes, frameLimit)
        var smallest: Data?
        var lastError: Error?
        for bitrate in candidateBitrates where shine_check_config(Int32(targetSampleRate), Int32(bitrate)) >= 0 {
            do {
                let data = try await encode(
                    sourceURL: sourceURL,
                    start: start,
                    duration: duration,
                    bitrate: bitrate
                )
                if data.count <= limit { return data }
                if smallest == nil || data.count < (smallest?.count ?? Int.max) { smallest = data }
            } catch {
                lastError = error
            }
        }
        if let smallest {
            throw CustomAudioError.message("音效压缩后仍为 \(smallest.count / 1024)KB，超过仪表 \(limit / 1024)KB 传输上限，请缩短时长")
        }
        throw lastError ?? CustomAudioError.message("音频编码失败")
    }

    static func encode(
        sourceURL: URL,
        start: TimeInterval,
        duration: TimeInterval,
        bitrate: Int
    ) async throws -> Data {
        let asset = AVURLAsset(url: sourceURL)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw CustomAudioError.message("音频读取失败")
        }
        guard let track = tracks.first else {
            throw CustomAudioError.message("所选资源不包含音频资源")
        }

        let total = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)
        guard total.isFinite, total > 0 else {
            throw CustomAudioError.message("音频读取失败")
        }
        let safeStart = max(0, min(start, max(0, total - 0.2)))
        let safeDuration = min(max(0.2, duration), max(0.2, min(maxDuration, total - safeStart)))
        guard safeDuration >= 0.5 else {
            throw CustomAudioError.message("截取时长过短")
        }

        let reader = try AVAssetReader(asset: asset)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetSampleRate,
            AVNumberOfChannelsKey: targetChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVChannelLayoutKey: layoutData
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: settings)
        output.alwaysCopiesSampleData = false
        output.timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            duration: CMTime(seconds: safeDuration, preferredTimescale: 600)
        )
        guard reader.canAdd(output) else {
            throw CustomAudioError.message("音频处理失败")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw CustomAudioError.message("音频处理失败")
        }
        defer { reader.cancelReading() }

        var config = shine_config_t()
        shine_set_config_mpeg_defaults(&config.mpeg)
        config.wave.channels = Int32(targetChannels)
        config.wave.samplerate = Int32(targetSampleRate)
        config.mpeg.bitrate = Int32(bitrate)
        config.mpeg.mode = SHINE_JOINT_STEREO
        config.mpeg.quality = 0
        guard shine_check_config(Int32(targetSampleRate), Int32(bitrate)) >= 0,
              let encoder = shine_initialise(&config) else {
            throw CustomAudioError.message("音频编码器初始化失败")
        }
        defer { shine_close(encoder) }

        let samplesPerPass = Int(shine_samples_per_pass(encoder))
        guard samplesPerPass > 0 else {
            throw CustomAudioError.message("音频编码器初始化失败")
        }
        let floatsPerPass = samplesPerPass * targetChannels
        var pending: [Int16] = []
        pending.reserveCapacity(floatsPerPass * 2)
        var mp3 = Data()

        func drainFrames() throws {
            while pending.count >= floatsPerPass {
                let chunk = Array(pending.prefix(floatsPerPass))
                pending.removeFirst(floatsPerPass)
                var written: Int32 = 0
                let produced: UnsafeMutablePointer<UInt8>? = chunk.withUnsafeBufferPointer { buffer in
                    shine_encode_buffer_interleaved(encoder, buffer.baseAddress, &written)
                }
                if written < 0 {
                    throw CustomAudioError.message("音频编码失败")
                }
                if let produced, written > 0 {
                    mp3.append(produced, count: Int(written))
                }
            }
        }

        while reader.status == .reading {
            guard let sample = output.copyNextSampleBuffer() else { break }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length >= 2 else { continue }
            var data = Data(count: length)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                }
            }
            let count = length / MemoryLayout<Int16>.size
            var samples = [Int16](repeating: 0, count: count)
            data.withUnsafeBytes { raw in
                let src = raw.bindMemory(to: Int16.self)
                if !src.isEmpty {
                    samples.replaceSubrange(0..<min(count, src.count), with: src.prefix(min(count, src.count)))
                }
            }
            pending.append(contentsOf: samples)
            try drainFrames()
            CMSampleBufferInvalidate(sample)
        }

        if reader.status == .failed {
            throw CustomAudioError.message("音频处理失败")
        }

        // 用静音补齐最后一帧
        if !pending.isEmpty {
            pending.append(contentsOf: [Int16](repeating: 0, count: floatsPerPass - pending.count))
            try drainFrames()
        }
        var flushed: Int32 = 0
        if let tail = shine_flush(encoder, &flushed), flushed > 0 {
            mp3.append(tail, count: Int(flushed))
        }
        guard !mp3.isEmpty else {
            throw CustomAudioError.message("音频编码失败")
        }
        return mp3
    }
}