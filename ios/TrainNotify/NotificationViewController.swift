import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

/// What a Train notification shows when you press and hold it:
/// the day's plan (blocks, weights, minutes, a coach tip), or the two-tap morning check.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    private var host: UIHostingController<AnyView>?

    func didReceive(_ notification: UNNotification) {
        let c = notification.request.content
        let d = c.userInfo["d"] as? String ?? TrainShared.ymd(.now)
        let day = WData.load()?.days.first { $0.d == d }
        let root: AnyView
        if c.categoryIdentifier == NotifyKit.checkCategory {
            root = AnyView(CheckView(day: day, done: { [weak self] in
                self?.extensionContext?.dismissNotificationContentExtension()
            }, openApp: { [weak self] in
                self?.extensionContext?.performNotificationDefaultAction()
            }))
        } else {
            root = AnyView(DayView(day: day, next: c.userInfo["k"] as? String))
        }
        if let h = host {
            h.rootView = root
        } else {
            let h = UIHostingController(rootView: root)
            h.sizingOptions = .preferredContentSize
            h.view.backgroundColor = .clear
            addChild(h)
            h.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(h.view)
            NSLayoutConstraint.activate([
                h.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                h.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                h.view.topAnchor.constraint(equalTo: view.topAnchor),
                h.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            h.didMove(toParent: self)
            host = h
        }
        resize()
    }

    override func preferredContentSizeDidChange(forChildContentContainer container: UIContentContainer) {
        super.preferredContentSizeDidChange(forChildContentContainer: container)
        resize()
    }

    private func resize() {
        guard let h = host else { return }
        let w = view.bounds.width > 0 ? view.bounds.width : UIScreen.main.bounds.width - 16
        let size = h.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude))
        preferredContentSize = CGSize(width: w, height: ceil(size.height))
    }
}

// MARK: style

private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ h: UInt32) -> UIColor {
        UIColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return Color(UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
}

private enum Pal {
    static let card = dyn(0xFFFFFF, 0x171920)
    static let ink = dyn(0x121316, 0xF1F2F5)
    static let soft = dyn(0x61656F, 0x9EA3AE)
    static let line = dyn(0xE3E5EB, 0x272A33)
    static let acc = dyn(0x2343FF, 0x7F95FF)
    static let tint = dyn(0xEEF1FF, 0x1E2340)
    static let art = dyn(0xFFFFFF, 0xE9EBF0)
    static let warn = dyn(0xD9480F, 0xFF8A4C)
}

private extension Font {
    static func head(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }
}

private struct Art: View {
    let name: String?
    let size: CGFloat
    var body: some View {
        if let u = NotifyKit.artURL(name), let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFit()
                .padding(size * 0.06)
                .frame(width: size, height: size)
                .background(Pal.art, in: RoundedRectangle(cornerRadius: size * 0.18))
        }
    }
}

// MARK: the day's plan

private struct DayView: View {
    let day: WDay?
    let next: String?

    var body: some View {
        if let day {
            let left = day.b.filter { !$0.done }
            let hero = day.b.first { $0.k == next } ?? left.first ?? day.b.first
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    Art(name: hero?.img, size: 76)
                    VStack(alignment: .leading, spacing: 3) {
                        Text((day.wk ?? "Today").uppercased()).font(.caption.weight(.bold)).foregroundStyle(Pal.acc)
                        Text(day.t).font(.head(26)).foregroundStyle(Pal.ink).fixedSize(horizontal: false, vertical: true)
                        Text("\(left.count) of \(day.b.count) blocks left · about \(left.reduce(0) { $0 + $1.minutes }) min")
                            .font(.subheadline).foregroundStyle(Pal.soft)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(day.b.enumerated()), id: \.offset) { i, b in
                        if i > 0 { Divider().overlay(Pal.line) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: b.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(b.done ? Pal.acc : Pal.soft)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.n).font(.body.weight(.semibold)).foregroundStyle(b.done ? Pal.soft : Pal.ink)
                                    .strikethrough(b.done)
                                ForEach(b.x ?? [], id: \.self) { line in
                                    Text(line).font(.footnote).foregroundStyle(Pal.soft).lineLimit(2)
                                }
                            }
                            Spacer(minLength: 4)
                            Text("\(b.minutes) min").font(.footnote.monospacedDigit()).foregroundStyle(Pal.soft)
                        }
                        .padding(.vertical, 8)
                    }
                }
                if let tip = day.tip, !tip.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "quote.opening").foregroundStyle(Pal.acc)
                        Text(tip).font(.subheadline).foregroundStyle(Pal.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Pal.tint, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(16)
        } else {
            Text("Open Train to see today's plan.").font(.body).foregroundStyle(Pal.soft).padding(16)
        }
    }
}

// MARK: the morning check

private struct CheckView: View {
    let day: WDay?
    let done: () -> Void
    let openApp: () -> Void

    @State private var back: Int?
    @State private var joints: String?
    @State private var saving = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("MORNING CHECK").font(.caption.weight(.bold)).foregroundStyle(Pal.acc)
                if let day { Text(day.t).font(.head(24)).foregroundStyle(Pal.ink) }
            }
            if let result {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Pal.acc)
                    Text(result).font(.body.weight(.semibold)).foregroundStyle(Pal.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Low-back tightness right now").font(.body.weight(.semibold)).foregroundStyle(Pal.ink)
                    HStack(spacing: 6) {
                        ForEach(0..<6) { v in
                            let on = back == v
                            Button {
                                if v == 5 { openApp() } else { back = v }
                            } label: {
                                Text(v == 5 ? "5+" : "\(v)")
                                    .font(.headline.monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .foregroundStyle(on ? .white : v >= 4 ? Pal.warn : Pal.ink)
                                    .background(on ? Pal.acc : Pal.tint, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Knees, shoulders, elbows, soleus").font(.body.weight(.semibold)).foregroundStyle(Pal.ink)
                    HStack(spacing: 6) {
                        choice("Better", "better")
                        choice("All same", "same")
                        Button { openApp() } label: {
                            Text("Something's worse").font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(Pal.warn)
                                .background(Pal.tint, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button { log() } label: {
                    Text(saving ? "Logging…" : "Log it").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(.white)
                        .background(ready ? Pal.acc : Pal.soft.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(!ready || saving)
            }
        }
        .padding(16)
    }

    private var ready: Bool { back != nil && joints != nil }

    private func choice(_ label: String, _ v: String) -> some View {
        let on = joints == v
        return Button { joints = v } label: {
            Text(label).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(on ? .white : Pal.ink)
                .background(on ? Pal.acc : Pal.tint, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private func log() {
        guard let back, let joints else { return }
        saving = true
        Task {
            let synced = await NotifyKit.saveCheck(back: back, joints: joints)
            let j = joints == "better" ? "joints better" : "joints the same"
            result = "Logged. Back \(back)/10, \(j)." + (synced ? " Synced to your sheet." : " It syncs when Train opens.")
            saving = false
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            done()
        }
    }
}
