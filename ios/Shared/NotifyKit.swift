import Foundation
import UserNotifications

/// The custom notifications' building blocks, shared by the app, the widget and the notification extension.
/// - "train.day": a day or next-block nudge. Press and hold shows the day's blocks with weights and a coach tip;
///   actions Start workout, Remind me in 15 min, Skip today (these also show on the Watch).
/// - "train.check": the morning nudge before the morning check. Press and hold to log it in two taps.
/// - "train.rest": rest's over, during a workout with the phone locked.
enum NotifyKit {
    static let dayCategory = "train.day"
    static let checkCategory = "train.check"
    static let restCategory = "train.rest"

    static let startAction = "train.start"
    static let laterAction = "train.later"
    static let skipAction = "train.skip"
    static let checkOpenAction = "train.check.open"

    static func registerCategories() {
        let start = UNNotificationAction(identifier: startAction, title: "Start workout", options: [.foreground],
                                         icon: UNNotificationActionIcon(systemImageName: "play.fill"))
        let later = UNNotificationAction(identifier: laterAction, title: "Remind me in 15 min", options: [],
                                         icon: UNNotificationActionIcon(systemImageName: "clock"))
        let skip = UNNotificationAction(identifier: skipAction, title: "Skip today", options: [.destructive],
                                        icon: UNNotificationActionIcon(systemImageName: "moon.zzz"))
        let open = UNNotificationAction(identifier: checkOpenAction, title: "Open the morning check", options: [.foreground])
        let day = UNNotificationCategory(identifier: dayCategory, actions: [start, later, skip], intentIdentifiers: [],
                                         options: [.customDismissAction])
        let check = UNNotificationCategory(identifier: checkCategory, actions: [open, later], intentIdentifiers: [], options: [])
        let rest = UNNotificationCategory(identifier: restCategory, actions: [], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([day, check, rest])
    }

    // MARK: pictures

    /// The exercise drawings, copied into the App Group so the widget and the extension can use them.
    static var artDir: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TrainShared.group)
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("img", isDirectory: true)
    }

    /// App only: copies any drawings the group doesn't have yet from the given web folders.
    static func installArt(from dirs: [URL]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        for dir in dirs {
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".png") {
                let to = artDir.appendingPathComponent(name)
                if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: dir.appendingPathComponent(name), to: to) }
            }
        }
    }

    static func artURL(_ name: String?) -> URL? {
        guard let n = name, !n.isEmpty else { return nil }
        let u = artDir.appendingPathComponent("\(n).png")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// A thumbnail for a notification. iOS moves attachment files, so this hands it a copy.
    static func attachment(_ name: String?) -> UNNotificationAttachment? {
        guard let src = artURL(name) else { return nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        guard (try? FileManager.default.copyItem(at: src, to: tmp)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: name!, url: tmp, options: nil)
    }

    // MARK: skip today

    static let skipKey = "notify.skipDay"
    static func skipToday() { TrainShared.defaults.set(TrainShared.ymd(.now), forKey: skipKey) }
    static func skipped(_ day: String) -> Bool { TrainShared.defaults.string(forKey: skipKey) == day }

    // MARK: morning check

    static let areas = ["knees", "shoulders", "elbows", "back", "soleus"]

    /// Saves a morning check the same way the app's form does (checkins/<date>), then sends it to the Sheet.
    /// `joints` is "better" or "same" for every area.
    @discardableResult
    static func saveCheck(back: Int, joints: String, day: String = TrainShared.ymd(.now)) async -> Bool {
        let def = TrainShared.defaults
        var store: [String: Any] = [:]
        if let s = def.string(forKey: TrainShared.logKey), let d = s.data(using: .utf8),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { store = o }
        var checkins = store["checkins"] as? [String: Any] ?? [:]
        var o: [String: Any] = ["d": day, "t": Int(Date().timeIntervalSince1970 * 1000), "backPain": back]
        for a in areas { o[a] = joints }
        checkins[day] = o
        store["checkins"] = checkins
        guard let d = try? JSONSerialization.data(withJSONObject: store), let s = String(data: d, encoding: .utf8) else { return false }
        def.set(s, forKey: TrainShared.logKey)
        def.set(Date().timeIntervalSince1970, forKey: TrainShared.changedKey)
        return await syncSheet(store)
    }

    /// Posts the whole log to the Sheet, as the page does (the Sheet upserts by id, so sending twice is fine).
    static func syncSheet(_ store: [String: Any]) async -> Bool {
        guard let s = TrainShared.defaults.string(forKey: "train.sync"), let d = s.data(using: .utf8),
              let q = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let us = q["url"] as? String, let url = URL(string: us), url.scheme == "https",
              let host = url.host, host.hasSuffix("script.google.com"),
              let key = q["key"] as? String, !key.isEmpty else { return false }
        let body: [String: Any] = ["k": key, "log": store["log"] ?? [:], "checkins": store["checkins"] ?? [:],
                                   "del": [String](), "delCheckins": [String]()]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return false }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return code > 0 && code < 400 && !(String(data: data, encoding: .utf8) ?? "").contains("\"ok\":false")
    }
}
