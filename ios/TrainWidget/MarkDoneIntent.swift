import AppIntents
import WidgetKit

/// Tapping an empty circle on the widget marks that block done, like the circle in the app.
struct MarkDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark training block done"
    static let isDiscoverable = false

    @Parameter(title: "Day") var day: String
    @Parameter(title: "Block") var key: String

    init() {}
    init(day: String, key: String) {
        self.day = day
        self.key = key
    }

    func perform() async throws -> some IntentResult {
        TrainShared.markDone(day: day, key: key)
        await Nudges.reschedule()
        return .result()
    }
}
