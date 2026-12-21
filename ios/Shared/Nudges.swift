import AVFoundation
import Foundation
import UserNotifications

/// Spoken reminders through the day. Each is a local notification whose sound is a clip in the coach's
/// voice, put together from the recorded lines, so it talks without a tap (not on silent, though).
/// Rescheduled whenever the log, the plan or the settings change; covers today and the next two days.
enum Nudges {
    struct Settings {
        var on = true
        var times: [(slot: String, hm: String)] = [("am", "07:30"), ("mid", "12:30"), ("pm", "18:30")]
    }

    static func store() -> [String: Any] {
        guard let s = TrainShared.defaults.string(forKey: TrainShared.logKey), let d = s.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
        return o
    }

    static func settings(_ store: [String: Any]) -> Settings {
        var s = Settings()
        let audio = ((store["prefs"] as? [String: Any])?["main"] as? [String: Any])?["audio"] as? [String: Any] ?? [:]
        if let on = audio["nudges"] as? Bool { s.on = on }
        s.times = s.times.map { t in
            let key = ["am": "nAM", "mid": "nMid", "pm": "nPM"][t.slot]!
            return (slot: t.slot, hm: (audio[key] as? String) ?? t.hm)
        }
        return s
    }

    /// The sentences a nudge says. Empty means no nudge for that slot.
    static func lines(slot: String, day: WDay, isToday: Bool, checkedIn: Bool, m: VoiceManifest) -> [String] {
        let L = m.lines
        func block(_ b: WBlock) -> String {
            (m.blocks[b.k] ?? b.n.lowercased()).replacingOccurrences(of: "{min}", with: "\(b.minutes)")
        }
        let left = isToday ? day.b.filter { !$0.done } : day.b
        guard let next = left.first else { return [] }
        var out: [String] = []
        switch slot {
        case "am":
            out = [L["greet_am"], L["today"]?.replacingOccurrences(of: "{title}", with: day.t),
                   day.b.count == 1 ? L["plan_1"] : L["plan_n"]?.replacingOccurrences(of: "{n}", with: "\(day.b.count)"),
                   L["first"]?.replacingOccurrences(of: "{block}", with: block(next))].compactMap { $0 }
            if !(isToday && checkedIn), let c = L["mcheck"] { out.append(c) }
        case "mid":
            out = [L["greet_mid"], left.count == 1 ? L["left_1"] : L["left_n"]?.replacingOccurrences(of: "{n}", with: "\(left.count)"),
                   L["next"]?.replacingOccurrences(of: "{block}", with: block(next))].compactMap { $0 }
        default:
            out = [L["greet_pm"], left.count == 1 ? L["left_1"] : L["left_n"]?.replacingOccurrences(of: "{n}", with: "\(left.count)")].compactMap { $0 }
            if let s = L["still"], let item = L["item"] {
                out.append(s)
                for b in left {
                    let t = block(b)
                    out.append(item.replacingOccurrences(of: "{Block}", with: t.prefix(1).uppercased() + t.dropFirst()))
                }
            }
            if let p = L["push"] { out.append(p) }
        }
        return out
    }

    static var soundsDir: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TrainShared.group)
            ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].deletingLastPathComponent()
        return base.appendingPathComponent("Library/Sounds", isDirectory: true)
    }

    /// Joins the recorded lines into one .caf (what notification sounds accept), under 30 seconds.
    static func render(_ lines: [String], m: VoiceManifest, to url: URL) -> Bool {
        let urls = lines.compactMap { VoicePack.clip(m, $0) }
        guard !urls.isEmpty, let first = try? AVAudioFile(forReading: urls[0]) else { return false }
        let fmt = first.processingFormat
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: fmt.sampleRate,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        try? FileManager.default.removeItem(at: url)
        guard let out = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: fmt.commonFormat,
                                         interleaved: fmt.isInterleaved) else { return false }
        let gap = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(fmt.sampleRate * 0.3))!
        gap.frameLength = gap.frameCapacity
        let limit = AVAudioFramePosition(fmt.sampleRate * 29)
        for u in urls {
            guard let f = try? AVAudioFile(forReading: u), f.processingFormat == fmt,
                  out.length + f.length < limit,
                  let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length)),
                  (try? f.read(into: buf)) != nil else { continue }
            try? out.write(from: buf)
            try? out.write(from: gap)
        }
        return out.length > 0
    }

    static func reschedule(askPermission: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("nudge.") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let st = store(), set = settings(st)
        guard set.on, let m = VoicePack.load(), let data = WData.load() else { return }
        if askPermission {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }

        let fm = FileManager.default
        try? fm.createDirectory(at: soundsDir, withIntermediateDirectories: true)
        for f in (try? fm.contentsOfDirectory(atPath: soundsDir.path)) ?? [] where f.hasPrefix("nudge-") {
            try? fm.removeItem(at: soundsDir.appendingPathComponent(f))
        }
        let checkins = st["checkins"] as? [String: Any] ?? [:]
        let cal = Calendar.current, now = Date()
        for offset in 0..<3 {
            guard let date = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)),
                  let day = data.day(date) else { continue }
            if NotifyKit.skipped(day.d) { continue }
            for (slot, hm) in set.times {
                let p = hm.split(separator: ":").compactMap { Int($0) }
                guard p.count == 2, let fire = cal.date(bySettingHour: p[0], minute: p[1], second: 0, of: date),
                      fire > now else { continue }
                let ls = lines(slot: slot, day: day, isToday: offset == 0,
                               checkedIn: checkins[day.d] != nil, m: m)
                guard !ls.isEmpty else { continue }
                let c = UNMutableNotificationContent()
                let left = offset == 0 ? day.b.filter { !$0.done } : day.b
                let mins = left.reduce(0) { $0 + $1.minutes }
                let checkFirst = slot == "am" && !(offset == 0 && checkins[day.d] != nil)
                c.title = slot == "am" ? "Morning note from your coach" : left.count == day.b.count ? day.t : "\(day.t): \(left.count) to go"
                c.subtitle = slot == "am" ? "\(day.t) · \(left.count) blocks · about \(mins) min" : ""
                c.body = ls.joined(separator: " ")
                c.interruptionLevel = .timeSensitive
                c.relevanceScore = 0.8
                c.categoryIdentifier = checkFirst ? NotifyKit.checkCategory : NotifyKit.dayCategory
                c.threadIdentifier = "train.\(day.d)"
                c.userInfo = ["open": "train://today", "d": day.d, "k": left.first?.k ?? ""]
                if let a = NotifyKit.attachment(left.first?.img) { c.attachments = [a] }
                let name = "nudge-\(day.d)-\(slot)-\(UInt(bitPattern: c.body.hashValue) % 100000).caf"
                if render(ls, m: m, to: soundsDir.appendingPathComponent(name)) {
                    c.sound = UNNotificationSound(named: UNNotificationSoundName(name))
                } else {
                    c.sound = .default
                }
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let req = UNNotificationRequest(identifier: "nudge.\(day.d).\(slot)", content: c,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
                try? await center.add(req)
            }
        }
    }

    /// For the "Hear a nudge" button: today's morning nudge as clips to play now.
    static func sample() -> [URL] {
        guard let m = VoicePack.load(), let day = WData.load()?.day(.now) ?? WData.load()?.days.first else { return [] }
        let checkins = store()["checkins"] as? [String: Any] ?? [:]
        let ls = lines(slot: "am", day: day, isToday: true, checkedIn: checkins[day.d] != nil, m: m)
        return ls.compactMap { VoicePack.clip(m, $0) }
    }
}
