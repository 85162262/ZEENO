import SwiftUI

// MARK: - Local preferences (tire band / nominal battery)

enum VehicleLocalPrefs {
    static func tireBands(vin: String) -> (frontLo: Double, frontHi: Double, rearLo: Double, rearHi: Double) {
        let d = UserDefaults.standard
        let fLo = d.object(forKey: "jihe.tireBand.\(vin).frontLo") as? Double ?? 1.9
        let fHi = d.object(forKey: "jihe.tireBand.\(vin).frontHi") as? Double ?? 2.5
        let rLo = d.object(forKey: "jihe.tireBand.\(vin).rearLo") as? Double ?? 2.1
        let rHi = d.object(forKey: "jihe.tireBand.\(vin).rearHi") as? Double ?? 2.7
        return (fLo, max(fLo, fHi), rLo, max(rLo, rHi))
    }

    static func saveTireBands(vin: String, frontLo: Double, frontHi: Double, rearLo: Double, rearHi: Double) {
        let d = UserDefaults.standard
        d.set(frontLo, forKey: "jihe.tireBand.\(vin).frontLo")
        d.set(max(frontLo, frontHi), forKey: "jihe.tireBand.\(vin).frontHi")
        d.set(rearLo, forKey: "jihe.tireBand.\(vin).rearLo")
        d.set(max(rearLo, rearHi), forKey: "jihe.tireBand.\(vin).rearHi")
    }

    static func batterySpec(vin: String) -> (voltage: Double, capacity: Double, series: Int) {
        let d = UserDefaults.standard
        return (
            d.object(forKey: "jihe.batterySpec.\(vin).voltage") as? Double ?? 72,
            d.object(forKey: "jihe.batterySpec.\(vin).capacity") as? Double ?? 32,
            d.integer(forKey: "jihe.batterySpec.\(vin).series")
        )
    }

    static func saveBatterySpec(vin: String, voltage: Double, capacity: Double, series: Int) {
        let d = UserDefaults.standard
        d.set(voltage, forKey: "jihe.batterySpec.\(vin).voltage")
        d.set(capacity, forKey: "jihe.batterySpec.\(vin).capacity")
        d.set(max(0, series), forKey: "jihe.batterySpec.\(vin).series")
    }
}

// MARK: - Tire band sheet

struct TireBandSheet: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss

    @State private var frontLo: Double = 1.9
    @State private var frontHi: Double = 2.5
    @State private var rearLo: Double = 2.1
    @State private var rearHi: Double = 2.7
    @State private var loaded = false

    var body: some View {
        SheetShell(title: "胎压警戒区间", subtitle: "\(vehicle.name) · 本地保存", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    bandCard(title: "前轮", lo: $frontLo, hi: $frontHi)
                    bandCard(title: "后轮", lo: $rearLo, hi: $rearHi)
                    Text("绿色为正常区间，超出区间提醒偏高/偏低；仅影响本机胎压页显示与提醒，不会下发到车机。")
                        .font(Theme.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        VehicleLocalPrefs.saveTireBands(
                            vin: vehicle.vinNo,
                            frontLo: min(frontLo, frontHi), frontHi: max(frontLo, frontHi),
                            rearLo: min(rearLo, rearHi), rearHi: max(rearLo, rearHi)
                        )
                        dismiss()
                    } label: {
                        Text("保存设置")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Theme.brand, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
                    }
                    .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let b = VehicleLocalPrefs.tireBands(vin: vehicle.vinNo)
            frontLo = b.frontLo; frontHi = b.frontHi
            rearLo = b.rearLo; rearHi = b.rearHi
        }
    }

    private func bandCard(title: String, lo: Binding<Double>, hi: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.label)
            HStack {
                Text("下限").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(String(format: "%.1f bar", lo.wrappedValue))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.label)
            }
            Slider(value: lo, in: 1.0...3.5, step: 0.1)
                .tint(Theme.green)
                .onChange(of: lo.wrappedValue) { v in
                    if v > hi.wrappedValue { hi.wrappedValue = v }
                }
            HStack {
                Text("上限").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(String(format: "%.1f bar", hi.wrappedValue))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.label)
            }
            Slider(value: hi, in: 1.0...3.5, step: 0.1)
                .tint(Theme.brand)
                .onChange(of: hi.wrappedValue) { v in
                    if v < lo.wrappedValue { lo.wrappedValue = v }
                }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5))
    }
}

// MARK: - Nominal battery spec sheet

struct BatterySpecSheet: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss

    @State private var voltageText = "72"
    @State private var capacityText = "32"
    @State private var seriesText = ""
    @State private var loaded = false

    var body: some View {
        SheetShell(title: "电池规格", subtitle: "按电池铭牌填写额定电压和容量", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    field(title: "额定电压", unit: "V", placeholder: "72", text: $voltageText)
                    field(title: "额定容量", unit: "Ah", placeholder: "32", text: $capacityText)
                    field(title: "电芯串数（可选）", unit: "串", placeholder: "未设置", text: $seriesText)
                    Text("保存后会用于本机的续航/能耗估算与电池信息展示，不会上传或改写车机。")
                        .font(Theme.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        let v = Double(voltageText) ?? 72
                        let c = Double(capacityText) ?? 0
                        let s = Int(seriesText) ?? 0
                        VehicleLocalPrefs.saveBatterySpec(vin: vehicle.vinNo, voltage: max(1, v), capacity: max(0, c), series: max(0, s))
                        dismiss()
                    } label: {
                        Text("保存规格")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Theme.brand, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
                    }
                    .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let spec = VehicleLocalPrefs.batterySpec(vin: vehicle.vinNo)
            voltageText = spec.voltage > 0 ? String(format: "%.0f", spec.voltage) : ""
            capacityText = spec.capacity > 0 ? String(format: "%.0f", spec.capacity) : ""
            seriesText = spec.series > 0 ? String(spec.series) : ""
        }
    }

    private func field(title: String, unit: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.label)
            Spacer()
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .frame(width: 86)
            Text(unit).font(.system(size: 14)).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5))
    }
}

// MARK: - Vehicle sharing sheet

struct VehicleShareSheet: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss

    @State private var items: [[String: Any]] = []
    @State private var loading = false
    @State private var busy = false
    @State private var phone = ""
    @State private var status: String?
    @State private var cancelTarget: [String: Any]?

    var body: some View {
        SheetShell(
            title: "车辆分享",
            subtitle: vehicle.name,
            onClose: { dismiss() },
            trailing: {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
                .disabled(loading || busy)
            }
        ) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if let status = status, !status.isEmpty {
                        Text(status)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(status.contains("失败") || status.contains("请") ? Theme.orange : Theme.secondary)
                    }
                    if loading && items.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在读取分享信息…").font(.system(size: 14)).foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 20)
                    } else if items.isEmpty {
                        Text("还没有授权给任何人。按手机号添加后，对方在官方 App 里接受即可使用。")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.secondary)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface))
                    } else {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            shareCard(item)
                        }
                    }

                    Text("添加分享").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary).padding(.leading, 4)
                    HStack(spacing: 10) {
                        TextField("对方手机号", text: $phone)
                            .keyboardType(.numberPad)
                            .textContentType(.telephoneNumber)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous).fill(Theme.surface))
                        Button {
                            Task { await addShare() }
                        } label: {
                            Text("添加")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 44)
                                .background(Theme.brand, in: RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
                        }
                        .buttonStyle(PressableStyle(scale: 0.97, brightness: 0))
                        .disabled(busy)
                    }

                    Text("永久分享：可分别控制对方查看实时位置、骑行记录；取消后对方立即失去这台车的权限。")
                        .font(Theme.footnote)
                        .foregroundStyle(Theme.tertiary)
                        .padding(.top, 2)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
        }
        .task { await load() }
        .alert(item: Binding(get: {
            cancelTarget.map { ShareCancelBox(record: $0) }
        }, set: { newValue in
            if newValue == nil { cancelTarget = nil }
        })) { box in
            Alert(
                title: Text("取消分享"),
                message: Text("取消后 \(displayName(box.record)) 将立即失去这台车的权限。"),
                primaryButton: .destructive(Text("确认取消")) {
                    let target = box.record
                    Task { await cancelShare(target) }
                },
                secondaryButton: .cancel(Text("再想想"))
            )
        }
    }

    private func shareCard(_ item: [String: Any]) -> some View {
        let name = displayName(item)
        let p = maskedPhone(item["sharePhone"])
        let positioning = jsString(item["positioning"]) == "1"
        let history = jsString(item["rideHistory"]) == "1"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Theme.surfaceAlt)
                    Text(String(name.prefix(1))).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.label)
                    Text(p).font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                }
                Spacer()
                Button {
                    cancelTarget = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.red)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.surfaceAlt))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消分享")
            }

            shareToggle(title: "定位", subtitle: "对方可查看车辆实时位置", on: positioning) {
                Task { await saveShare(existing: item, positioning: !positioning, rideHistory: history) }
            }
            Rectangle().fill(Theme.separator.opacity(0.5)).frame(height: 0.5)
            shareToggle(title: "骑行记录", subtitle: "对方可查看骑行里程与轨迹", on: history) {
                Task { await saveShare(existing: item, positioning: positioning, rideHistory: !history) }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.separator.opacity(0.35), lineWidth: 0.5))
    }

    private func shareToggle(title: String, subtitle: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.label)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { on }, set: { _ in action() }))
                    .labelsHidden()
                    .tint(Theme.green)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func displayName(_ item: [String: Any]) -> String {
        for key in ["shareName", "shareUserNickName", "userName", "nickName"] {
            let s = jsString(item[key])
            if !s.isEmpty { return s }
        }
        return "未命名"
    }

    private func maskedPhone(_ raw: Any?) -> String {
        let s = jsString(raw)
        if s.count == 11 {
            return String(s.prefix(3)) + "****" + String(s.suffix(4))
        }
        return s
    }

    private func load() async {
        if loading { return }
        loading = true
        status = nil
        defer { loading = false }
        do {
            let resp = try await ZeehoClient.shared.get("/v1.0/app/cfmotoserverapp/carShare/\(vehicle.vinNo)")
            let data = resp["data"]
            items = (data as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        } catch {
            status = "读取分享列表失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            items = []
        }
    }

    private func addShare() async {
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.range(of: "^\\d{11}$", options: .regularExpression) != nil else {
            status = "请输入 11 位手机号"
            return
        }
        await saveShare(existing: nil, positioning: true, rideHistory: false, phone: p)
    }

    private func saveShare(existing: [String: Any]?, positioning: Bool, rideHistory: Bool, phone overridePhone: String? = nil) async {
        if busy { return }
        let p = (overridePhone ?? jsString(existing?["sharePhone"])).trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.range(of: "^\\d{11}$", options: .regularExpression) != nil else {
            status = "请输入 11 位手机号"
            return
        }
        busy = true
        status = "正在提交，请稍候…"
        defer { busy = false }
        let body: [String: Any] = [
            "abnormalRideRule": "",
            "abnormalRideStatus": existing?["abnormalRide"] != nil ? (jsBoolFlag(existing?["abnormalRide"]) ? "1" : "0") : "0",
            "addrPosition": "",
            "allowUnregistered": true,
            "beforeSetUserFlag": "0",
            "carUserId": "",
            "eco": "",
            "endTime": "",
            "endTimestamp": "",
            "firstClaimType": "",
            "id": jsString(existing?["id"]),
            "isOrNotContinue": "0",
            "naturalMode": "",
            "nickName": "",
            "phone": "",
            "positioning": positioning ? "1" : "0",
            "qrCodeInfo": NSNull(),
            "radius": "",
            "recordExpireTime": "",
            "registerStatus": 1,
            "registered": NSNull(),
            "remainingTime": 0,
            "residualSeconds": 0,
            "rideHistory": rideHistory ? "1" : "0",
            "rideRangeName": "",
            "rideRangeRule": "",
            "rideRangeStatus": "0",
            "rideTimeFrom": "",
            "rideTimeTo": "",
            "scalingRatio": 15,
            "shareEndDate": "",
            "shareHours": 0,
            "shareMode": "",
            "shareName": "",
            "sharePhone": p,
            "shareStartDate": "",
            "shareType": "permanent",
            "shareUserId": "",
            "shareUserNickName": "",
            "sport": "",
            "status": 0,
            "useDays": 0,
            "userAvatar": "",
            "userName": "",
            "userPhone": "",
            "vehicleName": "",
            "vinNo": vehicle.vinNo
        ]
        do {
            let resp = try await ZeehoClient.shared.post("/v1.0/app/cfmotoserverapp/carShare/notRegistered", body: body)
            if let flag = resp["data"] as? Bool, flag == false {
                throw VehicleSettingError.message("保存失败")
            }
            status = existing == nil ? "已添加分享" : "权限已更新"
            phone = ""
            await load()
        } catch {
            status = "保存失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func cancelShare(_ item: [String: Any]) async {
        let sharePhone = jsString(item["sharePhone"])
        let sharedUserId = jsString(item["shareUserId"])
        let userId = sharedUserId.isEmpty ? jsString(item["userId"]) : sharedUserId
        guard !sharePhone.isEmpty, !userId.isEmpty else {
            status = "这条记录缺少标识，无法取消"
            return
        }
        if busy { return }
        busy = true
        status = "正在取消分享…"
        defer { busy = false }
        do {
            let resp = try await ZeehoClient.shared.delete(
                "/v1.0/app/cfmotoserverapp/carShare/\(vehicle.vinNo)",
                query: ["sharePhone": sharePhone, "sharedUserId": userId]
            )
            if let flag = resp["data"] as? Bool, flag == false {
                throw VehicleSettingError.message("取消失败")
            }
            status = "已取消分享"
            await load()
        } catch {
            status = "取消失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

private struct ShareCancelBox: Identifiable {
    let record: [String: Any]
    var id: String { jsString(record["id"]) + "::" + jsString(record["sharePhone"]) }
}