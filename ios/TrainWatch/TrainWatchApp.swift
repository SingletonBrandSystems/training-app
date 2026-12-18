import HealthKit
import SwiftUI
import WatchKit

/// Train on Apple Watch: follows the workout running on the iPhone.
/// The iPhone opens this app when a workout starts; the Watch runs the Health workout session
/// (heart rate, energy, saved to Health and Fitness) and mirrors it back to the phone,
/// shows the current step and timer, and sends taps (start, skip, log set) to the phone.
final class AppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in WorkoutManager.shared.start(workoutConfiguration) }
    }

    func applicationDidFinishLaunching() {
        Task { @MainActor in await WorkoutManager.shared.authorize() }
    }
}

@main
struct TrainWatchApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var wm = WorkoutManager.shared

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(wm)
        }
    }
}
