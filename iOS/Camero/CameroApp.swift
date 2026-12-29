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
    @Published private(set) var dark = false
    private var brightnessBeforeLock: CGFloat?
    func lockControls() {
        guard paired, !dark, code.isEmpty, UIApplication.shared.applicationState == .active else { return }
        brightnessBeforeLock = UIScreen.main.brightness
        dark = true
        UIApplication.shared.isIdleTimerDisabled = true
        UIScreen.main.brightness = 0
    }
    func unlockControls() {
        guard let original = brightnessBeforeLock else { return }
        brightnessBeforeLock = nil
        UIScreen.main.brightness = original
        dark = false
    }
    @Published var settings = (try? JSONDecoder().decode(Settings.self,from: UserDefaults.standard.data(forKey:"settings") ?? Data())) ?? Settings()
    @Published var modes = CaptureModes()
    var lenses:[String] { CaptureModes.lenses.filter { modes.available($0) } }
    var heights:[Int] { CaptureModes.heights.filter { modes.available(settings.lens,$0) } }
    var rates:[Int] { CaptureModes.rates.filter { modes.available(settings.lens,settings.height,$0) } }
    @Published var actual:[String:Double] = [:]
    func sync(_ send:Bool = true) {
        settings = modes.fit(settings)
        guard let data = try? JSONEncoder().encode(settings) else {return}
        UserDefaults.standard.set(data,forKey:"settings")
        if send && paired { capture.change(settings);link.send(Data([7])+data) }
    }
    init() {
        capture = Capture(link: link)
        capture.foundModes = { [weak self] table in DispatchQueue.main.async { self?.modes = table } }
        capture.received = { [weak self] value in DispatchQueue.main.async { self?.settings = value; self?.sync(false) } }
        capture.telemetry = { [weak self] values in DispatchQueue.main.async { self?.actual = values } }
        link.showCode = { [weak self] code in DispatchQueue.main.async { if !code.isEmpty { self?.unlockControls() }; self?.code = code } }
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
        unlockControls()
        link.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func stop() {
        paired = false
        actual = [:]
        pause()
        detail = ""
        state = "Передачу зупинено"
    }
}

private let orange = Color(red:1,green:87/255,blue:20/255)
private let panel = Color(white:37/255)
private let specs:[(String,String,WritableKeyPath<Settings,Double>,Double,Double,Double,String)] = [
("bitrate","Бітрейт",\.bitrate,2,90,1,"Мбіт/с · AUTO реагує на чергу передачі"),
("zoom","Зум",\.zoom,1,8,0.1,"AUTO кадрує найбільше обличчя на ПК"),
("focus","Фокус",\.focus,0,1,0.01,"Позиція лінзи від ближньої до дальньої"),
("bias","Експозиція",\.bias,-3,3,0.1,"EV · компенсація яскравості"),
("iso","ISO",\.iso,25,3200,1,"Світлочутливість · високі значення додають шум"),
("shutter","Витримка",\.shutter,30,4000,1,"1/с · обмежена частотою кадрів"),
("kelvin","Температура",\.kelvin,2000,9000,50,"Баланс білого у кельвінах")]
struct Home: View {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase
    @State private var suspended = false
    @State private var confirmLock = false
    @FocusState private var editing: Bool
    @State private var selected = 0
    @State private var entry = ""
    @State private var slot = 1
    @State private var note = ""
    func pill(_ title:String,_ active:Bool=false,_ action:@escaping ()->Void)-> some View {
        Button(action:action){Text(title).font(.system(size:13,weight:.semibold)).padding(.horizontal,13).frame(minHeight:38).background(active ? orange : Color(white:0.77)).foregroundStyle(.black).clipShape(Capsule())}.buttonStyle(.plain)
    }
    func camera(_ landscape: Bool, height: CGFloat) -> some View {
        VStack(spacing:12) {
            HStack {Image(systemName:"circle.dotted").foregroundStyle(orange);Text("CAMERO").tracking(3);Spacer();Text(model.state).font(.caption)}
            if model.paired {
                Preview(session:model.capture.session).aspectRatio(landscape ? 16.0/9.0 : 9.0/16.0,contentMode:.fit).frame(height:max(110,height*(landscape ? 0.57 : 0.30))).clipShape(RoundedRectangle(cornerRadius:20))
                Text(model.detail).font(.caption).foregroundStyle(.secondary)
                if model.mode != .usb { TimelineView(.periodic(from:.now,by:3)){ _ in Text(wifiAddress()).monospacedDigit() } }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:120))]){pill("Блокування"){editing=false;confirmLock=true};pill("Зупинити",true){model.stop()}}
            } else {
                VStack(spacing:18){
                    Image(systemName:"camera.aperture").font(.system(size:58)).foregroundStyle(orange)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:85))]) {ForEach(LinkMode.allCases,id:\.self){ m in pill(m.rawValue,model.mode==m){model.mode=m} }}
                    Text("Відкрийте Camero на ПК та звірте код").font(.caption)
                    pill("Підключити",true){ Task {await model.connect()} }
                }.padding().frame(maxWidth:.infinity).background(Color(white:16/255)).cornerRadius(22)
            }
        }
    }
    func manual(_ x:Double){
        let p=specs[selected]
        model.settings.autoKeys.removeAll{$0==p.0}
        model.settings[keyPath:p.2]=max(p.3,min(p.4,x))
        model.sync()
    }
    var controls: some View {
        let s=specs[selected]
        let auto=model.settings.autoKeys.contains(s.0)
        let value=model.settings[keyPath:s.2]
        let blocked=s.0=="bias" && !model.settings.autoKeys.contains("iso") && !model.settings.autoKeys.contains("shutter")
        return VStack(spacing:14){
            LazyVGrid(columns:[GridItem(.adaptive(minimum:112))]){ForEach(specs.indices,id:\.self){i in pill(specs[i].1,i==selected){selected=i;entry=""}}}
            VStack(alignment:.leading,spacing:12){
                HStack{
                    Text(auto && model.actual[s.0] == nil ? "—" : (s.0=="shutter" ? "1/" : "") + String(format:selected>=4 ? "%.0f":"%.2f",model.actual[s.0] ?? value)).font(.system(size:34,weight:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.5).monospacedDigit()
                    Spacer()
                    pill("AUTO",auto){
                        if auto {manual(value)}else{model.settings.autoKeys.append(s.0);model.sync()}
                    }
                    pill("↺"){
                        manual(Settings()[keyPath:s.2])
                        if s.0 != "zoom" {model.settings.autoKeys.append(s.0);model.sync()}
                    }
                }
                GeometryReader{g in
                    ZStack(alignment:.leading){
                        Capsule().fill(Color.black)
                        Capsule().fill(orange).frame(width:max(18,g.size.width*CGFloat(max(0,min(1,((auto ? model.actual[s.0] ?? value : value)-s.3)/(s.4-s.3))))))
                        HStack{ForEach(0..<19,id:\.self){_ in Circle().fill(Color.white.opacity(0.68)).frame(width:3,height:3);Spacer(minLength:0)}}.padding(.horizontal,10)
                    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{e in
                        let x=s.3+Double(e.location.x/g.size.width)*(s.4-s.3)
                        manual((x/s.5).rounded()*s.5)
                    })
                }.frame(height:23)
                HStack{
                    TextField("Вручну · "+String(format:"%.2f",value),text:$entry).focused($editing).keyboardType(.numbersAndPunctuation).padding(10).background(.black).cornerRadius(12)
                    pill("Задати"){if let x=Double(entry.replacingOccurrences(of:",",with:".")),x.isFinite{manual(x);entry=""}}
                }
                Text(blocked ? "EV недоступна при фіксованих ISO та витримці" : s.6).font(.caption)
            }.disabled(blocked).padding().background(panel).cornerRadius(20)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:155))]){pill("Усе автоматично"){model.settings.autoKeys=specs.map{$0.0};model.sync()};pill("Заводські"){model.settings=Settings();model.sync()}}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:110))]){
                pill("Профіль \(slot)"){slot=slot%4+1;note=""}
                pill("Зберегти"){UserDefaults.standard.set(try? JSONEncoder().encode(model.settings),forKey:"p\(slot)");note="Збережено"}
                pill("Відкрити"){if let data=UserDefaults.standard.data(forKey:"p\(slot)"),let settings=try? JSONDecoder().decode(Settings.self,from:data){model.settings=settings;model.sync();note="Застосовано"}else{note="Порожній профіль"}}
            }
            Text(note).font(.caption)
            Group{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:108))]){
                    ForEach(model.heights,id:\.self){h in
                        pill(h==2160 ? "4K" : "\(h)p",model.settings.height==h){model.settings.height=h;model.sync()}
                    }
                    ForEach(model.rates,id:\.self){fps in
                        pill("\(fps) к/с",model.settings.fps==fps){model.settings.fps=fps;model.sync()}
                    }
                }
            }
            Group{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:108))]){
                    ForEach(model.lenses,id:\.self){lens in
                        pill(lens=="back" ? "Основна" : lens=="wide" ? "Надширока" : "Передня",model.settings.lens==lens){model.settings.lens=lens;model.sync()}
                    }
                    pill("Мікрофон",model.settings.mic){model.settings.mic.toggle();model.sync()}
                }
            }
        }.animation(.easeOut(duration:0.2),value:selected).animation(.easeOut(duration:0.16),value:auto)
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(white:23/255).ignoresSafeArea()
                let landscape = g.size.width > g.size.height
                let layout = landscape ? AnyLayout(HStackLayout(spacing:14)) : AnyLayout(VStackLayout(spacing:12))
                layout {
                    ScrollView { camera(landscape,height:g.size.height).frame(maxWidth:.infinity) }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                    ScrollView { controls }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }.padding(10).opacity(model.dark ? 0 : 1).allowsHitTesting(!model.dark).accessibilityHidden(model.dark)
                if model.dark {
                    Color.black.ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture(count:2) { model.unlockControls() }
                        .accessibilityElement(children:.ignore)
                        .accessibilityLabel("Розблокувати Camero")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { model.unlockControls() }
                }
            }.animation(.easeInOut(duration:0.22),value:g.size.width>g.size.height)
        }
        .animation(.easeInOut(duration:0.22),value:phase)
        .statusBarHidden(model.dark)
        .persistentSystemOverlays(model.dark ? .hidden : .automatic)
        .onDisappear { model.unlockControls() }
        .alert("Блокування екрана Camero", isPresented:$confirmLock) {
            Button("Заблокувати") { model.lockControls() }
            Button("Скасувати", role:.cancel) {}
        } message: {
            Text("Екран стане чорним, яскравість знизиться до мінімуму. Передача триватиме. Двічі торкніться екрана, щоб повернути керування. Залиште Camero відкритою. Бічна кнопка блокує iPhone та перериває відео.")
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
                model.unlockControls()
                model.detail = "Телефон нагрівається. Зменште роздільність або FPS на ПК."
            }
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { model.unlockControls() }
            if phase == .background { suspended = true;model.pause() }
            else if phase == .active && suspended { suspended = false;model.resume() }
        }
    }
}

final class PreviewView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let c = (layer as? AVCaptureVideoPreviewLayer)?.connection, let o = window?.windowScene?.interfaceOrientation else {return}
        let front = c.inputPorts.first?.sourceDevicePosition == .front
        let angle:CGFloat = o == .landscapeRight ? (front ? 180 : 0) : o == .landscapeLeft ? (front ? 0 : 180) : o == .portraitUpsideDown ? 270 : 90
        if c.isVideoRotationAngleSupported(angle) && c.videoRotationAngle != angle { c.videoRotationAngle = angle }
    }
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
}
struct Preview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.videoGravity = .resizeAspect
        layer.session = session
        return view
    }
    func updateUIView(_ uiView: PreviewView,context: Context) {uiView.setNeedsLayout()}
}


