import CoreImage
import CoreMedia
import CoreVideo
import Network
import UIKit
import VideoToolbox

/// 主 App 侧的 ReplayKit 镜像接收端：监听本机回环 19788，解码扩展发来的 H.264，
/// 缩放成 1024×600 后作为投屏帧源（优先级高于应用内屏幕镜像）。
final class ReplayKitMirrorHost {
    static let shared = ReplayKitMirrorHost()
    static let port: UInt16 = 19788

    private let queue = DispatchQueue(label: "local.zynpj.jihe.mirror.host", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var started = false
    private var latest: CVPixelBuffer?
    private var lastFrameAt = Date.distantPast
    private var frameCount = 0
    private let decoder = MirrorH264Decoder()

    private init() {}

    var isReceiving: Bool {
        lock.withLock { Date().timeIntervalSince(lastFrameAt) < 3.0 }
    }

    var receivedFrames: Int {
        lock.withLock { frameCount }
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.withLock {
                if self.started { return }
                self.started = true
            }
            self.decoder.onFrame = { [weak self] buffer in
                self?.accept(buffer)
            }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                listener.stateUpdateHandler = { state in
                    if case .failed = state {
                        // 端口被占用或权限问题：保持 started=false 以便稍后重试
                        self.lock.withLock { self.started = false }
                    }
                }
                self.listener = listener
                listener.start(queue: self.queue)
            } catch {
                self.lock.withLock { self.started = false }
            }
        }
    }

    func currentFrame() -> CVPixelBuffer? {
        lock.withLock {
            guard Date().timeIntervalSince(lastFrameAt) < 3.0 else { return nil }
            return latest
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        readLoop(connection)
    }

    private func readLoop(_ connection: NWConnection) {
        receiveExact(connection, buffer: Data(), count: 4) { [weak self] header in
            guard let self, let header, header.count == 4 else {
                connection.cancel()
                return
            }
            let length = Int(UInt32(header[0]) << 24 | UInt32(header[1]) << 16 | UInt32(header[2]) << 8 | UInt32(header[3]))
            guard length > 1, length < 8_000_000 else {
                connection.cancel()
                return
            }
            self.receiveExact(connection, buffer: Data(), count: length) { packet in
                guard let packet, packet.count == length else {
                    connection.cancel()
                    return
                }
                let key = packet[0] != 0
                let annexB = packet.subdata(in: 1..<packet.count)
                self.decoder.feed(annexB: annexB, keyframe: key)
                self.readLoop(connection)
            }
        }
    }

    private func receiveExact(_ connection: NWConnection, buffer: Data, count: Int, completion: @escaping (Data?) -> Void) {
        guard count > 0 else { completion(buffer); return }
        if buffer.count >= count { completion(buffer); return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: count - buffer.count) { [weak self] data, _, isComplete, error in
            var next = buffer
            if let data { next.append(data) }
            if next.count >= count {
                completion(next)
            } else if error != nil || isComplete {
                completion(nil)
            } else {
                self?.receiveExact(connection, buffer: next, count: count, completion: completion)
            }
        }
    }

    private func accept(_ pixelBuffer: CVPixelBuffer) {
        let width = ZeehoOutput.width
        let height = ZeehoOutput.height
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        var out: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_32BGRA, attrs as CFDictionary, &out)
        guard status == kCVReturnSuccess, let out else { return }
        let source = CIImage(cvPixelBuffer: pixelBuffer)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let scale = min(CGFloat(width) / max(1, source.extent.width),
                        CGFloat(height) / max(1, source.extent.height))
        let scaledSize = CGSize(width: source.extent.width * scale, height: source.extent.height * scale)
        let dx = (CGFloat(width) - scaledSize.width) / 2
        let dy = (CGFloat(height) - scaledSize.height) / 2
        let transformed = source
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: dx - source.extent.minX * scale,
                                                y: dy - source.extent.minY * scale))
        let background = CIImage(color: CIColor(red: 0, green: 0, blue: 0))
            .cropped(to: bounds)
        let composite = transformed.composited(over: background)
        CIContext(options: [.cacheIntermediates: false]).render(composite, to: out, bounds: bounds,
                                                                  colorSpace: CGColorSpaceCreateDeviceRGB())
        lock.withLock {
            latest = out
            lastFrameAt = Date()
            frameCount += 1
        }
    }
}

/// 最小 H.264 Annex-B 解码器：缓存 SPS/PPS，关键帧重建解码会话，输出 CVPixelBuffer。
final class MirrorH264Decoder {
    var onFrame: ((CVPixelBuffer) -> Void)?

    private var sps: Data?
    private var pps: Data?
    private var formatDesc: CMVideoFormatDescription?
    private var session: VTDecompressionSession?

    func feed(annexB: Data, keyframe: Bool) {
        let nals = Self.splitNALs(annexB)
        guard !nals.isEmpty else { return }
        var vcl: [Data] = []
        for nal in nals {
            guard let first = nal.first else { continue }
            let type = first & 0x1F
            switch type {
            case 7: sps = nal
            case 8: pps = nal
            case 1, 5, 6:
                vcl.append(nal)
            default:
                break
            }
        }
        if keyframe || session == nil {
            ensureSession()
        }
        guard let session, let formatDesc, !vcl.isEmpty else { return }
        var avcc = Data()
        for nal in vcl {
            var len = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &len) { avcc.append(contentsOf: $0) }
            avcc.append(nal)
        }
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: avcc.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: 0,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let blockBuffer else { return }
        status = avcc.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: blockBuffer,
                                                 offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard status == kCMBlockBufferNoErr else { return }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { return }
        if !keyframe {
            CMSetAttachment(sampleBuffer, key: kCMSampleAttachmentKey_NotSync, value: kCFBooleanTrue,
                            attachmentMode: kCMAttachmentMode_ShouldNotPropagate)
        }
        var infoFlags = VTDecodeInfoFlags()
        _ = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sampleBuffer,
                                              flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback],
                                              frameRefcon: nil, infoFlagsOut: &infoFlags)
    }

    private func ensureSession() {
        if session != nil { return }
        guard let sps, let pps else { return }
        var desc: CMVideoFormatDescription?
        let status: OSStatus = sps.withUnsafeBytes { spsRaw in
            pps.withUnsafeBytes { ppsRaw in
                guard let spsBase = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                      let ppsBase = ppsRaw.bindMemory(to: UInt8.self).baseAddress else { return OSStatus(-1) }
                var ptrs: [UnsafePointer<UInt8>] = [spsBase, ppsBase]
                var sizes: [Int] = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: &ptrs,
                    parameterSetSizes: &sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &desc
                )
            }
        }
        guard status == noErr, let desc else { return }
        var callback = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: mirrorDecompressionCallback,
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        var created: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: desc,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &callback,
            decompressionSessionOut: &created
        )
        guard createStatus == noErr, let created else { return }
        VTSessionSetProperty(created, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        formatDesc = desc
        session = created
    }

    private static func splitNALs(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var ranges: [(start: Int, end: Int)] = []
        var codeStart: Int?
        var i = 0
        while i + 2 < bytes.count {
            var codeLength = 0
            if i + 3 < bytes.count, bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 0, bytes[i + 3] == 1 {
                codeLength = 4
            } else if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                codeLength = 3
            }
            if codeLength > 0 {
                if let start = codeStart {
                    ranges.append((start, i))
                }
                codeStart = i + codeLength
                i += codeLength
            } else {
                i += 1
            }
        }
        if let start = codeStart, start < bytes.count {
            ranges.append((start, bytes.count))
        }
        return ranges.compactMap { range in
            var end = range.end
            while end > range.start, bytes[end - 1] == 0 { end -= 1 }
            guard end > range.start else { return nil }
            return Data(bytes[range.start..<end])
        }
    }


}

private func mirrorDecompressionCallback(
    decompressionOutputRefCon: UnsafeMutableRawPointer?,
    sourceFrameRefCon: UnsafeMutableRawPointer?,
    status: OSStatus,
    infoFlagsOut: VTDecodeInfoFlags,
    imageBuffer: CVImageBuffer?,
    presentationTimeStamp: CMTime,
    presentationDuration: CMTime
) {
    guard status == noErr, let imageBuffer, let refCon = decompressionOutputRefCon else { return }
    let decoder = Unmanaged<MirrorH264Decoder>.fromOpaque(refCon).takeUnretainedValue()
    decoder.onFrame?(imageBuffer)
}
