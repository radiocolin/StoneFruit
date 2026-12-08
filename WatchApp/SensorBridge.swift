import CoreMotion
import Foundation
import HealthKit
import PebbleOS
import WatchKit

/// Feeds the Apple Watch's own hardware to PebbleOS through the QEMU serial
/// protocol the native build's simulated drivers listen to
/// (`pebble/debug/qemu/serial.c`): battery, accelerometer, taps, time format
/// and health metrics in; the vibration motor out, played as haptics.
final class SensorBridge: @unchecked Sendable {
    typealias Writer = (Data) -> Void

    private enum Proto: UInt16 {
        case tap = 2, bluetoothConnection = 3, compass = 4, battery = 5, accel = 6
        case vibration = 7, timeFormat = 9, healthMetric = 12, heartRate = 13
    }

    private let queue = DispatchQueue(label: "pebble.sensors")
    private var writer: Writer?
    private var timer: DispatchSourceTimer?
    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    private var pendingSamples: [(Int16, Int16, Int16)] = []
    private var lastTap = Date.distantPast
    private var lastHaptic = Date.distantPast
    private let health = HKHealthStore()

    // Receive state, firmware thread.
    private let rxLock = NSLock()
    private var rx: [UInt8] = []

    func attach(writer: @escaping Writer) {
        queue.sync { self.writer = writer }
    }

    func start() {
        queue.async {
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            // Battery and time format don't change often; a wake-up a few minutes apart.
            t.schedule(deadline: .now() + 2, repeating: 180)
            t.setEventHandler { [weak self] in self?.periodic() }
            t.resume()
            self.timer = t
        }
        DispatchQueue.main.async {
            WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        }
        startMotion()
        if UserDefaults.standard.bool(forKey: "healthEnabled") { startHealth() }
    }

    /// The accelerometer runs only while StoneFruit is in front: it is the costliest sensor, and
    /// wrist flicks and motion apps only matter while the Pebble's screen is in view.
    func pauseMotion() {
        motion.stopAccelerometerUpdates()
        // PebbleOS would otherwise go on sampling the last value for its activity tracking.
        pbl_embed_set_motion_active(false)
        queue.async { self.pendingSamples.removeAll() }
    }

    func resumeMotion() {
        pbl_embed_set_motion_active(true)
        if !motion.isAccelerometerActive { startMotion() }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
        timer?.cancel()
    }

    /// Re-sends everything, e.g. once the app is back in front.
    func refresh() {
        queue.async { self.periodic() }
    }

    /// A tap on an axis, as a wrist flick sends.
    func simulateTap(axis: UInt8 = 2, positive: Bool = true) {
        queue.async { self.send(.tap, Data([axis, positive ? 1 : 0xFF])) }
    }

    // MARK: Periodic state

    private func periodic() {
        sendBattery()
        sendTimeFormat()
        queryHealth()
    }

    private func sendBattery() {
        DispatchQueue.main.async {
            let device = WKInterfaceDevice.current()
            var level = device.batteryLevel
            let charging = device.batteryState == .charging || device.batteryState == .full
            if level < 0 { level = 1 } // the simulator has no battery
            let pct = UInt8(max(0, min(100, Int((level * 100).rounded()))))
            self.queue.async { self.send(.battery, Data([pct, charging ? 1 : 0])) }
        }
    }

    private func sendTimeFormat() {
        // Seeded from the watch's locale once; after that it is a Pebble setting.
        guard !UserDefaults.standard.bool(forKey: "timeFormatSeeded") else { return }
        UserDefaults.standard.set(true, forKey: "timeFormatSeeded")
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h"
        send(.timeFormat, Data([format.contains("H") || format.contains("k") ? 1 : 0]))
    }

    // MARK: Accelerometer

    private func startMotion() {
        guard motion.isAccelerometerAvailable else { return }
        motionQueue.maxConcurrentOperationCount = 1
        motion.accelerometerUpdateInterval = 1.0 / 25.0
        motion.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            // Pebble axes match the watch's: x to 3 o'clock, y to 12, z out of the screen; milli-g.
            func mg(_ v: Double) -> Int16 { Int16(max(-4000, min(4000, v * 1000))) }
            let sample = (mg(a.x), mg(a.y), mg(a.z))
            self.queue.async { self.accelSample(sample, magnitude: (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot(), raw: a) }
        }
    }

    private func accelSample(_ s: (Int16, Int16, Int16), magnitude: Double, raw: CMAcceleration) {
        pendingSamples.append(s)
        if pendingSamples.count >= 5 {
            var payload = Data([UInt8(pendingSamples.count)])
            for (x, y, z) in pendingSamples {
                payload.appendBE(x); payload.appendBE(y); payload.appendBE(z)
            }
            pendingSamples.removeAll(keepingCapacity: true)
            send(.accel, payload)
        }
        // A wrist flick is a tap: it lights the backlight and reaches the tap service.
        if magnitude > 2.2, Date().timeIntervalSince(lastTap) > 1 {
            lastTap = Date()
            let axes = [abs(raw.x), abs(raw.y), abs(raw.z)]
            let axis = axes.firstIndex(of: axes.max()!)!
            let value = [raw.x, raw.y, raw.z][axis]
            send(.tap, Data([UInt8(axis), value >= 0 ? 1 : 0xFF]))
        }
    }

    // MARK: Health

    /// Asks for Health access (from Settings) and starts feeding Pebble Health.
    func startHealth() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let types: Set<HKObjectType> = [
            HKQuantityType(.stepCount), HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.activeEnergyBurned), HKQuantityType(.basalEnergyBurned),
            HKQuantityType(.heartRate), HKQuantityType(.height), HKQuantityType(.bodyMass),
            HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
        ]
        health.requestAuthorization(toShare: nil, read: types) { [weak self] _, _ in
            // Pebble Health is on whatever the answer: without Apple Health it counts steps
            // from the watch's accelerometer itself.
            self?.queue.async {
                self?.sendActivityPreferences()
                self?.queryHealth()
            }
        }
    }

    /// Turns Pebble Health off, as its switch in the Pebble app does.
    func stopHealth() {
        queue.async { self.sendActivityPreferences() }
    }

    /// PebbleOS's activity preferences (ActivitySettings in prefs "activityPreferences"):
    /// tracking on or off as the Health setting says, and the body measurements its step,
    /// distance and calorie estimates use, from Apple Health when it shares them. A Pebble gets
    /// these from the Pebble app; without them its Health app asks to be enabled there.
    func sendActivityPreferences() {
        let enabled = UserDefaults.standard.bool(forKey: "healthEnabled")
        var heightMM: Int16 = 1620, weightDag: Int16 = 7539, age: Int8 = 30, sex: Int8 = 0
        if let dob = try? health.dateOfBirthComponents().date {
            age = Int8(clamping: Calendar.current.dateComponents([.year], from: dob, to: Date()).year ?? 30)
        }
        if let s = try? health.biologicalSex().biologicalSex {
            sex = s == .male ? 1 : s == .female ? 0 : 2
        }
        let group = DispatchGroup()
        for (type, unit) in [(HKQuantityType(.height), HKUnit.meterUnit(with: .milli)),
                             (HKQuantityType(.bodyMass), HKUnit.gramUnit(with: .deca))] {
            group.enter()
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, samples, _ in
                if let v = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit) {
                    if type == HKQuantityType(.height) { heightMM = Int16(clamping: Int(v)) } else { weightDag = Int16(clamping: Int(v)) }
                }
                group.leave()
            }
            health.execute(q)
        }
        group.notify(queue: queue) { [weak self] in
            var prefs = Data()
            prefs.appendLE(heightMM)
            prefs.appendLE(weightDag)
            prefs.append(contentsOf: [enabled ? 1 : 0, enabled ? 1 : 0, enabled ? 1 : 0])
            prefs.append(UInt8(bitPattern: age))
            prefs.append(UInt8(bitPattern: sex))
            guard self != nil else { return }
            Task { @MainActor in
                Notifications.blobInsert(on: PebbleEngine.shared.phone, db: 7,
                                         key: Data("activityPreferences".utf8), value: prefs)
            }
        }
    }

    private func queryHealth() {
        guard HKHealthStore.isHealthDataAvailable(),
              UserDefaults.standard.bool(forKey: "healthEnabled") else { return }
        let start = Calendar.current.startOfDay(for: Date())
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let metrics: [(HKQuantityTypeIdentifier, HKUnit, UInt8)] = [
            (.stepCount, .count(), 0),
            (.activeEnergyBurned, .kilocalorie(), 3),
            (.basalEnergyBurned, .kilocalorie(), 2),
            (.distanceWalkingRunning, .meter(), 4),
        ]
        for (id, unit, metric) in metrics {
            let q = HKStatisticsQuery(quantityType: HKQuantityType(id), quantitySamplePredicate: predicate,
                                      options: .cumulativeSum) { [weak self] _, stats, _ in
                guard let sum = stats?.sumQuantity() else { return }
                let value = Int32(clamping: Int(sum.doubleValue(for: unit)))
                var payload = Data([metric])
                payload.appendBE(value)
                self?.queue.async { self?.send(.healthMetric, payload) }
            }
            health.execute(q)
        }
        let hr = HKSampleQuery(sampleType: HKQuantityType(.heartRate), predicate: nil, limit: 1,
                               sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { [weak self] _, samples, _ in
            guard let s = samples?.first as? HKQuantitySample else { return }
            let bpm = s.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            self?.queue.async { self?.send(.heartRate, Data([UInt8(clamping: Int(bpm)), 3])) }
        }
        health.execute(hr)
    }

    // MARK: Framing

    private func send(_ proto: Proto, _ payload: Data) {
        var frame = Data()
        frame.appendBE(UInt16(0xFEED))
        frame.appendBE(proto.rawValue)
        frame.appendBE(UInt16(payload.count))
        frame.append(payload)
        frame.appendBE(UInt16(0xBEEF))
        writer?(frame)
    }

    /// The firmware's QEMU channel bytes, on a firmware thread.
    func consume(_ bytes: UnsafeBufferPointer<UInt8>) {
        rxLock.lock()
        rx.append(contentsOf: bytes)
        var messages: [(UInt16, [UInt8])] = []
        while true {
            // Resynchronize on the header signature.
            while rx.count >= 2 && !(rx[0] == 0xFE && rx[1] == 0xED) { rx.removeFirst() }
            guard rx.count >= 6 else { break }
            let proto = UInt16(rx[2]) << 8 | UInt16(rx[3])
            let len = Int(rx[4]) << 8 | Int(rx[5])
            guard rx.count >= 6 + len + 2 else { break }
            messages.append((proto, Array(rx[6 ..< 6 + len])))
            rx.removeFirst(6 + len + 2)
        }
        rxLock.unlock()
        for (proto, payload) in messages where proto == Proto.vibration.rawValue {
            if payload.first == 1 { vibrate() }
        }
    }

    private func vibrate() {
        #if DEBUG
        print("haptic: vibration motor on")
        #endif
        DispatchQueue.main.async {
            let now = Date()
            // A burst of pulses (a notification) gets one strong haptic, then clicks.
            let type: WKHapticType = now.timeIntervalSince(self.lastHaptic) > 1.5 ? .notification : .click
            self.lastHaptic = now
            WKInterfaceDevice.current().play(type)
        }
    }
}
