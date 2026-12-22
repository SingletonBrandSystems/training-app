import ActivityKit
import UIKit
import UserNotifications

/// Handles taps and actions on Train's notifications, and runs the workout's Live Activity and rest-over banner.
final class Notify: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notify()

    /// Set by the web model: opens a train:// link in the page.
    @MainActor var open: ((URL) -> Void)? { didSet { if let u = waiting, let o = open { waiting = nil; o(u) } } }
    @MainActor private var waiting: URL?

    func setUp() {
        UNUserNotificationCenter.current().delegate = self
        NotifyKit.registerCategories()
    }

    @MainActor private func go(_ url: URL) {
        if let o = open { o(url) } else { waiting = url }
    }

    // MARK: delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async
        -> UNNotificationPresentationOptions {
        // In the app the page already shows the rest ending and speaks it.
        if n.request.content.categoryIdentifier == NotifyKit.restCategory { return [] }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let c = r.notification.request.content
        let info = c.userInfo
        let key = info["k"] as? String ?? ""
        switch r.actionIdentifier {
        case NotifyKit.startAction:
            let u = URL(string: key.isEmpty ? "train://today" : "train://open/\(key)")!
            await MainActor.run { go(u) }
        case NotifyKit.laterAction:
            let copy = (c.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
            copy.attachments = []
            if let a = NotifyKit.attachment(Self.blockImg(info)) { copy.attachments = [a] }
            let req = UNNotificationRequest(identifier: "later.\(UUID().uuidString)", content: copy,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false))
            try? await center.add(req)
        case NotifyKit.skipAction:
            NotifyKit.skipToday()
            let today = TrainShared.ymd(.now)
            let ids = await center.pendingNotificationRequests().map(\.identifier)
                .filter { $0.hasPrefix("nudge.\(today)") || $0.hasPrefix("later.") }
            center.removePendingNotificationRequests(withIdentifiers: ids)
        case NotifyKit.checkOpenAction:
            await MainActor.run { go(URL(string: "train://today")!) }
        case UNNotificationDismissActionIdentifier:
            break
        default:
            // A tap on the banner, or the morning check's "Something's worse" (opens the app; a check saved
            // from the notification reaches the page through becameActive).
            let s = info["open"] as? String ?? "train://today"
            if let u = URL(string: s) { await MainActor.run { go(u) } }
        }
    }

    private static func blockImg(_ info: [AnyHashable: Any]) -> String? {
        guard let d = info["d"] as? String, let k = info["k"] as? String,
              let day = WData.load()?.days.first(where: { $0.d == d }) else { return nil }
        return day.b.first { $0.k == k }?.img
    }

    // MARK: workout on the lock screen

    private var activity: Activity<WorkoutActivityAttributes>?
    private var last: WorkoutActivityAttributes.ContentState?
    private var restEnds: Date?

    /// Called with each step the page reports during a workout.
    @MainActor func workout(_ st: LinkState) {
        let s = WorkoutActivityAttributes.ContentState(
            kind: st.kind, title: st.title, detail: st.detail, step: st.step, total: st.total,
            endsAt: st.paused ? nil : st.endDate, secs: st.secs, left: st.left, paused: st.paused,
            img: st.img, walkStart: st.walkStart)
        restBanner(st)
        guard s != last else { return }
        last = s
        let stale = s.endsAt.map { $0.addingTimeInterval(1) }
        if let a = activity {
            Task { await a.update(ActivityContent(state: s, staleDate: stale)) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: WorkoutActivityAttributes(block: st.block),
                                             content: ActivityContent(state: s, staleDate: stale), pushType: nil)
        }
    }

    @MainActor func workoutEnded() {
        last = nil
        restEnds = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest.over"])
        let all = Activity<WorkoutActivityAttributes>.activities
        activity = nil
        Task { for a in all { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    /// Lines up "Rest's over" for the end of a running rest; shows only if the phone is locked or in another app.
    @MainActor private func restBanner(_ st: LinkState) {
        let center = UNUserNotificationCenter.current()
        guard st.kind == "rest", !st.paused, let end = st.endDate, end.timeIntervalSinceNow > 2 else {
            if restEnds != nil { center.removePendingNotificationRequests(withIdentifiers: ["rest.over"]); restEnds = nil }
            return
        }
        if let r = restEnds, abs(r.timeIntervalSince(end)) < 1 { return }
        restEnds = end
        center.removeDeliveredNotifications(withIdentifiers: ["rest.over"])
        let c = UNMutableNotificationContent()
        c.title = "Rest's over"
        let next = st.detail.hasPrefix("Next: ") ? String(st.detail.dropFirst(6)) : st.detail
        c.body = next.isEmpty ? "On to the next one." : "Next: \(next). Go when you're set."
        c.subtitle = st.total > 0 ? "\(st.block) · \(st.step) of \(st.total)" : st.block
        c.categoryIdentifier = NotifyKit.restCategory
        c.interruptionLevel = .timeSensitive
        c.threadIdentifier = "train.workout"
        c.sound = nil   // the coach's voice cue already says it
        c.userInfo = ["open": "train://resume"]
        if let a = NotifyKit.attachment(st.img) { c.attachments = [a] }
        let req = UNNotificationRequest(identifier: "rest.over", content: c,
                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSinceNow, repeats: false))
        center.add(req)
    }
}
