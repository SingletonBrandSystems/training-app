import Foundation

/// Data shared by the app and the widget through the App Group.
enum TrainShared {
    static let group: String =
        Bundle.main.object(forInfoDictionaryKey: "TrainAppGroup") as? String
        ?? "group.com.singletonbrandsystems.train"
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    /// The web app's storage keys (same names it used in localStorage).
    static let logKey = "train.v1"
    static let kvKeys = ["train.v1", "train.prog", "train.sync"]
    static let widgetKey = "widget.data"
    /// Set when the widget changes the log, so the app reloads it on return.
    static let changedKey = "widget.changedAt"

    static func ymd(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Adds a "Marked done" entry to the log, the same entry the app's check circle makes.
    static func markDone(day: String, key: String) {
        let def = defaults
        var store: [String: Any] = [:]
        if let s = def.string(forKey: logKey), let d = s.data(using: .utf8),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            store = o
        }
        var log = store["log"] as? [String: Any] ?? [:]
        let already = log.values.contains { v in
            guard let r = v as? [String: Any], (r["d"] as? String) == day else { return false }
            let m = r["m"] as? String
            return m == key || (key == "tendon" && (m == "full" || m == "solo"))
        }
        if !already {
            let t = Int(Date().timeIntervalSince1970 * 1000)
            log["\(day)-\(key)-\(t)"] = ["d": day, "m": key, "p": "", "am": "", "n": "Marked done",
                                         "manual": true, "t": t] as [String: Any]
            store["log"] = log
            if let d = try? JSONSerialization.data(withJSONObject: store),
               let s = String(data: d, encoding: .utf8) {
                def.set(s, forKey: logKey)
                def.set(Date().timeIntervalSince1970, forKey: changedKey)
            }
        }
        if var w = WData.load() {
            for i in w.days.indices where w.days[i].d == day {
                for j in w.days[i].b.indices where w.days[i].b[j].k == key { w.days[i].b[j].done = true }
            }
            w.save()
        }
    }
}

struct WBlock: Codable, Hashable {
    var k: String
    var n: String
    var min: Double
    var done: Bool
    /// Picture name in img/, and short lines for notifications (lift weights, the moves). Older pages send neither.
    var img: String? = nil
    var x: [String]? = nil
    var minutes: Int { Int(min.rounded()) }
}

struct WDay: Codable, Hashable {
    var d: String
    var t: String
    var b: [WBlock]
    /// "Week 2 · Monday" and a coach tip for the day, when the page sends them.
    var wk: String? = nil
    var tip: String? = nil
    var doneCount: Int { b.filter(\.done).count }
    var next: WBlock? { b.first { !$0.done } }

    static let sample = WDay(d: TrainShared.ymd(.now), t: "Strength day 1", b: [
        WBlock(k: "primer", n: "Tendon primer", min: 6, done: true),
        WBlock(k: "lift", n: "Strength: 3 supported lifts", min: 15, done: true),
        WBlock(k: "tendon", n: "Tendon holds", min: 21, done: false),
        WBlock(k: "walk", n: "Treadmill walk", min: 20, done: false),
        WBlock(k: "rehab", n: "Foot and soleus rehab", min: 12, done: false),
    ])
}

/// The week as the web app last described it: every plan day with its blocks and done marks.
struct WData: Codable {
    var days: [WDay]

    static func load() -> WData? {
        guard let d = TrainShared.defaults.data(forKey: TrainShared.widgetKey) else { return nil }
        return try? JSONDecoder().decode(WData.self, from: d)
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { TrainShared.defaults.set(d, forKey: TrainShared.widgetKey) }
    }

    func day(_ date: Date) -> WDay? { days.first { $0.d == TrainShared.ymd(date) } }
}
