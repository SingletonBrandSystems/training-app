import Foundation
import HealthKit

/// What the iPhone and the Watch say to each other during a workout.
/// The page on the iPhone runs the workout; the Watch shows the current step and sends taps back.
/// Messages travel over the mirrored HealthKit workout session as small JSON blobs.
struct LinkAction: Codable, Hashable {
    var a: String   // the page's button id, e.g. "start", "next", "skip", "pause"
    var l: String   // its label
}

struct LinkLift: Codable, Hashable {
    var w: String
    var r: String
    var rir: String
}

/// The current step, as the page describes it (see watchState() in index.html).
struct LinkState: Codable, Hashable {
    var block: String = ""
    var step: Int = 0
    var total: Int = 0
    var done: Bool = false
    var acts: [LinkAction] = []
    var kind: String = ""        // overview, rest, hold, timed, reps, lift, walk, finish
    var title: String = ""
    var detail: String = ""
    var secs: Double = 0
    var endsAt: Double = 0       // ms since 1970 when a running hold or rest ends
    var left: Double = 0         // seconds left when paused
    var paused: Bool = false
    var walkFrom: Double? = nil  // ms since 1970 the walk clock counts from, while walking
    var walkAcc: Double? = nil
    var lift: LinkLift? = nil
    var min: Double? = nil       // a walk's target minutes
    var zt: Int? = nil           // target heart-rate zone on cardio (1-5), nil or 0 when zone tracking is off
    var zmax: Double? = nil      // max heart rate the zones come from
    var img: String? = nil       // picture name in img/: the next move during a rest, else the current one

    var endDate: Date? { endsAt > 0 ? Date(timeIntervalSince1970: endsAt / 1000) : nil }
    var walkStart: Date? { (walkFrom ?? 0) > 0 ? Date(timeIntervalSince1970: walkFrom! / 1000) : nil }
}

struct LinkMessage: Codable {
    /// state (phone → watch), end (phone → watch), tap / lift (watch → phone), stats (watch → phone),
    /// hello (watch → phone: "send me the current step")
    var t: String
    var state: LinkState? = nil
    var a: String? = nil
    var lift: LinkLift? = nil
    var bpm: Double? = nil
    var kcal: Double? = nil
    var dist: Double? = nil   // meters
    var save: Bool? = nil

    var data: Data? { try? JSONEncoder().encode(self) }
    static func from(_ d: Data) -> LinkMessage? { try? JSONDecoder().decode(LinkMessage.self, from: d) }
}

/// Heart-rate zones as shares of max heart rate: zone 1 from 50%, 2 from 60%, 3 from 70%, 4 from 80%, 5 from 90%.
enum Zones {
    static let lower: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9]

    /// 0 below zone 1, else 1...5.
    static func zone(_ bpm: Double, max: Double) -> Int {
        guard max > 0, bpm > 0 else { return 0 }
        let f = bpm / max
        var z = 0
        for (i, l) in lower.enumerated() where f >= l { z = i + 1 }
        return z
    }
}

enum TrainActivity {
    /// The Health workout type for each kind of block in the plan.
    static func configuration(block: String, kind: String) -> HKWorkoutConfiguration {
        let c = HKWorkoutConfiguration()
        switch (block, kind) {
        case ("walk", _), (_, "walk"):
            c.activityType = .walking
            c.locationType = .indoor
        case ("lift", _), (_, "lift"):
            c.activityType = .traditionalStrengthTraining
            c.locationType = .indoor
        case ("rehab", _):
            c.activityType = .flexibility
            c.locationType = .indoor
        default:
            c.activityType = .functionalStrengthTraining
            c.locationType = .indoor
        }
        return c
    }
}
