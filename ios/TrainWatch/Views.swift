import SwiftUI

// Layout "A with zones": a ring around the screen edge fills toward a walk's target time,
// heart rate is large and takes its zone's colour on cardio, holds and rests get a countdown ring.

extension Color {
    /// Index 0 = below zone 1, then zones 1-5.
    static func zone(_ z: Int) -> Color {
        switch z {
        case 2: return .accentColor
        case 3: return Color(red: 0.20, green: 0.78, blue: 0.60)
        case 4: return Color(red: 1.00, green: 0.70, blue: 0.25)
        case 5: return Color(red: 1.00, green: 0.35, blue: 0.24)
        default: return Color(red: 0.54, green: 0.56, blue: 0.63)
        }
    }
    static let hold = Color(red: 1.00, green: 0.70, blue: 0.25)
    static let track = Color.white.opacity(0.14)
}

func mmss(_ s: Double) -> String {
    let n = max(0, Int(s.rounded()))
    return String(format: "%d:%02d", n / 60, n % 60)
}

struct RootView: View {
    @EnvironmentObject var wm: WorkoutManager
    @State private var page = 1

    var body: some View {
        if wm.active {
            TabView(selection: $page) {
                EndView().tag(0)
                StepView().tag(1)
                ZonesView().tag(2)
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
            Image(systemName: "figure.walk")
                .font(.system(size: 34)).foregroundStyle(.tint)
            Text("Train").font(.headline)
            Text("Start a workout on your iPhone and it opens here.")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding()
    }
}

// MARK: the current step

struct StepView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state
        if !wm.hasState {
            ConnectingView()
        } else if st.kind == "walk" {
            WalkView()
        } else if ["hold", "timed", "rest"].contains(st.kind), st.endDate != nil || (st.paused && st.left > 0) {
            CountdownView()
        } else {
            DetailView()
        }
    }
}

/// Elapsed time, heart rate and calories straight away, while the phone link comes up.
struct ConnectingView: View {
    @EnvironmentObject var wm: WorkoutManager
    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if let s = wm.startDate {
                    Text(s, style: .timer).font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                }
                HeartLine(size: 28)
                StatsLine()
                Text("Linking to iPhone…").font(.footnote.weight(.semibold)).foregroundStyle(.tint).padding(.top, 4)
                Text("Keep Train open on your iPhone.").font(.caption2).foregroundStyle(.secondary)
                if let p = wm.linkProblem { Text(p).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Cardio: edge ring toward the target, big time, heart rate with zones.
struct WalkView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let el = elapsed(st, at: ctx.date)
            let target = (st.min ?? 0) * 60
            ScrollView {
                VStack(spacing: 2) {
                    Text(st.title.isEmpty ? "Walk" : st.title)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.tint).lineLimit(1)
                    Text(mmss(el))
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(st.walkStart == nil ? Color.secondary : Color.primary)
                    Text(st.walkStart == nil ? (el > 0 ? "paused" : "ready") : target > 0 ? "of \(Int(st.min ?? 0)) min" : "")
                        .font(.caption2).foregroundStyle(.secondary)
                    ZoneBlock()
                        .padding(.top, 4)
                    Actions().padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
            }
            .background {
                EdgeRing(frac: target > 0 ? min(1, el / target) : 0).ignoresSafeArea()
            }
        }
    }

    private func elapsed(_ st: LinkState, at now: Date) -> Double {
        if let ws = st.walkStart { return now.timeIntervalSince(ws) }
        return (st.walkAcc ?? 0) / 1000
    }
}

/// A ring that runs around the edge of the screen.
struct EdgeRing: View {
    let frac: Double
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 40, style: .continuous)
        ZStack {
            shape.stroke(Color.track, lineWidth: 5)
            shape.trim(from: 0, to: frac)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        .padding(2.5)
    }
}

/// Heart rate, its zone and a cue on cardio when zone tracking is on; heart rate with calories and distance otherwise.
struct ZoneBlock: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state, mx = st.zmax ?? 0, zt = st.zt ?? 0, hr = wm.heartRate
        let z = Zones.zone(hr, max: mx)
        if zt > 0, mx > 0 {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "heart.fill").font(.system(size: 18))
                    Text(hr > 0 ? "\(Int(hr))" : "--")
                        .font(.system(size: 36, weight: .heavy, design: .rounded).monospacedDigit())
                    if hr > 0 {
                        Text("Z\(max(1, z))")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.zone(z)))
                    }
                }
                .foregroundStyle(hr > 0 ? Color.zone(z) : .secondary)
                ZoneBar(zone: z, target: zt)
                Text(cue(z: z, zt: zt, hr: hr))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(z > zt ? Color.zone(4) : z == zt || (zt == 1 && z == 0) ? Color.primary : Color.secondary)
                StatsLine()
            }
        } else {
            VStack(spacing: 4) {
                HeartLine(size: 30)
                StatsLine()
            }
        }
    }

    private func cue(z: Int, zt: Int, hr: Double) -> String {
        if hr <= 0 { return "Waiting for heart rate" }
        if z == zt || (zt == 1 && z == 0) { return "In your zone" }
        return z > zt ? "Ease off" : "Pick it up a little"
    }
}

/// Five zones; the target is outlined and a white dot marks where you are.
struct ZoneBar: View {
    let zone: Int
    let target: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                Capsule().fill(Color.zone(i)).frame(height: 6)
                    .overlay(Capsule().stroke(Color.white, lineWidth: i == target ? 1.5 : 0))
                    .overlay {
                        if i == max(1, zone) {
                            Circle().fill(Color.white).frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                        }
                    }
            }
        }
        .padding(.horizontal, 14)
    }
}

struct HeartLine: View {
    @EnvironmentObject var wm: WorkoutManager
    let size: CGFloat
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill").font(.system(size: size * 0.5))
            Text(wm.heartRate > 0 ? "\(Int(wm.heartRate))" : "--")
                .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
        }
        .foregroundStyle(.red)
    }
}

/// Calories and distance (distance once there is some).
struct StatsLine: View {
    @EnvironmentObject var wm: WorkoutManager
    var body: some View {
        HStack(spacing: 12) {
            if wm.energy > 0 { Text("\(Int(wm.energy))") + Text(" kcal").foregroundColor(.secondary) }
            if wm.distance > 30 { Text(String(format: "%.2f", wm.distance / 1609.34)) + Text(" mi").foregroundColor(.secondary) }
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
    }
}

/// Holds, timed moves and rests: a countdown ring.
struct CountdownView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state
        let rest = st.kind == "rest"
        let tint: Color = rest ? .accentColor : .hold
        ScrollView {
            VStack(spacing: 4) {
                Text(rest ? "Rest" : st.title).font(.footnote.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
                if !st.detail.isEmpty {
                    Text(st.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    let left = st.paused ? st.left : max(0, (st.endDate ?? ctx.date).timeIntervalSince(ctx.date))
                    let total = st.secs > 0 ? st.secs : max(left, 1)
                    ZStack {
                        Circle().stroke(Color.track, lineWidth: 10)
                        Circle().trim(from: 0, to: min(1, left / total))
                            .rotation(.degrees(-90))
                            .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        VStack(spacing: 0) {
                            Text(left >= 60 ? mmss(left) : "\(Int(left.rounded(.up)))")
                                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                            Text(st.paused ? "paused" : rest ? "rest" : "sec left")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 118, height: 118)
                    .padding(.vertical, 4)
                }
                HeartLine(size: 18)
                Actions().padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Reps, lifts, overview and finish.
struct DetailView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(st.total > 0 && st.kind != "overview" ? "\(st.step)/\(st.total)" : st.block)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    HeartLine(size: 14)
                }
                Text(st.title).font(.headline).lineLimit(2)
                if !st.detail.isEmpty {
                    Text(st.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                if st.done { Label("Done", systemImage: "checkmark").font(.footnote).foregroundStyle(.tint) }
                if st.kind == "lift" { LiftPanel(state: st) }
                Actions()
            }
        }
    }
}

/// The phone's buttons for this step; the first main one is big.
struct Actions: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let st = wm.state
        let acts = st.acts.filter { !(st.kind == "lift" && $0.a == "lift") && $0.a != "back" }
        VStack(spacing: 6) {
            ForEach(Array(acts.enumerated()), id: \.element) { i, act in
                Button(act.l) { wm.tap(act.a) }
                    .buttonStyle(.borderedProminent)
                    .tint(i == 0 && st.kind != "lift" ? .accentColor : .gray)
            }
            if st.acts.contains(where: { $0.a == "back" }) {
                Button("Back") { wm.tap("back") }.font(.footnote).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: other pages

/// Swipe left: time in each zone.
struct ZonesView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        let secs = wm.zoneSecs
        let shown = (1...5).map { z in secs[z] + (z == 1 ? secs[0] : 0) }
        let most = max(1, shown.max() ?? 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Time in zones").font(.headline)
                if (wm.state.zmax ?? 0) <= 0 {
                    Text("Add your birthday in the Health app, or set a max heart rate in Train's settings on your iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(1...5, id: \.self) { z in
                        HStack(spacing: 6) {
                            Text("Z\(z)").font(.footnote.bold()).frame(width: 24, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(Color.zone(z))
                                    .frame(width: max(4, g.size.width * shown[z - 1] / most), height: 8)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 12)
                            Text(mmss(shown[z - 1])).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                if wm.hrAvg > 0 {
                    Text("Avg \(Int(wm.hrAvg)) bpm").font(.footnote.weight(.semibold)).padding(.top, 4)
                }
            }
        }
    }
}

/// Swipe right: a short summary and End.
struct EndView: View {
    @EnvironmentObject var wm: WorkoutManager

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let s = wm.startDate {
                    Text(s, style: .timer).font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                }
                HStack(spacing: 14) {
                    if wm.hrAvg > 0 { stat("\(Int(wm.hrAvg))", "avg bpm", .red) }
                    if wm.energy > 0 { stat("\(Int(wm.energy))", "kcal", .primary) }
                    if wm.distance > 30 { stat(String(format: "%.2f", wm.distance / 1609.34), "mi", .primary) }
                }
                Button(role: .destructive) { wm.end(save: true) } label: { Label("End workout", systemImage: "xmark") }
                Text("Rate pain on iPhone").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func stat(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 0) {
            Text(v).font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(c)
            Text(l).font(.caption2).foregroundStyle(.secondary)
        }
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
                Text(w > 0 ? "\(Self.lb(w)) lb" : "Weight").font(.title3.weight(.bold).monospacedDigit())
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
