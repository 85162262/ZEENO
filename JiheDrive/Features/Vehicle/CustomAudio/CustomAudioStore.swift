import AVFoundation
import Foundation

// MARK: - 音效市场资源

struct MarketAudio: Identifiable, Decodable, Hashable {
    let id: String
    let name: String
    let category: String
    let tags: String
    let duration_ms: Int
    let bytes: Int
    let url: String
    let author: String

    var categoryLabel: String { category.isEmpty ? "全部" : category }
    var durationText: String {
        let seconds = max(0, duration_ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

enum AudioMarketCatalog {
    static func load() -> [MarketAudio] {
        guard let url = Bundle.main.url(forResource: "coui_audio_market", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  let name = item["name"] as? String, !name.isEmpty,
                  let url = item["url"] as? String, !url.isEmpty else { return nil }
            return MarketAudio(
                id: id,
                name: name,
                category: item["category"] as? String ?? "",
                tags: item["tags"] as? String ?? "",
                duration_ms: (item["duration_ms"] as? NSNumber)?.intValue ?? 0,
                bytes: (item["bytes"] as? NSNumber)?.intValue ?? 0,
                url: url,
                author: item["author"] as? String ?? ""
            )
        }
    }
}

// MARK: - Store

@MainActor
final class CustomAudioStore: ObservableObject {
    let vehicle: Vehicle

    @Published var setting: CustomAudioSetting?
    @Published var actions: [CustomAudioAction] = []
    @Published var optionsByAction: [String: [CustomAudioEffect]] = [:]
    @Published var audioList: [CustomAudioEffect] = []
    @Published var loading = false
    @Published var busy: String?
    @Published var error: String?
    @Published var toast: String?
    @Published var playingId: String?

    private let ble = MeterSoundBLEClient()
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var toastTask: Task<Void, Never>?

    init(vehicle: Vehicle) {
        self.vehicle = vehicle
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    // MARK: Load

    func load() async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let loaded = try await CustomAudioSetting.load(vin: vehicle.vinNo)
            setting = loaded
            let baseVin = vehicle.vinNo
            let baseFlag = loaded.settingFlag
            let base = try await CustomAudioService.list(vin: baseVin, settingFlag: baseFlag)
            let slotActions = base.actions
                .filter { Int($0.code).map { (1...4).contains($0) } ?? false }
                .sorted { (Int($0.code) ?? 0) < (Int($1.code) ?? 0) }
            actions = slotActions
            audioList = Self.cleanAudios(base.audioList)
            var options: [String: [CustomAudioEffect]] = [:]
            for action in slotActions {
                if let detail = try? await CustomAudioService.list(vin: baseVin, settingFlag: baseFlag, action: action.code) {
                    let cleaned = Self.cleanAudios(detail.audioList)
                    options[action.code] = cleaned.isEmpty ? audioList : cleaned
                }
            }
            optionsByAction = options
        } catch is CancellationError {
            // 页面关闭
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private static func cleanAudios(_ raw: [CustomAudioEffect]) -> [CustomAudioEffect] {
        var seen = Set<String>()
        return raw.filter { effect in
            let id = effect.audioId.isEmpty ? effect.id : effect.audioId
            guard id != "0", !effect.showName.isEmpty else { return false }
            return seen.insert(id).inserted
        }
    }

    func options(for action: CustomAudioAction) -> [CustomAudioEffect] {
        let list = optionsByAction[action.code] ?? []
        if !list.isEmpty { return list }
        return audioList
    }

    func currentName(for action: CustomAudioAction) -> String {
        if let name = optionsByAction[action.code]?.first(where: { $0.audioId == action.audioId })?.showName,
           !name.isEmpty {
            return name
        }
        if !action.audioName.isEmpty { return action.audioName }
        return "默认音效"
    }

    // MARK: Toast

    func flash(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Preview

    func isPlaying(_ id: String) -> Bool { playingId == id }

    func togglePreview(id: String, url: URL?) {
        if playingId == id {
            stopPreview()
            return
        }
        stopPreview()
        guard let url else {
            flash("这条音效没有可试听的音频地址")
            return
        }
        let item = AVPlayerItem(url: url)
        let av = AVPlayer(playerItem: item)
        player = av
        playingId = id
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stopPreview() }
        }
        av.play()
    }

    func togglePreview(effect: CustomAudioEffect) {
        togglePreview(id: effect.id, url: effect.url)
    }

    func stopPreview() {
        player?.pause()
        player = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        playingId = nil
    }

    // MARK: Delete

    func delete(_ effect: CustomAudioEffect) async {
        guard busy == nil else { return }
        busy = "正在删除「\(effect.showName)」…"
        error = nil
        defer { busy = nil }
        do {
            try await CustomAudioService.delete(vin: vehicle.vinNo, audioId: effect.audioId)
            if playingId == effect.id { stopPreview() }
            await load()
            if audioList.contains(where: { $0.audioId == effect.audioId }) {
                throw CustomAudioError.message("云端仍返回该音效，删除结果待确认")
            }
            flash("已删除「\(effect.showName)」")
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            flash(message)
        }
    }

    // MARK: Apply

    /// 完整下发链路：准备 MP3 → BLE 0x13 写入仪表（等 0x93 ACK）→ 云端保存槽位 → 回读确认。
    @discardableResult
    func apply(
        effect: CustomAudioEffect,
        to action: CustomAudioAction,
        overrideData: Data? = nil
    ) async -> Bool {
        guard busy == nil else { return false }
        busy = "正在准备音效「\(effect.showName)」…"
        error = nil
        var tempURL: URL?
        defer {
            ble.disconnect()
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
            busy = nil
        }
        do {
            let activeSetting: CustomAudioSetting
            if let setting {
                activeSetting = setting
            } else {
                activeSetting = try await CustomAudioSetting.load(vin: vehicle.vinNo)
                setting = activeSetting
            }

            // 1) 准备 MP3，必须装进 BLE 单帧 65530 字节
            let mp3Data: Data
            if let overrideData, !overrideData.isEmpty {
                mp3Data = overrideData
            } else {
                busy = "正在下载音效…"
                guard let url = effect.url else {
                    throw CustomAudioError.message("这条音效没有可下载的音频地址")
                }
                let data = try await Self.download(url: url, limit: 8 * 1024 * 1024)
                if data.count <= CustomAudioMP3Encoder.frameLimit {
                    mp3Data = data
                } else {
                    busy = "正在转换音效以适配仪表…"
                    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString).mp3")
                    try data.write(to: temp)
                    tempURL = temp
                    let total = await CustomAudioMP3Encoder.audioDuration(of: temp)
                    mp3Data = try await CustomAudioMP3Encoder.encodeFit(
                        sourceURL: temp,
                        start: 0,
                        duration: min(CustomAudioMP3Encoder.maxDuration, total)
                    )
                }
            }
            guard !mp3Data.isEmpty, mp3Data.count <= CustomAudioMP3Encoder.frameLimit else {
                throw CustomAudioError.message("音效文件超过仪表 64KB 传输上限")
            }

            // 2) 音频编号（服务端 audioList 的 audioNo；没有则请求 transport）
            var audioNo = effect.audioNo
            if audioNo <= 0, !effect.audioId.isEmpty {
                if let fetched = try? await CustomAudioService.transport(vin: vehicle.vinNo, audioId: effect.audioId), fetched.audioNo > 0 {
                    audioNo = fetched.audioNo
                }
            }
            guard audioNo > 0, audioNo <= 255 else {
                throw CustomAudioError.message("服务端未返回音效编号，无法写入仪表")
            }

            // 3) 拿到 B555 目标地址并连接仪表
            busy = "正在查找车辆音效蓝牙…"
            guard let target = await CustomAudioService.fetchSoundTarget(vin: vehicle.vinNo, fallback: vehicle) else {
                throw CustomAudioError.message("未获取到车辆音效蓝牙地址（vehicleHomePageV2.bluetoothAddress）")
            }
            busy = "正在连接仪表蓝牙…"
            try await ble.connect(address: target.address, name: target.name)

            // 4) 写入仪表并等待 ACK
            busy = "正在把音效传输到仪表…"
            let result = try await ble.sendSound(audioNo: audioNo, mp3Data: mp3Data)
            guard result == 0 else {
                throw CustomAudioError.message("仪表拒绝接收音效（结果码 \(result)）")
            }
            ble.disconnect()

            // 5) 云端保存槽位绑定
            busy = "正在保存音效设置…"
            try await CustomAudioService.saveVehicleSetting(
                vin: vehicle.vinNo,
                actionCode: action.code,
                audioNo: audioNo
            )

            // 6) 回读确认 actions[code].audioId == 所选音效
            busy = "正在确认设置结果…"
            let after = try await CustomAudioService.list(
                vin: vehicle.vinNo,
                settingFlag: activeSetting.settingFlag,
                action: action.code
            )
            let bound = after.actions.first(where: { $0.code == action.code })?.audioId ?? ""
            guard bound == effect.audioId else {
                throw CustomAudioError.message("已写入仪表，但云端绑定回读不一致，请刷新后确认")
            }
            await load()
            flash("\(action.name)已设为「\(effect.showName)」")
            return true
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            flash(message)
            return false
        }
    }

    // MARK: Market apply

    @discardableResult
    func applyMarket(_ item: MarketAudio, to action: CustomAudioAction) async -> Bool {
        guard busy == nil else { return false }
        busy = "正在下载「\(item.name)」…"
        error = nil
        var tempURL: URL?
        defer {
            if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
            busy = nil
        }
        do {
            guard let url = URL(string: item.url) else {
                throw CustomAudioError.message("音效市场链接无效")
            }
            let data = try await Self.download(url: url, limit: 8 * 1024 * 1024)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("market-\(UUID().uuidString).mp3")
            try data.write(to: temp)
            tempURL = temp
            let total = await CustomAudioMP3Encoder.audioDuration(of: temp)
            guard total > 0 else {
                throw CustomAudioError.message("音效文件无法读取")
            }
            busy = "正在裁剪并转换（最长 60 秒）…"
            let mp3 = try await CustomAudioMP3Encoder.encodeFit(
                sourceURL: temp,
                start: 0,
                duration: min(CustomAudioMP3Encoder.maxDuration, total)
            )
            let rawName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = String((rawName.isEmpty ? "音效" : rawName).prefix(30))
            busy = "正在上传到我的音效…（\(max(1, mp3.count / 1024))KB）"
            let uploaded = try await CustomAudioService.add(vin: vehicle.vinNo, name: name, mp3Data: mp3)
            await load()
            busy = nil
            let ok = await apply(effect: uploaded, to: action, overrideData: mp3)
            if !ok {
                await load()
            }
            return ok
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            flash(message)
            return false
        }
    }

    // MARK: Download helper

    nonisolated static func download(url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_7 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CustomAudioError.message("音效下载失败，请检查网络")
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CustomAudioError.message("音效下载失败（服务器返回异常）")
        }
        guard data.count > 0, data.count <= limit else {
            throw CustomAudioError.message("音效文件过大（超过 \(limit / 1024 / 1024)MB）")
        }
        return data
    }
}