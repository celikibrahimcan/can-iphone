import AVFoundation
import PhotosUI
import SwiftUI

struct Bubble: Identifiable {
    let id = UUID()
    let mine: Bool
    let text: String
}

@MainActor
final class Recorder: ObservableObject {
    @Published var recording = false
    private var recorder: AVAudioRecorder?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("can-ses.wav")

    func start() async -> String? {
        let audio = AVAudioSession.sharedInstance()
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            audio.requestRecordPermission { c.resume(returning: $0) }
        }
        guard ok else { return "Mikrofon izni kapalı. iPhone Ayarlar › CAN'dan aç." }
        do {
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try audio.setActive(true)
            let r = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            guard r.record(forDuration: 120) else { return "Kayıt başlamadı." }
            recorder = r
            recording = true
            return nil
        } catch { return "Kayıt başlamadı: \(error.localizedDescription)" }
    }

    func stop() -> Data? {
        recorder?.stop()
        recorder = nil
        recording = false
        let data = try? Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        return data
    }
}

struct ChatView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var recorder = Recorder()
    @AppStorage("sohbet") private var savedSession = 0
    @AppStorage("sesliCevap") private var speakAnswers = true
    @State private var bubbles: [Bubble] = []
    @State private var draft = ""
    @State private var busy = false
    @State private var error: String?
    @State private var picked: PhotosPickerItem?
    @State private var showSessions = false
    @State private var speaker = AVSpeechSynthesizer()

    private var session: Int? { savedSession > 0 ? savedSession : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.online == false {
                    Text("CAN'a ulaşamıyorum").font(.footnote).frame(maxWidth: .infinity).padding(6).background(Color.orange.opacity(0.25))
                }
                messages
                Trouble(text: error).padding(.horizontal)
                composer
            }
            .navigationTitle("CAN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSessions = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel("Sohbetler").disabled(busy)
                }
            }
            .sheet(isPresented: $showSessions) {
                SessionsSheet { id in
                    savedSession = id
                    showSessions = false
                    Task { await load() }
                }
            }
            .task { await load() }
            .onChange(of: picked) { item in
                guard let item = item else { return }
                picked = nil
                Task { await sendPhoto(item) }
            }
        }
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if bubbles.isEmpty && !busy {
                        Text("Yaz ya da mikrofona basıp konuş.").foregroundColor(.secondary).padding(.top, 60)
                    }
                    ForEach(bubbles) { BubbleRow(bubble: $0) }
                    if busy {
                        HStack { ProgressView(); Text("CAN düşünüyor…").foregroundColor(.secondary); Spacer() }
                    }
                    Color.clear.frame(height: 1).id("son")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: bubbles.count) { _ in withAnimation { proxy.scrollTo("son", anchor: .bottom) } }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            if recorder.recording {
                Label("Dinliyorum… bitince gönder", systemImage: "waveform").foregroundColor(.red)
                Spacer()
                Button { _ = recorder.stop() } label: { Image(systemName: "trash").font(.title2) }.accessibilityLabel("Kaydı sil")
            } else {
                PhotosPicker(selection: $picked, matching: .images) { Image(systemName: "photo").font(.title2) }
                    .accessibilityLabel("Fotoğraf gönder")
                TextField("CAN'a yaz", text: $draft, axis: .vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
            }
            Button(action: mainButton) {
                Image(systemName: draft.isEmpty && !recorder.recording ? "mic.circle.fill" : "arrow.up.circle.fill").font(.title)
            }
            .accessibilityLabel(draft.isEmpty && !recorder.recording ? "Konuş" : "Gönder")
        }
        .padding()
        .disabled(busy)
    }

    private func mainButton() {
        error = nil
        if recorder.recording {
            guard let wav = recorder.stop(), let c = model.client else { return }
            Task { await run(shown: nil, spoken: true) { try await c.voice(wav, session: session) } }
            return
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            speaker.stopSpeaking(at: .immediate)
            Task { error = await recorder.start() }
            return
        }
        guard let c = model.client else { return }
        draft = ""
        Task {
            let sent = await run(shown: text, spoken: false) { try await c.chat(text, session: session) }
            if !sent && draft.isEmpty { draft = text }
        }
    }

    private func sendPhoto(_ item: PhotosPickerItem) async {
        guard let c = model.client,
              let raw = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: raw), let jpeg = Self.small(image) else {
            error = "Fotoğrafı okuyamadım."
            return
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        await run(shown: text.isEmpty ? "📷 Fotoğraf" : "📷 " + text, spoken: false) { try await c.photo(jpeg, text: text, session: session) }
    }

    private static func small(_ image: UIImage) -> Data? {
        let k = min(1, 2000 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.8)
    }

    /// Mesajı gönderir, cevabı bekler. Dönüş: mesaj CAN'a ulaştı mı?
    @discardableResult
    private func run(shown: String?, spoken: Bool, _ start: () async throws -> ChatStarted) async -> Bool {
        guard let c = model.client else { return false }
        busy = true
        defer { busy = false }
        if let s = shown { bubbles.append(Bubble(mine: true, text: s)) }
        var sent = false
        do {
            let job = try await start()
            sent = true
            if let id = job.sessionId?.value { savedSession = id }
            if let heard = job.heard { bubbles.append(Bubble(mine: true, text: "🎙 " + heard)) }
            let answer = try await c.answer(job.jobId)
            let text = answer.reply ?? "Cevap boş geldi."
            bubbles.append(Bubble(mine: false, text: text))
            if spoken && speakAnswers { say(text) }
        } catch {
            if !sent, shown != nil, let last = bubbles.last, last.mine { bubbles.removeLast() }
            self.error = model.explain(error)
        }
        await model.refresh()
        return sent
    }

    private func say(_ text: String) {
        let plain = text.replacingOccurrences(of: "[*_#`>]", with: "", options: .regularExpression)
        let u = AVSpeechUtterance(string: plain)
        u.voice = AVSpeechSynthesisVoice(language: "tr-TR")
        speaker.speak(u)
    }

    private func load() async {
        guard let c = model.client, !busy else { return }
        do {
            if session == nil, let first = try await c.sessions().first { savedSession = first.id.value }
            guard let id = session else { return }
            let list = try await c.messages(id)
            guard !busy else { return }
            bubbles = list.compactMap { m in
                let names = (m.files ?? []).compactMap { $0.name }.map { "📎 " + $0 }
                let text = ([m.text ?? ""] + names).filter { !$0.isEmpty }.joined(separator: "\n")
                return text.isEmpty ? nil : Bubble(mine: m.role == "user", text: text)
            }
            error = nil
        } catch { self.error = model.explain(error) }
    }
}

struct BubbleRow: View {
    let bubble: Bubble

    private var rich: AttributedString {
        let o = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: bubble.text, options: o)) ?? AttributedString(bubble.text)
    }

    var body: some View {
        HStack {
            if bubble.mine { Spacer(minLength: 40) }
            Text(rich)
                .textSelection(.enabled)
                .padding(12)
                .background(bubble.mine ? Color.teal.opacity(0.25) : Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if !bubble.mine { Spacer(minLength: 40) }
        }
    }
}

struct SessionsSheet: View {
    let pick: (Int) -> Void
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var list: [ChatSession] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Trouble(text: error)
                ForEach(list, id: \.id) { s in
                    Button(s.title ?? "Sohbet") { pick(s.id.value) }
                }
            }
            .navigationTitle("Sohbetler")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } } }
            .task {
                guard let c = model.client else { return }
                do { list = try await c.sessions() } catch { self.error = model.explain(error) }
            }
        }
    }
}
