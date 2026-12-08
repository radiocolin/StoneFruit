import Foundation
import HealthKit
import PebbleOS

/// A workout started in PebbleOS's Workout app runs as a watchOS workout session: it goes
/// into Apple Health, StoneFruit keeps running in the background for it, and the watch's
/// heart rate reaches PebbleOS as it is measured.
final class WorkoutBridge: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, @unchecked Sendable {
    static let shared = WorkoutBridge()

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    func start() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        pbl_embed_set_workout_callback({ state, type, ctx in
            let bridge = Unmanaged<WorkoutBridge>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { bridge.changed(state: Int(state), type: Int(type)) }
        }, ctx)
    }

    /// What a workout writes and reads, asked for with the rest of Pebble Health's access.
    static let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType()]
    static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning),
    ]

    /// On the main queue.
    private func changed(state: Int, type: Int) {
        switch state {
        case 1:
            if let session {
                if session.state == .paused { session.resume() }
            } else {
                begin(type: type)
            }
        case 2:
            session?.pause()
        default:
            end()
        }
    }

    private func begin(type: Int) {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes) { [weak self] _, _ in
            DispatchQueue.main.async { self?.beginSession(type: type) }
        }
    }

    private func beginSession(type: Int) {
        guard session == nil else { return }
        let configuration = HKWorkoutConfiguration()
        // PebbleOS's types: 5 walk, 6 run, 7 open workout.
        switch type {
        case 5: configuration.activityType = .walking; configuration.locationType = .outdoor
        case 6: configuration.activityType = .running; configuration.locationType = .outdoor
        default: configuration.activityType = .other; configuration.locationType = .unknown
        }
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            let now = Date()
            session.startActivity(with: now)
            builder.beginCollection(withStart: now) { _, _ in }
        } catch {
            print("workout: \(error.localizedDescription)")
        }
    }

    private func end() {
        guard let session, let builder else { return }
        self.session = nil
        self.builder = nil
        session.end()
        builder.endCollection(withEnd: Date()) { _, _ in
            builder.finishWorkout { _, error in
                if let error { print("workout: not saved: \(error.localizedDescription)") }
            }
        }
    }

    // MARK: HKWorkoutSessionDelegate

    func workoutSession(_ session: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {}

    func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        print("workout: \(error.localizedDescription)")
    }

    // MARK: HKLiveWorkoutBuilderDelegate

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heartRate = HKQuantityType(.heartRate)
        guard collectedTypes.contains(heartRate),
              let bpm = workoutBuilder.statistics(for: heartRate)?.mostRecentQuantity()?
                  .doubleValue(for: HKUnit.count().unitDivided(by: .minute())) else { return }
        Task { @MainActor in PebbleEngine.shared.sensors.sendHeartRate(bpm, at: Date()) }
    }
}
