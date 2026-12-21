import AVFoundation
import SwiftUI
import UIKit
import WebKit
import WidgetKit

/// Runs the Train web app inside the native app.
/// - Storage: the page's log, progress and sync settings live in the App Group (shared with the widget),
///   handed to the page at load as window.__trainKV and written back on every change.
/// - The page is served from a local copy, so it opens instantly and works offline.
///   A newer version on GitHub Pages is downloaded in the background and offered with the usual update banner.
@MainActor
final class WebModel: NSObject, ObservableObject {
    nonisolated static let live = URL(string: "https://singletonbrandsystems.github.io/training-app/")!

    let webView: WKWebView
    private var kv: [String: String] = [:]
    private var loaded = false
    private var pending: String?
    private var lastWidget: Data?
    private var seenChange: Double = 0
    private var loadedBuild = 0

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        cfg.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()

        let bg = UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0x0c / 255, green: 0x0d / 255, blue: 0x11 / 255, alpha: 1)
            : UIColor(red: 0xf4 / 255, green: 0xf5 / 255, blue: 0xf8 / 255, alpha: 1) }
        webView.isOpaque = false
        webView.backgroundColor = bg
        webView.scrollView.backgroundColor = bg
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.navigationDelegate = self
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif

        let ucc = cfg.userContentController
        ucc.add(self, name: "train")
        ucc.addScriptMessageHandler(self, contentWorld: .page, name: "trainReply")

        let def = TrainShared.defaults
        for k in TrainShared.kvKeys { if let v = def.string(forKey: k) { kv[k] = v } }
        seenChange = def.double(forKey: TrainShared.changedKey)
        refreshUserScript()
        load()
        VoicePack.installBundled()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            guard type == .ended else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            MainActor.assumeIsolated { self?.js("window.__trainAudioKick&&window.__trainAudioKick()") }
        }
        Task {
            _ = await VoicePack.updateFromLive()
            scheduleNudges(after: 0)
        }
        Health.shared.onWatch = { [weak self] m in self?.fromWatch(m) }
        Notify.shared.open = { [weak self] u in self?.open(u) }
        installArt()
    }

    /// Copies the exercise drawings where notifications and the Live Activity can reach them.
    private func installArt() {
        let bundled = Bundle.main.url(forResource: "web", withExtension: nil)?.appendingPathComponent("img")
        let dirs = [bundled, Self.webDir.appendingPathComponent("img")].compactMap { $0 }
        Task.detached(priority: .utility) { NotifyKit.installArt(from: dirs) }
    }

    // MARK: Apple Health and the Watch

    /// Hands the page a tap, a logged set or heart rate from the Watch.
    private func fromWatch(_ m: LinkMessage) {
        guard let d = try? JSONEncoder().encode(m), let s = String(data: d, encoding: .utf8) else { return }
        js("window.__trainWatch&&window.__trainWatch(\(s))")
    }

    private var askedHealth = false
    /// Asks for Health access the first time, then gives the page today's readiness numbers.
    func refreshHealth() {
        guard Health.shared.available else { return }
        Task {
            if !askedHealth { askedHealth = true; await Health.shared.authorize() }
            let r = await Health.shared.readiness()
            guard let d = try? JSONSerialization.data(withJSONObject: r), let s = String(data: d, encoding: .utf8) else { return }
            js("window.__trainHealth&&window.__trainHealth(\(r.isEmpty ? "null" : s))")
        }
    }

    private var nudgeTask: Task<Void, Never>?
    /// Re-plans the day's spoken nudges shortly after anything changes.
    func scheduleNudges(after delay: Double = 2) {
        let previous = nudgeTask
        previous?.cancel()
        // Background time, so iOS doesn't pause the app between clearing the old nudges and adding the new ones.
        var bg = UIBackgroundTaskIdentifier.invalid
        let end = { @MainActor in
            guard bg != .invalid else { return }
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
        bg = UIApplication.shared.beginBackgroundTask(withName: "nudges") { MainActor.assumeIsolated { end() } }
        nudgeTask = Task {
            defer { end() }
            await previous?.value   // one reschedule at a time
            try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            if Task.isCancelled { return }
            await Nudges.reschedule(askPermission: true)
            // A permission prompt can pause the page's sound effects; wake them.
            js("window.__trainAudioKick&&window.__trainAudioKick()")
        }
    }

    // MARK: loading

    private nonisolated static var webDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("web", isDirectory: true)
    }

    private nonisolated static func build(of html: String) -> Int {
        guard let r = html.range(of: #"const BUILD='(\d+)'"#, options: .regularExpression) else { return 0 }
        return Int(html[r].filter(\.isNumber)) ?? 0
    }

    /// Makes sure the local copy exists and is at least as new as the one built into the app.
    private func prepareLocalCopy() -> URL {
        let fm = FileManager.default
        let dir = Self.webDir, index = dir.appendingPathComponent("index.html")
        try? fm.createDirectory(at: dir.appendingPathComponent("img"), withIntermediateDirectories: true)
        if let bundled = Bundle.main.url(forResource: "web", withExtension: nil) {
            let bIndex = bundled.appendingPathComponent("index.html")
            let bHTML = (try? String(contentsOf: bIndex, encoding: .utf8)) ?? ""
            let cHTML = (try? String(contentsOf: index, encoding: .utf8)) ?? ""
            if Self.build(of: bHTML) > Self.build(of: cHTML) {
                try? fm.removeItem(at: index)
                try? fm.copyItem(at: bIndex, to: index)
            }
            let bImg = bundled.appendingPathComponent("img")
            for name in (try? fm.contentsOfDirectory(atPath: bImg.path)) ?? [] {
                let to = dir.appendingPathComponent("img/\(name)")
                if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: bImg.appendingPathComponent(name), to: to) }
            }
        }
        return index
    }

    private func load() {
        let index = prepareLocalCopy()
        loadedBuild = Self.build(of: (try? String(contentsOf: index, encoding: .utf8)) ?? "")
        webView.loadFileURL(index, allowingReadAccessTo: Self.webDir)
    }

    /// Downloads the live page; if it is newer, saves it (plus any new pictures) and shows the update banner.
    private func checkForUpdate() {
        Task {
            var req = URLRequest(url: Self.live.appendingPathComponent("index.html"))
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 15
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let html = String(data: data, encoding: .utf8),
                  html.contains("messageHandlers?.train") else { return }
            let b = Self.build(of: html)
            let index = Self.webDir.appendingPathComponent("index.html")
            let have = Self.build(of: (try? String(contentsOf: index, encoding: .utf8)) ?? "")
            if b > have {
                await Self.fetchImages(in: html)
                try? data.write(to: index, options: .atomic)
                installArt()
            }
            if b > loadedBuild { js("window.__trainUpdateReady&&window.__trainUpdateReady()") }
        }
    }

    private nonisolated static func fetchImages(in html: String) async {
        let fm = FileManager.default
        let names = Set(html.matches(#"img:'([A-Za-z0-9_-]+)'"#))
        for n in names {
            let to = webDir.appendingPathComponent("img/\(n).png")
            if fm.fileExists(atPath: to.path) { continue }
            if let (d, r) = try? await URLSession.shared.data(from: live.appendingPathComponent("img/\(n).png")),
               (r as? HTTPURLResponse)?.statusCode == 200 {
                try? d.write(to: to, options: .atomic)
            }
        }
    }

    // MARK: app events

    func becameActive() {
        let changed = TrainShared.defaults.double(forKey: TrainShared.changedKey)
        js("window.__trainAudioKick&&window.__trainAudioKick()")
        if changed > seenChange {
            // The widget marked something done while the app was away: hand the new log to the page.
            seenChange = changed
            if let v = TrainShared.defaults.string(forKey: TrainShared.logKey) {
                kv[TrainShared.logKey] = v
                refreshUserScript()
                if let j = try? JSONSerialization.data(withJSONObject: [TrainShared.logKey: v]),
                   let s = String(data: j, encoding: .utf8) {
                    js("window.__trainKVUpdate&&window.__trainKVUpdate(\(s))")
                }
            }
        }
        checkForUpdate()
        if loaded { refreshHealth() }
        Task {
            if await VoicePack.updateFromLive() { scheduleNudges(after: 0) }
        }
        scheduleNudges()
    }

    /// train://open/<block> opens that block of today's plan; train://today just shows today.
    func open(_ url: URL) {
        guard url.scheme == "train" else { return }
        let key = url.host == "open" ? url.lastPathComponent.replacingOccurrences(of: "/", with: "") : ""
        let call = "window.__trainOpen&&window.__trainOpen(\(Self.quote(key)))"
        if loaded { js(call) } else { pending = call }
    }

    // MARK: helpers

    private func js(_ s: String) { webView.evaluateJavaScript(s, completionHandler: nil) }

    private static func quote(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let a = String(data: d, encoding: .utf8) else { return "''" }
        return String(a.dropFirst().dropLast())
    }

    /// Keeps the startup script current, so a reload always sees the latest stored data.
    private func refreshUserScript() {
        let kvJSON = (try? JSONSerialization.data(withJSONObject: kv)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let vJSON = (try? JSONSerialization.data(withJSONObject: Speaker.voiceList())).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let src = "window.__trainKV=\(kvJSON);window.__trainVoices=\(vJSON);"
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private func saveWidget(_ body: [String: Any]) {
        guard let raw = try? JSONSerialization.data(withJSONObject: ["days": body["days"] ?? []]),
              let data = try? JSONDecoder().decode(WData.self, from: raw),
              let enc = try? JSONEncoder().encode(data), enc != lastWidget else { return }
        lastWidget = enc
        data.save()
        WidgetCenter.shared.reloadAllTimelines()
        scheduleNudges()
    }
}

extension WebModel: WKScriptMessageHandler {
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
        switch t {
        case "kv":
            guard let k = body["k"] as? String, let v = body["v"] as? String else { return }
            kv[k] = v
            TrainShared.defaults.set(v, forKey: k)
            refreshUserScript()
            if k == TrainShared.logKey { scheduleNudges() }
        case "widget":
            saveWidget(body)
        case "say":
            Speaker.shared.say(body["text"] as? String ?? "", voice: body["voice"] as? String ?? "",
                               volume: (body["vol"] as? NSNumber)?.floatValue ?? 1)
        case "hush":
            Speaker.shared.hush()
        case "cues":
            Speaker.shared.setCues(body["list"] as? [[String: Any]] ?? [], voice: body["voice"] as? String ?? "",
                                   volume: (body["vol"] as? NSNumber)?.floatValue ?? 1)
        case "nudgeTest":
            let clips = Nudges.sample()
            if clips.isEmpty { Speaker.shared.say("There's no plan for today yet.", voice: "", volume: 1) }
            else { Speaker.shared.play(clips) }
        case "wstart":
            Health.shared.workoutStarted(block: body["k"] as? String ?? "", kind: body["act"] as? String ?? "")
        case "wstate":
            if let o = body["s"], let d = try? JSONSerialization.data(withJSONObject: o),
               let st = try? JSONDecoder().decode(LinkState.self, from: d) {
                Health.shared.update(st)
                Notify.shared.workout(st)
            }
        case "wend":
            Health.shared.workoutEnded(save: body["save"] as? Bool ?? false)
            Notify.shared.workoutEnded()
        case "awake":
            UIApplication.shared.isIdleTimerDisabled = (body["on"] as? Bool) ?? false
        case "buzz":
            if (body["n"] as? Int ?? 1) > 1 { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            else { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        default:
            break
        }
    }
}

extension WebModel: WKScriptMessageHandlerWithReply {
    /// Posts the log to the Google Sheet from the app (a page loaded from a local file can't reliably do it).
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], body["t"] as? String == "post",
              let s = body["url"] as? String, let url = URL(string: s), url.scheme == "https",
              let host = url.host, host.hasSuffix("script.google.com") || host.hasSuffix("script.googleusercontent.com"),
              let payload = body["body"] as? String else {
            replyHandler(["ok": false], nil); return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = payload.data(using: .utf8)
        req.timeoutInterval = 30
        let request = req
        Task {
            var reply: [String: Any] = ["ok": false]
            if let (data, resp) = try? await URLSession.shared.data(for: request) {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let text = String(data: data, encoding: .utf8) ?? ""
                reply = ["ok": code > 0 && code < 400 && !text.contains("\"ok\":false"),
                         "status": code, "text": String(text.prefix(300))]
            }
            replyHandler(reply, nil)
        }
    }
}

extension WebModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        loadedBuild = Self.build(of: (try? String(contentsOf: Self.webDir.appendingPathComponent("index.html"), encoding: .utf8)) ?? "")
        if let p = pending { pending = nil; js(p) }
        refreshHealth()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.scheme == "http" || url.scheme == "https",
           action.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
}

private extension String {
    func matches(_ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length)).compactMap {
            $0.numberOfRanges > 1 ? ns.substring(with: $0.range(at: 1)) : nil
        }
    }
}
