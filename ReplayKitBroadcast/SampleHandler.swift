import CoreMedia
import Network
import ReplayKit
import VideoToolbox

/// ReplayKit 上传扩展：把系统屏幕采样编码成 H.264，经本机回环 TCP 发给主 App。
/// 主 App 解码后送入仪表投屏通道，实现“整屏镜像到车机”。
final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "local.zynpj.jihe.broadcast.encode", qos: .userInitiated)
    private var session: VTCompressionSession?
    private var width = 0
    private var height = 0
    private var connection: NWConnection?
    private var sps: Data?
    private var pps: Data?
    private var sentParams = false
    private var forceKeyframe = true
    private var frameCount = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        connect()
    }

    override func broadcastPaused() {
        forceKeyframe = true
    }

    override func broadcastResumed() {
        forceKeyframe = true
    }

    override func broadcastFinished() {
        queue.sync {
            if let session {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            }
            if let session {
                VTCompressionSessionInvalidate(session)
            }
            session = nil
            connection?.cancel()
            connection = nil
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        queue.async { [weak self] in
            self?.encode(sampleBuffer)
        }
    }

    private func connect() {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let conn = NWConnection(host: "127.0.0.1", port: 19788, using: params)
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.forceKeyframe = true
                self?.sentParams = false
            case .failed, .waiting, .cancelled:
                self?.scheduleReconnect()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func scheduleReconnect() {
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.connection != nil else { return }
            self.connect()
        }
    }

    private func encode(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        guard w > 0, h > 0 else { return }
        if session == nil || w != width || h != height {
            setupSession(width: w, height: h)
        }
        guard let session else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let props: CFDictionary?
        if forceKeyframe {
            forceKeyframe = false
            props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        } else {
            props = nil
        }
        frameCount += 1
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: props,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer else { return }
            self?.queue.async {
                self?.send(sampleBuffer)
            }
        }
        if status != noErr {
            forceKeyframe = true
        }
    }

    private func setupSession(width w: Int, height h: Int) {
        if let session {
            VTCompressionSessionInvalidate(session)
        }
        session = nil
        width = w
        height = h
        sentParams = false
        var created: VTCompressionSession?
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: w,
            kCVPixelBufferHeightKey: h
        ]
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(w),
            height: Int32(h),
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        guard status == noErr, let created else { return }
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Main_AutoLevel)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: 8))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: 1_800_000))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: 30))
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 3))
        VTCompressionSessionPrepareToEncodeFrames(created)
        session = created
        forceKeyframe = true
    }

    private func send(_ sampleBuffer: CMSampleBuffer) {
        guard let connection, connection.state == .ready else { return }
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let keyframe = Self.isKeyframe(sampleBuffer)
        if sps == nil || pps == nil || keyframe {
            var count = 0
            var nalLength: Int32 = 0
            var headerLength: Int32 = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0,
                parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: &nalLength)
            if count >= 2 {
                var spsPtr: UnsafePointer<UInt8>?
                var spsSize = 0
                var ppsPtr: UnsafePointer<UInt8>?
                var ppsSize = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0,
                    parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let spsPtr {
                    sps = Data(bytes: spsPtr, count: spsSize)
                }
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 1,
                    parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let ppsPtr {
                    pps = Data(bytes: ppsPtr, count: ppsSize)
                }
            }
            _ = headerLength
        }
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPtr: UnsafeMutablePointer<Int8>?
        let copyStatus = CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                                      totalLengthOut: &totalLength, dataPointerOut: &dataPtr)
        guard copyStatus == noErr, let dataPtr else { return }
        let avcc = Data(bytes: dataPtr, count: totalLength)
        var annexB = Data()
        if keyframe || !sentParams {
            if let sps { annexB.append(contentsOf: [0, 0, 0, 1]); annexB.append(sps) }
            if let pps { annexB.append(contentsOf: [0, 0, 0, 1]); annexB.append(pps) }
            sentParams = true
        }
        var offset = 0
        while offset + 4 <= avcc.count {
            let n = Int(avcc[offset]) << 24 | Int(avcc[offset + 1]) << 16 | Int(avcc[offset + 2]) << 8 | Int(avcc[offset + 3])
            offset += 4
            guard n > 0, offset + n <= avcc.count else { break }
            annexB.append(contentsOf: [0, 0, 0, 1])
            annexB.append(avcc.subdata(in: offset..<(offset + n)))
            offset += n
        }
        guard !annexB.isEmpty else { return }
        var packet = Data()
        var length = UInt32(annexB.count + 1).bigEndian
        withUnsafeBytes(of: &length) { packet.append(contentsOf: $0) }
        packet.append(keyframe ? 1 : 0)
        packet.append(annexB)
        connection.send(content: packet, completion: .contentProcessed { [weak self] error in
            if error != nil {
                self?.forceKeyframe = true
                self?.scheduleReconnect()
            }
        })
    }

    private static func isKeyframe(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        return !notSync
    }
}
