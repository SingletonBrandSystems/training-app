import Foundation

/// The coach's recorded lines (voice/ in the repo), kept in the App Group so the app and widget share them.
struct VoiceManifest: Codable {
    var version: Int
    var voice: String
    var lines: [String: String]
    var blocks: [String: String]
    var clips: [String: String]
}

enum VoicePack {
    static let live = URL(string: "https://singletonbrandsystems.github.io/training-app/voice/")!

    static var dir: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TrainShared.group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("voice", isDirectory: true)
    }

    static func load() -> VoiceManifest? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(VoiceManifest.self, from: d)
    }

    /// Same rules as norm() in tools/voice/make_voice_pack.py.
    static func norm(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2013}", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        while let last = s.last, ".!?:".contains(last) { s.removeLast() }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func sentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\n", options: .regularExpression)
            .split(separator: "\n").map(String.init).filter { !norm($0).isEmpty }
    }

    static func clip(_ m: VoiceManifest, _ text: String) -> URL? {
        guard let f = m.clips[norm(text)] else { return nil }
        let u = dir.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func tone(_ m: VoiceManifest, _ name: String) -> URL? {
        guard let f = m.clips["~tone." + name] else { return nil }
        return dir.appendingPathComponent(f)
    }

    /// Clips for every sentence, or nil if any sentence wasn't recorded.
    static func clips(for text: String) -> [URL]? {
        guard let m = load() else { return nil }
        var out: [URL] = []
        for s in sentences(text) {
            guard let u = clip(m, s) else { return nil }
            out.append(u)
        }
        return out.isEmpty ? nil : out
    }

    /// Copies the pack built into the app when it's newer than the one on the phone.
    static func installBundled() {
        guard let src = Bundle.main.url(forResource: "voice", withExtension: nil, subdirectory: "web"),
              let d = try? Data(contentsOf: src.appendingPathComponent("manifest.json")),
              let m = try? JSONDecoder().decode(VoiceManifest.self, from: d),
              m.version > (load()?.version ?? -1) || m.voice != load()?.voice else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("clips"), withIntermediateDirectories: true)
        for f in Set(m.clips.values) {
            let to = dir.appendingPathComponent(f)
            if !fm.fileExists(atPath: to.path) { try? fm.copyItem(at: src.appendingPathComponent(f), to: to) }
        }
        try? d.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    }

    /// Downloads a newer pack from GitHub Pages (new lines after a plan change, or a new voice).
    static func updateFromLive() async -> Bool {
        var req = URLRequest(url: live.appendingPathComponent("manifest.json"))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let m = try? JSONDecoder().decode(VoiceManifest.self, from: d) else { return false }
        let cur = load()
        guard m.version > (cur?.version ?? -1) || m.voice != cur?.voice else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("clips"), withIntermediateDirectories: true)
        for f in Set(m.clips.values) {
            let to = dir.appendingPathComponent(f)
            if fm.fileExists(atPath: to.path) { continue }
            guard let (c, cr) = try? await URLSession.shared.data(from: live.appendingPathComponent(f)),
                  (cr as? HTTPURLResponse)?.statusCode == 200 else { return false }
            try? c.write(to: to, options: .atomic)
        }
        try? d.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        return true
    }
}
