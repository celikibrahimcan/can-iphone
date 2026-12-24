import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum HubError: LocalizedError, Equatable {
    case unreachable
    case unpaired
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unreachable: return "CAN'a ulaşamadım. Bilgisayar ve CAN açık mı, telefon aynı ağda mı (ya da Tailscale açık mı)?"
        case .unpaired: return "Bu telefonun bağlantısı kaldırılmış. Yeniden eşleştir."
        case .server(let text): return text
        }
    }
}

/// CAN Hub ile konuşan tek yer. Adresleri dener, çalışanı aklında tutar.
actor HubClient {
    private var pairing: Pairing
    private var base: String?
    private var lastOK = Date.distantPast
    private let session: URLSession

    init(pairing: Pairing) {
        self.pairing = pairing
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 40
        session = URLSession(configuration: c)
    }

    // MARK: eşleştirme

    static func pair(_ payload: PairPayload, name: String) async throws -> Pairing {
        let probe = HubClient(pairing: Pairing(token: "", urls: payload.urls, name: ""))
        let base = try await probe.findBase()
        let body = try JSONSerialization.data(withJSONObject: ["code": payload.code, "name": String(name.prefix(60)), "platform": "ios"])
        let data = try await probe.send(base: base, path: "/app/pair", method: "POST", body: body, type: "application/json", timeout: 20, pairing: true)
        let answer = try Self.decode(PairAnswer.self, data)
        return Pairing(token: answer.token, urls: Self.merge(payload.urls, answer.hub?.urls), name: answer.hub?.name ?? "Bilgisayar")
    }

    static func merge(_ old: [String], _ new: [String]?) -> [String] {
        var out: [String] = []
        for u in (new ?? []) + old where !out.contains(u) { out.append(u) }
        return Array(out.prefix(12))
    }

    // MARK: adres bulma

    /// Anahtarı göndermeden önce karşıdakinin CAN Hub olduğuna bakar: tanımadığı yola "Yok." der.
    /// (Başka bir ağda aynı adreste başka bir cihaz olabilir.)
    private func looksLikeHub(_ url: String) async -> Bool {
        guard let u = URL(string: url + "/telefon-yoklama") else { return false }
        var r = URLRequest(url: u)
        r.timeoutInterval = 5
        guard let (data, response) = try? await session.data(for: r),
              (response as? HTTPURLResponse)?.statusCode == 404,
              let f = try? JSONDecoder().decode(HubFailure.self, from: data) else { return false }
        return f.error == "Yok."
    }

    func findBase() async throws -> String {
        if let b = base, Date().timeIntervalSince(lastOK) < 20 { return b }
        let urls = pairing.urls
        let found = await withTaskGroup(of: String?.self) { group -> String? in
            for u in urls { group.addTask { await self.looksLikeHub(u) ? u : nil } }
            for await hit in group {
                if let hit = hit { group.cancelAll(); return hit }
            }
            return nil
        }
        guard let b = found else { base = nil; throw HubError.unreachable }
        base = b
        lastOK = Date()
        return b
    }

    // MARK: istek

    private func send(base b: String, path: String, method: String, body: Data?, type: String?, timeout: TimeInterval, pairing isPairing: Bool = false) async throws -> Data {
        guard let url = URL(string: b + path) else { throw HubError.unreachable }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.httpBody = body
        if let type = type { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        if !isPairing { r.setValue("Bearer " + pairing.token, forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: r)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            base = nil
            throw HubError.unreachable
        }
        lastOK = Date()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        let failure = try? JSONDecoder().decode(HubFailure.self, from: data)
        if status == 401 && !isPairing { throw HubError.unpaired }
        throw HubError.server(failure?.error ?? "Bir hata oldu (\(status)).")
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw HubError.server("CAN'ın cevabını okuyamadım. Uygulama ile CAN sürümü uyuşmuyor olabilir.") }
    }

    func get<T: Decodable>(_ path: String, as type: T.Type, timeout: TimeInterval = 25) async throws -> T {
        do {
            let b = try await findBase()
            return try Self.decode(type, try await send(base: b, path: path, method: "GET", body: nil, type: nil, timeout: timeout))
        } catch HubError.unreachable {
            // Ağ değişmiş olabilir; okumak zararsız, bir kez daha dene.
            let b = try await findBase()
            return try Self.decode(type, try await send(base: b, path: path, method: "GET", body: nil, type: nil, timeout: timeout))
        }
    }

    /// Gönderilen işler kendiliğinden tekrarlanmaz: iki kez yapılmasın.
    func post<T: Decodable>(_ path: String, _ json: [String: Any], as type: T.Type, timeout: TimeInterval = 40) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        let b = try await findBase()
        return try Self.decode(type, try await send(base: b, path: path, method: "POST", body: body, type: "application/json", timeout: timeout))
    }

    func upload<T: Decodable>(_ path: String, field: String, filename: String, mime: String, file: Data, fields: [String: String], as type: T.Type) async throws -> T {
        let mark = "can-" + UUID().uuidString
        var body = Data()
        for (k, v) in fields {
            body.append(Data("--\(mark)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        body.append(Data("--\(mark)\r\nContent-Disposition: form-data; name=\"\(field)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(mark)--\r\n".utf8))
        let b = try await findBase()
        return try Self.decode(type, try await send(base: b, path: path, method: "POST", body: body, type: "multipart/form-data; boundary=\(mark)", timeout: 180))
    }

    // MARK: CAN'ın işleri

    func overview() async throws -> Overview { try await get("/app/overview", as: Overview.self) }
    func updates(since: Int) async throws -> Updates { try await get("/app/updates?since=\(since)&wait=20&only=notice", as: Updates.self, timeout: 35) }
    func sessions() async throws -> [ChatSession] { try await get("/app/chat/sessions", as: SessionList.self).sessions }
    func messages(_ session: Int) async throws -> [ChatMessage] { try await get("/app/chat/sessions/\(session)/messages", as: MessageList.self).messages }

    func chat(_ text: String, session: Int?) async throws -> ChatStarted {
        var body: [String: Any] = ["text": text]
        if let s = session { body["sessionId"] = s }
        return try await post("/app/chat", body, as: ChatStarted.self)
    }

    func voice(_ wav: Data, session: Int?) async throws -> ChatStarted {
        try await upload("/app/chat/voice", field: "audio", filename: "ses.wav", mime: "audio/wav", file: wav, fields: session.map { ["sessionId": String($0)] } ?? [:], as: ChatStarted.self)
    }

    func photo(_ jpeg: Data, text: String, session: Int?) async throws -> ChatStarted {
        var f = ["text": text]
        if let s = session { f["sessionId"] = String(s) }
        return try await upload("/app/chat/upload", field: "file", filename: "foto.jpg", mime: "image/jpeg", file: jpeg, fields: f, as: ChatStarted.self)
    }

    /// Cevap dakikalar sürebilir; bağlantı kısa süre kopsa da beklemeyi bırakmaz.
    func answer(_ job: String) async throws -> ChatJob {
        var misses = 0
        while true {
            try Task.checkCancellation()
            do {
                let j = try await get("/app/chat/jobs/\(job)", as: ChatJobAnswer.self).job
                misses = 0
                if j.status != "running" { return j }
            } catch HubError.unreachable {
                misses += 1
                if misses > 10 { throw HubError.unreachable }
            }
            try await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    func plan(_ range: String) async throws -> Plan { try await get("/app/plan?range=\(range)", as: Plan.self) }
    func taskDone(_ id: Int) async throws { _ = try await post("/app/plan/tasks/\(id)/done", [:], as: Done.self) }
    func notices() async throws -> [Notice] { try await get("/app/notices?limit=50", as: NoticeList.self).notices }
    func approvals() async throws -> [Approval] { try await get("/app/approvals", as: ApprovalList.self).approvals }

    func decide(_ id: Int, approve: Bool, phrase: String?, code: String?) async throws -> Done {
        var body: [String: Any] = ["approve": approve]
        if let p = phrase, !p.isEmpty { body["confirmPhrase"] = p }
        if let c = code, !c.isEmpty { body["code"] = c }
        // Onaylanan iş o anda yapılır, uzun sürebilir.
        return try await post("/app/approvals/\(id)", body, as: Done.self, timeout: 180)
    }

    func status() async throws -> RemoteStatus { try await get("/app/remote/status", as: RemoteStatus.self) }
    func setAI(_ on: Bool) async throws -> String? { try await post("/app/remote/ai", ["on": on], as: Done.self, timeout: 120).message }
    func setStop(_ on: Bool) async throws -> String? { try await post("/app/remote/stop", ["on": on], as: Done.self).message }
    func glance() async throws -> Glance { try await get("/app/glance", as: Glance.self) }
    func lights(_ on: Bool) async throws { _ = try await post("/app/lights", ["on": on], as: Done.self) }
    func unpair() async throws { _ = try await post("/app/unpair", [:], as: Done.self) }
    func pages() async throws -> [WebPage] { try await get("/app/web/pages", as: WebPageList.self).pages }

    /// CAN'ın bir sayfasını uygulamanın içinde açacak tek kullanımlık adres.
    func pageURL(_ href: String) async throws -> URL {
        let t = try await post("/app/web/ticket", [:], as: WebTicket.self)
        let b = try await findBase()
        guard var c = URLComponents(string: b) else { throw HubError.unreachable }
        c.port = t.port
        c.path = "/enter"
        c.queryItems = [URLQueryItem(name: "t", value: t.ticket), URLQueryItem(name: "next", value: href)]
        guard let url = c.url else { throw HubError.unreachable }
        return url
    }
}
