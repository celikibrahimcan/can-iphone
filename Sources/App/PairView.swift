import AVFoundation
import SwiftUI

struct PairView: View {
    @EnvironmentObject var model: AppModel
    @State private var scanning = false
    @State private var busy = false
    @State private var pasted = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Bilgisayarda CAN'ı aç, **Ayarlar › Cihazlar › Telefon bağla**'ya bas. Çıkan kare kodu buradan okut.")
                    Button {
                        error = nil
                        scanning = true
                    } label: { Label("Kodu okut", systemImage: "qrcode.viewfinder") }
                    .disabled(busy)
                    if busy { ProgressView("Bağlanıyorum…") }
                    Trouble(text: error ?? model.notice)
                } footer: {
                    Text("Kod 5 dakika geçerli. iPhone yerel ağ izni isterse İzin Ver'e bas, sonra yeni bir kodla tekrar dene.")
                }
                Section("Kamera okumazsa") {
                    TextField("Kodun içindeki yazıyı yapıştır", text: $pasted, axis: .vertical)
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Bağlan") { connect(pasted) }.disabled(pasted.isEmpty || busy)
                }
            }
            .navigationTitle("CAN'a bağlan")
            .sheet(isPresented: $scanning) {
                ScannerSheet { text in
                    scanning = false
                    connect(text)
                }
            }
        }
    }

    private func connect(_ text: String) {
        guard let payload = PairPayload.parse(text) else {
            error = "Bu, CAN'ın telefon kodu değil."
            return
        }
        busy = true
        error = nil
        Task {
            do { try await model.pair(payload) } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

struct ScannerSheet: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var allowed: Bool?

    var body: some View {
        NavigationStack {
            Group {
                if allowed == true {
                    Scanner(onCode: onCode).ignoresSafeArea()
                } else if allowed == false {
                    Text("Kamera izni kapalı. iPhone Ayarlar › CAN'dan aç.").padding()
                } else {
                    ProgressView()
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            .task { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        }
    }
}

struct Scanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onCode = onCode
        return c
    }
    func updateUIViewController(_ controller: ScannerController, context: Context) {}
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let capture = AVCaptureSession()
    private let queue = DispatchQueue(label: "can.kamera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), capture.canAddInput(input) else { return }
        capture.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard capture.canAddOutput(output) else { return }
        capture.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: capture)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
        let running = capture
        queue.async { running.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let running = capture
        queue.async { running.stopRunning() }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !finished, let code = objects.first as? AVMetadataMachineReadableCodeObject, let text = code.stringValue else { return }
        finished = true
        onCode?(text)
    }
}
