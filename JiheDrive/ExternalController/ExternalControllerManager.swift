import Foundation
import Combine

/// 外接控制器蓝牙遥测管理器（全局单例），封装 `ExternalControllerBLETransport` 与 `ExternalControllerBLEClient`。
/// 供 `VehicleDataView`「控制器」页、`VehicleDataSourceSheet` 及冷启动自动重连使用。
final class ExternalControllerManager: ObservableObject {
    static let shared = ExternalControllerManager()

    private static let configDefaultsKey = "externalControllerConfigV1"

    @Published private(set) var config: ExternalControllerConfig
    @Published private(set) var state: ExternalControllerConnectionState = .disconnected
    @Published private(set) var telemetry = ExternalControllerTelemetry()
    @Published private(set) var discoveredDevices: [BLEDiscoveredDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var adapterState: BLEAdapterState = .unknown
    @Published private(set) var logs: [String] = []
    @Published private(set) var validFrames: UInt64 = 0

    private let transport: ExternalControllerBLETransport
    private let client: ExternalControllerBLEClient
    private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loaded: ExternalControllerConfig
        if let data = defaults.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(ExternalControllerConfig.self, from: data) {
            loaded = decoded.normalized()
        } else {
            loaded = .default
        }
        self.config = loaded
        self.transport = ExternalControllerBLETransport()
        self.client = ExternalControllerBLEClient(transport: transport)

        wireCallbacks()
        client.updateConfig(loaded)
    }

    private func wireCallbacks() {
        transport.onAdapterStateChanged = { [weak self] st in
            DispatchQueue.main.async {
                self?.adapterState = st
            }
        }

        transport.onDiscoveredDevice = { [weak self] dev in
            DispatchQueue.main.async {
                guard let self else { return }
                if let idx = self.discoveredDevices.firstIndex(where: { $0.id == dev.id }) {
                    let old = self.discoveredDevices[idx]
                    let mergedName = (dev.nameSource.rawValue >= old.nameSource.rawValue && !dev.name.isEmpty) ? dev.name : old.name
                    let mergedServices = Array(Set(old.advertisedServiceUUIDs + dev.advertisedServiceUUIDs))
                    let mergedMfgIDs = Array(Set(old.manufacturerIDs + dev.manufacturerIDs))
                    let mergedHex = dev.manufacturerDataHex ?? old.manufacturerDataHex
                    self.discoveredDevices[idx] = BLEDiscoveredDevice(
                        id: dev.id,
                        name: mergedName,
                        rssi: dev.rssi == 0 ? old.rssi : dev.rssi,
                        advertisesNUS: old.advertisesNUS || dev.advertisesNUS,
                        advertisedServiceUUIDs: mergedServices,
                        manufacturerIDs: mergedMfgIDs,
                        manufacturerDataHex: mergedHex,
                        isConnectable: dev.isConnectable,
                        nameSource: max(old.nameSource.rawValue, dev.nameSource.rawValue) == old.nameSource.rawValue ? old.nameSource : dev.nameSource
                    )
                } else {
                    self.discoveredDevices.append(dev)
                }
            }
        }

        client.onStateChanged = { [weak self] newState in
            DispatchQueue.main.async {
                self?.state = newState
            }
        }

        client.onTelemetryUpdated = { [weak self] newTelemetry in
            DispatchQueue.main.async {
                guard let self else { return }
                self.telemetry = newTelemetry
                self.validFrames = self.client.frameStats.valid
            }
        }

        client.onAutoParamsDetected = { [weak self] params, forceOverwrite in
            DispatchQueue.main.async {
                guard let self else { return }
                let result = self.config.applyingAutoParams(params, forceOverwriteManual: forceOverwrite)
                if result.updated != self.config {
                    self.persistConfig(result.updated)
                    self.client.updateConfig(result.updated)
                }
            }
        }

        client.onConnectedDeviceUpdated = { [weak self] name, deviceID in
            DispatchQueue.main.async {
                guard let self else { return }
                var next = self.config
                var changed = false
                if next.preferredDeviceID != deviceID {
                    next.preferredDeviceID = deviceID
                    changed = true
                }
                if next.deviceNameHint.isEmpty, !name.isEmpty {
                    next.deviceNameHint = name
                    changed = true
                }
                if changed {
                    self.persistConfig(next)
                }
            }
        }

        client.onLog = { [weak self] msg in
            DispatchQueue.main.async {
                guard let self else { return }
                let ts = Self.logTimeFormatter.string(from: Date())
                self.logs.append("[\(ts)] \(msg)")
                if self.logs.count > 120 {
                    self.logs.removeFirst(self.logs.count - 120)
                }
            }
        }
    }

    private static let logTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var isActive: Bool {
        switch state {
        case .scanning, .connecting, .connected, .reconnecting:
            return true
        case .disconnected, .error:
            return false
        }
    }

    func startIfConfigured() {
        guard config.enabled, config.autoConnectOnStream, config.isDeviceConfigured else { return }
        client.connect(config: config)
    }

    func updateConfig(_ next: ExternalControllerConfig) {
        let normalized = next.normalized()
        persistConfig(normalized)
        client.updateConfig(normalized)
    }

    func startScan() {
        discoveredDevices.removeAll()
        isScanning = true
        transport.startScan()
    }

    func stopScan() {
        isScanning = false
        transport.stopScan()
    }

    func selectDevice(_ device: BLEDiscoveredDevice) {
        var next = config
        next.enabled = true
        next.kind = ExternalControllerRegistry.selectionKind(for: device, current: config.kind)
        next.deviceNameHint = device.name
        next.preferredDeviceID = device.id
        next.lastAutoSyncedSummary = nil
        updateConfig(next)
        client.connect(config: next)
    }

    func connect() {
        var next = config
        if !next.enabled {
            next.enabled = true
            persistConfig(next)
        }
        client.connect(config: next)
    }

    func disconnect() {
        client.disconnect()
    }

    func toggleConnection() {
        if isActive {
            disconnect()
        } else {
            connect()
        }
    }

    func clearDevice() {
        client.disconnect()
        var next = config
        next.deviceNameHint = ""
        next.preferredDeviceID = nil
        next.lingboBondPassword = ""
        next.yanxinPassword = ""
        next.lastAutoSyncedSummary = nil
        updateConfig(next)
    }

    func requestReSyncParams() {
        client.requestReSyncAutoParams()
    }

    func resetTrip() {
        client.resetTripAndPeaks()
    }

    private func persistConfig(_ next: ExternalControllerConfig) {
        config = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.configDefaultsKey)
        }
    }
}
