import Foundation

/// The phone end of the Pebble Protocol, spoken to the embedded firmware over
/// its console transport (`subsys/pp/transports/console.c`): frames of
/// `ESC _ <channel> base64(seq, payload, crc32) ESC \`, each acknowledged.
///
/// This stands in for the Pebble mobile app: it opens a session, keeps the
/// watch's clock and time zone in sync, answers the watch's queries, and
/// carries what the iPhone companion app sends (apps, notifications).
final class PhoneLink: @unchecked Sendable {
    typealias Writer = (Data) -> Void
    typealias Handler = (_ payload: Data) -> Void

    enum Endpoint: UInt16 {
        case time = 11
        case phoneVersion = 17
        case systemMessage = 18
        case musicControl = 32
        case phoneControl = 33
        case appMessage = 48
        case appRunState = 52
        case imaging = 53
        case logs = 2000
        case ping = 2001
        case appFetch = 6001
        case timelineAction = 0x2CB0
        case blobDB = 0xB1DB
    }

    private static let esc: UInt8 = 0x1B
    private static let channelPP = UInt8(ascii: "P")
    private static let channelAck = UInt8(ascii: "A")
    private static let opData: UInt8 = 1, opOpen: UInt8 = 2, opClose: UInt8 = 3
    private static let mss = 511

    private let queue = DispatchQueue(label: "pebble.phonelink")
    private var writer: Writer?
    private var handlers: [UInt16: Handler] = [:]

    // Receive state, on the firmware's thread (consume) under rxLock.
    private let rxLock = NSLock()
    private enum RxState { case text, esc, channel, frame, frameEnd }
    private var rxState = RxState.text
    private var rxChannel: UInt8 = 0
    private var rxFrame: [UInt8] = []

    // Session state, on `queue`.
    private(set) var isOpen = false
    private var lastRxSeq: Int = -1
    private var ppBuffer = Data()
    private var txQueue = Data()
    /// Messages sent before the session is open, sent once it is: what the iPhone queued for
    /// the app often arrives as it starts, before PebbleOS is up.
    private var pendingUntilOpen = Data()
    private static let pendingLimit = 256 * 1024
    /// What waits for the session, which opens once PebbleOS is up.
    private var workUntilOpen: [() -> Void] = []
    private var txFrames: [Data] = []        // control frames waiting (open/close)
    private var txInFlight: (seq: UInt8, payload: Data, consumed: Int)?
    private var txSeq: UInt8 = 0
    private var txTries = 0
    private var retryTimer: DispatchSourceTimer?
    private var openTimer: DispatchSourceTimer?

    var onSessionOpened: (() -> Void)?

    /// Sees every message PebbleOS sends, framed (length, endpoint, payload), for the developer
    /// connection. Set from any thread; called on the link's queue.
    var tap: ((Data) -> Void)? {
        get { queue.sync { _tap } }
        set { queue.async { self._tap = newValue } }
    }
    private var _tap: ((Data) -> Void)?

    func attach(writer: @escaping Writer) {
        queue.sync { self.writer = writer }
        register(.time) { [weak self] payload in self?.handleTime(payload) }
        register(.phoneVersion) { [weak self] payload in self?.handlePhoneVersion(payload) }
        register(.ping) { [weak self] payload in
            // Ping (0) → pong (1) with the same cookie.
            guard payload.first == 0 else { return }
            var reply = payload
            reply[reply.startIndex] = 1
            self?.send(.ping, reply)
        }
    }

    func register(_ endpoint: Endpoint, handler: @escaping Handler) {
        queue.async { self.handlers[endpoint.rawValue] = handler }
    }

    func register(rawEndpoint: UInt16, handler: @escaping Handler) {
        queue.async { self.handlers[rawEndpoint] = handler }
    }

    /// Endpoints whose messages the iPhone handles: app messages and run state (PebbleKit JS)
    /// and music. Each message from the watch goes to @p relay.
    func relay(_ endpoints: [Endpoint], to relay: @escaping (UInt16, Data) -> Void) {
        for e in endpoints {
            register(rawEndpoint: e.rawValue) { payload in relay(e.rawValue, payload) }
        }
    }

    /// Opens a session, retrying until the watch answers.
    func start() {
        queue.async { [self] in
            self.scheduleOpen()
            NotificationCenter.default.addObserver(
                forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil
            ) { [weak self] _ in self?.sendTime() }
        }
    }

    /// Asks the watch to open a session, again every 2 s until it does: no timer runs while
    /// the session is open.
    private func scheduleOpen() {
        guard openTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.5, repeating: 2.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.isOpen {
                self.openTimer?.cancel()
                self.openTimer = nil
                return
            }
            self.lastRxSeq = -1
            self.sendFrame(channel: Self.channelPP, seq: 0, payload: Data([Self.opOpen]))
        }
        timer.resume()
        openTimer = timer
    }

    // MARK: Sending Pebble Protocol messages

    func send(_ endpoint: Endpoint, _ payload: Data) {
        send(rawEndpoint: endpoint.rawValue, payload)
    }

    func send(rawEndpoint: UInt16, _ payload: Data) {
        TimelineWatcher.shared.observe(endpoint: rawEndpoint, payload)
        var msg = Data()
        msg.appendBE(UInt16(payload.count))
        msg.appendBE(rawEndpoint)
        msg.append(payload)
        queue.async {
            guard self.isOpen else {
                if self.pendingUntilOpen.count + msg.count <= Self.pendingLimit { self.pendingUntilOpen.append(msg) }
                return
            }
            self.txQueue.append(msg)
            self.pumpTx()
        }
    }

    /// Runs this now if PebbleOS is up, or as soon as it is.
    func whenOpen(_ work: @escaping () -> Void) {
        queue.async {
            if self.isOpen { work() } else { self.workUntilOpen.append(work) }
        }
    }

    /// Sets the watch's clock and time zone from this device's.
    func sendTime() {
        let tz = TimeZone.current
        let now = Date()
        var payload = Data([0x03])
        payload.appendBE(UInt32(now.timeIntervalSince1970))
        payload.appendBE(Int16(tz.secondsFromGMT(for: now) / 60))
        let name = Data(tz.identifier.utf8.prefix(32))
        payload.append(UInt8(name.count))
        payload.append(name)
        send(.time, payload)
    }

    // MARK: Receive (firmware thread)

    /// Takes the console's bytes; returns the plain text among them.
    func consume(_ bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        var text: [UInt8] = []
        var frames: [(UInt8, [UInt8])] = []
        rxLock.lock()
        for c in bytes {
            switch rxState {
            case .text:
                if c == Self.esc { rxState = .esc } else { text.append(c) }
            case .esc:
                if c == UInt8(ascii: "_") {
                    rxState = .channel
                } else {
                    text.append(Self.esc)
                    if c != Self.esc { text.append(c); rxState = .text }
                }
            case .channel:
                rxChannel = c
                rxFrame.removeAll(keepingCapacity: true)
                rxState = .frame
            case .frame:
                if c == Self.esc { rxState = .frameEnd } else { rxFrame.append(c) }
            case .frameEnd:
                rxState = .text
                if c == UInt8(ascii: "\\") { frames.append((rxChannel, rxFrame)) }
            }
        }
        rxLock.unlock()
        if !frames.isEmpty {
            queue.async { for (ch, b64) in frames { self.handleFrame(channel: ch, b64: b64) } }
        }
        return text
    }

    // MARK: Frames (queue)

    private func handleFrame(channel: UInt8, b64: [UInt8]) {
        guard let raw = Data(base64Encoded: Data(b64)), raw.count >= 5 else { return }
        var crc = CRC32.update(0, [channel])
        crc = CRC32.update(crc, raw)
        guard crc == CRC32.residue else { return }
        let seq = raw[raw.startIndex]
        let payload = raw.subdata(in: raw.startIndex + 1 ..< raw.endIndex - 4)

        if channel == Self.channelAck {
            if let acked = payload.first, let inFlight = txInFlight, acked == inFlight.seq {
                retryTimer?.cancel(); retryTimer = nil
                txInFlight = nil
                if inFlight.consumed > 0 { txQueue.removeFirst(inFlight.consumed) }
                pumpTx()
            }
            return
        }
        guard channel == Self.channelPP else { return }
        sendFrame(channel: Self.channelAck, seq: 0, payload: Data([seq]))
        if seq != 0 && Int(seq) == lastRxSeq { return }
        lastRxSeq = seq == 0 ? -1 : Int(seq)
        guard let op = payload.first else { return }
        switch op {
        case Self.opOpen:
            if !isOpen {
                // (Or already open: the data came first.)
                isOpen = true
                txSeq = 0
                ppBuffer.removeAll()
                txQueue.removeAll()
                txInFlight = nil
                sessionOpened()
            }
        case Self.opClose:
            isOpen = false
            scheduleOpen()
            txInFlight = nil
            txQueue.removeAll()
            retryTimer?.cancel(); retryTimer = nil
        case Self.opData:
            if !isOpen {
                // The watch opened its session and sends before its OPEN reply arrives (the
                // version request comes first): the session is open.
                isOpen = true
                txSeq = 0
                ppBuffer.removeAll()
                txQueue.removeAll()
                txInFlight = nil
                sessionOpened()
            }
            ppBuffer.append(payload.dropFirst())
            drainMessages()
        default: break
        }
    }

    private func drainMessages() {
        while ppBuffer.count >= 4 {
            let s = ppBuffer.startIndex
            let len = Int(ppBuffer[s]) << 8 | Int(ppBuffer[s + 1])
            let endpoint = UInt16(ppBuffer[s + 2]) << 8 | UInt16(ppBuffer[s + 3])
            guard ppBuffer.count >= 4 + len else { return }
            let payload = Data(ppBuffer[s + 4 ..< s + 4 + len])
            _tap?(Data(ppBuffer[s ..< s + 4 + len]))
            ppBuffer.removeFirst(4 + len)
            #if DEBUG
            print("pp rx endpoint \(endpoint): \(payload.prefix(24).map { String(format: "%02x", $0) }.joined())")
            #endif
            if let handler = handlers[endpoint] {
                handler(payload)
            }
        }
    }

    private func sessionOpened() {
        sendTime()
        #if DEBUG
        if !pendingUntilOpen.isEmpty { print("phone link: sending \(pendingUntilOpen.count) bytes held until open") }
        #endif
        txQueue.append(pendingUntilOpen)
        pendingUntilOpen.removeAll()
        pumpTx()
        workUntilOpen.forEach { $0() }
        workUntilOpen.removeAll()
        onSessionOpened?()
    }

    private func pumpTx() {
        guard txInFlight == nil, isOpen, !txQueue.isEmpty else { return }
        let len = min(txQueue.count, Self.mss)
        txSeq = txSeq == UInt8.max ? 1 : txSeq + 1
        var payload = Data([Self.opData])
        payload.append(txQueue.prefix(len))
        txInFlight = (txSeq, payload, len)
        txTries = 0
        transmitInFlight()
    }

    private func transmitInFlight() {
        guard let inFlight = txInFlight else { return }
        sendFrame(channel: Self.channelPP, seq: inFlight.seq, payload: inFlight.payload)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.4)
        timer.setEventHandler { [weak self] in
            guard let self, self.txInFlight != nil else { return }
            self.txTries += 1
            if self.txTries > 20 {
                self.isOpen = false
                self.scheduleOpen()
                self.txInFlight = nil
                self.txQueue.removeAll()
            } else {
                self.transmitInFlight()
            }
        }
        retryTimer?.cancel()
        retryTimer = timer
        timer.resume()
    }

    private func sendFrame(channel: UInt8, seq: UInt8, payload: Data) {
        var raw = Data([seq])
        raw.append(payload)
        var crc = CRC32.update(0, [channel])
        crc = CRC32.update(crc, raw)
        raw.appendLE(crc)
        var out = Data([Self.esc, UInt8(ascii: "_"), channel])
        out.append(raw.base64EncodedData())
        out.append(contentsOf: [Self.esc, UInt8(ascii: "\\")])
        writer?(out)
    }

    // MARK: Endpoint handlers (queue)

    private func handleTime(_ payload: Data) {
        // 0x04: the watch asks for the time.
        if payload.first == 0x04 { sendTime() }
    }

    private func handlePhoneVersion(_ payload: Data) {
        guard payload.first == 0x00 else { return }
        // PhoneAppVersion response (subsys/pp/version.c). The phone says it is a desktop (OS X):
        // PebbleOS then serves music over the Pebble Protocol instead of reading Apple's AMS
        // over Bluetooth, which only a real iPhone connection has.
        var r = Data([0x01])
        r.appendBE(UInt32(0xFFFF_FFFF))           // library version
        r.appendBE(UInt32(0))                     // session capabilities
        r.appendBE(UInt32(3))                     // platform: OS X
        r.append(2)                               // response version
        r.append(contentsOf: [4, 4, 0])           // app version 4.4.0
        // Run state, infinite log dumping, extended music, extended notifications, 8K app
        // messages, weather app, reminders app, imaging (album art), settings sync (WatchSettings).
        let caps: UInt32 = 1 << 0 | 1 << 1 | 1 << 2 | 1 << 3 | 1 << 5 | 1 << 11 | 1 << 12 | 1 << 17 | 1 << 23
        r.appendLE(caps)
        send(.phoneVersion, r)
    }
}

enum CRC32 {
    static let residue: UInt32 = 0x2144_DF1C
    private static let table: [UInt32] = (0 ..< 256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0 ..< 8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func update<S: Sequence>(_ crc: UInt32, _ bytes: S) -> UInt32 where S.Element == UInt8 {
        var c = ~crc
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return ~c
    }
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ v: T) {
        Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) }
    }

}
