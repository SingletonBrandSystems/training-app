import HealthKit
import WatchConnectivity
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
    @Published private(set) var distance: Double = 0   // meters
    @Published private(set) var linkProblem: String?
    @Published private(set) var startDate: Date?
    @Published private(set) var hrAvg: Double = 0
    /// Seconds spent in each heart-rate zone, index 0 = below zone 1.
    @Published private(set) var zoneSecs: [Double] = Array(repeating: 0, count: 6)
    private var hrSum = 0.0, hrN = 0.0
    private var lastHRAt: Date?
    private var outSince: Date?
    private var lastNudge = Date.distantPast

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var saveOnEnd = true
    private var lastHRSent = Date.distantPast
    private var mirrorWorks = false
    private var helloTask: Task<Void, Never>?

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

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
            distance = 0
            hrAvg = 0; hrSum = 0; hrN = 0
            zoneSecs = Array(repeating: 0, count: 6)
            lastHRAt = nil; outSince = nil
            hasState = false
            mirrorWorks = false
            linkProblem = nil
            let now = Date()
            startDate = now
            active = true
            s.startActivity(with: now)
            Task {
                try? await b.beginCollection(at: now)
                // Link the session to the iPhone; retry, since the phone may still be waking up.
                for attempt in 1...5 {
                    do { try await s.startMirroringToCompanionDevice(); break }
                    catch {
                        if attempt == 5 { self.linkProblem = error.localizedDescription }
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                }
            }
            // Until the phone has sent the current step, keep asking for it.
            helloTask?.cancel()
            helloTask = Task {
                while !Task.isCancelled, self.active, !self.hasState {
                    self.send(LinkMessage(t: "hello"), both: true)
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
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

    /// Sends to the phone over the mirrored session once it has proved to work, otherwise over WatchConnectivity.
    /// `both` sends over both (only for messages that are safe to receive twice).
    private func send(_ m: LinkMessage, both: Bool = false) {
        guard let d = m.data else { return }
        if let s = session, mirrorWorks || both {
            Task { try? await s.sendToRemoteWorkoutSession(data: d) }
            if !both { return }
        }
        let wc = WCSession.default
        if WCSession.isSupported(), wc.activationState == .activated, wc.isReachable {
            wc.sendMessageData(d, replyHandler: nil, errorHandler: nil)
        }
    }

    private func received(_ m: LinkMessage, viaMirror: Bool) {
        if viaMirror { mirrorWorks = true }
        switch m.t {
        case "state":
            guard let new = m.state else { return }
            let old = state
            state = new
            let first = !hasState
            hasState = true
            linkProblem = nil
            if first || new == old { return }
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

    /// Average, time in each zone, and a tap on the wrist when a cardio block drifts out of its target zone.
    private func trackHR(_ hr: Double) {
        let now = Date()
        hrSum += hr; hrN += 1; hrAvg = hrSum / hrN
        let mx = state.zmax ?? 0
        guard mx > 0 else { return }
        let z = Zones.zone(hr, max: mx)
        if let last = lastHRAt { zoneSecs[z] += min(now.timeIntervalSince(last), 10) }
        lastHRAt = now
        let zt = state.zt ?? 0
        guard zt > 0, state.kind == "walk", state.walkStart != nil else { outSince = nil; return }
        if z == zt || (zt == 1 && z == 0) { outSince = nil; return }
        let since = outSince ?? now
        outSince = since
        if now.timeIntervalSince(since) >= 20, now.timeIntervalSince(lastNudge) >= 60 {
            lastNudge = now
            WKInterfaceDevice.current().play(z > zt ? .directionDown : .directionUp)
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
        helloTask?.cancel()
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
        Task { @MainActor in for m in msgs { self.received(m, viaMirror: true) } }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        // Fall back to WatchConnectivity until the mirror proves itself again.
        Task { @MainActor in self.mirrorWorks = false }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let hrType = HKQuantityType(.heartRate), enType = HKQuantityType(.activeEnergyBurned)
        let dType = HKQuantityType(.distanceWalkingRunning)
        let hr = types.contains(hrType)
            ? b.statistics(for: hrType)?.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())) : nil
        let kcal = types.contains(enType)
            ? b.statistics(for: enType)?.sumQuantity()?.doubleValue(for: .kilocalorie()) : nil
        let dist = types.contains(dType)
            ? b.statistics(for: dType)?.sumQuantity()?.doubleValue(for: .meter()) : nil
        Task { @MainActor in
            if let kcal { self.energy = kcal }
            if let dist { self.distance = dist }
            if let hr { self.heartRate = hr; self.trackHR(hr) }
            // Live stats to the phone every 5 seconds.
            if self.heartRate > 0, Date().timeIntervalSince(self.lastHRSent) >= 5 {
                self.lastHRSent = Date()
                self.send(LinkMessage(t: "stats", bpm: self.heartRate, kcal: self.energy, dist: self.distance))
            }
        }
    }
}

extension WorkoutManager: WCSessionDelegate {
    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}

    nonisolated func session(_ s: WCSession, didReceiveMessageData data: Data) {
        guard let m = LinkMessage.from(data) else { return }
        Task { @MainActor in self.received(m, viaMirror: false) }
    }

    /// A queued "end" from the phone, delivered whenever the Watch came back in reach.
    nonisolated func session(_ s: WCSession, didReceiveUserInfo info: [String: Any]) {
        guard let d = info["m"] as? Data, let m = LinkMessage.from(d), m.t == "end",
              let at = info["at"] as? Double else { return }
        Task { @MainActor in
            guard self.active, let start = self.startDate, start.timeIntervalSince1970 <= at else { return }
            self.end(save: m.save ?? true)
        }
    }
}
