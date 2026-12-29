import CoreNFC
import Foundation
import SwiftUI

struct NFCCard: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var uid: String
    var addedAt: Date
}

/// 本机保存的 NFC 感应卡（只保存 UID，不读写卡片内容，也不上传）。
final class NFCCardStore: ObservableObject {
    static let shared = NFCCardStore()
    private let key = "zeeno.nfc.cards.v1"
    @Published private(set) var cards: [NFCCard] = []

    private init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([NFCCard].self, from: data) else { return }
        cards = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(cards) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func add(uid: String, name: String) {
        let normalized = uid.uppercased()
        if let index = cards.firstIndex(where: { $0.uid == normalized }) {
            cards[index].name = name
        } else {
            cards.append(NFCCard(id: UUID().uuidString, name: name, uid: normalized, addedAt: Date()))
        }
        persist()
    }

    func rename(id: String, name: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].name = name
        persist()
    }

    func remove(id: String) {
        cards.removeAll { $0.id == id }
        persist()
    }

    func card(for uid: String) -> NFCCard? {
        cards.first { $0.uid == uid.uppercased() }
    }
}

/// CoreNFC 标签读取：只读取 UID，用于“一碰解锁”的本地校验。
final class NFCTagCoordinator: NSObject, ObservableObject, NFCTagReaderSessionDelegate {
    @Published var isScanning = false
    @Published var lastError: String?

    private var session: NFCTagReaderSession?
    private var onUID: ((String) -> Void)?

    var isAvailable: Bool { NFCTagReaderSession.readingAvailable }

    func begin(prompt: String, onUID: @escaping (String) -> Void) {
        lastError = nil
        guard isAvailable else {
            lastError = "当前设备不支持 NFC 标签读取，或系统未授权（需设备有 NFC 且签名包含 NFC 权限）。"
            return
        }
        self.onUID = onUID
        session = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693, .iso18092], delegate: self, queue: nil)
        session?.alertMessage = prompt
        session?.begin()
        isScanning = true
    }

    func cancel() {
        session?.invalidate()
        session = nil
        isScanning = false
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        let nfcError = error as? NFCReaderError
        if nfcError?.code != .readerSessionInvalidationErrorUserCanceled {
            DispatchQueue.main.async { self.lastError = error.localizedDescription }
        }
        DispatchQueue.main.async {
            self.isScanning = false
            self.session = nil
        }
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        guard tags.count == 1 else {
            session.alertMessage = "检测到多张卡片，请只靠近一张卡"
            session.restartPolling()
            return
        }
        session.connect(to: tag) { [weak self] error in
            guard let self else { return }
            if error != nil {
                session.alertMessage = "读卡失败，请重试"
                session.restartPolling()
                return
            }
            let uid: String
            switch tag {
            case .miFare(let mifare):
                uid = mifare.identifier.hexString
            case .iso7816(let iso):
                uid = iso.identifier.hexString
            case .iso15693(let iso):
                uid = iso.identifier.hexString
            case .feliCa(let felica):
                uid = felica.currentIDm.hexString
            @unknown default:
                uid = ""
            }
            guard !uid.isEmpty else {
                session.alertMessage = "未读到卡片 UID"
                session.invalidate()
                return
            }
            session.alertMessage = "已读取卡片"
            session.invalidate()
            DispatchQueue.main.async {
                self.isScanning = false
                self.session = nil
                NFCCardStore.shared.add(uid: uid, name: "NFC 卡 \(uid.suffix(4))")
                self.onUID?(uid)
            }
        }
    }
}

private extension Data {
    var hexString: String {
        map { String(format: "%02X", $0) }.joined()
    }
}
