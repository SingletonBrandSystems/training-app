import HealthKit
import WatchKit

@MainActor
final class WorkoutManager: NSObject, ObservableObject {
    static let shared = WorkoutManager()

    let store = HKHealthStore()
    @Published private(set) var active = false
    @Published private(set) var state = LinkState()
    @Published private(set) var hasState = false
    @Published private(set) var heartRate: Double = 0
    @Published private(set) var energy: Double = 0
    @Published private(set) var startDate: Date?

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var saveOnEnd = true
    private var lastHRSent = Date.distantPast

    func authorize() async {
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned),
                                        HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning)]
        let read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate),
                                       HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning)]
        try? await store.requestAuthorization(toShare: share, read: read)
    }

    /// Starts the Health workout and mirrors it to the iPhone.
    func start(_ config: HKWorkoutConfiguration) {
        guard session == nil else { return }
        do {
            let s = try HKWorkoutSession(healthStore: store, configuration: config)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            s.delegate = self
            b.delegate = self
            session = s
            builder = b
            saveOnEnd = true
            heartRate = 0
            energy = 0
            hasState = false
            let now = Date()
            startDate = now
            active = true
            s.startActivity(with: now)
            Task {
                try? await b.beginCollection(at: now)
                try? await s.startMirroringToCompanionDevice()
            }
        } catch {
            active = false
        }
    }

    /// Ends the workout; saves it to Health unless the iPhone closed it without saving.
    func end(save: Bool = true) {
        guard let s = session else { return }
        saveOnEnd = save
        s.end()
    }

    func tap(_ a: String) {
        send(LinkMessage(t: "tap", a: a))
        WKInterfaceDevice.current().play(.click)
    }

    func logLift(w: Double, r: Int, rir: Int) {
        let ws = w.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(w)) : String(w)
        send(LinkMessage(t: "lift", lift: LinkLift(w: ws, r: String(r), rir: String(rir))))
        WKInterfaceDevice.current().play(.success)
    }

    private func send(_ m: LinkMessage) {
        guard let s = session, let d = m.data else { return }
        Task { try? await s.sendToRemoteWorkoutSession(data: d) }
    }

    private func received(_ m: LinkMessage) {
        switch m.t {
        case "state":
            guard let new = m.state else { return }
            let old = state
            state = new
            let first = !hasState
            hasState = true
            if first { return }
            // Haptics for what the phone's voice says out loud.
            if new.kind == "rest" && old.kind != "rest" { WKInterfaceDevice.current().play(.stop) }
            else if old.kind == "rest" && new.kind != "rest" { WKInterfaceDevice.current().play(.start) }
            else if new.endsAt > 0 && old.endsAt == 0 { WKInterfaceDevice.current().play(.start) }
            else if new.step != old.step { WKInterfaceDevice.current().play(.click) }
        case "end":
            end(save: m.save ?? true)
        default:
            break
        }
    }

    private func finished() {
        let save = saveOnEnd
        guard let b = builder else { return reset() }
        Task {
            try? await b.endCollection(at: Date())
            if save { _ = try? await b.finishWorkout() } else { b.discardWorkout() }
            reset()
        }
    }

    private func reset() {
        session = nil
        builder = nil
        active = false
        hasState = false
        state = LinkState()
        startDate = nil
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        guard to == .ended else { return }
        Task { @MainActor in self.finished() }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let msgs = data.compactMap(LinkMessage.from)
        Task { @MainActor in for m in msgs { self.received(m) } }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {}
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let hrType = HKQuantityType(.heartRate), enType = HKQuantityType(.activeEnergyBurned)
        let hr = types.contains(hrType)
            ? b.statistics(for: hrType)?.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())) : nil
        let kcal = types.contains(enType)
            ? b.statistics(for: enType)?.sumQuantity()?.doubleValue(for: .kilocalorie()) : nil
        Task { @MainActor in
            if let kcal { self.energy = kcal }
            guard let hr else { return }
            self.heartRate = hr
            if Date().timeIntervalSince(self.lastHRSent) >= 5 {
                self.lastHRSent = Date()
                self.send(LinkMessage(t: "hr", bpm: hr))
            }
        }
    }
}
