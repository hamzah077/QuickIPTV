import SwiftUI
import WebKit

/// YouTube trailer through the official IFrame Player API (no direct stream extraction, no hidden branding).
/// Starts muted and inline. `controls` = false for ambient hero playback, true for the full trailer player.
struct YouTubeTrailerView: UIViewRepresentable {
    let videoID: String
    var muted: Bool = true
    var controls: Bool = false
    var captions: Bool = true
    var onPlaying: () -> Void = {}
    var onEnded: () -> Void = {}
    var onError: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.userContentController.add(context.coordinator, name: "yt")
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = controls
        context.coordinator.web = web
        context.coordinator.muted = muted
        context.coordinator.captions = captions
        web.loadHTMLString(Self.html(videoID, controls: controls, captions: captions), baseURL: URL(string: "https://urrox.app/"))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.muted != muted {
            context.coordinator.muted = muted
            context.coordinator.applyMute()
        }
        if context.coordinator.captions != captions {
            context.coordinator.captions = captions
            context.coordinator.applyCaptions()
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.evaluateJavaScript("try{player.stopVideo()}catch(e){}")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "yt")
        web.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: YouTubeTrailerView
        weak var web: WKWebView?
        var muted = true
        var captions = true
        private var finished = false
        init(_ p: YouTubeTrailerView) { parent = p }

        func applyMute() {
            web?.evaluateJavaScript(muted ? "try{player.mute()}catch(e){}" : "try{player.unMute();player.setVolume(100)}catch(e){}")
        }

        /// IFrame API caption module (supported player API; no DOM changes).
        func applyCaptions() {
            let lang = AppLang.isArabic ? "ar" : "en"
            web?.evaluateJavaScript(captions
                ? "try{player.loadModule('captions');player.setOption('captions','track',{'languageCode':'\(lang)'})}catch(e){}"
                : "try{player.unloadModule('captions')}catch(e){}")
        }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let s = message.body as? String, !finished else { return }
            switch s {
            case "playing": applyMute(); applyCaptions(); parent.onPlaying()
            case "ended": finished = true; parent.onEnded()
            case "error": finished = true; parent.onError()
            default: break
            }
        }
    }

    static func html(_ id: String, controls: Bool, captions: Bool = true) -> String {
        let lang = AppLang.isArabic ? "ar" : "en"
        let safeID = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;padding:0;background:transparent;height:100%;overflow:hidden}#p{position:absolute;top:0;left:0;width:100%;height:100%}</style>
        </head><body><div id="p"></div>
        <script>
        var player;
        function post(m){try{window.webkit.messageHandlers.yt.postMessage(m)}catch(e){}}
        function onYouTubeIframeAPIReady(){
          player=new YT.Player('p',{videoId:'\(safeID)',width:'100%',height:'100%',
            playerVars:{autoplay:1,mute:1,controls:\(controls ? 1 : 0),playsinline:1,rel:0,iv_load_policy:3,
                        cc_load_policy:\(captions ? 1 : 0),cc_lang_pref:'\(lang)',hl:'\(lang)',origin:'https://urrox.app'},
            events:{
              onReady:function(e){e.target.mute();e.target.playVideo();},
              onStateChange:function(e){if(e.data==1)post('playing');else if(e.data==0)post('ended');},
              onError:function(e){post('error');}
            }});
        }
        </script>
        <script src="https://www.youtube.com/iframe_api"></script>
        </body></html>
        """
    }
}

/// Full-screen trailer player (detail page "Trailer" button). Falls back to the YouTube app / website
/// when the video can't be embedded.
struct TrailerScreen: View {
    let videoID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            YouTubeTrailerView(videoID: videoID, muted: false, controls: true, onEnded: { dismiss() }, onError: fallback)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            GlassIconButton(systemImage: "xmark", label: "Close") { dismiss() }
                .padding(16)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { MediaCoordinator.shared.stopTrailers(); Orientation.unlock() }
        .onDisappear {
            if UIDevice.current.userInterfaceIdiom == .phone {
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                if scene?.interfaceOrientation.isLandscape == true { Orientation.set(.portrait); Orientation.unlockWhenPortrait() }
            }
        }
    }

    private func fallback() {
        dismiss()
        if let app = URL(string: "youtube://watch?v=\(videoID)") {
            openURL(app) { ok in
                if !ok, let web = URL(string: "https://www.youtube.com/watch?v=\(videoID)") { openURL(web) }
            }
        }
    }
}
