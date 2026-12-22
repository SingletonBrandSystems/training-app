import AppIntents
import SwiftUI
import WidgetKit

@main
struct TrainWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        WorkoutLiveActivity()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayTraining", provider: Provider()) { entry in
            TodayView(entry: entry)
        }
        .configurationDisplayName("Today's training")
        .description("Today's plan and what's done. Tap a circle to check a block off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: timeline

struct Entry: TimelineEntry {
    let date: Date
    let day: WDay?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, day: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let day = WData.load()?.day(.now)
        completion(Entry(date: .now, day: day ?? (context.isPreview ? .sample : nil)))
    }

    /// One entry now and one at each of the next midnights, so the widget turns the page on its own.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let data = WData.load()
        var entries = [Entry(date: .now, day: data?.day(.now))]
        var d = Calendar.current.startOfDay(for: .now)
        for _ in 0..<7 {
            d = Calendar.current.date(byAdding: .day, value: 1, to: d) ?? d.addingTimeInterval(86400)
            entries.append(Entry(date: d, day: data?.day(d)))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: style (matches the app)

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ h: UInt32) -> UIColor {
        UIColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return Color(UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
}

enum Pal {
    static let bg = dyn(0xF4F5F8, 0x0C0D11)
    static let card = dyn(0xFFFFFF, 0x171920)
    static let ink = dyn(0x121316, 0xF1F2F5)
    static let soft = dyn(0x61656F, 0x9EA3AE)
    static let line = dyn(0xE3E5EB, 0x272A33)
    static let acc = dyn(0x2343FF, 0x7F95FF)
}

extension Font {
    static func head(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }
}

private func openURL(_ key: String?) -> URL {
    URL(string: key.map { "train://open/\($0)" } ?? "train://today")!
}

// MARK: views

struct TodayView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let day = entry.day {
                switch family {
                case .systemSmall: SmallView(day: day, date: entry.date)
                case .systemMedium: ListView(day: day, date: entry.date, maxRows: 5, big: false)
                case .systemLarge: ListView(day: day, date: entry.date, maxRows: 8, big: true)
                case .accessoryCircular: CircularView(day: day)
                case .accessoryRectangular: RectView(day: day)
                case .accessoryInline: InlineView(day: day)
                default: SmallView(day: day, date: entry.date)
                }
            } else {
                EmptyDayView(date: entry.date)
            }
        }
        .containerBackground(for: .widget) {
            if family == .accessoryCircular { AccessoryWidgetBackground() }
            else if family == .accessoryRectangular || family == .accessoryInline { Color.clear }
            else { Pal.bg }
        }
    }
}

struct Ring: View {
    let done: Int, total: Int
    var width: CGFloat = 6
    var body: some View {
        ZStack {
            Circle().stroke(Pal.line, lineWidth: width)
            Circle().trim(from: 0, to: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
                .stroke(Pal.acc, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(done)/\(total)").font(.system(size: 13, weight: .heavy)).foregroundStyle(Pal.ink)
                .minimumScaleFactor(0.6)
        }
    }
}

struct Header: View {
    let day: WDay, date: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(date, format: .dateTime.weekday(.wide)).font(.system(size: 13, weight: .bold)).foregroundStyle(Pal.acc)
            Text(day.t).font(.head(19)).foregroundStyle(Pal.ink).lineLimit(2).minimumScaleFactor(0.8)
        }
    }
}

struct SmallView: View {
    let day: WDay, date: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                Header(day: day, date: date)
                Spacer(minLength: 0)
                Ring(done: day.doneCount, total: day.b.count, width: 5).frame(width: 40, height: 40)
            }
            Spacer(minLength: 4)
            if let n = day.next {
                Text("UP NEXT").font(.system(size: 10, weight: .heavy)).foregroundStyle(Pal.soft)
                Text(n.n).font(.system(size: 15, weight: .bold)).foregroundStyle(Pal.ink).lineLimit(2)
                Text("\(n.minutes) min").font(.system(size: 12, weight: .semibold)).foregroundStyle(Pal.soft)
            } else {
                Text("All done today").font(.head(18)).foregroundStyle(Pal.acc)
                Text("Nice work.").font(.system(size: 12, weight: .semibold)).foregroundStyle(Pal.soft)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(openURL(day.next?.k))
    }
}

struct Check: View {
    let done: Bool
    var size: CGFloat = 22
    var body: some View {
        ZStack {
            Circle().strokeBorder(done ? Pal.acc : Pal.line, lineWidth: 2.2)
                .background(Circle().fill(done ? Pal.acc : .clear))
            if done {
                Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .black)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct Row: View {
    let day: String, block: WBlock, big: Bool
    var body: some View {
        HStack(spacing: 10) {
            if block.done {
                Link(destination: openURL(block.k)) { Check(done: true, size: big ? 26 : 22) }
            } else {
                Button(intent: MarkDoneIntent(day: day, key: block.k)) { Check(done: false, size: big ? 26 : 22) }
                    .buttonStyle(.plain)
            }
            Link(destination: openURL(block.k)) {
                HStack(spacing: 6) {
                    Text(block.n).font(.system(size: big ? 16 : 14, weight: .bold))
                        .foregroundStyle(block.done ? Pal.soft : Pal.ink)
                        .strikethrough(block.done, color: Pal.soft)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    Text("\(block.minutes)m").font(.system(size: big ? 13 : 12, weight: .semibold)).foregroundStyle(Pal.soft)
                }
            }
        }
    }
}

struct ListView: View {
    let day: WDay, date: Date, maxRows: Int, big: Bool
    var body: some View {
        let rows = Array(day.b.prefix(maxRows))
        if big {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Header(day: day, date: date)
                    Spacer()
                    Ring(done: day.doneCount, total: day.b.count, width: 6).frame(width: 50, height: 50)
                }
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(rows, id: \.k) { Row(day: day.d, block: $0, big: true) }
                }
                Spacer(minLength: 0)
                Text("Tap a circle to check a block off. Tap a name to start it.")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Pal.soft)
            }
            .widgetURL(openURL(nil))
        } else {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    Header(day: day, date: date)
                    Spacer(minLength: 6)
                    Ring(done: day.doneCount, total: day.b.count, width: 6).frame(width: 48, height: 48)
                }
                .frame(width: 104, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows, id: \.k) { b in
                        Row(day: day.d, block: b, big: false)
                        if b.k != rows.last?.k { Spacer(minLength: 2) }
                    }
                    if day.b.count > rows.count {
                        Text("+\(day.b.count - rows.count) more").font(.system(size: 11, weight: .semibold)).foregroundStyle(Pal.soft)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .widgetURL(openURL(nil))
        }
    }
}

struct CircularView: View {
    let day: WDay
    var body: some View {
        Gauge(value: Double(day.doneCount), in: 0...Double(max(1, day.b.count))) {
            Image(systemName: "figure.strengthtraining.functional")
        } currentValueLabel: {
            Text("\(day.doneCount)/\(day.b.count)")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetURL(openURL(day.next?.k))
    }
}

struct RectView: View {
    let day: WDay
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(day.t).font(.headline).widgetAccentable().lineLimit(1)
            if let n = day.next {
                Text("Next: \(n.n)").font(.subheadline).lineLimit(1)
            } else {
                Text("All done today").font(.subheadline)
            }
            Text("\(day.doneCount) of \(day.b.count) done").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(openURL(day.next?.k))
    }
}

struct InlineView: View {
    let day: WDay
    var body: some View {
        if let n = day.next {
            Text("\(day.doneCount)/\(day.b.count) · Next: \(n.n)")
        } else {
            Text("Training: all done today")
        }
    }
}

struct EmptyDayView: View {
    let date: Date
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: Image(systemName: "figure.walk").font(.title2)
            case .accessoryInline: Text("Training: open Train")
            case .accessoryRectangular:
                VStack(alignment: .leading) { Text("Training").font(.headline); Text("Open Train to load the week").font(.caption) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: 4) {
                    Text(date, format: .dateTime.weekday(.wide)).font(.system(size: 13, weight: .bold)).foregroundStyle(Pal.acc)
                    Text("No plan for today").font(.head(19)).foregroundStyle(Pal.ink)
                    Spacer(minLength: 0)
                    Text("Open Train to load this week's plan.").font(.system(size: 12, weight: .semibold)).foregroundStyle(Pal.soft)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .widgetURL(openURL(nil))
    }
}

#Preview(as: .systemMedium) { TodayWidget() } timeline: { Entry(date: .now, day: .sample) }
#Preview(as: .systemSmall) { TodayWidget() } timeline: { Entry(date: .now, day: .sample) }
