import CoreBluetooth
import Foundation

enum MeterSoundBLEError: LocalizedError {
    case addressMissing
    case bluetoothOff
    case unauthorized
    case connectTimeout
    case serviceMissing
    case characteristicMissing
    case disconnected
    case sendTimeout
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .addressMissing: return "未获取到车辆音效蓝牙地址"
        case .bluetoothOff: return "请先打开手机蓝牙"
        case .unauthorized: return "设置自定义音效需获取蓝牙权限"
        case .connectTimeout: return "蓝牙连接失败，请靠近仪表重试"
        case .serviceMissing, .characteristicMissing: return "仪表未提供音效服务 B555"
        case .disconnected: return "蓝牙连接已断开，请靠近仪表重试"
        case .sendTimeout: return "仪表未确认收到音效，请靠近仪表重试"
        case .sendFailed(let message): return message
        }
    }
}

/// 仪表自定义音效 B555 / B356(写) / B357(通知) 专用 BLE 客户端。
/// 协议对齐参考仓库 CouiSoundFrame / CouiSoundSession（2026-12-01 实车抓包）：
/// 帧 = AB CD | 13 | rawLenLo rawLenHi | body | sum8 | CF
/// body = 00 00 | payloadLen 大端 2B | audioNo | MP3
/// 分包 200B、包间隔 90ms、带响应写；ACK = AB CD 93 01 00 00 94 CF，body[0]==0 成功。
final class MeterSoundBLEClient: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let serviceUUID = CBUUID(string: "0000B555-D6D8-C7EC-BDF0-EAB1BFC6BCBC")
    static let writeUUID = CBUUID(string: "0000B356-D6D8-C7EC-BDF0-EAB1BFC6BCBC")
    static let notifyUUID = CBUUID(string: "0000B357-D6D8-C7EC-BDF0-EAB1BFC6BCBC")

    static let chunkSize = 200
    static let writeInterval: TimeInterval = 0.090
    static let maxPayloadBytes = 0xFFFF - 5   // CouiSoundFrame 的 2 字节长度上限 65530

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var targetAddress: String = ""
    private var targetName: String = ""
    private var connecting = false
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var connectTimeoutTask: Task<Void, Never>?
    private var sendContinuation: CheckedContinuation<Int, Error>?
    private var sendTimeoutTask: Task<Void, Never>?
    private var writeTimeoutTask: Task<Void, Never>?
    private var pendingChunks: [Data] = []
    private var nextChunkIndex = 0
    private var waitingWriteCallback = false
    private var allChunksWritten = false
    private var rxBuffer = Data()

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    var isConnected: Bool {
        guard let peripheral else { return false }
        return peripheral.state == .connected
            && writeCharacteristic != nil
            && notifyCharacteristic != nil
    }

    // MARK: - Public

    /// 连接仪表并等到 B555 服务、B356/B357 特征和通知都就绪。
    /// - Parameters:
    ///   - address: vehicleHomePageV2 的 bluetoothAddress（iOS 无法按 MAC 直连，用于广播匹配）
    ///   - name: vehicleHomePageV2 的 multimediaBluetoothName（辅助匹配）
    func connect(address: String, name: String? = nil) async throws {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MeterSoundBLEError.addressMissing }
        disconnect()

        if central.state == .unknown {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        switch central.state {
        case .poweredOn:
            break
        case .unauthorized:
            throw MeterSoundBLEError.unauthorized
        case .poweredOff, .resetting, .unsupported:
            throw MeterSoundBLEError.bluetoothOff
        default:
            break
        }

        targetAddress = trimmed
        targetName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connectContinuation = continuation
            connectTimeoutTask?.cancel()
            connectTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finishConnect(.failure(MeterSoundBLEError.connectTimeout))
            }
            if central.state == .poweredOn {
                beginScan()
            }
        }
    }

    func disconnect() {
        connecting = false
        central?.stopScan()
        if let peripheral {
            peripheral.delegate = nil
            if peripheral.state == .connected || peripheral.state == .connecting {
                central.cancelPeripheralConnection(peripheral)
            }
        }
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        sendTimeoutTask?.cancel()
        sendTimeoutTask = nil
        writeTimeoutTask?.cancel()
        writeTimeoutTask = nil
        if let cont = connectContinuation {
            connectContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        if let cont = sendContinuation {
            sendContinuation = nil
            cont.resume(throwing: CancellationError())
        }
        peripheral = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
        pendingChunks.removeAll()
        nextChunkIndex = 0
        waitingWriteCallback = false
        allChunksWritten = false
        rxBuffer.removeAll()
    }

    /// 发送 0x13 自定义音效帧，等待仪表回 0x93 ACK；返回 body[0] 结果码（0 成功）。
    func sendSound(audioNo: Int, mp3Data: Data) async throws -> Int {
        guard let peripheral, let writeCharacteristic, isConnected else {
            throw MeterSoundBLEError.disconnected
        }
        guard audioNo >= 0, audioNo <= 255 else {
            throw MeterSoundBLEError.sendFailed("音效编号无效")
        }
        guard !mp3Data.isEmpty else {
            throw MeterSoundBLEError.sendFailed("音效文件为空")
        }
        guard mp3Data.count <= Self.maxPayloadBytes else {
            throw MeterSoundBLEError.sendFailed("音效文件超过仪表 64KB 传输上限")
        }

        let payload = Self.makeSoundPayload(audioNo: audioNo, audioData: mp3Data)
        let frame = Self.makeFrame(command: 0x13, payload: payload)
        // iOS 不能主动 requestMtu：按 CoreBluetooth 协商出的实际单次写上限拆包（上限仍是 200B）。
        let maxWrite = peripheral.maximumWriteValueLength(for: .withResponse)
        let chunkSize = max(20, min(Self.chunkSize, maxWrite > 0 ? maxWrite : Self.chunkSize))
        var chunks: [Data] = []
        var offset = 0
        while offset < frame.count {
            let end = min(offset + chunkSize, frame.count)
            chunks.append(frame.subdata(in: offset..<end))
            offset = end
        }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
            rxBuffer.removeAll()
            sendContinuation = continuation
            pendingChunks = chunks
            nextChunkIndex = 0
            waitingWriteCallback = false
            allChunksWritten = false
            armSendTimeout(seconds: 10)
            writeNextChunk()
        }
    }

    // MARK: - Frame encode/decode

    static func makeSoundPayload(audioNo: Int, audioData: Data) -> Data {
        var payload = Data()
        payload.append(0x00)
        payload.append(0x00)
        let length = UInt16(truncatingIfNeeded: audioData.count)
        payload.append(UInt8((length >> 8) & 0xFF))
        payload.append(UInt8(length & 0xFF))
        payload.append(UInt8(truncatingIfNeeded: audioNo))
        payload.append(audioData)
        return payload
    }

    /// CouiSoundFrame.build：rawLen = 5 + payload；sum8 = sum(code...body) & 0xFF；尾字节固定 CF。
    static func makeFrame(command: UInt8, payload: Data) -> Data {
        precondition(payload.count <= 0xFFFF, "payload too large")
        var frame = Data([0xAB, 0xCD, command])
        let length = UInt16(payload.count)
        frame.append(UInt8(length & 0xFF))
        frame.append(UInt8((length >> 8) & 0xFF))
        frame.append(payload)
        var sum: UInt32 = UInt32(command)
        sum += UInt32(length & 0xFF)
        sum += UInt32((length >> 8) & 0xFF)
        for byte in payload { sum += UInt32(byte) }
        frame.append(UInt8(sum & 0xFF))
        frame.append(0xCF)
        return frame
    }

    private func writeNextChunk() {
        guard sendContinuation != nil else { return }
        guard nextChunkIndex < pendingChunks.count else {
            allChunksWritten = true
            armSendTimeout(seconds: 20)
            return
        }
        guard let peripheral, let writeCharacteristic, peripheral.state == .connected else {
            finishSend(.failure(MeterSoundBLEError.disconnected))
            return
        }
        if waitingWriteCallback { return }
        waitingWriteCallback = true
        armWriteTimeout()
        peripheral.writeValue(pendingChunks[nextChunkIndex], for: writeCharacteristic, type: .withResponse)
    }

    private func armSendTimeout(seconds: TimeInterval) {
        sendTimeoutTask?.cancel()
        sendTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishSend(.failure(MeterSoundBLEError.sendTimeout))
        }
    }

    private func armWriteTimeout() {
        writeTimeoutTask?.cancel()
        writeTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finishSend(.failure(MeterSoundBLEError.sendTimeout))
        }
    }

    private func finishConnect(_ result: Result<Void, Error>) {
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        guard let cont = connectContinuation else { return }
        connectContinuation = nil
        switch result {
        case .success: cont.resume()
        case .failure(let error): cont.resume(throwing: error)
        }
    }

    private func finishSend(_ result: Result<Int, Error>) {
        sendTimeoutTask?.cancel()
        sendTimeoutTask = nil
        writeTimeoutTask?.cancel()
        writeTimeoutTask = nil
        pendingChunks.removeAll()
        waitingWriteCallback = false
        guard let cont = sendContinuation else { return }
        sendContinuation = nil
        switch result {
        case .success(let value): cont.resume(returning: value)
        case .failure(let error): cont.resume(throwing: error)
        }
    }

    // MARK: - Scan / connect

    private func beginScan() {
        guard !connecting else { return }
        connecting = true
        central.stopScan()
        // 扫描全量广播：iOS 看不到设备 MAC，只能用广播 manufacturerData / 名称 / 广播服务 UUID 匹配。
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
    }

    private func normalizedAddress(_ raw: String) -> String {
        raw.uppercased().filter { $0.isHexDigit }
    }

    private func reversedByteAddress(_ hex: String) -> String? {
        guard hex.count == 12 else { return nil }
        var pairs: [String] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            pairs.append(String(hex[index..<next]))
            index = next
        }
        return pairs.reversed().joined()
    }

    private func advertisedLocalName(_ advertisementData: [String: Any]) -> String {
        (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?.keys.first?.uuidString
            ?? ""
    }

    private func isTarget(_ peripheral: CBPeripheral, advertisementData: [String: Any]) -> Bool {
        let target = normalizedAddress(targetAddress)
        let uuid = peripheral.identifier.uuidString.uppercased()
        if targetAddress.uppercased() == uuid { return true }

        let names = [
            peripheral.name ?? "",
            advertisedLocalName(advertisementData)
        ].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        // 名称精确匹配（multimediaBluetoothName）优先级最高
        if !targetName.isEmpty, names.contains(where: { $0.caseInsensitiveCompare(targetName) == .orderedSame }) {
            return true
        }
        if let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            let hex = data.map { String(format: "%02X", $0) }.joined()
            if !target.isEmpty, hex.contains(target) { return true }
            if !target.isEmpty, let reversed = reversedByteAddress(target), hex.contains(reversed) { return true }
        }
        if !target.isEmpty {
            if names.contains(where: { $0.uppercased().contains(target) }) { return true }
            // 部分仪表广播名会带 MAC 后 6 位
            if target.count >= 6 {
                let tail = String(target.suffix(6))
                if names.contains(where: { $0.uppercased().contains(tail) }) { return true }
            }
        }
        if let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID],
           services.contains(Self.serviceUUID) {
            return true
        }
        return false
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if connectContinuation != nil && !connecting { beginScan() }
        case .unauthorized:
            finishConnect(.failure(MeterSoundBLEError.unauthorized))
        case .poweredOff, .resetting, .unsupported:
            finishConnect(.failure(MeterSoundBLEError.bluetoothOff))
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard connectContinuation != nil, !isConnected else { return }
        guard isTarget(peripheral, advertisementData: advertisementData) else { return }
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }
        connecting = false
        finishConnect(.failure(MeterSoundBLEError.connectTimeout))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }
        connecting = false
        writeCharacteristic = nil
        notifyCharacteristic = nil
        if connectContinuation != nil {
            finishConnect(.failure(MeterSoundBLEError.disconnected))
        }
        if sendContinuation != nil {
            finishSend(.failure(MeterSoundBLEError.disconnected))
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == self.peripheral else { return }
        if let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) {
            peripheral.discoverCharacteristics([Self.writeUUID, Self.notifyUUID], for: service)
        } else {
            finishConnect(.failure(MeterSoundBLEError.serviceMissing))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == self.peripheral, service.uuid == Self.serviceUUID else { return }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == Self.writeUUID { writeCharacteristic = characteristic }
            if characteristic.uuid == Self.notifyUUID { notifyCharacteristic = characteristic }
        }
        guard writeCharacteristic != nil, let notify = notifyCharacteristic else {
            finishConnect(.failure(MeterSoundBLEError.characteristicMissing))
            return
        }
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == self.peripheral, characteristic.uuid == Self.notifyUUID else { return }
        if characteristic.isNotifying {
            connecting = false
            finishConnect(.success(()))
        } else {
            finishConnect(.failure(MeterSoundBLEError.characteristicMissing))
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == self.peripheral, characteristic.uuid == Self.writeUUID,
              sendContinuation != nil, waitingWriteCallback else { return }
        writeTimeoutTask?.cancel()
        writeTimeoutTask = nil
        waitingWriteCallback = false
        if let error {
            finishSend(.failure(MeterSoundBLEError.sendFailed("音效写入失败：\(error.localizedDescription)")))
            return
        }
        nextChunkIndex += 1
        if nextChunkIndex >= pendingChunks.count {
            allChunksWritten = true
            armSendTimeout(seconds: 20)
            return
        }
        // CouiSoundSession：每个 withResponse 写回调后再 postDelayed(90ms) 发下一包
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.writeInterval) { [weak self] in
            self?.writeNextChunk()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == self.peripheral, characteristic.uuid == Self.notifyUUID,
              let data = characteristic.value, !data.isEmpty else { return }
        rxBuffer.append(data)
        parseFrames()
    }

    private func parseFrames() {
        while rxBuffer.count >= 7 {
            guard let start = rxBuffer.firstIndex(of: 0xAB) else {
                rxBuffer.removeAll()
                return
            }
            if start > 0 { rxBuffer.removeFirst(start) }
            let current = [UInt8](rxBuffer)
            guard current.count >= 7 else { return }
            guard current[0] == 0xAB, current[1] == 0xCD else {
                rxBuffer.removeFirst()
                continue
            }
            let command = current[2]
            let length = Int(current[3]) | (Int(current[4]) << 8)
            let total = 3 + 2 + length + 2 // header 5 + body + sum8 + CF
            guard current.count >= total else { return }
            let payload = Data(current[5..<(5 + length)])
            let checksum = current[5 + length]
            let terminator = current[6 + length]
            var sum = 0
            for i in 2..<(5 + length) { sum += Int(current[i]) }
            let expected = UInt8(sum & 0xFF)
            rxBuffer.removeFirst(total)
            guard terminator == 0xCF, checksum == expected else { continue }
            if command == 0x93 {
                let result = Self.parseResult(payload)
                if result == 0 {
                    finishSend(.success(0))
                } else if allChunksWritten || result > 0 {
                    finishSend(.failure(MeterSoundBLEError.sendFailed("仪表拒绝接收音效（结果码 \(result)）")))
                }
                return
            }
        }
    }

    private static func parseResult(_ payload: Data) -> Int {
        guard let first = payload.first else { return -1 }
        // 抓包确认 ACK body 首字节就是结果码（0=成功）；兼容旧版 JSON body
        if first == UInt8(ascii: "{") {
            if let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
                if let value = object["result"] as? NSNumber { return value.intValue }
                if let value = object["result"] as? String { return Int(value) ?? -1 }
            }
            return -1
        }
        return Int(first)
    }
}