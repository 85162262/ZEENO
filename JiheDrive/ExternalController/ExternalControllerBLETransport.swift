import CoreBluetooth
import Foundation

/// 独立的外接控制器 CoreBluetooth 传输通道，运行在专用串行队列 `local.zynpg.jh.ext-controller-ble`。
/// 与 OBD 模块（`ZeehoOBDBleManager`）和保护板（`ANTBMSClient`）完全隔离，互不抢占链路。
final class ExternalControllerBLETransport: NSObject, ControllerBLETransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    private struct WriteCommand {
        let chunks: [Data]
        var nextChunkIndex: Int
        let writeType: CBCharacteristicWriteType
        let session: UInt64
    }

    private let queue = DispatchQueue(label: "local.zynpg.jh.ext-controller-ble", qos: .userInitiated)
    private var central: CBCentralManager?
    private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
    private var knownNUSPeripheralIDs = Set<UUID>()

    private var userScanning = false
    private var activePeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var auxWriteCharacteristic: CBCharacteristic?
    private var auxService: CBService?

    private var candidateServices: [CBService] = []
    private var pendingServiceUUIDs = Set<CBUUID>()
    private var discoveredServiceChars: [CBUUID: [CBCharacteristic]] = [:]

    private var profile: ControllerBLEProfile?
    private var pendingDeviceID: String?
    private var pendingNameHint: String?
    private var clientAttemptToken: UInt64 = 0
    private var sessionToken: UInt64 = 0
    private var didConnectInSession = false
    private var notifiedReady = false
    private var fallbackScanWhileConnecting = false

    private var awaitingBondWriteAck = false
    private var pendingNoRespBondPayload: Data?
    private var preSubscribeWork: DispatchWorkItem?
    private var savedUUIDFallbackWork: DispatchWorkItem?
    private var setupTimeoutWork: DispatchWorkItem?

    private var writeQueue: [WriteCommand] = []
    private var activeWriteCommand: WriteCommand?
    private var writeInFlight = false
    private var inFlightWriteType: CBCharacteristicWriteType?
    private var inFlightChunkIndex = 0

    var onDiscoveredDevice: ((BLEDiscoveredDevice) -> Void)?
    var onConnected: ((UInt64, String, String) -> Void)?
    var onDisconnected: ((UInt64, String?) -> Void)?
    var onNotification: ((UInt64, Data) -> Void)?
    var onLog: ((String) -> Void)?
    var onAdapterStateChanged: ((BLEAdapterState) -> Void)?

    private let lock = NSLock()
    private var _adapterState: BLEAdapterState = .unknown

    var adapterState: BLEAdapterState {
        lock.withLock { _adapterState }
    }

    private func ensureCentralOnQueue() -> CBCentralManager {
        if let central { return central }
        let mgr = CBCentralManager(delegate: self, queue: queue)
        central = mgr
        return mgr
    }

    func startScan() {
        queue.async { [weak self] in
            guard let self else { return }
            self.userScanning = true
            let mgr = self.ensureCentralOnQueue()
            if mgr.state == .poweredOn {
                self.emitConnectedPeripheralsOnQueue(mgr)
                self.syncScanOnQueue(mgr)
            }
        }
    }

    func stopScan() {
        queue.async { [weak self] in
            guard let self else { return }
            self.userScanning = false
            if let mgr = self.central {
                self.syncScanOnQueue(mgr)
            }
        }
    }

    func connect(deviceID: String?, nameHint: String, profile: ControllerBLEProfile, attemptToken: UInt64) {
        queue.async { [weak self] in
            guard let self else { return }
            let cleanedID = deviceID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedName = nameHint.trimmingCharacters(in: .whitespacesAndNewlines)
            let probe = BLEDiscoveredDevice(id: cleanedID ?? "", name: cleanedName, rssi: 0, advertisesNUS: false)
            if probe.looksLikeNinebotSN {
                self.clientAttemptToken = attemptToken
                self.onLog?("已拦截外接控制器连接请求：目标属于九号主车辆通道")
                self.onDisconnected?(attemptToken, "不可将九号车辆作为外接控制器连接")
                return
            }

            self.cleanupPeripheralOnQueue(cancelConnection: true)
            self.clientAttemptToken = attemptToken
            self.pendingDeviceID = (cleanedID?.isEmpty == false) ? cleanedID : nil
            self.pendingNameHint = cleanedName
            self.profile = profile

            let mgr = self.ensureCentralOnQueue()
            if mgr.state == .poweredOn {
                self.attemptPendingConnectOnQueue(mgr)
            } else {
                self.onLog?("蓝牙尚未就绪，等待开启后连接控制器…")
            }
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingDeviceID = nil
            self.pendingNameHint = nil
            self.profile = nil
            self.fallbackScanWhileConnecting = false
            self.cleanupPeripheralOnQueue(cancelConnection: true)
            if let mgr = self.central {
                self.syncScanOnQueue(mgr)
            }
        }
    }

    func writeWithoutResponse(_ data: Data) {
        write(data, preferWithResponse: false)
    }

    func write(_ data: Data, preferWithResponse: Bool) {
        queue.async { [weak self] in
            guard let self,
                  !data.isEmpty,
                  let peripheral = self.activePeripheral,
                  let writeChar = self.writeCharacteristic,
                  peripheral.state == .connected,
                  self.notifiedReady else { return }

            let supportsResp = writeChar.properties.contains(.write)
            let supportsNoResp = writeChar.properties.contains(.writeWithoutResponse)
            let writeType: CBCharacteristicWriteType
            if preferWithResponse && supportsResp {
                writeType = .withResponse
            } else if !preferWithResponse && supportsNoResp {
                writeType = .withoutResponse
            } else if supportsNoResp {
                writeType = .withoutResponse
            } else {
                writeType = .withResponse
            }

            let maxLen = min(244, max(20, peripheral.maximumWriteValueLength(for: writeType)))
            var chunks: [Data] = []
            var offset = 0
            while offset < data.count {
                let end = min(offset + maxLen, data.count)
                chunks.append(data.subdata(in: offset..<end))
                offset = end
            }
            self.writeQueue.append(WriteCommand(chunks: chunks, nextChunkIndex: 0, writeType: writeType, session: self.sessionToken))
            self.drainWriteQueueOnQueue()
        }
    }

    // MARK: - Internal Helpers

    private func syncScanOnQueue(_ mgr: CBCentralManager) {
        guard mgr.state == .poweredOn else { return }
        let needsScan = userScanning || fallbackScanWhileConnecting || (activePeripheral == nil && (pendingDeviceID != nil || (pendingNameHint?.isEmpty == false)))
        if needsScan {
            if !mgr.isScanning {
                mgr.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
            }
        } else if mgr.isScanning {
            mgr.stopScan()
        }
    }

    private func emitConnectedPeripheralsOnQueue(_ mgr: CBCentralManager) {
        guard mgr.state == .poweredOn else { return }
        let nusUUID = CBUUID(string: NinebotNUSConstants.serviceUUID)
        for p in mgr.retrieveConnectedPeripherals(withServices: [nusUUID]) {
            knownNUSPeripheralIDs.insert(p.identifier)
        }
        var order: [UUID] = []
        var byID: [UUID: CBPeripheral] = [:]
        var svcsByID: [UUID: [String]] = [:]
        for uuidStr in ExternalControllerRegistry.allCandidateServiceUUIDs {
            let cbuuid = CBUUID(string: uuidStr)
            for p in mgr.retrieveConnectedPeripherals(withServices: [cbuuid]) {
                guard !knownNUSPeripheralIDs.contains(p.identifier) else { continue }
                if byID[p.identifier] == nil {
                    byID[p.identifier] = p
                    order.append(p.identifier)
                }
                var list = svcsByID[p.identifier] ?? []
                if !list.contains(where: { $0.caseInsensitiveCompare(cbuuid.uuidString) == .orderedSame }) {
                    list.append(cbuuid.uuidString)
                    svcsByID[p.identifier] = list
                }
            }
        }
        for id in order {
            guard let p = byID[id] else { continue }
            discoveredPeripherals[id] = p
            let rawName = (p.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dev = BLEDiscoveredDevice(
                id: id.uuidString,
                name: rawName.isEmpty ? "外接控制器 (系统已连)" : rawName,
                rssi: 0,
                advertisesNUS: false,
                advertisedServiceUUIDs: svcsByID[id] ?? [],
                nameSource: rawName.isEmpty ? .placeholder : .cached
            )
            if !dev.isNinebotCandidate {
                onDiscoveredDevice?(dev)
            }
        }
    }

    private func attemptPendingConnectOnQueue(_ mgr: CBCentralManager) {
        guard mgr.state == .poweredOn, let profile else { return }

        if let idStr = pendingDeviceID,
           let uuid = UUID(uuidString: idStr),
           !knownNUSPeripheralIDs.contains(uuid),
           let known = mgr.retrievePeripherals(withIdentifiers: [uuid]).first {
            onLog?("正在尝试直连已记住的控制器 UUID…")
            beginConnectOnQueue(mgr, peripheral: known, isSavedUUIDAttempt: true)
            return
        }

        if let nameHint = pendingNameHint, !nameHint.isEmpty {
            if let match = discoveredPeripherals.values.first(where: { cand in
                let candName = (cand.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let probe = BLEDiscoveredDevice(id: cand.identifier.uuidString, name: candName, rssi: 0, advertisesNUS: false)
                return !knownNUSPeripheralIDs.contains(cand.identifier)
                    && !probe.looksLikeNinebotSN
                    && matchesNameHint(candName, target: nameHint)
            }) {
                beginConnectOnQueue(mgr, peripheral: match, isSavedUUIDAttempt: false)
                return
            }
            onLog?("正在按名称「\(nameHint)」扫描附近控制器（\(profile.usesRandomAddressPerBoot ? "支持随机地址自动识别" : "标准扫描")）…")
            syncScanOnQueue(mgr)
        } else if pendingDeviceID != nil {
            onLog?("正在扫描已绑定的控制器…")
            syncScanOnQueue(mgr)
        }
    }

    private func beginConnectOnQueue(_ mgr: CBCentralManager, peripheral: CBPeripheral, isSavedUUIDAttempt: Bool) {
        cleanupPeripheralOnQueue(cancelConnection: false)
        sessionToken &+= 1
        didConnectInSession = false
        fallbackScanWhileConnecting = false
        activePeripheral = peripheral
        peripheral.delegate = self
        syncScanOnQueue(mgr)
        mgr.connect(peripheral, options: nil)

        if isSavedUUIDAttempt {
            let delay: TimeInterval = (profile?.usesRandomAddressPerBoot == true) ? 2.0 : 4.0
            let expectedSession = sessionToken
            let work = DispatchWorkItem { [weak self] in
                guard let self,
                      self.sessionToken == expectedSession,
                      let active = self.activePeripheral,
                      active === peripheral,
                      active.state != .connected else { return }
                self.fallbackScanWhileConnecting = true
                self.onLog?("已记住的控制器地址暂未响应，自动切换按名称扫描广播…")
                if let mgr = self.central {
                    self.syncScanOnQueue(mgr)
                }
            }
            savedUUIDFallbackWork = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func cleanupPeripheralOnQueue(cancelConnection: Bool) {
        savedUUIDFallbackWork?.cancel()
        savedUUIDFallbackWork = nil
        preSubscribeWork?.cancel()
        preSubscribeWork = nil
        setupTimeoutWork?.cancel()
        setupTimeoutWork = nil
        writeQueue.removeAll(keepingCapacity: true)
        activeWriteCommand = nil
        writeInFlight = false
        inFlightWriteType = nil
        inFlightChunkIndex = 0
        sessionToken &+= 1
        didConnectInSession = false
        fallbackScanWhileConnecting = false
        awaitingBondWriteAck = false
        pendingNoRespBondPayload = nil
        notifiedReady = false

        if let p = activePeripheral {
            if cancelConnection && p.state != .disconnected {
                central?.cancelPeripheralConnection(p)
            }
            p.delegate = nil
        }
        activePeripheral = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
        auxWriteCharacteristic = nil
        auxService = nil
        candidateServices.removeAll(keepingCapacity: true)
        pendingServiceUUIDs.removeAll(keepingCapacity: true)
        discoveredServiceChars.removeAll(keepingCapacity: true)
    }

    private func matchesNameHint(_ candidateName: String?, target: String) -> Bool {
        let norm = (candidateName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let want = target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !norm.isEmpty, !want.isEmpty else { return false }
        return norm == want || norm.contains(want) || want.contains(norm)
    }

    private func uuidMatches(_ cbUUID: CBUUID, expectedUUID: String) -> Bool {
        BLEDiscoveredDevice.uuidMatches(cbUUID.uuidString, expected: expectedUUID)
    }

    private func drainWriteQueueOnQueue() {
        guard let peripheral = activePeripheral,
              let writeChar = writeCharacteristic,
              peripheral.state == .connected,
              notifiedReady,
              !writeInFlight else { return }

        while true {
            if activeWriteCommand == nil {
                guard !writeQueue.isEmpty else { return }
                let next = writeQueue.removeFirst()
                if next.session != sessionToken { continue }
                activeWriteCommand = next
            }
            guard var cmd = activeWriteCommand else { return }
            if cmd.session != sessionToken {
                activeWriteCommand = nil
                continue
            }
            if cmd.nextChunkIndex >= cmd.chunks.count {
                activeWriteCommand = nil
                continue
            }
            if cmd.writeType == .withoutResponse && !peripheral.canSendWriteWithoutResponse {
                return
            }
            let chunk = cmd.chunks[cmd.nextChunkIndex]
            let chunkIndex = cmd.nextChunkIndex
            cmd.nextChunkIndex += 1
            activeWriteCommand = (cmd.nextChunkIndex >= cmd.chunks.count) ? nil : cmd
            if cmd.writeType == .withResponse {
                writeInFlight = true
                inFlightWriteType = .withResponse
                inFlightChunkIndex = chunkIndex
                peripheral.writeValue(chunk, for: writeChar, type: .withResponse)
                return
            } else {
                peripheral.writeValue(chunk, for: writeChar, type: .withoutResponse)
            }
        }
    }

    private func scheduleNotifyEnableAfterBond(_ peripheral: CBPeripheral) {
        guard let profile, let notifyChar = notifyCharacteristic, activePeripheral === peripheral else { return }
        let delayMs = profile.preSubscribeDelayMs
        let expectedSession = sessionToken
        onLog?("控制器绑定密码写入完成，等待 \(delayMs)ms 后开启数据通知…")
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.sessionToken == expectedSession,
                  self.activePeripheral === peripheral,
                  peripheral.state == .connected,
                  !self.notifiedReady else { return }
            peripheral.setNotifyValue(true, for: notifyChar)
        }
        preSubscribeWork?.cancel()
        preSubscribeWork = work
        queue.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: work)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let mapped: BLEAdapterState
        switch central.state {
        case .poweredOn: mapped = .poweredOn
        case .poweredOff: mapped = .poweredOff
        case .unauthorized: mapped = .unauthorized
        case .unsupported: mapped = .unsupported
        default: mapped = .unknown
        }
        lock.withLock { _adapterState = mapped }
        onAdapterStateChanged?(mapped)

        if mapped == .poweredOn {
            if userScanning {
                emitConnectedPeripheralsOnQueue(central)
            }
            if activePeripheral == nil && (pendingDeviceID != nil || (pendingNameHint?.isEmpty == false)) {
                attemptPendingConnectOnQueue(central)
            } else {
                syncScanOnQueue(central)
            }
        } else {
            let token = clientAttemptToken
            cleanupPeripheralOnQueue(cancelConnection: false)
            onDisconnected?(token, "蓝牙不可用")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let gapName = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = !advName.isEmpty ? advName : gapName
        guard !effectiveName.isEmpty else { return }

        let serviceUUIDs = ((advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []) +
                            (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? [])).map { $0.uuidString.uppercased() }
        let nusNorm = NinebotNUSConstants.serviceUUID.uppercased()
        let advertisesNUS = serviceUUIDs.contains { $0 == nusNorm || $0 == "6E400001" }
        if advertisesNUS {
            knownNUSPeripheralIDs.insert(peripheral.identifier)
        }

        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        var mfgIDs: [UInt16] = []
        var mfgHex: String?
        if let mfgData, !mfgData.isEmpty {
            if mfgData.count >= 2 {
                let b = [UInt8](mfgData)
                mfgIDs.append(UInt16(b[0]) | (UInt16(b[1]) << 8))
            }
            mfgHex = mfgData.map { String(format: "%02X", $0) }.joined()
        }

        let isConnectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
        let device = BLEDiscoveredDevice(
            id: peripheral.identifier.uuidString,
            name: effectiveName,
            rssi: RSSI.intValue,
            advertisesNUS: advertisesNUS,
            advertisedServiceUUIDs: serviceUUIDs,
            manufacturerIDs: mfgIDs,
            manufacturerDataHex: mfgHex,
            isConnectable: isConnectable,
            nameSource: !advName.isEmpty ? .advertised : .cached
        )

        discoveredPeripherals[peripheral.identifier] = peripheral
        if !device.isNinebotCandidate {
            onDiscoveredDevice?(device)
        }

        let canSwitchFromStale = fallbackScanWhileConnecting && activePeripheral?.state != .connected && activePeripheral?.identifier != peripheral.identifier
        if (activePeripheral == nil || canSwitchFromStale),
           !device.isNinebotCandidate,
           !knownNUSPeripheralIDs.contains(peripheral.identifier),
           let targetName = pendingNameHint,
           !targetName.isEmpty,
           (matchesNameHint(advName, target: targetName) || matchesNameHint(gapName, target: targetName)) {
            onLog?("扫描命中目标控制器 \(effectiveName)（RSSI=\(RSSI.intValue) dBm），正在建链…")
            beginConnectOnQueue(central, peripheral: peripheral, isSavedUUIDAttempt: false)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === activePeripheral else { return }
        savedUUIDFallbackWork?.cancel()
        savedUUIDFallbackWork = nil
        fallbackScanWhileConnecting = false
        didConnectInSession = true
        syncScanOnQueue(central)
        onLog?("控制器 BLE 物理建链成功，正在发现数据服务…")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === activePeripheral else { return }
        let token = clientAttemptToken
        cleanupPeripheralOnQueue(cancelConnection: false)
        onDisconnected?(token, "建链失败：\(error?.localizedDescription ?? "未知错误")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === activePeripheral else { return }
        let token = clientAttemptToken
        cleanupPeripheralOnQueue(cancelConnection: false)
        onDisconnected?(token, error?.localizedDescription ?? "控制器蓝牙已断开")
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === activePeripheral else { return }
        if let error {
            onLog?("发现控制器服务失败：\(error.localizedDescription)")
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        guard let profile, let services = peripheral.services, !services.isEmpty else {
            onLog?("未发现任何蓝牙服务，断开重试")
            central?.cancelPeripheralConnection(peripheral)
            return
        }

        let nusUUID = CBUUID(string: NinebotNUSConstants.serviceUUID)
        let devName = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let probe = BLEDiscoveredDevice(id: peripheral.identifier.uuidString, name: devName, rssi: 0, advertisesNUS: false)
        if probe.looksLikeNinebotSN || services.contains(where: { $0.uuid == nusUUID }) {
            knownNUSPeripheralIDs.insert(peripheral.identifier)
            onLog?("检测到九号车辆主蓝牙/NUS 服务，控制器通道已拒绝并断开")
            central?.cancelPeripheralConnection(peripheral)
            return
        }

        var matched: [CBService] = []
        for cand in profile.allCandidateServiceUUIDs {
            if uuidMatches(nusUUID, expectedUUID: cand) { continue }
            if let hit = services.first(where: { uuidMatches($0.uuid, expectedUUID: cand) }),
               !matched.contains(where: { $0.uuid == hit.uuid }) {
                matched.append(hit)
            }
        }
        guard !matched.isEmpty else {
            let foundList = services.map { $0.uuid.uuidString }.joined(separator: ", ")
            onLog?("未命中预期控制器服务（设备服务：\(foundList)），断开重试")
            central?.cancelPeripheralConnection(peripheral)
            return
        }

        var foundAux: CBService?
        if let payload = profile.preSubscribeAuxiliaryPayload, !payload.isEmpty, !profile.auxiliaryWriteServiceUUIDs.isEmpty {
            for auxCand in profile.auxiliaryWriteServiceUUIDs {
                if let hit = services.first(where: { uuidMatches($0.uuid, expectedUUID: auxCand) }) {
                    foundAux = hit
                    break
                }
            }
        }

        candidateServices = matched
        auxService = foundAux
        auxWriteCharacteristic = nil
        discoveredServiceChars.removeAll(keepingCapacity: true)
        pendingServiceUUIDs.removeAll(keepingCapacity: true)

        var toDiscover = matched
        if let foundAux, !toDiscover.contains(where: { $0.uuid == foundAux.uuid }) {
            toDiscover.append(foundAux)
        }
        for svc in toDiscover {
            pendingServiceUUIDs.insert(svc.uuid)
        }

        let expectedSession = sessionToken
        setupTimeoutWork?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self,
                  self.sessionToken == expectedSession,
                  self.activePeripheral === peripheral,
                  !self.notifiedReady else { return }
            self.onLog?("控制器通道初始化超时，主动断开重试…")
            self.central?.cancelPeripheralConnection(peripheral)
        }
        setupTimeoutWork = timeout
        queue.asyncAfter(deadline: .now() + 25.0, execute: timeout)

        for svc in toDiscover {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === activePeripheral, let profile else { return }
        guard pendingServiceUUIDs.remove(service.uuid) != nil else { return }
        if error == nil {
            discoveredServiceChars[service.uuid] = service.characteristics ?? []
        }
        guard pendingServiceUUIDs.isEmpty else { return }

        var selectedNotify: CBCharacteristic?
        var selectedWrite: CBCharacteristic?
        var selectedSvcUUID: CBUUID?

        for svc in candidateServices {
            guard let chars = discoveredServiceChars[svc.uuid], !chars.isEmpty else { continue }
            var chosenNotify: CBCharacteristic?
            for cand in profile.preferredNotifyUUIDs {
                if let hit = chars.first(where: {
                    uuidMatches($0.uuid, expectedUUID: cand)
                        && ($0.properties.contains(.notify) || $0.properties.contains(.indicate))
                }) {
                    chosenNotify = hit
                    break
                }
            }
            if chosenNotify == nil && profile.allowAnyNotifyCharacteristicFallback {
                chosenNotify = chars.first(where: { $0.properties.contains(.notify) || $0.properties.contains(.indicate) })
            }
            guard let notifyChar = chosenNotify else { continue }

            var chosenWrite: CBCharacteristic?
            for cand in profile.preferredWriteUUIDs {
                if let hit = chars.first(where: {
                    uuidMatches($0.uuid, expectedUUID: cand)
                        && ($0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write))
                }) {
                    chosenWrite = hit
                    break
                }
            }
            if chosenWrite == nil,
               notifyChar.properties.contains(.writeWithoutResponse) || notifyChar.properties.contains(.write) {
                chosenWrite = notifyChar
            }
            if chosenWrite == nil {
                chosenWrite = chars.first(where: { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) })
            }

            if selectedNotify == nil {
                selectedNotify = notifyChar
                selectedWrite = chosenWrite
                selectedSvcUUID = svc.uuid
            }
            if chosenWrite != nil {
                selectedNotify = notifyChar
                selectedWrite = chosenWrite
                selectedSvcUUID = svc.uuid
                break
            }
        }

        guard let notifyChar = selectedNotify else {
            onLog?("候选控制器服务下均未找到可用通知特征值，断开重试")
            central?.cancelPeripheralConnection(peripheral)
            return
        }

        notifyCharacteristic = notifyChar
        writeCharacteristic = selectedWrite
        onLog?("已锁定控制器通道（服务 \(selectedSvcUUID?.uuidString ?? "-") · notify=\(notifyChar.uuid.uuidString) · write=\(selectedWrite?.uuid.uuidString ?? "只读")）")

        if let auxSvc = auxService,
           let auxChars = discoveredServiceChars[auxSvc.uuid],
           let auxPayload = profile.preSubscribeAuxiliaryPayload,
           !auxPayload.isEmpty,
           let auxChar = auxChars.first(where: { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }) {
            let matchesPinnedID: Bool = {
                guard let pinned = pendingDeviceID, !pinned.isEmpty else { return true }
                return pinned.caseInsensitiveCompare(peripheral.identifier.uuidString) == .orderedSame
            }()
            guard matchesPinnedID else {
                onLog?("连接设备与已保存控制器 ID 不一致，为保护配对密码已拒绝自动发送，请重新选择设备")
                central?.cancelPeripheralConnection(peripheral)
                return
            }
            auxWriteCharacteristic = auxChar
            if auxChar.properties.contains(.write) {
                awaitingBondWriteAck = true
                peripheral.writeValue(auxPayload, for: auxChar, type: .withResponse)
            } else if peripheral.canSendWriteWithoutResponse {
                peripheral.writeValue(auxPayload, for: auxChar, type: .withoutResponse)
                scheduleNotifyEnableAfterBond(peripheral)
            } else {
                pendingNoRespBondPayload = auxPayload
            }
        } else {
            peripheral.setNotifyValue(true, for: notifyChar)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === activePeripheral,
              characteristic.uuid == notifyCharacteristic?.uuid,
              characteristic.service?.uuid == notifyCharacteristic?.service?.uuid else { return }
        if let error {
            onLog?("开启控制器通知失败：\(error.localizedDescription)")
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        if characteristic.isNotifying && !notifiedReady {
            notifiedReady = true
            setupTimeoutWork?.cancel()
            setupTimeoutWork = nil
            let name = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            onConnected?(clientAttemptToken, name, peripheral.identifier.uuidString)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil,
              peripheral === activePeripheral,
              characteristic.uuid == notifyCharacteristic?.uuid,
              characteristic.service?.uuid == notifyCharacteristic?.service?.uuid,
              let data = characteristic.value,
              !data.isEmpty else { return }
        onNotification?(clientAttemptToken, data)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === activePeripheral else { return }
        if awaitingBondWriteAck && characteristic.uuid == auxWriteCharacteristic?.uuid {
            awaitingBondWriteAck = false
            if let error {
                onLog?("控制器配对密码写入失败：\(error.localizedDescription)")
                central?.cancelPeripheralConnection(peripheral)
                return
            }
            scheduleNotifyEnableAfterBond(peripheral)
            return
        }
        if writeInFlight,
           inFlightWriteType == .withResponse,
           characteristic.uuid == writeCharacteristic?.uuid,
           characteristic.service?.uuid == writeCharacteristic?.service?.uuid {
            let failedChunk = inFlightChunkIndex
            writeInFlight = false
            inFlightWriteType = nil
            inFlightChunkIndex = 0
            if let error {
                activeWriteCommand = nil
                if failedChunk > 0 {
                    onLog?("控制器分片写入中断，主动断开重连：\(error.localizedDescription)")
                    central?.cancelPeripheralConnection(peripheral)
                    return
                }
            }
            drainWriteQueueOnQueue()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === activePeripheral else { return }
        if let pendingBond = pendingNoRespBondPayload,
           let auxChar = auxWriteCharacteristic,
           peripheral.state == .connected {
            pendingNoRespBondPayload = nil
            peripheral.writeValue(pendingBond, for: auxChar, type: .withoutResponse)
            scheduleNotifyEnableAfterBond(peripheral)
            return
        }
        drainWriteQueueOnQueue()
    }
}
