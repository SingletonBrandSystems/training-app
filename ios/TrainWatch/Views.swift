import SwiftUI

struct RootView: View {
    @EnvironmentObject var wm: WorkoutManager
    @State private var page = 1

    var body: some View {
        if wm.active {
            TabView(selection: $page) {
                EndView().tag(0)
                StepView().tag(1)
            }
            .tabViewStyle(.page)
            .onAppear { page = 1 }
        } else {
            IdleView()
        }
    }
}

struct IdleView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "figure.strengthtraining.functional")
                .font(.system(size: 34)).foregroundStyle(.tint)
            Text("Train").font(.headline)
            Text("Start a workout on your iPhone. It opens here with your steps and heart rate.")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding()
    }
}

struct EndView: View {
    @EnvironmentObject var wm: WorkoutManager
    var body: some View {
        VStack(spacing: 10) {
            if let s = wm.startDate {
                Text(s, style: .timer).font(.system(.title2, design: .rounded).monospacedDigit())
            }
            if wm.energy > 0 { Text("\(Int(wm.energy)) kcal").font(.footnote).foregroundStyle(.secondary) }
            Button(role: .destructive) { wm.end(save: true) } label: { Label("End workout", systemImage: "xmark") }
            Text("Rate pain and save on your iPhone.").font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

struct StepView: View {
    @EnvironmentObject var wm: WorkoutManager

    private var st: LinkState { wm.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(st.total > 0 && st.kind != "overview" ? "\(st.step)/\(st.total)" : st.block)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if wm.heartRate > 0 {
                        Label("\(Int(wm.heartRate))", systemImage: "heart.fill")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.red)
                    }
                }
                if !wm.hasState {
                    Text("Connecting to iPhone…").font(.headline)
                    Text("Keep Train open on your iPhone.").font(.footnote).foregroundStyle(.secondary)
                    if let p = wm.linkProblem { Text(p).font(.caption2).foregroundStyle(.secondary) }
                    stats
                } else {
                    Text(st.title).font(.headline).lineLimit(2)
                    if !st.detail.isEmpty {
                        Text(st.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                    clock
                    if st.kind == "walk" { stats }
                    if st.done { Label("Done", systemImage: "checkmark").font(.footnote).foregroundStyle(.tint) }
                    if st.kind == "lift" { LiftPanel(state: st) }
                    actions
                }
            }
        }
    }

    /// Calories and distance (distance only once there is some, e.g. on a walk).
    @ViewBuilder private var stats: some View {
        HStack(spacing: 10) {
            if wm.energy > 0 { Text("\(Int(wm.energy)) kcal") }
            if wm.distance > 30 { Text(String(format: "%.2f mi", wm.distance / 1609.34)) }
        }
        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
    }

    @ViewBuilder private var clock: some View {
        let big = Font.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit()
        if let end = st.endDate, !st.paused, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true).font(big)
                .foregroundStyle(st.kind == "rest" ? Color.secondary : Color.accentColor)
        } else if st.paused, st.left > 0 {
            Text(Self.mmss(st.left)).font(big).foregroundStyle(.secondary)
        } else if st.kind == "walk" {
            if let ws = st.walkStart { Text(ws, style: .timer).font(big).foregroundStyle(.tint) }
            else { Text(Self.mmss((st.walkAcc ?? 0) / 1000)).font(big).foregroundStyle(.secondary) }
        } else if st.secs > 0 {
            Text(Self.mmss(st.secs)).font(big).foregroundStyle(.secondary)
        }
    }

    /// The phone's buttons for this step; the first main one is big.
    @ViewBuilder private var actions: some View {
        let acts = st.acts.filter { !(st.kind == "lift" && $0.a == "lift") && $0.a != "back" }
        ForEach(Array(acts.enumerated()), id: \.element) { i, act in
            Button(act.l) { wm.tap(act.a) }
                .buttonStyle(.borderedProminent)
                .tint(i == 0 && st.kind != "lift" ? .accentColor : .gray)
        }
        if st.acts.contains(where: { $0.a == "back" }) {
            Button("Back") { wm.tap("back") }.font(.footnote).buttonStyle(.plain).foregroundStyle(.secondary)
        }
    }

    static func mmss(_ s: Double) -> String {
        let n = Int(s.rounded(.up))
        return n >= 60 ? String(format: "%d:%02d", n / 60, n % 60) : "\(n)"
    }
}

/// Weight, reps and reps in reserve for one set, then Log set.
struct LiftPanel: View {
    @EnvironmentObject var wm: WorkoutManager
    let state: LinkState
    @State private var w: Double = 0
    @State private var r: Int = 0
    @State private var rir: Int = -1
    @State private var forStep = -1

    var body: some View {
        VStack(spacing: 6) {
            Stepper(value: $w, in: 0...500, step: 2.5) {
                Text(w > 0 ? "\(Self.lb(w)) lb" : "Weight").font(.headline.monospacedDigit())
            }
            Stepper(value: $r, in: 0...50) {
                Text(r > 0 ? "\(r) reps" : "Reps").font(.headline.monospacedDigit())
            }
            Text("Reps left in the tank").font(.caption2).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(0..<6) { i in
                    Button(i == 5 ? "5+" : "\(i)") { rir = i }
                        .buttonStyle(.bordered)
                        .tint(rir == i ? .accentColor : .gray)
                }
            }
            Button("Log set") { wm.logLift(w: w, r: r, rir: rir) }
                .buttonStyle(.borderedProminent)
                .disabled(w <= 0 || r <= 0 || rir < 0)
        }
        .onAppear(perform: load)
        .onChange(of: state.step) { _, _ in load() }
    }

    private func load() {
        guard forStep != state.step else { return }
        forStep = state.step
        w = Double(state.lift?.w ?? "") ?? 0
        r = Int(state.lift?.r ?? "") ?? 0
        rir = Int(state.lift?.rir ?? "") ?? -1
    }

    static func lb(_ w: Double) -> String {
        w.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(w)) : String(format: "%.1f", w)
    }
}
