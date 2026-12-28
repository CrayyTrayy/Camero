import Foundation
import Network
import CryptoKit

struct Pairing: Codable {
    let v: Int
    let hosts: [String]
    let secret: Data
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
    private var listener: NWListener?
    private var pairing: Pairing?
    private var peers: [Peer] = []
    private var current: Peer?
    private var hostIndex = 0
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
    private var retry: DispatchWorkItem?
    private let capacity = DispatchSemaphore(value: 6)

    func start(_ pair: Pairing) {
        queue.async {
            self.reset()
            self.pairing = pair
            self.onStatus("Пошук ПК…")
            do {
                let listener = try NWListener(using: .tcp, on: 18765)
                self.listener = listener
                listener.newConnectionHandler = { [weak self] c in
                    guard let self, self.peers.count < 5 else { c.cancel(); return }
                    self.begin(c, usb: true)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed(let error) = state { self?.onStatus("USB: "+error.localizedDescription) }
                }
                listener.start(queue: self.queue)
            } catch { self.onStatus(error.localizedDescription) }
            self.connectWifi()
        }
    }
    func stop() { queue.async { self.reset() } }
    private func reset() {
        pairing = nil
        trustedPC = nil
        waiting = nil
        showCode("")
        retry?.cancel()
        listener?.cancel()
        listener = nil
        let old = peers
        peers = []
        current = nil
        old.forEach { $0.close() }
        onConnected(false)
    }
    private func connectWifi() {
        guard let pair = pairing, current == nil, !pair.hosts.isEmpty,
              !peers.contains(where: { !$0.usb }) else { return }
        let host = pair.hosts[hostIndex % pair.hosts.count]
        hostIndex += 1
        let opts = NWProtocolTCP.Options()
        opts.noDelay = true
        let params = NWParameters(tls: nil, tcp: opts)
        params.prohibitedInterfaceTypes = [.cellular]
        begin(NWConnection(host: NWEndpoint.Host(host), port: 18764, using: params), usb: false)
    }
    private func begin(_ conn: NWConnection, usb: Bool) {
        guard let pair = pairing else { conn.cancel(); return }
        let peer = Peer(conn, usb: usb, key: pair.secret, queue: queue)
        peers.append(peer)
        peer.ask = { [weak self, weak peer] code in
            guard let self, let peer else { return }
            if self.trustedPC == peer.pc { peer.approve(); return }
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
            if self.current == nil && self.pairing != nil {
                self.retry?.cancel()
                let job = DispatchWorkItem { [weak self] in self?.connectWifi() }
                self.retry = job
                self.queue.asyncAfter(deadline: .now() + 1, execute: job)
            }
        }
        peer.start()
    }
    func send(_ bytes: Data) {
        guard capacity.wait(timeout: .now()) == .success else { return }
        queue.async {
            defer { self.capacity.signal() }
            self.current?.send(bytes)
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
    private let cable: Bool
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
    private var pending = 0
    private var last = DispatchTime.now()
    init(_ c: NWConnection, usb: Bool, key: Data, queue: DispatchQueue) {
        cable = usb && key.isEmpty
        conn = c; self.usb = usb; self.key = key.isEmpty ? SymmetricKey(size: .bits256) : SymmetricKey(data: key); self.queue = queue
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
        guard cable else { beginCrypto(); return }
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
                        if self.cable {
                            let mac = HMAC<SHA256>.authenticationCode(for: Data("Camero2-match".utf8), using: self.key)
                            let value = mac.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                            self.ask(String(format: "%06u", value % 1000000))
                        } else { self.approve() }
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
        if pending >= 6 && (plain.first == 2 || plain.first == 3) { return }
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
