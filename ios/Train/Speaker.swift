import AVFoundation

/// The voice coach. Native speech can use the Premium and Enhanced voices downloaded in iPhone Settings,
/// which the web version couldn't reach.
@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()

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

    func say(_ text: String, voice: String, volume: Float) {
        guard !text.isEmpty else { return }
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        let all = Self.voices()
        u.voice = all.first { Self.label($0) == voice } ?? all.max { Self.score($0) < Self.score($1) }
            ?? AVSpeechSynthesisVoice(language: "en-US")
        u.volume = max(0.1, min(1, volume))
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(u)
    }

    func hush() { synth.stopSpeaking(at: .immediate) }
}
