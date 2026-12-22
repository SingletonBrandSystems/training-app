import AVFoundation
import SwiftUI

@main
struct TrainApp: App {
    @StateObject private var web = WebModel()
    @Environment(\.scenePhase) private var phase

    init() {
        // Voice and tones play even with the silent switch on, and mix with music or podcasts.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        // Before launch finishes, so a tap on a notification that started the app isn't missed.
        Notify.shared.setUp()
    }

    var body: some Scene {
        WindowGroup {
            WebContainer(model: web)
                .ignoresSafeArea()
                .background(Color("Bg").ignoresSafeArea())
                .onOpenURL { web.open($0) }
        }
        .onChange(of: phase) { _, p in
            if p == .active { web.becameActive() }
            if p == .background { web.scheduleNudges(after: 0) }
        }
    }
}

struct WebContainer: UIViewRepresentable {
    let model: WebModel
    func makeUIView(context: Context) -> WKWebViewHost { WKWebViewHost(web: model.webView) }
    func updateUIView(_ uiView: WKWebViewHost, context: Context) {}
}

/// Hosts the web view edge to edge so the page's own safe-area padding applies.
final class WKWebViewHost: UIView {
    init(web: UIView) {
        super.init(frame: .zero)
        web.translatesAutoresizingMaskIntoConstraints = false
        addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: leadingAnchor),
            web.trailingAnchor.constraint(equalTo: trailingAnchor),
            web.topAnchor.constraint(equalTo: topAnchor),
            web.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
