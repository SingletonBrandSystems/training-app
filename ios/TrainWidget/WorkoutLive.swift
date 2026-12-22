import ActivityKit
import SwiftUI
import WidgetKit

/// The workout on the lock screen and in the Dynamic Island: rests count down in orange, holds in blue.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { ctx in
            LockView(block: ctx.attributes.block, s: ctx.state, stale: ctx.isStale)
                .padding(16)
                .activityBackgroundTint(Pal.card)
                .activitySystemActionForegroundColor(Pal.ink)
                .widgetURL(URL(string: "train://resume"))
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StepRing(s: s, stale: ctx.isStale, size: 52, width: 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(heading(ctx.attributes.block, s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(s.title).font(.headline).lineLimit(1)
                        if !s.detail.isEmpty { Text(s.detail).font(.caption).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Clock(s: s, stale: ctx.isStale).font(.title2.monospacedDigit().weight(.bold))
                }
            } compactLeading: {
                Image(systemName: s.kind == "rest" ? "pause.circle.fill" : s.kind == "walk" ? "figure.walk" : "figure.strengthtraining.functional")
                    .foregroundStyle(stepTint(s))
            } compactTrailing: {
                Clock(s: s, stale: ctx.isStale).monospacedDigit().frame(maxWidth: 48).foregroundStyle(stepTint(s))
            } minimal: {
                StepRing(s: s, stale: ctx.isStale, size: 20, width: 3)
            }
            .widgetURL(URL(string: "train://resume"))
        }
    }
}

private let restOrange = Color(red: 1, green: 0.55, blue: 0.1)

private func stepTint(_ s: WorkoutActivityAttributes.ContentState) -> Color {
    s.kind == "rest" ? restOrange : Pal.acc
}

private func heading(_ block: String, _ s: WorkoutActivityAttributes.ContentState) -> String {
    let n = s.total > 0 ? " \(s.step)/\(s.total)" : ""
    return s.kind == "rest" ? "Rest · \(block)\(n)" : "\(block)\(n)"
}

private struct LockView: View {
    let block: String
    let s: WorkoutActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                StepRing(s: s, stale: stale, size: 64, width: 7)
                if !s.timed, let u = NotifyKit.artURL(s.img), let img = UIImage(contentsOfFile: u.path)?.preparingThumbnail(of: CGSize(width: 96, height: 96)) {
                    Image(uiImage: img).resizable().scaledToFit().frame(width: 44, height: 44)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(heading(block, s).uppercased()).font(.caption2.weight(.bold)).foregroundStyle(stepTint(s)).lineLimit(1)
                Text(stale && s.kind == "rest" ? "Rest's over" : s.title).font(.head(22)).foregroundStyle(Pal.ink).lineLimit(1)
                if !s.detail.isEmpty {
                    Text(s.detail).font(.subheadline).foregroundStyle(Pal.soft).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Clock(s: s, stale: stale).font(.system(size: 30, weight: .heavy).monospacedDigit()).foregroundStyle(Pal.ink)
        }
    }
}

/// The countdown ring for rests and holds; a plain ring for other steps.
private struct StepRing: View {
    let s: WorkoutActivityAttributes.ContentState
    let stale: Bool
    let size: CGFloat
    let width: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(stepTint(s).opacity(0.2), lineWidth: width)
            if let end = s.endsAt, !stale, s.secs > 0 {
                ProgressView(timerInterval: end.addingTimeInterval(-s.secs)...end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(stepTint(s))
            } else if s.paused, s.secs > 0 {
                Circle().trim(from: 0, to: max(0, min(1, s.left / s.secs)))
                    .stroke(stepTint(s), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Time left on a rest or hold, time walked on a walk, else the step count.
private struct Clock: View {
    let s: WorkoutActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        if let end = s.endsAt, !stale {
            Text(timerInterval: Date.now...max(end, .now), countsDown: true)
                .multilineTextAlignment(.trailing)
        } else if s.paused, s.left > 0 {
            Text(String(format: "%d:%02d", Int(s.left) / 60, Int(s.left) % 60))
        } else if let w = s.walkStart {
            Text(w, style: .timer).multilineTextAlignment(.trailing)
        } else if stale, s.endsAt != nil {
            Text("0:00")
        } else {
            Text(s.total > 0 ? "\(s.step)/\(s.total)" : "")
        }
    }
}
