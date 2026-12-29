import Foundation
import Darwin
import Network
import CryptoKit

enum LinkMode: String, CaseIterable {
    case auto = "Авто"
    case usb = "USB"
    case wifi = "Wi-Fi"
}

func wifiAddress() -> String {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return "" }
    defer { freeifaddrs(list) }
    var item = list
    while let p = item {
        defer { item = p.pointee.ifa_next }
        guard String(cString:p.pointee.ifa_name) == "en0",
              let a = p.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
        var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(a, socklen_t(a.pointee.sa_len), &name, socklen_t(NI_MAXHOST), nil, 0, NI_NUMERICHOST) == 0 {
            return String(cString: name)
        }
    }
    return ""
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }
}

final class Transport {
    let queue = DispatchQueue(label: "camero.link", qos: .userInitiated)
    var onStatus: (String) -> Void = { _ in }
    var onControl: (Data) -> Void = { _ in }
    var onConnected: (Bool) -> Void = { _ in }
    private var listeners: [Bool:NWListener] = [:]
    private var mode: LinkMode?
    private var peers: [Peer] = []
    private var current: Peer?
    private var trustedPC: Data?
    private weak var waiting: Peer?
    var showCode: (String) -> Void = { _ in }
    func confirm(_ accept: Bool) {
        queue.async {
            guard let peer = self.waiting else { return }
            self.waiting = nil
            self.showCode("")
            if accept { self.trustedPC = peer.pc; peer.approve() }
            else { peer.close() }
        }
    }
    private let pressure = NSLock()
    private var until = 0.0
    private var pauseUntil = 0.0
    var deferVideo: Bool { pressure.withLock { ProcessInfo.processInfo.systemUptime < pauseUntil } }
    var congested: Bool { pressure.withLock { ProcessInfo.processInfo.systemUptime < until } }
    private func busy() { pressure.withLock { until = ProcessInfo.processInfo.systemUptime + 0.8 } }
    private let capacity = DispatchSemaphore(value: 6)
    private let audioCapacity = DispatchSemaphore(value: 8)
    func start(_ mode: LinkMode) {
        queue.async {
            self.reset()
            self.mode = mode
            self.onStatus("Пошук ПК · " + mode.rawValue)
            if mode != .wifi { self.listen(usb: true) }
            if mode != .usb { self.listen(usb: false) }
        }
    }
    private func listen(usb: Bool) {
        guard mode != nil, listeners[usb] == nil else { return }
        do {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcp)
            params.allowLocalEndpointReuse = true
            if !usb { params.requiredInterfaceType = .wifi; params.serviceClass = .interactiveVideo }
            let listener = try NWListener(using: params, on: usb ? 18765 : 18766)
            listeners[usb] = listener
            if !usb { listener.service = NWListener.Service(name: "Camero iPhone", type: "_camero4._tcp") }
            listener.newConnectionHandler = { [weak self, weak listener] c in
                guard let self, let listener, self.listeners[usb] === listener,
                      self.peers.count < 5 else { c.cancel(); return }
                if usb {
                    guard case .hostPort(let host, _) = c.endpoint else { c.cancel(); return }
                    let address = String(describing:host).split(separator:"%").first.map(String.init) ?? ""
                    guard ["127.0.0.1","::1","::ffff:127.0.0.1"].contains(address) else { c.cancel(); return }
                }
                if self.current != nil && (!usb || self.current?.usb == true) { c.cancel(); return }
                self.begin(c, usb: usb)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listeners[usb] === listener else { return }
                if case .failed(let error) = state {
                    if self.current == nil { self.onStatus((usb ? "USB · " : "Wi-Fi · ") + error.localizedDescription) }
                    self.listeners[usb] = nil
                    listener.cancel()
                    self.queue.asyncAfter(deadline: .now()+3) { [weak self] in
                        guard let self, let mode = self.mode, mode == .auto || mode == (usb ? .usb : .wifi) else { return }
                        self.listen(usb:usb)
                    }
                }
            }
            listener.start(queue:queue)
        } catch { onStatus(error.localizedDescription) }
    }
    func stop() { queue.async { self.reset() } }
    private func reset() {
        mode = nil
        trustedPC = nil
        waiting = nil
        showCode("")
        listeners.values.forEach { $0.cancel() }
        listeners.removeAll()
        let old = peers
        peers = []
        current = nil
        old.forEach { $0.close() }
        onConnected(false)
    }
    private func begin(_ conn: NWConnection, usb: Bool) {
        let peer = Peer(conn, usb: usb, queue: queue)
        peers.append(peer)
        peer.ask = { [weak self, weak peer] code in
            guard let self, let peer else { return }
            if self.trustedPC == peer.pc { peer.approve(); return }
            if usb && self.waiting?.usb == false { self.waiting?.close() }
            guard self.waiting == nil && self.current == nil else { peer.close(); return }
            self.waiting = peer
            self.showCode(code)
        }
        peer.onOpen = { [weak self, weak peer] in
            guard let self, let peer else { return }
            if self.current != nil && (!usb || self.current?.usb == true) { peer.close(); return }
            let old = self.current
            self.current = peer
            old?.close()
            self.onStatus(usb ? "USB · підключено" : "Wi-Fi · підключено")
            self.onConnected(true)
        }
        peer.onControl = { [weak self, weak peer] data in
            guard let self, self.current === peer else { return }
            self.onControl(data)
        }
        peer.onClose = { [weak self, weak peer] in
            guard let self, let peer else { return }
            if self.waiting === peer { self.waiting = nil; self.showCode("") }
            self.peers.removeAll { $0 === peer }
            if self.current === peer {
                self.current = nil
                self.onConnected(false)
                self.onStatus("Відновлюємо зв’язок…")
            }
        }
        peer.start()
    }
    func send(_ bytes: Data) {
        let slot = bytes.first == 3 ? audioCapacity : capacity
        guard slot.wait(timeout: .now()) == .success else { busy(); return }
        queue.async {
            defer { slot.signal() }
            if self.current?.backlog == true { self.busy() }
            self.current?.send(bytes)
            if self.current?.saturated == true {
                self.pressure.withLock { self.pauseUntil = ProcessInfo.processInfo.systemUptime + 0.025 }
            }
        }
    }
}

private final class Peer {
    let conn: NWConnection
    let usb: Bool
    var key: SymmetricKey
    var pc: Data?
    var ask: (String) -> Void = { _ in }
    private var checking = false
    let queue: DispatchQueue
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    var onControl: (Data) -> Void = { _ in }
    private var closed = false
    private var authenticated = false
    private var tx: SymmetricKey?
    private var rx: SymmetricKey?
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    var backlog: Bool { pending >= 3 }
    var saturated: Bool { pending >= 5 }
    private var pending = 0
    private var last = DispatchTime.now()
    init(_ c: NWConnection, usb: Bool, queue: DispatchQueue) {
        conn = c; self.usb = usb; self.key = SymmetricKey(size: .bits256); self.queue = queue
    }
    func start() {
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.handshake()
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        conn.start(queue: queue)
        check()
    }
    private func check() {
        queue.asyncAfter(deadline: .now()+2) { [weak self] in
            guard let self, !self.closed else { return }
            if DispatchTime.now().uptimeNanoseconds - self.last.uptimeNanoseconds > (self.checking ? 45_000_000_000 : (self.authenticated ? 6_000_000_000 : 3_000_000_000)) { self.close() }
            else { self.check() }
        }
    }
    func close() {
        guard !closed else { return }
        closed = true
        conn.cancel()
        onClose()
    }
    private func read(_ n: Int, _ callback: @escaping (Data) -> Void) {
        conn.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] data,_,_,error in
            guard let self, !self.closed else { return }
            guard error == nil, let data, data.count == n else { self.close(); return }
            callback(data)
        }
    }
    private func handshake() {
        read(69) { [weak self] hello in
            guard let self, hello.prefix(4) == Data("CMU2".utf8) else { self?.close(); return }
            do {
                let pc = Data(hello.dropFirst(4))
                let remote = try P256.KeyAgreement.PublicKey(x963Representation: pc)
                let local = P256.KeyAgreement.PrivateKey()
                let pub = local.publicKey.x963Representation
                let shared = try local.sharedSecretFromKeyAgreement(with: remote)
                let salt = Data(SHA256.hash(data: pc + pub))
                self.key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("Camero2-USB".utf8), outputByteCount: 32)
                self.pc = pc
                self.conn.send(content: pub, completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.close() }
                })
                self.beginCrypto()
            } catch { self.close() }
        }
    }
    func approve() {
        guard checking, !closed else { return }
        checking = false
        authenticated = true
        last = .now()
        send(Data([11]))
        onOpen()
        if !closed { next() }
    }
    private func beginCrypto() {
        read(32) { [weak self] nonce in
            guard let self else { return }
            let local = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            let salt = nonce + local
            func derive(_ name: String) -> SymmetricKey {
                HKDF<SHA256>.deriveKey(inputKeyMaterial: self.key, salt: salt, info: Data(name.utf8), outputByteCount: 32)
            }
            self.tx = derive("Camero1-iOS")
            self.rx = derive("Camero1-PC")
            self.conn.send(content: local, completion: .contentProcessed { [weak self] error in
                if error != nil { self?.close() }
            })
            self.next()
        }
    }
    private func nonce(_ index: UInt64) throws -> AES.GCM.Nonce {
        var n = Data(count: 4)
        n.appendBE(index)
        return try AES.GCM.Nonce(data: n)
    }
    private func next() {
        read(4) { [weak self] header in
            guard let self else { return }
            let n = header.reduce(0) { $0 * 256 + Int($1) }
            guard (17...8192).contains(n) else { self.close(); return }
            self.read(n) { [weak self] data in
                guard let self, let rx = self.rx else { return }
                do {
                    let box = try AES.GCM.SealedBox(nonce: self.nonce(self.received), ciphertext: data.dropLast(16), tag: data.suffix(16))
                    let body = try AES.GCM.open(box, using: rx)
                    self.received += 1
                    self.last = .now()
                    if !self.authenticated {
                        guard body == Data([10]) else { self.close(); return }
                        self.checking = true
                        do {
                            let mac = HMAC<SHA256>.authenticationCode(for: Data("Camero2-match".utf8), using: self.key)
                            let value = mac.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                            self.ask(String(format: "%06u", value % 1000000))
                        }
                        return
                    } else if body.first == 5 { self.send(body) }
                    else if body.first == 4 { self.onControl(Data(body.dropFirst())) }
                    if !self.closed { self.next() }
                } catch { self.close() }
            }
        }
    }
    func send(_ plain: Data) {
        guard !closed, authenticated, let tx else { return }
        // Throttle before compression to preserve H.264 reference frames.
        if pending >= 12 { close(); return }
        do {
            let box = try AES.GCM.seal(plain, using: tx, nonce: nonce(sent))
            sent += 1
            var data = Data()
            data.appendBE(UInt32(plain.count + 16))
            data.append(box.ciphertext)
            data.append(box.tag)
            pending += 1
            conn.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                self.pending -= 1
                if error != nil { self.close() }
            })
        } catch { close() }
    }
}

