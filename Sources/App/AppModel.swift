import Foundation
import Security
import SwiftUI
import UIKit

/// Eşleştirme anahtarı iPhone'un Anahtar Zinciri'nde durur.
enum KeyStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "can-telefon",
        kSecAttrAccount as String: "eslesme",
    ]

    static func load() -> Pairing? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    static func save(_ p: Pairing?) {
        SecItemDelete(query as CFDictionary)
        guard let p = p, let data = try? JSONEncoder().encode(p) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var pairing: Pairing?
    @Published var client: HubClient?
    @Published var online: Bool?
    @Published var approvalCount = 0
    @Published var noticeStamp = 0
    @Published var notice: String?

    init() {
        if let p = KeyStore.load() {
            pairing = p
            client = HubClient(pairing: p)
        }
    }

    func pair(_ payload: PairPayload) async throws {
        let p = try await HubClient.pair(payload, name: UIDevice.current.name)
        KeyStore.save(p)
        client = HubClient(pairing: p)
        pairing = p
        notice = nil
    }

    func forget() {
        KeyStore.save(nil)
        client = nil
        pairing = nil
        online = nil
        approvalCount = 0
    }

    /// Hata yazısı; bağlantı kaldırıldıysa eşleştirme ekranına döner. İptaller gösterilmez.
    func explain(_ error: Error) -> String? {
        if error is CancellationError { return nil }
        if let e = error as? HubError, e == .unpaired {
            notice = e.errorDescription
            forget()
            return nil
        }
        return error.localizedDescription
    }

    func refresh() async {
        guard let c = client else { return }
        do {
            let o = try await c.overview()
            online = true
            approvalCount = o.approvals ?? 0
            if var p = pairing {
                let urls = HubClient.merge(p.urls, o.hub?.urls)
                if urls != p.urls {
                    p.urls = urls
                    KeyStore.save(p)
                    pairing = p
                }
            }
        } catch {
            if case HubError.unreachable = error { online = false }
            _ = explain(error)
        }
    }

    /// Uygulama ekrandayken CAN'dan haber bekler.
    func listen() async {
        var seq = 0
        while !Task.isCancelled, let c = client {
            await refresh()
            guard online == true else {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            do {
                let u = try await c.updates(since: seq)
                if (u.items ?? []).contains(where: { $0.type == "notice" }) { noticeStamp += 1 }
                seq = u.seq
            } catch {
                _ = explain(error)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }
}
