import ActivityKit
import Foundation

/// The lock screen Live Activity during a workout: the current step, with a countdown ring on rests and holds.
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var kind: String          // rest, hold, timed, reps, lift, walk, overview, finish
        var title: String         // "Rest" or the move
        var detail: String        // "Next: Incline push-up hold", "Set 2 of 3", "Last 30 lb × 14"
        var step: Int
        var total: Int
        var endsAt: Date?         // when a running rest or hold ends
        var secs: Double          // its full length, for the ring
        var left: Double          // seconds left while paused
        var paused: Bool
        var img: String?
        var walkStart: Date?

        var timed: Bool { endsAt != nil || (paused && left > 0) }
    }

    var block: String             // "Tendon holds"
}
