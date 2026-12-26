import Foundation
import CryptoKit

// MARK: - Models (对齐 ZEEHO 3.1.3 ZHCustomSound* 模型)

struct CustomAudioSetting {
    let settingFlag: String
    let name: String
    let content: String?
    let isNetEffect: Bool

    static func load(vin: String) async throws -> CustomAudioSetting {
        let response = try await ZeehoClient.shared.get(
            "/v1.0/app/cfmotoserverapp/vehicleSet/items",
            query: ["vinNo": vin]
        )
        let data = try CustomAudioService.checkedData(response)
        let items = dictionaryArray(data)
        var fallback: [String: Any]?
        for item in items {
            guard let code = JSONValue.string(item["functionCode"]) else { continue }
            if code.uppercased() == "CUSTOM_AUDIO" { return parse(item) }
            if code.uppercased().contains("AUDIO") { fallback = item }
        }
        if let fallback { return parse(fallback) }
        if let found = Self.findRecursive(data) { return parse(found) }
        throw CustomAudioError.message("当前车辆不支持自定义音效")
    }

    private static func findRecursive(_ raw: Any?) -> [String: Any]? {
        if let text = raw as? String, let bytes = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: bytes) {
            return findRecursive(object)
        }
        if let list = raw as? [[String: Any]] {
            for item in list {
                if JSONValue.string(item["functionCode"])?.uppercased() == "CUSTOM_AUDIO" { return item }
                if let nested = findRecursive(item) { return nested }
            }
        }
        if let dict = raw as? [String: Any] {
            if JSONValue.string(dict["functionCode"])?.uppercased() == "CUSTOM_AUDIO" { return dict }
            for value in dict.values { if let nested = findRecursive(value) { return nested } }
        }
        return nil
    }

    private static func parse(_ item: [String: Any]) -> CustomAudioSetting {
        let rawFlag = JSONValue.string(item["settingFlag"]) ?? JSONValue.string(item["settingflag"]) ?? ""
        let flag = rawFlag.isEmpty ? "1" : rawFlag
        var netEffect = false
        if let configs = item["functionConfig"] as? [[String: Any]], let first = configs.first {
            netEffect = (JSONValue.string(first["functionCode"]) ?? "") == "2.0"
        }
        return CustomAudioSetting(
            settingFlag: flag,
            name: JSONValue.string(item["name"]) ?? "自定义音效",
            content: JSONValue.string(item["content"]),
            isNetEffect: netEffect
        )
    }

    /// /vehicleSet/items 里的 data 可能是数组，也可能包在 list / items 里
    private static func dictionaryArray(_ raw: Any?) -> [[String: Any]] {
        if let list = raw as? [[String: Any]] { return list }
        if let text = raw as? String, let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            return dictionaryArray(object)
        }
        if let dict = raw as? [String: Any] {
            let data = dict["data"] ?? dict
            if let list = data as? [[String: Any]] { return list }
            if let inner = data as? [String: Any] {
                for key in ["list", "items", "records", "vehicleSetList"] {
                    if let list = inner[key] as? [[String: Any]] { return list }
                }
            }
        }
        return []
    }
}

struct CustomAudioAction: Identifiable, Hashable {
    let name: String
    let code: String
    let audioId: String
    let audioName: String
    let bitFlag: Int

    var id: String { code.isEmpty ? name : code }

    init?(json: [String: Any]) {
        guard let name = JSONValue.string(json["name"]) ?? JSONValue.string(json["code"]) else { return nil }
        self.name = name
        self.code = JSONValue.string(json["code"]) ?? ""
        self.audioId = JSONValue.string(json["audioId"]) ?? ""
        self.audioName = JSONValue.string(json["audioName"]) ?? ""
        self.bitFlag = JSONValue.int(json["bitFlag"])
    }
}

struct CustomAudioEffect: Identifiable, Hashable {
    let audioId: String
    let soundID: Int
    let audioNo: Int
    let audioUrl: String?
    let showName: String
    let audioType: String?
    let createDate: String?
    let vehicleAction: Int?
    let audioMd5: String?

    var id: String {
        if !audioId.isEmpty { return audioId }
        return "\(showName)-\(audioUrl ?? "local")"
    }

    var url: URL? {
        guard var text = audioUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("/") { text = ZeehoClient.host + text }
        return URL(string: text)
    }

    /// 云端自定义音效（有 soundID），区别于内置/net effect
    var isCustom: Bool { soundID != 0 }

    init?(json: [String: Any]) {
        let id = JSONValue.string(json["audioId"]) ?? JSONValue.string(json["id"]) ?? ""
        let name = JSONValue.string(json["showName"])
            ?? JSONValue.string(json["name"])
            ?? JSONValue.string(json["audioName"])
            ?? ""
        guard !id.isEmpty || !name.isEmpty else { return nil }
        self.audioId = id
        self.soundID = JSONValue.int(json["soundID"] ?? json["soundId"])
        self.audioNo = JSONValue.int(json["audioNo"])
        self.audioUrl = JSONValue.string(json["audioUrl"])
        self.showName = name.isEmpty ? "未命名音效" : name
        self.audioType = JSONValue.string(json["audioType"])
        self.createDate = JSONValue.string(json["createDate"])
        self.vehicleAction = {
            guard let raw = json["vehicleAction"], !(raw is NSNull) else { return nil }
            return JSONValue.int(raw)
        }()
        self.audioMd5 = JSONValue.string(json["audioMd5"])
    }
}

struct CustomAudioRelevance {
    let actions: [CustomAudioAction]
    let audioList: [CustomAudioEffect]

    init(json: [String: Any]) {
        self.actions = (json["actions"] as? [[String: Any]] ?? []).compactMap(CustomAudioAction.init(json:))
        self.audioList = (json["audioList"] as? [[String: Any]] ?? []).compactMap(CustomAudioEffect.init(json:))
    }
}

enum CustomAudioError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - Service

/// 自定义音效云端接口，字段和路径对齐 ZEEHO 3.1.3 ZHCustomSoundEffectsPresenter
enum CustomAudioService {
    private static let prefix = "/v1.0/app/cfmotoserverapp/vehicleSet"

    static func list(vin: String, settingFlag: String, action: String? = nil) async throws -> CustomAudioRelevance {
        var query: [String: String] = ["vinNo": vin, "settingFlag": settingFlag]
        if let action, !action.isEmpty { query["vehicleAction"] = action }
        let response = try await ZeehoClient.shared.get("\(prefix)/customAudio/list", query: query)
        let data = try checkedData(response)
        guard let dict = data as? [String: Any] else {
            return CustomAudioRelevance(json: [:])
        }
        // 少数接口把列表包在 data 内一层
        if dict["audioList"] == nil && dict["actions"] == nil {
            if let nested = dict["data"] as? [String: Any] { return CustomAudioRelevance(json: nested) }
            if let text = dict["data"] as? String, let bytes = text.data(using: .utf8),
               let nested = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] {
                return CustomAudioRelevance(json: nested)
            }
        }
        return CustomAudioRelevance(json: dict)
    }

    /// 按原生抓包契约上传：无 query、无 cfmoto 签名；multipart 顺序 file → vinNo → name；
    /// 文件固定 filename="soundEffect.mp3" / Content-Type: multipart/form-data。
    static func add(vin: String, name: String, mp3Data: Data) async throws -> CustomAudioEffect {
        guard name.count >= 1, name.count <= 30 else {
            throw CustomAudioError.message("名称长度必须在 1–30 字")
        }
        guard mp3Data.count >= 1, mp3Data.count <= 200_000 else {
            throw CustomAudioError.message("上传文件必须在 200KB 以内")
        }
        guard let token = ZeehoClient.shared.token, !token.isEmpty else {
            throw CustomAudioError.message("登录已过期，请重新登录")
        }
        let boundary = "----CouiAudio" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var body = Data()

        func appendText(_ text: String) {
            if let data = text.data(using: .utf8) { body.append(data) }
        }
        // 1) 固定文件 part
        appendText("--\(boundary)\r\n")
        appendText("Content-Disposition: form-data; name=\"file\"; filename=\"soundEffect.mp3\"\r\n")
        appendText("Content-Type: multipart/form-data\r\n")
        appendText("Content-Length: \(mp3Data.count)\r\n\r\n")
        body.append(mp3Data)
        appendText("\r\n")

        // 2) 普通字段 part（顺序固定 vinNo → name）
        func appendField(_ key: String, _ value: String) {
            let bytes = Data(value.utf8)
            appendText("--\(boundary)\r\n")
            appendText("Content-Disposition: form-data; name=\"\(key)\"\r\n")
            appendText("Content-Transfer-Encoding: binary\r\n")
            appendText("Content-Type: text/plain; charset=utf-8\r\n")
            appendText("Content-Length: \(bytes.count)\r\n\r\n")
            body.append(bytes)
            appendText("\r\n")
        }
        appendField("vinNo", vin)
        appendField("name", name)
        appendText("--\(boundary)--\r\n")

        var request = URLRequest(url: URL(string: ZeehoClient.host + "\(prefix)/customAudio/add")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("okhttp/4.9.2", forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN", forHTTPHeaderField: "Accept-Language")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw CustomAudioError.message("网络异常")
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw CustomAudioError.message("上传失败，请稍后重试")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CustomAudioError.message("上传结果未知，请刷新列表确认")
        }
        let code = ZeehoClient.codeString(json["code"])
        guard code == "10000" else {
            throw CustomAudioError.message(ZeehoClient.errorText(json) ?? (json["message"] as? String) ?? "上传失败")
        }
        guard let dict = json["data"] as? [String: Any], let model = CustomAudioEffect(json: dict) else {
            throw CustomAudioError.message("上传成功但返回回执异常，请刷新列表确认")
        }
        if model.showName != name {
            throw CustomAudioError.message("上传回执名称不一致，请刷新列表确认")
        }
        let expectedMd5 = Insecure.MD5.hash(data: mp3Data).map { String(format: "%02x", $0) }.joined()
        if let remoteMd5 = model.audioMd5, !remoteMd5.isEmpty,
           remoteMd5.lowercased() != expectedMd5.lowercased() {
            throw CustomAudioError.message("上传回执校验失败，请刷新列表确认")
        }
        return model
    }

    static func delete(vin: String, audioId: String) async throws {
        let response = try await ZeehoClient.shared.post(
            "\(prefix)/customAudio/del",
            body: ["vinNo": vin, "audioId": audioId, "cacheAudioId": ""]
        )
        _ = try checkedData(response)
    }

    static func set(vin: String, audioId: String, action: String) async throws {
        let response = try await ZeehoClient.shared.post(
            "\(prefix)/customAudio/set",
            body: ["vinNo": vin, "audioId": audioId, "vehicleAction": action]
        )
        _ = try checkedData(response)
    }

    static func play(vin: String, audioId: String, action: String) async throws {
        let response = try await ZeehoClient.shared.post(
            "\(prefix)/customAudio/play",
            body: ["vinNo": vin, "audioId": audioId, "vehicleAction": action]
        )
        _ = try checkedData(response)
    }

    static func transport(vin: String, audioId: String) async throws -> CustomAudioEffect {
        let response = try await ZeehoClient.shared.post(
            "\(prefix)/customAudio/transport",
            body: ["vinNo": vin, "audioId": audioId]
        )
        let data = try checkedData(response)
        guard let dict = data as? [String: Any], let model = CustomAudioEffect(json: dict) else {
            throw CustomAudioError.message("获取音效下发信息失败")
        }
        return model
    }

    /// 与参考仓库一致的 propertyOne(commond=101) 云端槽位绑定：
    /// commondParam={"soundType":code,"nr":"audioNo"}，body 带 version=v2 / relatedFunctions=null。
    static func saveVehicleSetting(
        vin: String,
        actionCode: String,
        audioNo: Int
    ) async throws {
        let compact: [String: Any] = [
            "soundType": Int(actionCode) ?? actionCode,
            "nr": String(audioNo)
        ]
        let paramData = try JSONSerialization.data(withJSONObject: compact, options: [])
        let param = String(data: paramData, encoding: .utf8) ?? "{\"soundType\":\(actionCode),\"nr\":\"\(audioNo)\"}"
        let response = try await ZeehoClient.shared.put(
            "\(prefix)/propertyOne/one",
            body: [
                "commond": "101",
                "commondParam": param,
                "relatedFunctions": NSNull(),
                "vcu": vin,
                "version": "v2"
            ]
        )
        _ = try checkedData(response)
    }

    struct SoundTarget {
        let address: String
        let name: String
    }

    /// 音效 B555 目标地址来自 vehicleHomePageV2 的 bluetoothAddress / multimediaBluetoothName
    static func fetchSoundTarget(vin: String, fallback: Vehicle?) async -> SoundTarget? {
        let encoded = vin.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? vin
        if let response = try? await ZeehoClient.shared.get("/v1.0/app/cfmotoserverapp/vehicleHomePageV2/\(encoded)"),
           let data = response["data"] as? [String: Any] {
            let address = JSONValue.string(data["bluetoothAddress"])
                ?? JSONValue.string(data["hmiBluetoothAddress"])
                ?? JSONValue.string(data["bleAddress"])
            let name = JSONValue.string(data["multimediaBluetoothName"])
                ?? JSONValue.string(data["bluetoothName"])
                ?? ""
            if let address, !address.isEmpty {
                return SoundTarget(address: address, name: name)
            }
        }
        if let address = fallback?.hmiBluetoothAddress, !address.isEmpty {
            return SoundTarget(address: address, name: fallback?.name ?? "")
        }
        return nil
    }

    /// 实车可能只在 vehicleSetInfo 里带仪表蓝牙地址，作为列表字段缺失时的兜底
    static func fetchBluetoothAddress(vin: String) async -> String? {
        guard let response = try? await ZeehoClient.shared.get("\(prefix)/vehicleSetInfo/\(vin)") else { return nil }
        guard let data = response["data"] as? [String: Any] else { return nil }
        for key in ["hmiBluetoothAddress", "hmiBleAddress", "meterBluetoothAddress", "bluetoothAddress"] {
            if let value = JSONValue.string(data[key]), !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - Response helpers

    static func checkedData(_ response: [String: Any]) throws -> Any? {
        let code = ZeehoClient.codeString(response["code"])
        if !code.isEmpty && code != "10000" {
            throw CustomAudioError.message(
                ZeehoClient.errorText(response) ?? (response["message"] as? String) ?? "请求失败（\(code)）"
            )
        }
        if let success = response["success"] as? Bool, success == false {
            throw CustomAudioError.message(
                ZeehoClient.errorText(response) ?? (response["message"] as? String) ?? "操作失败"
            )
        }
        return response["data"]
    }
}

// MARK: - JSON convenience

enum JSONValue {
    static func string(_ raw: Any?) -> String? {
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = raw as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    static func int(_ raw: Any?) -> Int {
        if let number = raw as? NSNumber { return number.intValue }
        if let text = raw as? String { return Int(text) ?? 0 }
        return 0
    }
}