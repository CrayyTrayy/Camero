import SwiftUI
import UIKit
import AVFoundation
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
    @Published var mode: LinkMode = .auto
    @Published var code = ""
    @Published var paired = false
    @Published var dark = false
    init() {
        capture = Capture(link: link)
        link.showCode = { [weak self] code in DispatchQueue.main.async { self?.code = code } }
        link.onStatus = { [weak self] text in DispatchQueue.main.async { self?.state = text } }
        capture.status = { [weak self] text in DispatchQueue.main.async { self?.detail = text } }
    }
    func connect() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            state = "Увімкніть доступ до камери в Параметрах"; return
        }
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        paired = true
        resume()
    }
    func resume() {
        if paired {
            UIApplication.shared.isIdleTimerDisabled = true
            link.start(mode)
        }
    }
    func pause() {
        link.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func stop() {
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
                        if model.mode != .usb {
                            TimelineView(.periodic(from:.now,by:3)) { _ in
                                let ip = wifiAddress()
                                Text(ip.isEmpty ? "Wi-Fi · немає IPv4" : "Wi-Fi · " + ip).font(.system(.callout,design:.monospaced))
                            }
                        }
                        Text(model.detail).foregroundStyle(.secondary)
                        Button("Затемнити екран") { model.dark = true }
                        Button("Зупинити",role:.destructive) { model.stop() }.buttonStyle(.bordered)
                    } else {
                        Picker("Підключення",selection:$model.mode) {
                            ForEach(LinkMode.allCases,id:\.self) { mode in Text(mode.rawValue).tag(mode) }
                        }.pickerStyle(.segmented)
                        Text(model.mode == .auto ? "Перевага USB. Без кабелю використовується локальна мережа Wi-Fi." : model.mode == .usb ? "Підключіть кабель та підтвердьте довіру до ПК." : "Підключіть iPhone і ПК до однієї локальної мережі.").foregroundStyle(.secondary)
                        Button("Підключити") { Task { await model.connect() } }.buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                    }
                }.padding(24).multilineTextAlignment(.center)
            }
        }
        .alert("Код ПК: " + model.code, isPresented: Binding(get: { !model.code.isEmpty }, set: { if !$0 { model.code = "" } })) {
            Button("Коди однакові") { model.link.confirm(true) }
            Button("Відхилити",role: .cancel) { model.link.confirm(false) }
        } message: { Text("Дозвольте передачу лише якщо цей самий код показує Camero Studio на вашому ПК.") }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            if ProcessInfo.processInfo.thermalState == .critical && model.paired {
                model.stop()
                model.state = "Передачу зупинено через перегрів. Дайте телефону охолонути."
            } else if ProcessInfo.processInfo.thermalState == .serious && model.paired {
                model.detail = "Телефон нагрівається. Зменште роздільність або FPS на ПК."
            }
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { suspended = true;model.pause() }
            else if phase == .active && suspended { suspended = false;model.resume() }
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


