import AVFoundation

/// The voice coach. By default it plays the recorded natural voice (Kokoro, see voice/ in the repo);
/// any line that wasn't recorded falls back to the iPhone's own speech. Picking an iPhone voice in
/// Sound settings uses that voice for everything.
@MainActor
final class Speaker: NSObject {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()
    private let player = AVQueuePlayer()
    private var keepAlive: AVAudioPlayer?
    private var cues: [(at: Date, say: String?, tone: String?)] = []
    private var cueTimer: Timer?

    /// English voices, without the novelty ones. Names match what the page's voice list shows.
    static func voices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("en") && !$0.identifier.contains("eloquence")
                && !$0.identifier.contains("speech.synthesis") && $0.voiceTraits.isDisjoint(with: .isNoveltyVoice)
        }
    }

    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "\(v.name) (Premium)"
        case .enhanced: return "\(v.name) (Enhanced)"
        default: return v.name
        }
    }

    static func voiceList() -> [[String: Any]] {
        var seen = Set<String>()
        return voices().compactMap { v in
            let l = label(v)
            guard seen.insert(l).inserted else { return nil }
            return ["name": l, "lang": v.language, "localService": true]
        }
    }

    private static func score(_ v: AVSpeechSynthesisVoice) -> Int {
        let q = v.quality == .premium ? 30 : v.quality == .enhanced ? 20 : 0
        return q + (v.language == "en-US" ? 5 : 0) + (v.name.hasPrefix("Ava") ? 2 : 0)
    }

    /// voice "" means the coach's recorded voice.
    func say(_ text: String, voice: String, volume: Float, tone: String? = nil) {
        guard !text.isEmpty || tone != nil else { return }
        hush()
        var items: [URL] = []
        if let t = tone, let m = VoicePack.load(), let u = VoicePack.tone(m, t) { items.append(u) }
        if voice.isEmpty, !text.isEmpty, let clips = VoicePack.clips(for: text) {
            play(items + clips, volume: volume)
            return
        }
        if !items.isEmpty { play(items, volume: volume) }
        guard !text.isEmpty else { return }
        let u = AVSpeechUtterance(string: text)
        let all = Self.voices()
        u.voice = all.first { Self.label($0) == voice } ?? all.max { Self.score($0) < Self.score($1) }
            ?? AVSpeechSynthesisVoice(language: "en-US")
        u.volume = max(0.1, min(1, volume))
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        u.preUtteranceDelay = items.isEmpty ? 0 : 0.6
        synth.speak(u)
    }

    func play(_ urls: [URL], volume: Float = 1) {
        player.removeAllItems()
        for u in urls { player.insert(AVPlayerItem(url: u), after: nil) }
        player.volume = max(0.1, min(1, volume))
        player.play()
    }

    func hush() {
        synth.stopSpeaking(at: .immediate)
        player.pause()
        player.removeAllItems()
    }

    // MARK: cues while the screen is locked

    /// The page hands over what it would say for the rest of the current hold/rest chain or walk
    /// when it goes to the background; the app plays it on time and stays awake with silent audio.
    func setCues(_ list: [[String: Any]], voice: String, volume: Float) {
        cueTimer?.invalidate()
        cueTimer = nil
        cues = list.compactMap { c in
            guard let at = (c["at"] as? NSNumber)?.doubleValue else { return nil }
            return (Date(timeIntervalSince1970: at / 1000), c["say"] as? String, c["tone"] as? String)
        }.sorted { $0.at < $1.at }
        guard !cues.isEmpty else { stopKeepAlive(); return }
        startKeepAlive()
        cueTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire(voice: voice, volume: volume) }
        }
    }

    private func fire(voice: String, volume: Float) {
        let now = Date()
        var due: (at: Date, say: String?, tone: String?)?
        while let c = cues.first, c.at <= now { due = cues.removeFirst() }
        if let c = due, now.timeIntervalSince(c.at) < 5 { say(c.say ?? "", voice: voice, volume: volume, tone: c.tone) }
        if cues.isEmpty {
            cueTimer?.invalidate()
            cueTimer = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                if self?.cues.isEmpty == true { self?.stopKeepAlive() }
            }
        }
    }

    private func startKeepAlive() {
        guard keepAlive == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        let n = 8000
        var wav = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2)); wav.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(8000); u32(16000); u16(2); u16(16)
        wav.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2)); wav.append(Data(count: n * 2))
        keepAlive = try? AVAudioPlayer(data: wav)
        keepAlive?.numberOfLoops = -1
        keepAlive?.volume = 0.01
        keepAlive?.play()
    }

    private func stopKeepAlive() {
        keepAlive?.stop()
        keepAlive = nil
    }
}
