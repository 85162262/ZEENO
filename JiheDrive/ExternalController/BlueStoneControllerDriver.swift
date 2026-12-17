// BlueStone (蓝石 / BST-xxxx) BLE controller driver.
// Protocol reconstructed from ZEEWHO 0.0.23 Flutter AOT snapshot (BstControllerAdapter).

import Foundation

public enum BlueStoneBLEConstants {
    /// Transparent UART BLE module used by BlueStone controllers.
    public static let serviceUUID = "00002760-08C2-11E1-9073-0E8AC72E1001"
    public static let notifyUUID = "00002760-08C2-11E1-9073-0E8AC72E0002"
    public static let writeUUID = "00002760-08C2-11E1-9073-0E8AC72E0001"

    /// 16-byte handshake (`bst_handshake`): 55 70 06 00 00 00 08 15 19 00 00 00 00 00 00 01
    public static let cmdHandshake = Data([
        0x55, 0x70, 0x06, 0x00, 0x00, 0x00, 0x08, 0x15,
        0x19, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01
    ])

    /// 16-byte realtime query (`bst_read_realtime`): 55 70 06 00 00 00 08 40 01 00 00 00 00 00 00 14
    public static let cmdReadRealtime = Data([
        0x55, 0x70, 0x06, 0x00, 0x00, 0x00, 0x08, 0x40,
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14
    ])

    public static let pollIntervalSec: TimeInterval = 0.20
    public static let realtimeFrameLength = 56
    public static let realtimePayloadLength: UInt8 = 0x30

    public static func looksLikeBlueStoneDeviceName(_ rawName: String) -> Bool {
        let upper = rawName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty else { return false }
        if upper.contains("蓝石") || upper.contains("BLUESTONE") || upper.contains("LANSHI") { return true }
        if upper.hasPrefix("BST-") || upper.hasPrefix("BST_") { return true }
        if upper.hasPrefix("BST"), upper.count >= 5 { return true }
        return false
    }
}

/// Frame reassembler for BlueStone 0x55 framing:
/// `55 <type 70|E0> <channel 02|03> 00 00 00 <payloadLen> <payload...> <sum8>`
/// Total length = 8 + max(payloadLen, 8); last byte = 8-bit sum of all preceding bytes.
public final class BlueStoneFrameAccumulator {
    private var buffer: [UInt8] = []
    private let maxBufferBytes: Int

    public init(maxBufferBytes: Int = 1024) {
        self.maxBufferBytes = max(128, maxBufferBytes)
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public func feed(_ chunk: Data) -> (frames: [[UInt8]], droppedBytes: Int) {
        guard !chunk.isEmpty else { return ([], 0) }
        buffer.append(contentsOf: chunk)
        var dropped = 0
        if buffer.count > maxBufferBytes {
            let excess = buffer.count - maxBufferBytes
            buffer.removeFirst(excess)
            dropped += excess
        }

        var frames: [[UInt8]] = []
        var i = 0
        while buffer.count - i >= 8 {
            let b0 = buffer[i]
            let b1 = buffer[i + 1]
            let b2 = buffer[i + 2]
            // ZEEWHO drainFrames: 0x70 control frames use channel 2; 0xE0 realtime frames use channel 2 or 3.
            let validHeaderType = (b0 == 0x55) && ((b1 == 0x70 && b2 == 0x02) || (b1 == 0xE0 && (b2 == 0x02 || b2 == 0x03)))
            if validHeaderType && buffer[i + 3] == 0 && buffer[i + 4] == 0 && buffer[i + 5] == 0 {
                let payloadLen = Int(buffer[i + 6])
                let totalLen = 8 + max(payloadLen, 8)
                if totalLen > 256 {
                    dropped += 1
                    i += 1
                    continue
                }
                if buffer.count - i < totalLen {
                    break // wait for split notification remainder
                }
                let candidate = Array(buffer[i..<(i + totalLen)])
                var sum = 0
                for j in 0..<(totalLen - 1) {
                    sum = (sum + Int(candidate[j])) & 0xFF
                }
                if sum == Int(candidate[totalLen - 1]) {
                    frames.append(candidate)
                    i += totalLen
                    continue
                }
            }
            dropped += 1
            i += 1
        }

        if i > 0 {
            buffer.removeFirst(i)
        }
        if buffer.count < 8 {
            if let sync = buffer.firstIndex(of: 0x55) {
                if sync > 0 {
                    dropped += sync
                    buffer.removeFirst(sync)
                }
            } else if !buffer.isEmpty {
                dropped += buffer.count
                buffer.removeAll(keepingCapacity: true)
            }
        }
        return (frames, dropped)
    }
}

public final class BlueStoneControllerDriver: ExternalControllerDriver {
    public let kind: ExternalControllerKind = .bst

    public static let bleProfileStatic = ControllerBLEProfile(
        preferredServiceUUIDs: [BlueStoneBLEConstants.serviceUUID],
        fallbackServiceUUIDs: [],
        preferredNotifyUUIDs: [BlueStoneBLEConstants.notifyUUID],
        preferredWriteUUIDs: [BlueStoneBLEConstants.writeUUID],
        nameHintPrefixes: ["BST", "BLUESTONE", "蓝石"],
        skipMtuRequest: true,
        usesRandomAddressPerBoot: true,
        allowAnyNotifyCharacteristicFallback: true
    )

    public var bleProfile: ControllerBLEProfile { Self.bleProfileStatic }
    public var preferredTickIntervalSec: TimeInterval { 0.05 }
    public var extraHandshakeGraceSec: TimeInterval { 2.0 }
    public var supportsWriteModeAutoFlip: Bool { true }

    private let accumulator = BlueStoneFrameAccumulator()
    private var lastControllerSpeedKmh: Int?
    private var lastDetectedLabel: String?
    private var handshakeAcknowledged = false
    private var didLogHandshake = false

    public init() {}

    public func reset() {
        accumulator.reset()
        lastControllerSpeedKmh = nil
        lastDetectedLabel = nil
        handshakeAcknowledged = false
        didLogHandshake = false
    }

    public func matchesDiscoveredDevice(_ device: BLEDiscoveredDevice) -> Bool {
        if device.isNinebotCandidate { return false }
        let rawName = (device.nameSource == .placeholder) ? "" : device.name
        if BlueStoneBLEConstants.looksLikeBlueStoneDeviceName(rawName) { return true }
        let upperUUIDs = device.advertisedServiceUUIDs.map { $0.uppercased() }
        return upperUUIDs.contains(where: { $0 == BlueStoneBLEConstants.serviceUUID.uppercased() })
    }

    public func recomputeDerivedMetrics(
        into telemetry: inout ExternalControllerTelemetry,
        config: ExternalControllerConfig
    ) {
        if let raw = telemetry.rawRpm {
            let (rpm, kmh) = SPDControllerDriver.computeSpeed(
                rawRpm: raw,
                controllerSpeedKmh: lastControllerSpeedKmh,
                config: config
            )
            telemetry.motorRpm = rpm
            telemetry.speedKmh = kmh
        }
        if let v = telemetry.packVoltageVolts, let a = telemetry.lineCurrentAmps {
            let watts = v * a
            telemetry.powerWatts = watts
            if watts > telemetry.peakPowerWatts { telemetry.peakPowerWatts = watts }
            if watts < telemetry.peakRegenWatts { telemetry.peakRegenWatts = watts }
        }
    }

    public func initialReadOnlyFrames(config: ExternalControllerConfig) -> [ControllerOutboundFrame] {
        [
            ControllerOutboundFrame(data: BlueStoneBLEConstants.cmdHandshake, delayAfterMs: 200),
            ControllerOutboundFrame(data: BlueStoneBLEConstants.cmdReadRealtime, delayAfterMs: 0)
        ]
    }

    public func makeReadOnlyKeepaliveIfNeeded(
        uptime: TimeInterval,
        connectedAtUptime: TimeInterval,
        lastValidFrameUptime: TimeInterval?,
        lastKeepaliveUptime: TimeInterval?
    ) -> Data? {
        nil
    }

    public func nextReadOnlyFrames(
        uptime: TimeInterval,
        connectedAtUptime: TimeInterval,
        lastValidFrameUptime: TimeInterval?,
        lastWriteUptime: TimeInterval?,
        currentTelemetry: ExternalControllerTelemetry,
        config: ExternalControllerConfig
    ) -> ControllerTickPlan {
        if connectedAtUptime > 0 && (uptime - connectedAtUptime) < 0.25 {
            return .none
        }
        if let lastTx = lastWriteUptime, (uptime - lastTx) < (BlueStoneBLEConstants.pollIntervalSec - 0.01) {
            return .none
        }
        return ControllerTickPlan(frames: [ControllerOutboundFrame(data: BlueStoneBLEConstants.cmdReadRealtime, delayAfterMs: 0)])
    }

    public func ingestNotification(
        _ chunk: Data,
        into telemetry: inout ExternalControllerTelemetry,
        config: ExternalControllerConfig,
        now: Date,
        uptime: TimeInterval
    ) -> ControllerDecodeResult {
        let (frames, dropped) = accumulator.feed(chunk)
        guard !frames.isEmpty else {
            return ControllerDecodeResult(validFrames: 0, droppedBytes: dropped)
        }

        let label = "蓝石(5570)"
        var validCount = 0
        var speedUpdated = false
        var telUpdated = false
        var diagMsg: String?

        for frame in frames {
            guard frame.count >= 16 else { continue }
            // Handshake ACK: 55 70 02 00 00 00 <len>=3.. A5 19 00 ...
            if frame[1] == 0x70 {
                if frame.count >= 10 && frame[7] == 0xA5 && frame[8] == 0x19 && frame[9] == 0x00 {
                    validCount += 1
                    handshakeAcknowledged = true
                    if !didLogHandshake {
                        didLogHandshake = true
                        diagMsg = "蓝石控制器握手成功，开始读取实时数据"
                    }
                }
                continue
            }

            // Realtime telemetry: 55 E0 02 00 00 00 30 ... total 56 bytes
            guard frame[1] == 0xE0,
                  frame[2] == 0x02 || frame[2] == 0x03,
                  frame[6] == BlueStoneBLEConstants.realtimePayloadLength,
                  frame.count == BlueStoneBLEConstants.realtimeFrameLength else {
                continue
            }
            // CRC32 little-endian at [7..10] covers payload bytes [11..54].
            let expectedCRC = Self.u32LE(frame, 7)
            let actualCRC = Self.crc32(frame, start: 11, end: 55)
            guard expectedCRC == actualCRC else { continue }

            let rpmRaw = Double(Self.f32FlushSubnormal(frame, 11))
            let voltage = Double(Self.f32FlushSubnormal(frame, 15))
            let current = Double(Self.f32FlushSubnormal(frame, 19))
            let auxCurrent = Double(Self.f32FlushSubnormal(frame, 23))
            let tempC = Double(Self.f32FlushSubnormal(frame, 31))
            let speedRaw = Double(Self.f32FlushSubnormal(frame, 51))

            guard rpmRaw.isFinite, voltage.isFinite, current.isFinite,
                  auxCurrent.isFinite, tempC.isFinite, speedRaw.isFinite,
                  voltage >= 10.0 && voltage <= 320.0,
                  abs(current) <= 1500.0,
                  abs(auxCurrent) <= 3200.0,
                  rpmRaw >= 0.0 && rpmRaw <= 25000.0,
                  speedRaw >= 0.0 && speedRaw <= 350.0,
                  tempC >= -50.0 && tempC <= 220.0 else {
                continue
            }

            validCount += 1
            let rpmInt = Int(rpmRaw.rounded())
            let ctrlSpeedKmh = Int(speedRaw.rounded())
            lastControllerSpeedKmh = ctrlSpeedKmh
            telemetry.detectedProtocolLabel = label

            telemetry.packVoltageVolts = voltage
            telemetry.lineCurrentAmps = current
            telemetry.phaseACurrentAmps = abs(auxCurrent)
            let watts = voltage * current
            telemetry.powerWatts = watts
            if watts > telemetry.peakPowerWatts { telemetry.peakPowerWatts = watts }
            if watts < telemetry.peakRegenWatts { telemetry.peakRegenWatts = watts }

            telemetry.rawRpm = rpmInt
            let (rpm, kmh) = SPDControllerDriver.computeSpeed(
                rawRpm: rpmInt,
                controllerSpeedKmh: ctrlSpeedKmh,
                config: config
            )
            telemetry.motorRpm = rpm
            telemetry.speedKmh = kmh
            telemetry.lastSpeedUpdatedAt = now
            telemetry.lastSpeedUpdatedUptime = uptime

            telemetry.controllerTempC = Int(tempC.rounded())
            telemetry.lastUpdatedAt = now

            speedUpdated = true
            telUpdated = true

            if lastDetectedLabel != label {
                lastDetectedLabel = label
                diagMsg = "蓝石协议已锁定：\(label)"
            }
        }

        return ControllerDecodeResult(
            validFrames: validCount,
            droppedBytes: dropped,
            speedUpdated: speedUpdated,
            telemetryUpdated: telUpdated,
            autoParamsUpdated: false,
            protocolLabel: telUpdated ? label : nil,
            diagnosticMessage: diagMsg
        )
    }

    private static func u32LE(_ b: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(b[offset])
            | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16)
            | (UInt32(b[offset + 3]) << 24)
    }

    /// Standard CRC-32 (IEEE 802.3, reflected poly 0xEDB88320), matching ZEEWHO ControllerChecksum.crc32.
    private static func crc32(_ bytes: [UInt8], start: Int, end: Int) -> UInt32 {
        guard start >= 0, start < end, end <= bytes.count else { return 0 }
        var crc: UInt32 = 0xFFFFFFFF
        for i in start..<end {
            crc ^= UInt32(bytes[i])
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB88320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }

    /// Reads little-endian f32, flushing zero/subnormal exponent values to 0 like ZEEWHO `_readF32FlushSubnormal`.
    private static func f32FlushSubnormal(_ b: [UInt8], _ offset: Int) -> Float {
        let raw = u32LE(b, offset)
        if (raw & 0x7F800000) == 0 { return 0.0 }
        return Float(bitPattern: raw)
    }
}
