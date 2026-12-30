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
private let panel = Color.black.opacity(0.28)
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
    @State private var editing = false
    @State private var selected = 0
    @State private var entry = ""
    @State private var slot = 1
    @State private var note = ""
    func pill(_ title:String,_ active:Bool=false,_ action:@escaping ()->Void)-> some View {
        Button(action:action){Text(title).font(.system(size:13,weight:.semibold)).padding(.horizontal,13).frame(minHeight:44).background(active ? orange : Color(white:0.77)).foregroundStyle(.black).clipShape(Capsule())}.buttonStyle(.plain)
    }
    @State private var sheet = ""
    @State private var tuning = false
    @State private var hidden = false
    @State private var connecting = false
    @State private var reset = false
    @AppStorage("hideOverlay") private var hideOverlay = false
    @State private var activity = 0
    private var online:Bool { model.paired && model.state.hasSuffix("· підключено") }
    private var channel:String { model.state.hasPrefix("USB") ? "USB" : "Wi-Fi" }
    func icon(_ name:String,_ label:String,_ active:Bool=false,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            Image(systemName:name).font(.system(size:17,weight:.semibold))
                .overlay(alignment:.bottomTrailing){
                    if name=="wifi" {
                        Image(systemName:"plus.circle.fill").font(.system(size:12))
                            .background(.black,in:Circle()).offset(x:5,y:4)
                    }
                }
                .foregroundStyle(active ? orange : Color.white)
                .frame(width:44,height:44).background(.ultraThinMaterial,in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.14),lineWidth:1))
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    func begin(){
        guard !connecting else {return}
        sheet="";connecting=true
        Task {await model.connect();connecting=false}
    }
    func preference<T>(_ key:WritableKeyPath<Settings,T>)->Binding<T> {
        Binding(get:{model.settings[keyPath:key]},set:{model.settings[keyPath:key]=$0;model.sync()})
    }
    private func header(_ wide:Bool)->some View {
        HStack(spacing:8){
            Circle().fill(online ? orange : Color.secondary).frame(width:8,height:8)
            Text(online ? channel+" · "+(model.settings.height==2160 ? "4K":"\(model.settings.height)p")+" · \(model.settings.fps)" : model.paired ? "ПОШУК ПК":"НЕ ПІДКЛЮЧЕНО")
                .font(.system(size:13,weight:.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
            Spacer(minLength:0)
            if online {
                icon(model.settings.mic ? "mic.fill":"mic.slash.fill","Мікрофон",model.settings.mic){model.settings.mic.toggle();model.sync()}
            } else { icon("questionmark","Довідка"){sheet="Довідка"} }
            icon("gearshape.fill","Налаштування"){sheet="Налаштування"}
            if model.paired {icon("xmark","Зупинити"){model.stop()}}
            else {icon("wifi","Підключення"){sheet="Підключення"}}
        }.padding(.horizontal,wide ? 24:20).padding(.top,wide ? 22:14).padding(.bottom,8)
    }
    func welcome(_ compact:Bool)->some View {
        ViewThatFits(in:.vertical){
            instructions(compact)
            ScrollView {instructions(true)}
        }.padding(.horizontal,24).padding(.bottom,compact ? 14:30).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    func instructions(_ compact:Bool)->some View {
        VStack(spacing:compact ? 10:22){
            Image(systemName:"desktopcomputer")
                .font(.system(size:compact ? 39:58,weight:.light))
                .overlay(alignment:.bottomTrailing) {
                    Image(systemName:"iphone").font(.system(size:compact ? 26:38,weight:.regular))
                        .padding(2).background(RoundedRectangle(cornerRadius:5).fill(Color.white).blendMode(.destinationOut))
                        .offset(x:7,y:1)
                }.compositingGroup().foregroundStyle(.white.opacity(0.68)).padding(.bottom,compact ? 4:14)
            Text(model.paired ? model.state:"Відкрийте Camero Studio на ПК").font(.headline)
            if model.paired {
                Text("Звірте код на обох пристроях")
                if model.mode != .usb {TimelineView(.periodic(from:.now,by:3)){_ in Text(wifiAddress()).monospacedDigit()}}
                pill("Зупинити"){model.stop()}
            } else {
                Text("Під’єднайте iPhone через USB або виберіть Wi‑Fi в меню підключення.").foregroundStyle(.white.opacity(0.68)).lineSpacing(4)
                if model.state != "Готово до підключення" {Text(model.state).font(.footnote).foregroundStyle(orange)}
                pill("Підключити · "+model.mode.rawValue,true){begin()}.disabled(connecting)
            }
        }.multilineTextAlignment(.center).frame(maxWidth:390).padding(.vertical,6)
    }
    private var dock:some View {
        VStack(spacing:14){
            HStack(spacing:5){
                ForEach(model.lenses,id:\.self){lens in
                    pill(lens=="wide" ? "0,5×":lens=="front" ? "Передня":"1×",model.settings.lens==lens && (lens != "back" || model.settings.zoom != 2 || model.settings.autoKeys.contains("zoom"))){
                        model.settings.lens=lens;model.settings.zoom=1;model.settings.autoKeys.removeAll{$0=="zoom"};model.sync()
                    }
                }
                if model.settings.lens=="back" && model.lenses.contains("back") {
                    pill("2×",!model.settings.autoKeys.contains("zoom") && model.settings.zoom==2){
                        model.settings.autoKeys.removeAll{$0=="zoom"};model.settings.zoom=2;model.sync()
                    }
                }
            }.padding(.horizontal,6)
            HStack(spacing:24){
                icon("lock.fill","Затемнити екран"){confirmLock=true}
                icon("slider.horizontal.3","Керування камерою",true){tuning=true}
                icon("viewfinder","Приховати кнопки"){hidden=true}
            }
        }.padding(.bottom,16)
    }
    private func card<Content:View>(_ title:String,_ symbol:String,@ViewBuilder content:()->Content)->some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:11){
                Image(systemName:symbol).font(.system(size:16,weight:.semibold)).foregroundStyle(orange)
                    .frame(width:34,height:34).background(orange.opacity(0.12),in:Circle())
                Text(title).font(.system(.headline,design:.rounded))
                Spacer(minLength:0)
            }
            content()
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
         .background(Color(white:0.145),in:RoundedRectangle(cornerRadius:24))
         .overlay(RoundedRectangle(cornerRadius:24).stroke(.white.opacity(0.08),lineWidth:1))
         .shadow(color:.black.opacity(0.18),radius:8,y:4)
    }
    private func actionRow(_ title:String,_ symbol:String,_ primary:Bool=false,_ action:@escaping ()->Void)->some View {
        Button(action:action){
            Label(title,systemImage:symbol).font(.subheadline.weight(.semibold))
                .padding(.horizontal,8).padding(.vertical,8)
                .frame(maxWidth:.infinity,minHeight:48)
                .foregroundStyle(primary ? Color.black:Color.white)
                .background(primary ? orange : Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
        }.buttonStyle(.plain)
    }
    private func choices(_ options:[String],_ current:String,_ select:@escaping (Int)->Void)->some View {
        HStack(spacing:4){
            ForEach(options.indices,id:\.self){i in
                let active=options[i]==current
                Button {select(i)} label:{
                    Text(options[i]).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                        .foregroundStyle(active ? Color.black:Color.white.opacity(0.8))
                        .background(active ? Color(white:0.84):Color.clear,in:Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
            }
        }.padding(4).background(Color.black.opacity(0.44),in:Capsule())
         .animation(.easeOut(duration:0.16),value:current).sensoryFeedback(.selection,trigger:current)
    }
    private var menu:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:18){
                if sheet=="Довідка" {
                    card("USB","cable.connector"){Text("Під’єднайте iPhone кабелем для даних. Підтвердьте довіру до ПК та виберіть USB на обох пристроях.")}
                    card("Wi-Fi","wifi"){Text("Підключіть обидва пристрої до однієї мережі. Дозвольте Camero доступ до локальної мережі й звірте код.")}
                    card("Під час передачі","hand.tap"){Text("Торкніться відео, щоб сховати або повернути кнопки. Для затемнення натисніть замок у Camero.")}
                } else {
                    card("Підключення","antenna.radiowaves.left.and.right"){
                        if model.paired {
                            Text(model.state)
                            if model.mode != .usb {Text(wifiAddress()).monospacedDigit()}
                            actionRow("Зупинити","stop.fill"){sheet="";model.stop()}
                        } else {
                            choices(LinkMode.allCases.map(\.rawValue),model.mode.rawValue){model.mode=LinkMode.allCases[$0]}
                            actionRow("Підключити","link",true){begin()}.disabled(connecting)
                        }
                    }
                    if sheet=="Налаштування" { preferences }
                }
                }.frame(maxWidth:540).padding(.horizontal,20).padding(.top,16).padding(.bottom,30)
                    .frame(maxWidth:.infinity)
            }.background(Color(white:0.075)).navigationTitle(sheet).navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("Готово"){sheet=""}}}
        }.tint(orange)
    }
    @ViewBuilder private var preferences:some View {
        videoCard
        profileCard
        appearanceCard
    }
    private var videoCard:some View {
        card("Відео","video.fill"){
            actionRow("Керування камерою","slider.horizontal.3"){sheet="";tuning=true}
            if model.lenses.isEmpty { Text("Об’єктив, роздільність і частота кадрів з’являться після підключення.").font(.subheadline).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
            else {
                Picker("Об’єктив",selection:preference(\.lens)){
                    ForEach(model.lenses,id:\.self){l in Text(l=="front" ? "Передня":l=="wide" ? "Надширока":"Основна").tag(l)}
                }
                Picker("Роздільність",selection:preference(\.height)){
                    ForEach(model.heights,id:\.self){h in Text(h==2160 ? "4K":"\(h)p").tag(h)}
                }
                Picker("Кадри за секунду",selection:preference(\.fps)){
                    ForEach(model.rates,id:\.self){r in Text("\(r)").tag(r)}
                }
            }
            Divider()
            Toggle("Мікрофон",isOn:preference(\.mic))
            if !model.detail.isEmpty {Text(model.detail).font(.footnote)}
        }
    }
    private var profileCard:some View {
        card("Профілі","square.stack.3d.up"){
            choices(["1","2","3","4"],String(slot)){slot=$0+1;note=""}
            actionRow("Зберегти","square.and.arrow.down"){UserDefaults.standard.set(try? JSONEncoder().encode(model.settings),forKey:"p\(slot)");note="Збережено"}
            actionRow("Застосувати","checkmark"){if let data=UserDefaults.standard.data(forKey:"p\(slot)"),let settings=try? JSONDecoder().decode(Settings.self,from:data){model.settings=settings;model.sync();note="Застосовано"}else{note="Порожній профіль"}}
            if !note.isEmpty {Text(note).font(.caption)}
        }
    }
    private var versionText:String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "Camero "+version+" · "+build
    }
    private var appearanceCard:some View {
        card("Інтерфейс","slider.horizontal.3"){
            Toggle("Ховати кнопки через 5 с",isOn:$hideOverlay)
            actionRow("Заводські налаштування","arrow.counterclockwise"){reset=true}
                .confirmationDialog("Скинути налаштування?",isPresented:$reset){Button("Скинути",role:.destructive){model.settings=Settings();model.sync();hideOverlay=false}}
            Text(versionText).font(.caption).foregroundStyle(.secondary)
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
            HStack {Text(s.1).font(.headline); Spacer(); Image(systemName:"arrow.left.arrow.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true);icon("xmark","Закрити"){tuning=false}}
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:6) {
                    ForEach(specs.indices,id:\.self){i in
                        Button {selected=i;entry=""} label:{
                            Text(specs[i].1).font(.system(size:13,weight:.semibold))
                                .lineLimit(1).minimumScaleFactor(0.72)
                                .containerRelativeFrame(.horizontal,count:3,spacing:6)
                                .frame(height:44).background(i==selected ? orange : Color(white:0.77),in:Capsule())
                                .foregroundStyle(.black)
                        }.buttonStyle(.plain)
                    }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned)
            VStack(alignment:.leading,spacing:12){
                HStack{
                    Button {entry=String(format:"%g",value);editing=true} label: {HStack(spacing:5){Text(auto && model.actual[s.0] == nil ? "—" : (s.0=="shutter" ? "1/" : "") + String(format:selected>=4 ? "%.0f":"%.2f",auto ? (model.actual[s.0] ?? value) : value)).font(.system(size:34,weight:.medium,design:.rounded)).lineLimit(1).minimumScaleFactor(0.5).monospacedDigit()
                        Image(systemName:"pencil").font(.caption)}
                    }.buttonStyle(.plain).accessibilityLabel("Ввести значення")
                    Spacer()
                    pill("AUTO",auto){
                        if auto {manual(value)}else{model.settings.autoKeys.append(s.0);model.sync()}
                    }
                    icon("arrow.counterclockwise","Скинути параметр"){
                        model.settings[keyPath:s.2]=Settings()[keyPath:s.2]
                        model.settings.autoKeys.removeAll{$0==s.0}
                        if s.0 != "zoom" {model.settings.autoKeys.append(s.0)}
                        model.sync()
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
                Text(blocked ? "EV недоступна при фіксованих ISO та витримці" : s.6).font(.caption)
            }.disabled(blocked).padding().background(panel).cornerRadius(20)
            pill("Усе автоматично"){model.settings.autoKeys=specs.map{$0.0};model.sync()}
        }
    }
    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            ZStack {
                Color(white:0.075).ignoresSafeArea()
                if !online {
                    RadialGradient(colors:[Color(red:0.26,green:0.28,blue:0.31),Color(white:0.075)],center:.topLeading,startRadius:0,endRadius:g.size.height*0.88)
                        .ignoresSafeArea().allowsHitTesting(false)
                }
                if online {
                    Preview(session:model.capture.session).ignoresSafeArea()
                    Color.clear.ignoresSafeArea().contentShape(Rectangle()).onTapGesture {
                        if tuning { tuning=false } else { hidden.toggle() }
                    }
                }
                if tuning {
                        ScrollView { controls.padding(14) }
                            .frame(width:wide ? min(370,g.size.width*0.54):nil,height:wide ? nil:min(352,g.size.height*0.78))
                            .background(.thickMaterial,in:RoundedRectangle(cornerRadius:24))
                            .padding(8).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:wide ? .trailing:.bottom)
                            .transition(.move(edge:wide ? .trailing:.bottom).combined(with:.opacity))
                    }
                if !model.dark && !tuning && (!online || !hidden) {
                    VStack(spacing:0) {
                        header(wide)
                        if online {
                            if !model.detail.isEmpty && !model.detail.contains("H.264") {
                                Text(model.detail).font(.caption).padding(8).background(.thinMaterial,in:Capsule())
                            }
                            Spacer()
                            dock
                        } else {welcome(wide)}
                    }.transition(.opacity)
                }
                if model.dark {
                    Color.black.ignoresSafeArea().contentShape(Rectangle())
                        .onTapGesture(count:2){model.unlockControls()}
                        .accessibilityLabel("Розблокувати Camero").accessibilityAddTraits(.isButton)
                        .accessibilityAction {model.unlockControls()}
                }
            }.animation(.easeInOut(duration:0.22),value:tuning)
             .animation(.easeInOut(duration:0.2),value:hidden)
        }
        #if targetEnvironment(simulator)
        .task {
            try? await Task.sleep(for:.seconds(1))
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-wide"), let scene=UIApplication.shared.connectedScenes.first as? UIWindowScene {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations:.landscapeRight))
            }
            if args.contains("-settings"){sheet="Налаштування"}
            if args.contains("-tune"){tuning=true}
        }
        #endif
        .sensoryFeedback(.selection,trigger:selected)
        .onChange(of:online){_,_ in hidden=false;tuning=false;activity+=1}
        .onChange(of:model.code){_,code in if !code.isEmpty {sheet="";editing=false}}
        .onChange(of:model.dark){_,_ in hidden=false;activity+=1}
        .onChange(of:model.paired){_,on in if !on {sheet="";hidden=false;tuning=false}}
        .sheet(isPresented:Binding(get:{!sheet.isEmpty},set:{if !$0 {sheet=""}})){menu}
        .task(id:"\(online)-\(hidden)-\(tuning)-\(sheet)-\(hideOverlay)-\(activity)-\(model.dark)-\(confirmLock)"){
            guard online,hideOverlay,!hidden,!tuning,sheet.isEmpty,!model.dark,!confirmLock else{return}
            do {try await Task.sleep(for:.seconds(5));hidden=true} catch {}
        }
        .alert("Ввести значення",isPresented:$editing){
            TextField("Значення",text:$entry).keyboardType(.numbersAndPunctuation)
            Button("Задати"){if let x=Double(entry.replacingOccurrences(of:",",with:".")),x.isFinite {manual(x)}}
            Button("Скасувати",role:.cancel){}
        } message:{Text(specs[selected].1+" · "+String(format:"%g – %g",specs[selected].3,specs[selected].4))}
        .statusBarHidden(model.dark || online)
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
