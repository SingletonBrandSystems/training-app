import Foundation
import HealthKit
import WatchConnectivity

/// Apple Health for the iPhone app:
/// - asks once for permission,
/// - saves each finished workout to Health (the Watch saves it instead when it ran the session, with heart rate),
/// - launches the Watch workout when a workout starts on the phone and relays steps and taps between them,
/// - reads sleep, resting heart rate, HRV, steps and weight for the Today readiness card.
@MainActor
final class Health: NSObject {
    static let shared = Health()

    let store = HKHealthStore()
    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Called with each message from the Watch (taps, a logged set, heart rate).
    var onWatch: ((LinkMessage) -> Void)?

    private var mirrored: HKWorkoutSession?
    private var started: Date?
    private var block = ""
    private var kind = ""
    private var lastState: LinkState?
    private var watchRan = false

    private var shareTypes: Set<HKSampleType> {
        [HKObjectType.workoutType(),
         HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate),
         HKQuantityType(.distanceWalkingRunning), HKQuantityType(.bodyMass)]
    }
    private var readTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(),
         HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
         HKQuantityType(.stepCount), HKQuantityType(.bodyMass), HKQuantityType(.activeEnergyBurned),
         HKQuantityType(.distanceWalkingRunning), HKCategoryType(.sleepAnalysis),
         HKCharacteristicType(.dateOfBirth)]
    }

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        guard available else { return }
        // A workout the Watch starts is mirrored here, so the phone can follow and steer it.
        store.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.adopt(session) }
        }
    }

    /// Asks for Health access once. iOS shows the sheet only the first time.
    func authorize() async {
        guard available else { return }
        try? await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    // MARK: workouts

    func workoutStarted(block: String, kind: String) {
        guard available else { return }
        self.block = block
        self.kind = kind
        started = Date()
        lastState = nil
        watchRan = false
        let config = TrainActivity.configuration(block: block, kind: kind)
        // Opens Train on the Watch and starts the workout there. Fails quietly without a Watch.
        store.startWatchApp(with: config) { _, _ in }
    }

    func update(_ state: LinkState) {
        lastState = state
        send(LinkMessage(t: "state", state: state))
    }

    func workoutEnded(save: Bool) {
        let start = started
        started = nil
        if watchRan {
            // The Watch ran the session: it ends it and saves the workout with heart rate, or discards it.
            send(LinkMessage(t: "end", save: save))
            queueEnd(save: save)
            mirrored = nil
            watchRan = false
            return
        }
        guard save, let start, available else { return }
        let end = Date()
        guard end.timeIntervalSince(start) >= 60 else { return }
        let config = TrainActivity.configuration(block: block, kind: kind)
        Task {
            let b = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
            do {
                try await b.beginCollection(at: start)
                try await b.endCollection(at: end)
                _ = try await b.finishWorkout()
            } catch {}
        }
    }

    /// Every message from the Watch, from either channel.
    fileprivate func incoming(_ m: LinkMessage) {
        if started != nil { watchRan = true }
        if m.t == "hello" {
            if let s = lastState { send(LinkMessage(t: "state", state: s)) }
            return
        }
        onWatch?(m)
    }

    private func adopt(_ session: HKWorkoutSession) {
        mirrored = session
        watchRan = true
        session.delegate = self
        if let s = lastState { send(LinkMessage(t: "state", state: s)) }
    }

    /// Sends over the mirrored workout session and, as a backup, WatchConnectivity.
    /// The Watch ignores a state it already has, so a double delivery is harmless.
    private func send(_ m: LinkMessage) {
        guard let d = m.data else { return }
        if let s = mirrored { Task { try? await s.sendToRemoteWorkoutSession(data: d) } }
        if WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable {
            WCSession.default.sendMessageData(d, replyHandler: nil, errorHandler: nil)
        }
    }

    /// "End" must not get lost: WatchConnectivity queues this and delivers it when the Watch is next in reach.
    /// The Watch ignores it if its workout began after this time.
    private func queueEnd(save: Bool) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let d = LinkMessage(t: "end", save: save).data else { return }
        WCSession.default.transferUserInfo(["m": d, "at": Date().timeIntervalSince1970])
    }

    // MARK: readiness

    /// Last night's sleep, resting heart rate and HRV against the past month, today's steps, latest weight.
    /// Keys match readyHTML() in index.html. Missing data is left out.
    func readiness() async -> [String: Double] {
        guard available else { return [:] }
        var r: [String: Double] = [:]
        let now = Date(), cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let monthAgo = cal.date(byAdding: .day, value: -30, to: today)!
        let twoDays = cal.date(byAdding: .day, value: -2, to: now)!

        if let v = await latest(.restingHeartRate, unit: .count().unitDivided(by: .minute()), since: twoDays) { r["rhr"] = v }
        if let v = await average(.restingHeartRate, unit: .count().unitDivided(by: .minute()), from: monthAgo, to: today) { r["rhrAvg"] = v }
        if let v = await latest(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), since: twoDays) { r["hrv"] = v }
        if let v = await average(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), from: monthAgo, to: today) { r["hrvAvg"] = v }
        if let v = await latest(.bodyMass, unit: .pound(), since: cal.date(byAdding: .day, value: -14, to: now)!) { r["weight"] = v }
        if let v = await sum(.stepCount, unit: .count(), from: today, to: now) { r["steps"] = v }
        if let v = await sleepMinutes(dayStart: today) { r["sleep"] = v }
        // Age, for heart-rate zones (the page works out max heart rate from it unless the person typed one).
        if let y = (try? store.dateOfBirthComponents())?.year { r["age"] = Double(cal.component(.year, from: now) - y) }
        return r
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date) async -> Double? {
        let q = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        return (try? await q.result(for: store))?.first?.quantity.doubleValue(for: unit)
    }

    private func average(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async -> Double? {
        let q = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: from, end: to)),
            options: .discreteAverage)
        return (try? await q.result(for: store))??.averageQuantity()?.doubleValue(for: unit)
    }

    private func sum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from: Date, to: Date) async -> Double? {
        let q = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: from, end: to)),
            options: .cumulativeSum)
        return (try? await q.result(for: store))??.sumQuantity()?.doubleValue(for: unit)
    }

    /// Minutes asleep between 6 PM yesterday and noon today, overlapping records (phone and Watch) counted once.
    private func sleepMinutes(dayStart: Date) async -> Double? {
        let from = dayStart.addingTimeInterval(-6 * 3600), to = dayStart.addingTimeInterval(12 * 3600)
        let q = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: from, end: to))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await q.result(for: store) else { return nil }
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        let spans = samples.filter { asleep.contains($0.value) }.map { ($0.startDate, $0.endDate) }.sorted { $0.0 < $1.0 }
        guard !spans.isEmpty else { return nil }
        var total: TimeInterval = 0
        var cur = spans[0]
        for s in spans.dropFirst() {
            if s.0 <= cur.1 { cur.1 = max(cur.1, s.1) } else { total += cur.1.timeIntervalSince(cur.0); cur = s }
        }
        total += cur.1.timeIntervalSince(cur.0)
        return total / 60
    }
}

extension Health: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo to: HKWorkoutSessionState,
                                    from: HKWorkoutSessionState, date: Date) {
        guard to == .ended || to == .stopped else { return }
        Task { @MainActor in if self.mirrored === s { self.mirrored = nil } }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ s: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let msgs = data.compactMap(LinkMessage.from)
        Task { @MainActor in for m in msgs { self.incoming(m) } }
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in if self.mirrored === s { self.mirrored = nil } }
    }
}

extension Health: WCSessionDelegate {
    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ s: WCSession) {}
    nonisolated func sessionDidDeactivate(_ s: WCSession) { s.activate() }

    nonisolated func session(_ s: WCSession, didReceiveMessageData data: Data) {
        guard let m = LinkMessage.from(data) else { return }
        Task { @MainActor in self.incoming(m) }
    }
}
