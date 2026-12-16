#if DEBUG
import SwiftUI

enum QAConfiguration {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--gpt-qa") }
    static var code: String { ProcessInfo.processInfo.environment["IPTV_CODE"] ?? "" }
    static var user: String { ProcessInfo.processInfo.environment["IPTV_USER"] ?? "" }
    static var password: String { ProcessInfo.processInfo.environment["IPTV_PASS"] ?? "" }
}

struct QALaunchPanel: View {
    @Environment(LibraryStore.self) private var store
    @Environment(PlaybackSession.self) private var player
    private var sample: Vod? { store.catalog.movies.first { $0.ext.lowercased() == "mp4" } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("movies=\(store.catalog.movies.count);series=\(store.catalog.series.count);channels=\(store.catalog.channels.count);loading=\(store.loading ? 1 : 0);error=\(store.error == nil ? 0 : 1)")
                .font(.caption.monospaced()).accessibilityIdentifier("qa.catalog.status")
            if let sample, !store.loading {
                ContentLink(vod: sample, origin: "qa.details") { Text("Open sample details") }
                    .accessibilityIdentifier("qa.details")
                HStack {
                    ForEach(PlaybackEngine.allCases) { engine in
                        Button(engine.title) {
                            if var request = store.movieRequest(sample) {
                                request.start = 0
                                player.start(request, store: store, preferredEngine: engine)
                            }
                        }.accessibilityIdentifier("qa.play." + engine.rawValue)
                    }
                }.buttonStyle(.bordered)
            }
        }.padding(10)
    }
}
#endif
