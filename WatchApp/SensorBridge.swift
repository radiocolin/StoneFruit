import CoreLocation
import CoreMotion
import Foundation
import HealthKit
import PebbleOS
import WatchKit

/// Feeds the Apple Watch's own hardware to PebbleOS through the QEMU serial
/// protocol the native build's simulated drivers listen to
/// (`pebble/debug/qemu/serial.c`): battery, accelerometer, taps, compass, the phone's
/// connection, time format and health metrics in; the vibration motor out, played as haptics.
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
    private let health = HKHealthStore()
    private let compass = CompassFeed()
    private var compassWanted = false
    private var phoneConnected = true
    private var disconnectWork: DispatchWorkItem?

    // Receive state, firmware thread.
    private let rxLock = NSLock()
    private var rx: [UInt8] = []

    func attach(writer: @escaping Writer) {
        queue.sync { self.writer = writer }
    }

    func start() {
        queue.async { [self] in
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
        // The accelerometer runs only while a Pebble app samples it (PebbleOS says when).
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        pbl_embed_set_motion_callback({ wanted, ctx in
            let bridge = Unmanaged<SensorBridge>.fromOpaque(ctx!).takeUnretainedValue()
            bridge.queue.async {
                bridge.motionWanted = wanted
                bridge.updateMotion()
            }
        }, ctx)
        // Vibrations arrive whole as they start, to play as haptics of their own shape.
        pbl_embed_set_vibes_callback({ durations, strengths, count, _ in
            guard let durations, let strengths else { return }
            let steps = (0 ..< count).map { (ms: Int(durations[$0]), strength: Int(strengths[$0])) }
            DispatchQueue.main.async { Haptics.play(steps) }
        }, ctx)
        // The compass, likewise, only while a Pebble app reads it.
        pbl_embed_set_compass_callback({ wanted, ctx in
            let bridge = Unmanaged<SensorBridge>.fromOpaque(ctx!).takeUnretainedValue()
            bridge.queue.async {
                bridge.compassWanted = wanted
                bridge.updateCompass()
            }
        }, ctx)
        compass.onHeading = { [weak self] heading, status in
            guard let self else { return }
            self.queue.async {
                var payload = Data()
                payload.appendBE(UInt32(heading))
                payload.append(status)
                self.send(.compass, payload)
            }
        }
        if UserDefaults.standard.bool(forKey: "healthEnabled") { startHealth() }
    }

    /// On `queue`.
    private func updateCompass() {
        let run = inFront && compassWanted
        DispatchQueue.main.async { self.compass.run(run) }
    }

    /// Whether the iPhone is in reach, for apps' and watchfaces' phone connection. A drop is
    /// told only once it has lasted a while, as WatchConnectivity flickers.
    func setPhoneConnected(_ connected: Bool) {
        queue.async { [self] in
            self.disconnectWork?.cancel()
            self.disconnectWork = nil
            guard connected != self.phoneConnected else { return }
            if connected {
                self.phoneConnected = true
                self.send(.bluetoothConnection, Data([1]))
            } else {
                let work = DispatchWorkItem { [self] in
                    self.phoneConnected = false
                    self.send(.bluetoothConnection, Data([0]))
                }
                self.disconnectWork = work
                self.queue.asyncAfter(deadline: .now() + 20, execute: work)
            }
        }
    }

    /// The accelerometer runs only while StoneFruit is in front: it is the costliest sensor, and
    /// wrist flicks and motion apps only matter while the Pebble's screen is in view.
    /// Whether a Pebble app samples the accelerometer, and whether StoneFruit is in front:
    /// the Apple Watch's accelerometer runs only when both are true. Pebble Health doesn't need
    /// it here: Apple Health already counts steps, and StoneFruit passes them on.
    private var motionWanted = false
    private var inFront = true

    func pauseMotion() {
        queue.async {
            self.inFront = false
            self.updateMotion()
            self.updateCompass()
        }
    }

    func resumeMotion() {
        queue.async {
            self.inFront = true
            self.updateMotion()
            self.updateCompass()
        }
    }

    /// On `queue`.
    private func updateMotion() {
        let run = inFront && motionWanted
        pbl_embed_set_motion_active(run)
        if run {
            if !motion.isAccelerometerActive { startMotion() }
        } else {
            motion.stopAccelerometerUpdates()
            pendingSamples.removeAll()
        }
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
            HKQuantityType(.appleExerciseTime), HKCategoryType(.sleepAnalysis),
            HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
        ]
        health.requestAuthorization(toShare: WorkoutBridge.shareTypes, read: types.union(WorkoutBridge.readTypes)) { [weak self] _, _ in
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
            guard self != nil else { return }
            Task { @MainActor in
                // Insights are chosen in Pebble Settings on the iPhone: keep them; turn them on
                // with tracking the first time.
                let current = WatchSettings.shared.values["activityPreferences"].map { [UInt8]($0) }
                let insights: [UInt8] = current.flatMap { $0.count >= 7 && $0[4] != 0 ? [$0[5], $0[6]] : nil }
                    ?? [enabled ? 1 : 0, enabled ? 1 : 0]
                prefs.append(enabled ? 1 : 0)
                prefs.append(contentsOf: insights)
                prefs.append(UInt8(bitPattern: age))
                prefs.append(UInt8(bitPattern: sex))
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
        // QEMU health metrics: 0 steps, 1 active seconds, 2 resting kcal, 3 active kcal,
        // 4 distance, 5 sleep seconds, 6 restful sleep seconds.
        let metrics: [(HKQuantityTypeIdentifier, HKUnit, UInt8, Double)] = [
            (.stepCount, .count(), 0, 1),
            (.appleExerciseTime, .minute(), 1, 60),
            (.basalEnergyBurned, .kilocalorie(), 2, 1),
            (.activeEnergyBurned, .kilocalorie(), 3, 1),
            (.distanceWalkingRunning, .meter(), 4, 1),
        ]
        for (id, unit, metric, scale) in metrics {
            let q = HKStatisticsQuery(quantityType: HKQuantityType(id), quantitySamplePredicate: predicate,
                                      options: .cumulativeSum) { [weak self] _, stats, _ in
                guard let sum = stats?.sumQuantity() else { return }
                self?.queue.async { self?.sendHealth(metric, sum.doubleValue(for: unit) * scale) }
            }
            health.execute(q)
        }
        // Last night's sleep, from 6 pm yesterday: Pebble sessions with deep sleep as "restful".
        let night = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-6 * 3600), end: Date())
        let sleep = HKSampleQuery(sampleType: HKCategoryType(.sleepAnalysis), predicate: night,
                                  limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { [weak self] _, samples, _ in
            guard let samples = samples as? [HKCategorySample] else { return }
            self?.queue.async { self?.sendSleep(samples) }
        }
        health.execute(sleep)
        queryMinutes()
        // The most recent heart rate the watch measured.
        let hr = HKSampleQuery(sampleType: HKQuantityType(.heartRate), predicate: nil, limit: 1,
                               sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { [weak self] _, samples, _ in
            guard let s = samples?.first as? HKQuantitySample else { return }
            let bpm = s.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            self?.sendHeartRate(bpm, at: s.endDate)
        }
        health.execute(hr)
    }

    /// Steps and heart rate of each minute since the start of yesterday, for Pebble Health's
    /// charts, heart rate zones and apps' minute history. Apple Health sums steps across the
    /// iPhone and the watch without counting them twice.
    private func queryMinutes() {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: now))!
        let count = min(Int(now.timeIntervalSince(start) / 60) + 1, 2 * 1440 + 60)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
        let minute = DateComponents(minute: 1)
        var steps = [UInt8](repeating: 0, count: count)
        var bpm = [UInt8](repeating: 0, count: count)
        let group = DispatchGroup()
        func index(_ d: Date) -> Int? {
            let i = Int(d.timeIntervalSince(start) / 60)
            return (0..<count).contains(i) ? i : nil
        }

        group.enter()
        let stepQuery = HKStatisticsCollectionQuery(quantityType: HKQuantityType(.stepCount),
                                                    quantitySamplePredicate: predicate, options: .cumulativeSum,
                                                    anchorDate: start, intervalComponents: minute)
        stepQuery.initialResultsHandler = { _, results, _ in
            results?.enumerateStatistics(from: start, to: now) { stats, _ in
                if let i = index(stats.startDate), let sum = stats.sumQuantity() {
                    steps[i] = UInt8(clamping: Int(sum.doubleValue(for: .count()).rounded()))
                }
            }
            group.leave()
        }
        health.execute(stepQuery)

        group.enter()
        let hrQuery = HKStatisticsCollectionQuery(quantityType: HKQuantityType(.heartRate),
                                                  quantitySamplePredicate: predicate, options: .discreteAverage,
                                                  anchorDate: start, intervalComponents: minute)
        hrQuery.initialResultsHandler = { _, results, _ in
            let unit = HKUnit.count().unitDivided(by: .minute())
            results?.enumerateStatistics(from: start, to: now) { stats, _ in
                if let i = index(stats.startDate), let avg = stats.averageQuantity() {
                    bpm[i] = UInt8(clamping: Int(avg.doubleValue(for: unit).rounded()))
                }
            }
            group.leave()
        }
        health.execute(hrQuery)

        group.notify(queue: queue) { [weak self] in
            self?.sendMinutes(start: start, steps: steps, bpm: bpm)
        }
    }

    /// The watch measures heart rate every few minutes at rest: each reading stands for the
    /// minutes after it, up to 10, as a Pebble's interval readings do.
    func sendMinutes(start: Date, steps: [UInt8], bpm: [UInt8]) {
        var filled = bpm
        var last: UInt8 = 0, age = 0
        for i in filled.indices {
            if bpm[i] != 0 {
                last = bpm[i]; age = 0
            } else if last != 0, age < 9 {
                filled[i] = last; age += 1
            } else {
                last = 0
            }
        }
        pbl_embed_health_set_minutes(Int32(clamping: Int(start.timeIntervalSince1970)), steps, filled, steps.count)
    }

    func sendHeartRate(_ bpm: Double, at date: Date) {
        pbl_embed_health_set_heart_rate(UInt8(clamping: Int(bpm.rounded())), UInt32(max(0, date.timeIntervalSince1970)))
    }

    /// Apple's sleep stages as Pebble sleep: stages less than 20 minutes apart join one session,
    /// and deep sleep within them is restful.
    func sendSleep(_ samples: [HKCategorySample]) {
        let asleep: Set<Int> = [HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                                HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                                HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                                HKCategoryValueSleepAnalysis.asleepREM.rawValue]
        let deepValue = HKCategoryValueSleepAnalysis.asleepDeep.rawValue
        let spans = samples.filter { asleep.contains($0.value) }
            .map { (start: $0.startDate, end: $0.endDate, deep: $0.value == deepValue) }
        sendSleep(spans)
    }

    func sendSleep(_ spans: [(start: Date, end: Date, deep: Bool)]) {
        func merge(_ list: [(start: Date, end: Date)], gap: TimeInterval) -> [(start: Date, end: Date)] {
            var out: [(start: Date, end: Date)] = []
            for s in list.sorted(by: { $0.start < $1.start }) {
                if let last = out.last, s.start.timeIntervalSince(last.end) <= gap {
                    out[out.count - 1].end = max(last.end, s.end)
                } else {
                    out.append(s)
                }
            }
            return out
        }
        let sessions = merge(spans.map { ($0.start, $0.end) }, gap: 20 * 60)
        let restful = merge(spans.filter(\.deep).map { ($0.start, $0.end) }, gap: 60)
            .filter { $0.end.timeIntervalSince($0.start) >= 5 * 60 }
        var starts: [Int32] = [], minutes: [UInt16] = [], kinds: [Bool] = []
        for (list, isRestful) in [(sessions, false), (restful, true)] {
            for s in list.prefix(isRestful ? 32 - starts.count : 16) {
                starts.append(Int32(clamping: Int(s.start.timeIntervalSince1970)))
                minutes.append(UInt16(clamping: Int(s.end.timeIntervalSince(s.start) / 60)))
                kinds.append(isRestful)
            }
        }
        pbl_embed_health_set_sleep(starts, minutes, kinds, starts.count)
    }

    /// Debug: a metric as if from Apple Health.
    func injectHealth(_ metric: UInt8, _ value: Double) {
        queue.async { self.sendHealth(metric, value) }
    }

    private func sendHealth(_ metric: UInt8, _ value: Double) {
        var payload = Data([metric])
        payload.appendBE(Int32(clamping: Int(value.rounded())))
        send(.healthMetric, payload)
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

    /// The firmware's QEMU channel bytes, on a firmware thread. Nothing in them is needed: the
    /// motor's on and off (Proto.vibration) come whole from the vibration pattern callback.
    func consume(_ bytes: UnsafeBufferPointer<UInt8>) {
        rxLock.lock()
        rx.append(contentsOf: bytes)
        while true {
            // Resynchronize on the header signature.
            while rx.count >= 2 && !(rx[0] == 0xFE && rx[1] == 0xED) { rx.removeFirst() }
            guard rx.count >= 6 else { break }
            let len = Int(rx[4]) << 8 | Int(rx[5])
            guard rx.count >= 6 + len + 2 else { break }
            rx.removeFirst(6 + len + 2)
        }
        rxLock.unlock()
    }
}

/// A Pebble vibration pattern as Apple Watch haptics, each pulse at its time: the double pulse's
/// 100 ms pulses light, pulses up to 220 ms firm, and the short pulse (250 ms, a notification's)
/// and longer strong. Weak pulses play a step lighter.
@MainActor
enum Haptics {
    /// watchOS drops haptics played too close together.
    private static let minGap: TimeInterval = 0.12
    private static var lastPlayed = Date.distantPast

    static func play(_ steps: [(ms: Int, strength: Int)]) {
        #if DEBUG
        print("haptic: \(steps.map { "\($0.ms)@\($0.strength)" }.joined(separator: " "))")
        #endif
        guard steps.contains(where: { $0.strength > 0 }) else { return }
        // watchOS ignores haptics from an app that isn't active, as with the wrist down.
        switch PebbleEngine.shared.visibility {
        case .active: Alarms.shared.askOnce()
        case .dimmed: return Alarms.shared.vibrate()
        case .hidden: return
        }
        var offset = 0
        for step in steps {
            defer { offset += step.ms }
            guard step.strength > 0 else { continue }
            let type: WKHapticType
            switch step.ms {
            case ..<120: type = .click
            case ..<220: type = step.strength < 40 ? .click : .start
            default: type = step.strength < 40 ? .start : .notification
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(offset)) {
                let now = Date()
                guard now.timeIntervalSince(lastPlayed) >= minGap else { return }
                lastPlayed = now
                WKInterfaceDevice.current().play(type)
            }
        }
    }
}

/// The Apple Watch's compass (Series 5 and later), as PebbleOS headings: 0x10000 is 360°.
final class CompassFeed: NSObject, CLLocationManagerDelegate {
    /// Heading and calibration status (0 invalid, 1 calibrating, 2 calibrated), on the main queue.
    var onHeading: ((UInt32, UInt8) -> Void)?
    private var manager: CLLocationManager?

    /// On the main queue.
    func run(_ on: Bool) {
        guard CLLocationManager.headingAvailable() else { return }
        if on {
            if manager == nil {
                let m = CLLocationManager()
                m.delegate = self
                m.headingFilter = 1
                manager = m
            }
            manager?.startUpdatingHeading()
        } else {
            manager?.stopUpdatingHeading()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        // PebbleOS headings run counterclockwise from north, as its compass apps expect.
        let degrees = (360 - heading.magneticHeading).truncatingRemainder(dividingBy: 360)
        let status: UInt8 = heading.headingAccuracy < 0 ? 0 : heading.headingAccuracy > 25 ? 1 : 2
        onHeading?(UInt32(degrees / 360 * 0x10000) & 0xFFFF, status)
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }
}

