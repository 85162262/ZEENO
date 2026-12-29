import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AccountCenterView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vault = AccountVault.shared
    @State private var passphrase = ""
    @State private var busy = false
    @State private var toast: String?
    @State private var showImporter = false
    @State private var shareURL: URL?
    @State private var pendingDelete: SavedAccount?
    @State private var renameTarget: SavedAccount?
    @State private var renameText = ""

    var body: some View {
        SheetShell(title: "账号与凭证", subtitle: "多账号切换 · AES-GCM 加密备份", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    currentCard
                    vaultCard
                    backupCard
                    Text("账号库只保存极核 Bearer 凭证与 userId，不保存密码或 Cookie；账号库写入系统钥匙串，导出备份必须设置至少 6 位口令并用 AES-256-GCM 加密。切换账号会退出当前云端的车辆上下文并重新拉取车辆列表。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    ToastView(text: toast).padding(.bottom, 24)
                }
            }
        }
        .sheetChrome(detents: [.large])
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { AccountActivityView(activityItems: [shareURL]) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .data], allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .confirmationDialog(
            "删除账号「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let account = pendingDelete { vault.remove(account); showToast("已删除账号") }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("只删除本机保存的凭证，不会注销云端账号。")
        }
        .alert("重命名账号", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("账号名称", text: $renameText)
            Button("保存") {
                if let target = renameTarget { vault.rename(target, to: renameText) }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        }
        .animation(Motion.spring, value: toast)
    }

    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.brand.opacity(0.12))
                        .frame(width: 42, height: 42)
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(vault.activeAccount?.name ?? "当前未保存到账号库")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(Theme.label)
                    Text(model.isLoggedIn ? "当前已登录 · VIN \((model.selectedVehicle?.vinNo ?? "—").suffix(6))" : "当前未登录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            if let expiry = TokenRenewal.expiration(from: ZeehoClient.shared.token) {
                let status = TokenRenewal.evaluate(expiresAt: expiry)
                HStack(spacing: 6) {
                    Image(systemName: status.isExpiringSoon ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(status.isExpiringSoon ? Theme.orange : Theme.green)
                    Text(status.message)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(status.isExpiringSoon ? Theme.orange : Theme.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill((status.isExpiringSoon ? Theme.orange : Theme.green).opacity(0.09)))
            }
            if model.isLoggedIn {
                Button {
                    if vault.saveCurrent() != nil {
                        showToast("已保存当前账号凭证")
                    } else {
                        showToast("当前没有可保存的凭证")
                    }
                } label: {
                    Label(vault.activeAccount == nil ? "保存当前账号到账号库" : "刷新当前账号凭证", systemImage: "square.and.arrow.down.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.brand))
                }
                .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var vaultCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("已保存账号")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer()
                Text("\(vault.accounts.count) 个")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            HairLine(inset: 14)
            if vault.accounts.isEmpty {
                Text("还没有保存的账号。登录后点上方按钮保存，下次可一键切换。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .padding(14)
            } else {
                ForEach(Array(vault.accounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { HairLine(inset: 14).opacity(0.55) }
                    accountRow(account)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func accountRow(_ account: SavedAccount) -> some View {
        let isActive = vault.activeId == account.id
        return HStack(spacing: 10) {
            ZStack {
                Circle().fill((isActive ? Theme.green : Theme.brand).opacity(0.12)).frame(width: 34, height: 34)
                Text(String(account.name.prefix(1)))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isActive ? Theme.green : Theme.brand)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(account.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    if isActive {
                        Text("当前")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.green))
                    }
                }
                Text("\(account.phoneTail) · 最近 \(Self.formatter.string(from: account.lastUsedAt))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !isActive {
                Button {
                    switchAccount(account)
                } label: {
                    Text(busy ? "切换中" : "切换")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Theme.brand)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.brand.opacity(0.10)))
                }
                .buttonStyle(PressableStyle(scale: 0.94, brightness: 0))
                .disabled(busy)
            }
            Menu {
                Button {
                    renameText = account.name
                    renameTarget = account
                } label: { Label("重命名", systemImage: "pencil") }
                Button(role: .destructive) {
                    pendingDelete = account
                } label: { Label("删除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.tertiary)
                    .frame(width: 28, height: 30)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("加密账号备份")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(Theme.label)
            SecureField("备份口令（至少 6 位）", text: $passphrase)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surfaceAlt))
            HStack(spacing: 8) {
                Button {
                    exportBackup()
                } label: {
                    Label("导出加密备份", systemImage: "lock.doc.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.indigo))
                }
                .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                .disabled(vault.accounts.isEmpty || busy)

                Button {
                    showImporter = true
                } label: {
                    Label("导入备份", systemImage: "square.and.arrow.down.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(Theme.indigo)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.indigo.opacity(0.10)))
                }
                .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                .disabled(passphrase.count < 6 || busy)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func switchAccount(_ account: SavedAccount) {
        busy = true
        Task {
            await model.adoptSession(token: account.token, userId: account.userId.isEmpty ? nil : account.userId)
            await MainActor.run {
                vault.markActive(account.id)
                busy = false
                if model.isLoggedIn {
                    showToast("已切换到 \(account.name)")
                } else {
                    showToast("切换失败：凭证可能已过期")
                }
            }
        }
    }

    private func exportBackup() {
        do {
            let data = try AccountBackupCrypto.export(accounts: vault.accounts, passphrase: passphrase)
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd-HHmm"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ZEENO-AccountVault-\(fmt.string(from: Date())).zeenoaccount")
            try data.write(to: url, options: .atomic)
            shareURL = url
            passphrase = ""
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let imported = try AccountBackupCrypto.importAccounts(from: data, passphrase: passphrase)
            guard !imported.isEmpty else { throw AccountBackupCrypto.CryptoError.corrupt }
            for account in imported { merge(account) }
            passphrase = ""
            showToast("已导入 \(imported.count) 个账号")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func merge(_ account: SavedAccount) {
        // 通过保存当前 / 直接写入 Keychain 的方式批量合并由 Backup 专用入口处理
        AccountVaultBridge.merge(accounts: [account])
    }

    private func showToast(_ text: String) {
        withAnimation(Motion.spring) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if toast == text { withAnimation(Motion.quick) { toast = nil } }
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

/// 独立于视图生命周期的账号合并入口，避免导入时逐个触发 UI 刷新。
enum AccountVaultBridge {
    static func merge(accounts: [SavedAccount]) {
        guard !accounts.isEmpty else { return }
        let vault = AccountVault.shared
        var existing = vault.accounts
        for account in accounts {
            if let idx = existing.firstIndex(where: { $0.id == account.id }) {
                existing[idx] = account
            } else {
                existing.append(account)
            }
        }
        vault.replaceAllForImport(existing)
    }
}

private struct AccountActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
