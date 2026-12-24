import SwiftUI
import WebKit

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var range = "today"
    @State private var plan: Plan?
    @State private var notices: [Notice] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Trouble(text: error)
                Section {
                    Picker("Aralık", selection: $range) {
                        Text("Bugün").tag("today")
                        Text("Yarın").tag("tomorrow")
                        Text("Hafta").tag("week")
                    }
                    .pickerStyle(.segmented)
                    if let p = plan { Text(p.text).textSelection(.enabled) }
                }
                if let tasks = plan?.tasks, !tasks.isEmpty {
                    Section("Yapılacaklar") {
                        ForEach(tasks, id: \.id) { t in
                            Button { finish(t) } label: { Label(t.title, systemImage: "circle") }.foregroundColor(.primary)
                        }
                    }
                }
                Section("CAN'dan haberler") {
                    if notices.isEmpty { Text("Henüz haber yok.").foregroundColor(.secondary) }
                    ForEach(notices, id: \.id) { n in
                        Text(n.text).fontWeight(n.urgent == true ? .semibold : .regular).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Bugün")
            .refreshable { await load() }
            .task(id: "\(range)-\(model.noticeStamp)") { await load() }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            let wanted = range
            let p = try await c.plan(wanted)
            if wanted == range { plan = p }
            notices = try await c.notices()
            error = nil
        } catch { self.error = model.explain(error) }
    }

    private func finish(_ t: PlanTask) {
        guard let c = model.client else { return }
        Task {
            do { try await c.taskDone(t.id.value) } catch { self.error = model.explain(error); return }
            await load()
        }
    }
}

struct ApprovalsView: View {
    @EnvironmentObject var model: AppModel
    @State private var list: [Approval] = []
    @State private var loaded = false
    @State private var failure: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Trouble(text: error)
                Trouble(text: failure)
                if loaded && list.isEmpty { Text("Bekleyen onay yok.").foregroundColor(.secondary) }
                ForEach(list, id: \.id) { a in
                    ApprovalCard(approval: a, failed: { failure = $0 }, done: { await load() })
                }
            }
            .navigationTitle("Onaylar")
            .refreshable { await load() }
            .task(id: model.approvalCount) { await load() }
            .onAppear { Task { await load() } }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            list = try await c.approvals()
            loaded = true
            error = nil
        } catch { self.error = model.explain(error) }
    }
}

struct ApprovalCard: View {
    let approval: Approval
    let failed: (String) -> Void
    let done: () async -> Void
    @EnvironmentObject var model: AppModel
    @State private var phrase = ""
    @State private var code = ""
    @State private var busy = false
    @State private var sure = false
    @State private var error: String?

    private var ready: Bool {
        !busy && approval.expired != true
            && (approval.needsPhrase != true || !phrase.isEmpty)
            && (approval.needsCode != true || code.count == 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(approval.title).font(.headline)
            HStack {
                Text(approval.riskText ?? "").foregroundColor(approval.riskLevel == "high" ? .red : .secondary)
                if approval.expired == true { Text("Süresi doldu") } else if let m = approval.minutesLeft { Text("\(m) dk kaldı") }
            }
            .font(.caption)
            if let t = approval.taintText { Label(t, systemImage: "exclamationmark.triangle").font(.footnote).foregroundColor(.orange) }
            if let r = approval.reason { Text(r).font(.subheadline) }
            if let m = approval.email {
                Text("Kime: \(m.to ?? "")\nKonu: \(m.subject ?? "")\n\n\(m.body ?? "")").font(.footnote).textSelection(.enabled)
            } else if let p = approval.preview {
                DisclosureGroup("Ayrıntı") { Text(p).font(.system(.footnote, design: .monospaced)).textSelection(.enabled) }
            }
            if let u = approval.undo { Text(u).font(.caption).foregroundColor(.secondary) }
            if approval.needsPhrase == true {
                Text("Onaylamak için şunu yaz: \(approval.confirmPhrase ?? "")").font(.footnote)
                TextField("Onay sözü", text: $phrase).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            }
            if approval.needsCode == true {
                TextField("Doğrulama uygulamasındaki 6 haneli kod", text: $code).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
            }
            Trouble(text: error)
            HStack {
                Button("Reddet", role: .destructive) { answer(false) }.buttonStyle(.bordered).disabled(busy)
                Spacer()
                if busy { ProgressView() }
                Button("Onayla") {
                    if approval.riskLevel == "high" { sure = true } else { answer(true) }
                }
                .buttonStyle(.borderedProminent).disabled(!ready)
            }
        }
        .padding(.vertical, 6)
        .confirmationDialog("Yüksek riskli bir iş. Yapılsın mı?", isPresented: $sure, titleVisibility: .visible) {
            Button("Evet, yap", role: .destructive) { answer(true) }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private func answer(_ yes: Bool) {
        guard let c = model.client else { return }
        busy = true
        error = nil
        Task {
            do {
                let result = try await c.decide(approval.id, approve: yes, phrase: phrase, code: code)
                await model.refresh()
                // İş onaylandı ama yapılamadıysa kart kaybolmadan önce söyle.
                if !result.ok { failed(result.message ?? "İş yapılamadı.") }
                await done()
            } catch { self.error = model.explain(error) }
            busy = false
        }
    }
}

struct OpenPage: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}

struct PagesView: View {
    @EnvironmentObject var model: AppModel
    @State private var pages: [WebPage] = []
    @State private var open: OpenPage?
    @State private var error: String?

    private var groups: [String] {
        var out: [String] = []
        for p in pages where !out.contains(p.group ?? "Diğer") { out.append(p.group ?? "Diğer") }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                Trouble(text: error)
                ForEach(groups, id: \.self) { g in
                    Section(g) {
                        ForEach(pages.filter { ($0.group ?? "Diğer") == g }, id: \.href) { p in
                            Button(p.label) { show(p) }.foregroundColor(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Sayfalar")
            .refreshable { await load() }
            .task { await load() }
            .fullScreenCover(item: $open) { page in
                NavigationStack {
                    WebScreen(url: page.url)
                        .navigationTitle(page.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { open = nil } } }
                }
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            pages = try await c.pages()
            error = nil
        } catch { self.error = model.explain(error) }
    }

    private func show(_ p: WebPage) {
        guard let c = model.client else { return }
        Task {
            do { open = OpenPage(title: p.label, url: try await c.pageURL(p.href)) } catch { self.error = model.explain(error) }
        }
    }
}

/// CAN'ın kendi sayfası. Başka sitelere giden bağlantılar Safari'de açılır.
struct WebScreen: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Guide { Guide(host: url.host) }

    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = context.coordinator
        v.uiDelegate = context.coordinator
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: url))
        return v
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Guide: NSObject, WKNavigationDelegate, WKUIDelegate {
        let host: String?
        init(host: String?) { self.host = host }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let u = action.request.url else { decisionHandler(.cancel); return }
            let main = action.targetFrame?.isMainFrame ?? true
            if main, u.scheme == "http" || u.scheme == "https", u.host != host {
                UIApplication.shared.open(u)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}

struct MoreView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("sesliCevap") private var speakAnswers = true
    @AppStorage("sohbet") private var savedSession = 0
    @State private var status: RemoteStatus?
    @State private var lights: Glance.Lights?
    @State private var message: String?
    @State private var error: String?
    @State private var busy = false
    @State private var leaving = false

    var body: some View {
        NavigationStack {
            List {
                Trouble(text: error)
                if let m = message { Text(m) }
                if let l = lights, l.count > 0 {
                    Section("Işıklar") {
                        Button(l.on ? "Hepsini kapat" : "Hepsini aç") { act { c in try await c.lights(!l.on); return nil } }
                    }
                }
                if let s = status {
                    Section("Bilgisayar") {
                        Text(s.text).font(.subheadline).textSelection(.enabled)
                        Button(s.ai.paused ? "Yapay zekâyı başlat" : "Yapay zekâyı durdur") { act { c in try await c.setAI(s.ai.paused) } }
                        Button(s.stop.active ? "Otomatik işleri sürdür" : "Otomatik işleri durdur", role: s.stop.active ? nil : .destructive) {
                            act { c in try await c.setStop(!s.stop.active) }
                        }
                    }
                }
                Section("Bu telefon") {
                    Toggle("Sesli mesajıma sesli cevap ver", isOn: $speakAnswers)
                    LabeledContent("Bağlı bilgisayar", value: model.pairing?.name ?? "")
                    Button("Bağlantıyı kaldır", role: .destructive) { leaving = true }
                }
            }
            .disabled(busy)
            .navigationTitle("Daha")
            .refreshable { await load() }
            .task { await load() }
            .confirmationDialog("Yeniden bağlanmak için kare kodu tekrar okutman gerekir.", isPresented: $leaving, titleVisibility: .visible) {
                Button("Bağlantıyı kaldır", role: .destructive) { leave() }
                Button("Vazgeç", role: .cancel) {}
            }
        }
    }

    private func load() async {
        guard let c = model.client else { return }
        do {
            status = try await c.status()
            lights = try await c.glance().lights
            error = nil
        } catch { self.error = model.explain(error) }
    }

    private func act(_ work: @escaping (HubClient) async throws -> String?) {
        guard let c = model.client else { return }
        busy = true
        message = nil
        Task {
            do {
                message = try await work(c)
                await load()
            } catch { self.error = model.explain(error) }
            busy = false
        }
    }

    private func leave() {
        let c = model.client
        savedSession = 0
        Task {
            // Bilgisayar kapalıysa bile bu telefondaki anahtar silinir.
            try? await c?.unpair()
            model.forget()
        }
    }
}
