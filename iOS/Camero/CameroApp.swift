import SwiftUI
import UIKit
import Vision
import AVFoundation
import VisionKit
import Network

@main
struct CameroApp: App {
    var body: some Scene { WindowGroup { Home().preferredColorScheme(.dark) } }
}

@MainActor
final class Model: ObservableObject {
    let link = Transport()
    let capture: Capture
    @Published var state = "Готово до підключення"
    @Published var detail = ""
    @Published var scanning = false
    @Published var code = ""
    @Published var paired = false
    @Published var dark = false
    private var pairing: Pairing?
    init() {
        capture = Capture(link: link)
        link.showCode = { [weak self] code in DispatchQueue.main.async { self?.code = code } }
        link.onStatus = { [weak self] text in DispatchQueue.main.async { self?.state = text } }
        capture.status = { [weak self] text in DispatchQueue.main.async { self?.detail = text } }
    }
    func scan(usb: Bool = false) async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            state = "Увімкніть доступ до камери в Параметрах"; return
        }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        if usb {
            pairing = Pairing(v: 2, hosts: [], secret: Data())
            paired = true
            resume()
            return
        }
        guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
            state = "Сканер недоступний. Перевірте обмеження камери."; return
        }
        scanning = true
    }
    func accept(_ string: String) {
        scanning = false
        guard let pair = try? JSONDecoder().decode(Pairing.self,from: Data(string.utf8)),
              pair.v == 1, pair.secret.count == 32, pair.hosts.count < 64,
              pair.hosts.allSatisfy({ host in
                  guard let ip = IPv4Address(host) else { return false }
                  let a = Array(ip.rawValue)
                  return a[0] == 10 || (a[0] == 172 && (16...31).contains(a[1])) || (a[0] == 192 && a[1] == 168)
              }) else { state = "Очікується QR-код Camero Studio"; return }
        pairing = pair
        paired = true
        resume()
    }
    func resume() {
        if let pairing {
            UIApplication.shared.isIdleTimerDisabled = true
            link.start(pairing)
        }
    }
    func pause() {
        link.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func stop() {
        pairing = nil
        paired = false
        dark = false
        pause()
        detail = ""
        state = "Передачу зупинено"
    }
}

struct Home: View {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase
    @State private var suspended = false
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.dark {
                Button("Показати керування") { model.dark = false }.foregroundStyle(.gray)
            } else {
                VStack(spacing: 20) {
                    Label("Camero",systemImage: "camera.aperture").font(.largeTitle.bold()).foregroundStyle(.mint)
                    Text(model.state).font(.headline)
                    if model.paired {
                        Preview(session:model.capture.session).aspectRatio(16/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:18))
                        Text(model.detail).foregroundStyle(.secondary)
                        Button("Затемнити екран") { model.dark = true }
                        Button("Зупинити",role:.destructive) { model.stop() }.buttonStyle(.bordered)
                    } else {
                        Text("Для USB запустіть Camero Studio на ПК, підключіть кабель і підтвердьте довіру до ПК. Для Wi-Fi відкрийте Camero Wi-Fi.").foregroundStyle(.secondary)
                        Button("Підключити через USB") { Task { await model.scan(usb: true) } }.buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                        Button("Wi-Fi · сканувати QR-код ПК") { Task { await model.scan() } }.buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                    }
                }.padding(24).multilineTextAlignment(.center)
            }
        }
        .alert("Код ПК: " + model.code, isPresented: Binding(get: { !model.code.isEmpty }, set: { if !$0 { model.code = "" } })) {
            Button("Коди однакові") { model.link.confirm(true) }
            Button("Відхилити",role: .cancel) { model.link.confirm(false) }
        } message: { Text("Дозвольте передачу лише якщо цей самий код показує Camero USB на вашому ПК.") }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            if ProcessInfo.processInfo.thermalState == .critical && model.paired {
                model.stop()
                model.state = "Передачу зупинено через перегрів. Дайте телефону охолонути."
            } else if ProcessInfo.processInfo.thermalState == .serious && model.paired {
                model.detail = "Телефон нагрівається. Зменште роздільність або FPS на ПК."
            }
        }
        .sheet(isPresented:$model.scanning) {
            Scanner { value in model.accept(value) } failed: { error in model.scanning = false;model.state = error }
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { suspended = true;model.pause() }
            else if phase == .active && suspended { suspended = false;model.resume() }
        }
    }
}

struct Scanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let failed: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.balanced,recognizesMultipleItems:false)
        scanner.delegate = context.coordinator
        DispatchQueue.main.async {
            do { try scanner.startScanning() } catch { failed(error.localizedDescription) }
        }
        return scanner
    }
    func updateUIViewController(_ uiViewController: DataScannerViewController,context:Context) {}
    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        var done = false
        init(_ found:@escaping (String)->Void) { self.found = found }
        func dataScanner(_ dataScanner: DataScannerViewController,didAdd addedItems:[RecognizedItem],allItems:[RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let payload = code.payloadStringValue {
                    done = true
                    dataScanner.stopScanning()
                    found(payload)
                    return
                }
            }
        }
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
}
struct Preview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.videoGravity = .resizeAspectFill
        layer.session = session
        return view
    }
    func updateUIView(_ uiView: PreviewView,context: Context) {}
}

