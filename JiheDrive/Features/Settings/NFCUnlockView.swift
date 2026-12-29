import SwiftUI

/// NFC 感应解锁：把常用 NFC 卡的 UID 绑定到本机，扫描到已绑定卡即可解锁车辆。
struct NFCUnlockView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = NFCCardStore.shared
    @StateObject private var coordinator = NFCTagCoordinator()
    @State private var mode: ScanMode = .bind
    @State private var toast: String?
    @State private var errorText: String?
    @State private var unlocking = false
    @State private var renameTarget: NFCCard?
    @State private var renameText = ""

    private enum ScanMode { case bind, unlock }

    var body: some View {
        SheetShell(title: "NFC 感应解锁", subtitle: "一碰解锁 · 本机保存卡片 UID", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    heroCard
                    if let errorText {
                        SoftBanner(text: errorText, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                    }
                    if let toast {
                        SoftBanner(text: toast, icon: "checkmark.circle.fill", tone: Theme.green)
                    }
                    actionCard
                    cardsCard
                    noticeCard
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
        .onReceive(coordinator.$lastError) { message in
            if let message { errorText = message }
        }
        .alert("给卡片起个名字", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("例如：我的主卡", text: $renameText)
            Button("保存") {
                if let target = renameTarget, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    store.rename(id: target.id, name: renameText.trimmingCharacters(in: .whitespaces))
                }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        }
        .onDisappear { coordinator.cancel() }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [Theme.brand, Color(hex: 0x4B5BFF)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 54, height: 54)
                    Image(systemName: "wave.3.right.circle.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("iPhone 一碰，车辆解锁")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text("已绑定 \(store.cards.count) 张卡 · 仅存 UID，不读取卡片隐私")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            HStack(spacing: 7) {
                Circle().fill(coordinator.isScanning ? Theme.orange : (coordinator.isAvailable ? Theme.green : Theme.tertiary))
                    .frame(width: 8, height: 8)
                Text(coordinator.isScanning ? "正在感应，请把卡片贴近手机顶部" : (coordinator.isAvailable ? "NFC 可用 · 点按下方按钮开始" : "NFC 不可用"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceAlt))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var actionCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                actionButton(title: "绑定新卡", icon: "plus.circle.fill", tint: Theme.brand) {
                    mode = .bind
                    startScan(prompt: "请把要绑定的 NFC 卡贴近手机顶部")
                }
                actionButton(title: "感应解锁", icon: "lock.open.fill", tint: Theme.green) {
                    mode = .unlock
                    startScan(prompt: "请把已绑定的 NFC 卡贴近手机顶部解锁车辆")
                }
            }
            .disabled(unlocking)
            if unlocking {
                ProgressView().tint(Theme.brand)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func actionButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint))
        }
        .buttonStyle(PressableStyle(scale: 0.97, brightness: 0))
    }

    private var cardsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("已绑定卡片")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Text("\(store.cards.count) 张")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondary)
            }
            if store.cards.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "creditcard")
                        .font(.system(size: 28))
                        .foregroundStyle(Theme.tertiary)
                    Text("还没有绑定卡片")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                    Text("点「绑定新卡」，把普通 NFC 卡或门禁卡贴近手机顶部读取 UID。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                ForEach(store.cards) { card in
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Theme.brand.opacity(0.10))
                                .frame(width: 38, height: 38)
                            Image(systemName: "wave.3.right")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.brand)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.name)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.label)
                            Text(card.uid)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            renameText = card.name
                            renameTarget = card
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.brand)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Theme.brand.opacity(0.10)))
                        }
                        Button {
                            store.remove(id: card.id)
                            toast = "已删除「\(card.name)」"
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(Theme.red.opacity(0.10)))
                        }
                    }
                    .padding(.vertical, 4)
                    if card.id != store.cards.last?.id { HairLine() }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var noticeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("· 只读取并保存 NFC 卡的 UID，不模拟门禁卡、不写入卡片，也不读取卡片内余额或隐私数据。")
            Text("· 卡片 UID 可能被复制，不能替代钥匙；请仅把随身卡片绑定到本人车辆。")
            Text("· CoreNFC 需要设备有 NFC 功能并在签名中包含 NFC 权限；无权限时页面会给出提示。")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.secondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }

    private func startScan(prompt: String) {
        errorText = nil
        toast = nil
        coordinator.begin(prompt: prompt) { uid in
            switch mode {
            case .bind:
                toast = "已绑定卡片 \(uid.suffix(4))"
            case .unlock:
                guard let card = store.card(for: uid) else {
                    errorText = "这张卡尚未绑定（UID \(uid.suffix(4))），请先点「绑定新卡」。"
                    return
                }
                guard let vehicle = model.selectedVehicle else {
                    errorText = "请先在「车辆管理」选择一台车辆"
                    return
                }
                Task { await unlock(vehicle: vehicle, card: card) }
            }
        }
    }

    @MainActor
    private func unlock(vehicle: Vehicle, card: NFCCard) async {
        unlocking = true
        defer { unlocking = false }
        do {
            if vehicle.isLocked {
                try await model.toggleLock(vehicle)
                toast = "「\(card.name)」感应解锁成功"
                errorText = nil
            } else {
                toast = "车辆已处于解锁状态（\(card.name)）"
                errorText = nil
            }
        } catch {
            errorText = "解锁失败：\(error.localizedDescription)"
        }
    }
}
