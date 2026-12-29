import CryptoKit
import Foundation

/// 多账号与加密账号备份。只保存极核 Bearer token / userId（不含密码、Cookie），
/// 账号库本身写入 Keychain；导出的备份文件用用户口令派生的密钥做 AES-GCM 加密。
struct SavedAccount: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var phoneTail: String
    var token: String
    var userId: String
    let createdAt: Date
    var lastUsedAt: Date
}

final class AccountVault: ObservableObject {
    static let shared = AccountVault()
    static let activeAccountKey = "zeeno.active.account.id"

    @Published private(set) var accounts: [SavedAccount] = []
    @Published var activeId: String?

    private init() {
        load()
        activeId = UserDefaults.standard.string(forKey: Self.activeAccountKey)
    }

    var activeAccount: SavedAccount? {
        guard let activeId else { return nil }
        return accounts.first { $0.id == activeId }
    }

    func saveCurrent(name: String? = nil) -> SavedAccount? {
        let client = ZeehoClient.shared
        guard let token = client.token, !token.isEmpty else { return nil }
        let uid = client.userId ?? ""
        let accountId = uid.isEmpty ? Self.fingerprint(token) : uid
        let now = Date()
        if let idx = accounts.firstIndex(where: { $0.id == accountId || Self.fingerprint($0.token) == Self.fingerprint(token) }) {
            accounts[idx].token = token
            accounts[idx].userId = uid
            accounts[idx].lastUsedAt = now
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                accounts[idx].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            activeId = accounts[idx].id
            persist()
            return accounts[idx]
        }
        let display = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "极核账号 \(accounts.count + 1)"
        let account = SavedAccount(
            id: accountId,
            name: display,
            phoneTail: Self.phoneTail(from: token),
            token: token,
            userId: uid,
            createdAt: now,
            lastUsedAt: now
        )
        accounts.append(account)
        activeId = account.id
        persist()
        return account
    }

    func rename(_ account: SavedAccount, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[idx].name = trimmed
        persist()
    }

    func markActive(_ id: String) {
        activeId = id
        UserDefaults.standard.set(id, forKey: Self.activeAccountKey)
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[idx].lastUsedAt = Date()
        persist()
    }

    func remove(_ account: SavedAccount) {
        accounts.removeAll { $0.id == account.id }
        if activeId == account.id {
            activeId = nil
            UserDefaults.standard.removeObject(forKey: Self.activeAccountKey)
        }
        persist()
    }

    /// 仅供导入备份时一次性替换账号列表。
    func replaceAllForImport(_ list: [SavedAccount]) {
        accounts = list
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(accounts) {
            KeychainStore.shared.setData(data, for: .accountVault)
        }
    }

    private func load() {
        guard let data = KeychainStore.shared.data(for: .accountVault),
              let decoded = try? JSONDecoder().decode([SavedAccount].self, from: data) else { return }
        accounts = decoded
    }

    static func fingerprint(_ token: String) -> String {
        let digest = SHA256.hash(data: Data(token.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func phoneTail(from token: String) -> String {
        if let expiry = TokenRenewal.expiration(from: token) {
            return "凭证至 \(Self.shortDate.string(from: expiry))"
        }
        return "云端 Bearer 凭证"
    }

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

/// 加密账号备份：口令 + 随机盐 → 迭代 SHA-256 派生 256-bit 密钥 → AES-GCM。
enum AccountBackupCrypto {
    struct Envelope: Codable {
        let magic: String
        let version: Int
        let salt: Data
        let sealed: Data
    }

    enum CryptoError: LocalizedError {
        case emptyPassphrase
        case badFile
        case wrongPassphrase
        case corrupt

        var errorDescription: String? {
            switch self {
            case .emptyPassphrase: return "请输入至少 6 位备份口令"
            case .badFile: return "不是 ZEENO 账号备份文件"
            case .wrongPassphrase: return "口令错误，或备份文件已损坏"
            case .corrupt: return "解密后的账号数据无法解析"
            }
        }
    }

    static func export(accounts: [SavedAccount], passphrase: String) throws -> Data {
        guard passphrase.count >= 6 else { throw CryptoError.emptyPassphrase }
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        let plain = try JSONEncoder().encode(accounts)
        let sealed = try AES.GCM.seal(plain, using: key).combined ?? Data()
        let envelope = Envelope(magic: "ZEENO-ACCOUNT-VAULT", version: 1, salt: salt, sealed: sealed)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func importAccounts(from data: Data, passphrase: String) throws -> [SavedAccount] {
        guard passphrase.count >= 6 else { throw CryptoError.emptyPassphrase }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.magic == "ZEENO-ACCOUNT-VAULT", envelope.version == 1 else {
            throw CryptoError.badFile
        }
        let key = try deriveKey(passphrase: passphrase, salt: envelope.salt)
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(combined: envelope.sealed)
        } catch {
            throw CryptoError.badFile
        }
        do {
            let plain = try AES.GCM.open(box, using: key)
            return try JSONDecoder().decode([SavedAccount].self, from: plain)
        } catch {
            throw CryptoError.wrongPassphrase
        }
    }

    private static func deriveKey(passphrase: String, salt: Data) throws -> SymmetricKey {
        guard passphrase.count >= 6 else { throw CryptoError.emptyPassphrase }
        var material = Data(passphrase.utf8) + salt
        for _ in 0..<20_000 {
            let digest = SHA256.hash(data: material)
            material = Data(digest) + salt
        }
        return SymmetricKey(data: material.prefix(32))
    }
}
