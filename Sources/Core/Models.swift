import Foundation

/// Veritabanı kimlikleri bazen sayı, bazen yazı gelir.
struct FlexInt: Codable, Hashable {
    let value: Int
    init(_ v: Int) { value = v }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i; return }
        if let s = try? c.decode(String.self), let i = Int(s) { value = i; return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Sayı bekleniyordu")
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

/// Bilgisayardaki kare kodun içi.
struct PairPayload: Codable, Equatable {
    let can: Int
    let urls: [String]
    let code: String
    let role: String?

    static func parse(_ text: String) -> PairPayload? {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let p = try? JSONDecoder().decode(PairPayload.self, from: data),
              p.can == 1, !p.code.isEmpty, p.role == nil || p.role == "phone" else { return nil }
        let good = p.urls.filter { u in
            guard let x = URL(string: u) else { return false }
            return (x.scheme == "http" || x.scheme == "https") && x.host != nil
        }
        return good.isEmpty ? nil : PairPayload(can: 1, urls: good, code: p.code, role: p.role)
    }
}

struct HubInfo: Codable { let name: String?; let version: String?; let urls: [String]? }
struct PairAnswer: Codable { let token: String; let hub: HubInfo? }
struct Pairing: Codable { var token: String; var urls: [String]; var name: String }

struct Overview: Codable { let hub: HubInfo?; let approvals: Int?; let seq: Int? }

struct UpdateItem: Codable { let type: String }
struct Updates: Codable { let seq: Int; let reset: Bool?; let items: [UpdateItem]? }

struct ChatSession: Codable { let id: FlexInt; let title: String? }
struct SessionList: Codable { let sessions: [ChatSession] }
struct ChatFile: Codable { let name: String? }
struct ChatMessage: Codable {
    let id: FlexInt?
    let role: String
    let text: String?
    let files: [ChatFile]?
}
struct MessageList: Codable { let messages: [ChatMessage] }
struct ChatStarted: Codable { let jobId: String; let sessionId: FlexInt?; let heard: String? }
struct ChatJob: Codable { let status: String; let reply: String?; let sessionId: FlexInt? }
struct ChatJobAnswer: Codable { let job: ChatJob }

struct PlanTask: Codable { let id: FlexInt; let title: String }
struct Plan: Codable { let text: String; let tasks: [PlanTask] }

struct Notice: Codable { let id: Int; let at: String?; let source: String?; let urgent: Bool?; let text: String }
struct NoticeList: Codable { let notices: [Notice]; let last: Int? }

struct ApprovalMail: Codable { let to: String?; let subject: String?; let body: String? }
struct Approval: Codable {
    let id: Int
    let title: String
    let riskLevel: String?
    let riskText: String?
    let consequence: String?
    let reason: String?
    let requestedBy: String?
    let expired: Bool?
    let minutesLeft: Int?
    let taintText: String?
    let undo: String?
    let needsPhrase: Bool?
    let confirmPhrase: String?
    let needsCode: Bool?
    let preview: String?
    let email: ApprovalMail?
}
struct ApprovalList: Codable { let approvals: [Approval] }

struct RemoteStatus: Codable {
    struct AI: Codable { let paused: Bool }
    struct Stop: Codable { let active: Bool }
    let text: String
    let ai: AI
    let stop: Stop
}
struct Glance: Codable {
    struct Lights: Codable { let count: Int; let on: Bool }
    let lights: Lights?
}

struct WebPage: Codable { let id: String; let label: String; let href: String; let group: String? }
struct WebPageList: Codable { let pages: [WebPage] }
struct WebTicket: Codable { let ticket: String; let port: Int }

struct Done: Codable { let ok: Bool; let message: String? }
struct HubFailure: Codable { let error: String?; let code: String? }
