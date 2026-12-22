import SwiftUI
import WebKit

/// التريلر داخل التطبيق: يوتيوب مضمن بملء الشاشة بدل ما يطلع لتطبيق يوتيوب.
/// لو يوتيوب رفض التضمين نفتحه بالطريقة القديمة (تطبيق يوتيوب/المتصفح).
struct TrailerPlayer: View {
    let videoID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            TrailerWeb(videoID: videoID, onEnd: { dismiss() }, onFail: fallback)
                .ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
            }
            .glassCircle()
            .padding(16)
            .accessibilityLabel(String(localized: "إغلاق"))
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // التريلر يمشي مع اتجاه الجوال (نفس المشغل): عمودي يفتح عمودي، أفقي يفتح أفقي، وتلفه يلف معك
        .onAppear { Orientation.unlock() }
        // ولما يتقفل وهو أفقي: الآيفون يرجع عمودي (الصفحات عمودي) ويفتح اللف لما تلف الجوال عمودي
        .onDisappear {
            if UIDevice.current.userInterfaceIdiom == .phone {
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                if scene?.effectiveGeometry.interfaceOrientation.isLandscape == true { Orientation.set(.portrait); Orientation.unlockWhenPortrait() }
            } else { Orientation.unlock() }
        }
    }

    private func fallback() {
        dismiss()
        if let app = URL(string: "youtube://watch?v=\(videoID)"), UIApplication.shared.canOpenURL(app) { openURL(app) }
        else if let web = URL(string: "https://www.youtube.com/watch?v=\(videoID)") { openURL(web) }
    }
}

private struct TrailerWeb: UIViewRepresentable {
    let videoID: String
    let onEnd: () -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd, onFail: onFail) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(context.coordinator, name: "urrox")
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false
        w.backgroundColor = .black
        w.scrollView.isScrollEnabled = false
        w.scrollView.contentInsetAdjustmentBehavior = .never
        // أصل ثابت (يوتيوب يرفض التضمين بدون مصدر معروف)
        w.loadHTMLString(Self.html(videoID), baseURL: URL(string: "https://urrox.app/"))
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "urrox")
        uiView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onEnd: () -> Void
        let onFail: () -> Void
        private var done = false
        init(onEnd: @escaping () -> Void, onFail: @escaping () -> Void) { self.onEnd = onEnd; self.onFail = onFail }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !done, let s = message.body as? String else { return }
            done = true
            DispatchQueue.main.async { s == "ended" ? self.onEnd() : self.onFail() }
        }
    }

    static func html(_ id: String) -> String { """
<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;width:100%;height:100%}</style></head>
<body><div id="p"></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
var player;
function post(s){window.webkit.messageHandlers.urrox.postMessage(s);}
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:'\(id)',host:'https://www.youtube.com',
    playerVars:{autoplay:1,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.playVideo();},
            onStateChange:function(e){if(e.data===0)post('ended');},
            onError:function(e){post('failed');}}});
}
setTimeout(function(){if(!player||!player.getPlayerState)post('failed');},15000);
</script></body></html>
""" }
}

/// صوت التيزر ورا البوستر الكبير: مكتوم من البداية، وزر 🔇/🔊 فوق يفتحه ويكتمه (لكل التيزرات لين يقفل التطبيق)
@MainActor @Observable final class HeroSound {
    static let shared = HeroSound()
    var muted = true
}

/// ترجمة التيزر (مثل Apple TV): النص يجي من ترجمة يوتيوب نفسها ويطلع بالأعلى بخط أبيض بدون صندوق. شغالة افتراضياً من أول لحظة، والزر يطفيها وينحفظ اختيارك
@MainActor @Observable final class HeroCaptions {
    static let shared = HeroCaptions()
    var on: Bool = (UserDefaults.standard.object(forKey: "heroCC") as? Bool) ?? true { didSet { UserDefaults.standard.set(on, forKey: "heroCC"); if !on { text = "" } } }
    var text = ""
}

/// أزرار التيزر: كبسولة زجاج وحدة فيها الترجمة والصوت (زي كبسولة التحميل والمشاركة)
struct HeroMediaButtons: View {
    var size: CGFloat = 42
    @State private var cc = HeroCaptions.shared
    @State private var sound = HeroSound.shared
    var body: some View {
        HStack(spacing: 0) {
            Button { cc.on.toggle() } label: {
                // أبيض دايم مثل أيقونة الصوت: شغالة = فقاعة ممتلئة، مطفية = فقاعة بخط مائل
                Image(systemName: cc.on ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .overlay {
                        if !cc.on { Capsule().fill(.white).frame(width: 2, height: size * 0.5).rotationEffect(.degrees(-45)) }
                    }
                    .frame(width: size, height: size).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(cc.on ? String(localized: "إيقاف الترجمة") : String(localized: "تشغيل الترجمة"))
            Button { sound.muted.toggle() } label: {
                Image(systemName: sound.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: size, height: size).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sound.muted ? String(localized: "تشغيل الصوت") : String(localized: "كتم الصوت"))
        }
        .frame(height: size)
        .glassTint(size / 2, .black.opacity(0.3))
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.selection, trigger: cc.on)
        .sensoryFeedback(.selection, trigger: sound.muted)
    }
}

/// نص الترجمة: أبيض بظل خفيف بدون صندوق، بالأعلى (تحت صف الأزرار)
struct HeroCaptionText: View {
    var topPadding: CGFloat = 0
    @State private var cc = HeroCaptions.shared
    var body: some View {
        if cc.on && !cc.text.isEmpty {
            Text(cc.text)
                .font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .multilineTextAlignment(.center).lineLimit(3)
                .shadow(color: .black.opacity(0.9), radius: 3, y: 1).shadow(color: .black.opacity(0.6), radius: 8)
                .padding(.horizontal, 28).padding(.top, topPadding)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false).accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}

/// تريلر الإعلان الكبير بالرئيسية: يوتيوب بدون صوت ولا أزرار، من البداية.
/// بنفس مقاس صورة الإعلان بالضبط: الفيديو يتكبر داخله (يتعبى ويتقص — يختفي عنوان يوتيوب فوق وعلاماته تحت).
/// ما ياخذ اللمس (السحب يروح للإعلان نفسه). يبلغ لما يبدأ يعرض فعلا (بعد ما تختفي علامات يوتيوب) ولما يخلص/يرفض
struct HeroTrailer: UIViewRepresentable {
    let videoID: String
    let onPlaying: () -> Void
    let onEnd: () -> Void
    /// وقف/يحمّل (يوتيوب يطلع علاماته): البوستر يرجع فوقه لين يرجع يعرض
    var onHide: () -> Void = {}
    /// مكتوم؟ (من HeroSound) — يتغير = ينفذ بالمشغل على طول
    var muted: Bool = true
    /// الترجمة شغالة؟ (من HeroCaptions)
    var cc: Bool = false

    func makeCoordinator() -> Coordinator { let c = Coordinator(videoID: videoID, onPlaying: onPlaying, onEnd: onEnd, onHide: onHide); c.cc = cc; return c }

    /// مشغل يوتيوب بنسخة الكمبيوتر: بدون أزرار فوق الفيديو (نسخة الجوال تحط زر إيقاف بالنص أول ما يبدأ،
    /// وما نقدر نضغط داخل يوتيوب من التطبيق — الآيفون يمنع اللمس الوهمي داخل صفحات المواقع الثانية)
    nonisolated static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// تجهيز مسبق: أول متصفح بالتطبيق ياخذ وقت (تشغيل محرك الويب + تحميل سكربت يوتيوب) — نسويه مرة وحدة بالخلفية
    /// قبل ما يثبت الإعلان، فلما يجي وقت التريلر يبدأ أسرع
    @MainActor private static var warm: WKWebView?
    @MainActor static func prewarm() {
        guard warm == nil else { return }
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        w.customUserAgent = desktopUA
        w.loadHTMLString("<html><head><script src=\"https://www.youtube.com/iframe_api\"></script></head><body></body></html>",
                         baseURL: URL(string: "https://urrox.app/"))
        warm = w
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.userContentController.add(context.coordinator, name: "urrox")
        // وضع الكمبيوتر (مثل «طلب موقع سطح المكتب» بسفاري) + سكربت داخل مشغل يوتيوب نفسه يخفي أزراره
        #if DEBUG
        let mobileTest = ProcessInfo.processInfo.arguments.contains("-trailerMobile")
        #else
        let mobileTest = false
        #endif
        cfg.defaultWebpagePreferences.preferredContentMode = mobileTest ? .mobile : .desktop
        cfg.userContentController.addUserScript(WKUserScript(source: Self.playerJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false
        w.scrollView.contentInsetAdjustmentBehavior = .never
        w.isUserInteractionEnabled = false
        w.clipsToBounds = true
        if !mobileTest { w.customUserAgent = Self.desktopUA }
        context.coordinator.web = w
        w.loadHTMLString(Self.html(videoID, cc: context.coordinator.cc), baseURL: URL(string: "https://urrox.app/"))
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.muted != muted { context.coordinator.muted = muted; context.coordinator.applyMute() }
        if context.coordinator.cc != cc { context.coordinator.cc = cc; context.coordinator.applyCC() }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.evaluateJavaScript("try{player.pauseVideo();player.mute()}catch(e){}")       // الصوت يوقف لحظتها
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "urrox")
        uiView.loadHTMLString("", baseURL: nil)
        Task { @MainActor in HeroCaptions.shared.text = "" }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let videoID: String
        let onPlaying: () -> Void
        let onEnd: () -> Void
        let onHide: () -> Void
        weak var web: WKWebView?
        private var done = false
        private var desktop = true
        var muted = true
        var cc = false
        func applyCC() { web?.evaluateJavaScript("try{setCC(\(cc ? "true" : "false"))}catch(e){}") }
        func applyMute() {
            web?.evaluateJavaScript(muted ? "try{player.mute()}catch(e){}" : "try{player.unMute();player.setVolume(100)}catch(e){}")
        }
        init(videoID: String, onPlaying: @escaping () -> Void, onEnd: @escaping () -> Void, onHide: @escaping () -> Void) {
            self.videoID = videoID; self.onPlaying = onPlaying; self.onEnd = onEnd; self.onHide = onHide
        }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let s = message.body as? String else { return }
            if s.hasPrefix("cc:") {
                let t = String(s.dropFirst(3))
                #if DEBUG
                dbg("DEMO yt cc text=[\(t)]")
                #endif
                DispatchQueue.main.async { MainActor.assumeIsolated { if HeroCaptions.shared.on || t.isEmpty { withAnimation(.calm(.easeOut(duration: 0.15))) { HeroCaptions.shared.text = t } } } }
                return
            }
            if s.hasPrefix("diag:") {
                #if DEBUG
                dbg("DEMO yt " + s)
                #endif
                return
            }
            DispatchQueue.main.async {
                guard !self.done else { return }
                switch s {
                case "playing": self.applyMute(); if self.cc { self.applyCC() }; self.onPlaying()
                case "hide": MainActor.assumeIsolated { HeroCaptions.shared.text = "" }; self.onHide()
                case "failed" where self.desktop:
                    // نسخة الكمبيوتر ما اشتغلت على هالجهاز: نرجع لمشغل الجوال (أحسن من ما يطلع تريلر)
                    self.desktop = false
                    self.web?.customUserAgent = nil
                    self.web?.loadHTMLString(HeroTrailer.html(self.videoID, cc: self.cc), baseURL: URL(string: "https://urrox.app/"))
                default: self.done = true; MainActor.assumeIsolated { HeroCaptions.shared.text = "" }; self.onEnd()
                }
            }
        }
    }

    /// داخل صفحة مشغل يوتيوب (تنحقن بكل الإطارات): يقول إن الجهاز بدون لمس (يوتيوب يطلع أزرار اللمس)
    /// ويخفي كل شي فوق الفيديو (زر الإيقاف، التحميل، العنوان، الشعار) — الفيديو بس
    static let playerJS = """
    (function(){
      if (location.hostname.indexOf('youtube') < 0) return;
      try { Object.defineProperty(navigator, 'maxTouchPoints', { get: function(){ return 0; } }); } catch(e) {}
      try { delete window.ontouchstart; delete Document.prototype.ontouchstart; } catch(e) {}
      // كل شي بصفحة المشغل مخفي إلا الفيديو نفسه (أي زر/علامة يرسمها يوتيوب ما تبان)، وأزرار الفيديو حق النظام كذلك
      var css = 'html,body,body *{visibility:hidden!important;background:transparent!important}'
        + 'video{visibility:visible!important}'
        + 'video::-webkit-media-controls,video::-webkit-media-controls-panel,video::-webkit-media-controls-start-playback-button,'
        + 'video::-webkit-media-controls-overlay-play-button,video::-webkit-media-controls-play-button{display:none!important;-webkit-appearance:none!important;opacity:0!important}'
        + '.html5-video-player > :not(.html5-video-container){opacity:0!important;pointer-events:none!important}'
        // الفيديو يعبّي المشغل كامل دايم (يتقص من الأطراف): التيزرات المربعة/الطولية كانت تطلع بأشرطة سودا على الجنب
        + '.html5-video-container,.html5-main-video,video{width:100%!important;height:100%!important;left:0!important;top:0!important;object-fit:cover!important}'
        + '.ytp-pause-overlay,.ytp-bezel,.ytp-bezel-text-wrapper,.ytp-spinner,.ytp-large-play-button,.ytp-chrome-top,.ytp-chrome-bottom,'
        + '.ytp-gradient-top,.ytp-gradient-bottom,.ytp-watermark,.ytp-cued-thumbnail-overlay,.ytp-unmute,.ytp-mobile-a11y-hidden-seek-button,'
        + '.ytp-touch-mode .ytp-chrome-controls{display:none!important}';
      function add(){ var st = document.createElement('style'); st.textContent = css; (document.head || document.documentElement).appendChild(st); }
      if (document.documentElement) add(); else document.addEventListener('DOMContentLoaded', add);
      // نص الترجمة: نقراه من مشغل يوتيوب (مخفي بالصفحة) ونرسله للتطبيق يرسمه بالأعلى
      var lastCC = '';
      setInterval(function(){
        var segs = document.querySelectorAll('.ytp-caption-segment'), t = '';
        for (var i = 0; i < segs.length; i++) t += (t ? ' ' : '') + segs[i].textContent;
        t = t.replace(/\\s+/g, ' ').trim();
        if (/الإعدادات|settings|Einstellungen|configuración|paramètres/i.test(t) && t.length < 120) t = t.replace(/^.*?(الإعدادات|settings|Einstellungen|configuración|paramètres)/i, '').trim();
        if (t !== lastCC) { lastCC = t; try { window.webkit.messageHandlers.urrox.postMessage('cc:' + t); } catch(e) {} }
      }, 250);
      setTimeout(function(){
        var p = document.querySelector('.html5-video-player');
        try { window.webkit.messageHandlers.urrox.postMessage('diag:' + navigator.userAgent.slice(0, 70) + ' | touch=' + navigator.maxTouchPoints + ' | ' + (p ? p.className : 'noplayer')); } catch(e) {}
      }, 5000);
    })();
    """

    /// الفيديو ١٦:٩ يتعبى بمكان الصورة (أطول ٢٠٪ = عنوان يوتيوب فوق وشعاره تحت برا) وبالنص
    static func html(_ id: String, cc: Bool = false) -> String { """
<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="strict-origin-when-cross-origin">
<link rel="preconnect" href="https://www.youtube.com"><link rel="preconnect" href="https://i.ytimg.com"><link rel="preconnect" href="https://www.google.com">
<style>html,body{margin:0;width:100%;height:100%;background:transparent;overflow:hidden}
#w{position:absolute;inset:0;overflow:hidden;pointer-events:none}
#p{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);pointer-events:none}</style></head>
<body><div id="w"><div id="p"></div></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
var player, started=false, shown=false, timer=null, guard=null;
// أكثر من تريلر (الرسمي أول): لو يوتيوب منع تضمين واحد أو فشل، يجرب اللي بعده
// «v:» قبل الكود = تيزر طولي (شورتس): يتعبى بالمكان بنسبة ٩:١٦، ويتخطى لو المكان عريض (ما يصير يتقص)
var ids='\(id)'.split(','), vert=ids.map(function(s){return s.indexOf('v:')===0;}), ix=0;
ids=ids.map(function(s){return s.indexOf('v:')===0?s.slice(2):s;});
function usable(i){ return !vert[i] || window.innerWidth/window.innerHeight<=0.9; }
function lay(){
  var w=window.innerWidth,h=window.innerHeight,p=document.getElementById('p');
  if(vert[ix]){var s=Math.max(w/9,h/16);p.style.width=(9*s)+'px';p.style.height=(16*s)+'px';}
  else{var cw=Math.max(h*2.134,w*1.2);p.style.width=cw+'px';p.style.height=(cw*0.5625)+'px';}
}
while(ix<ids.length-1&&!usable(ix))ix++;
lay();
function arm(){ if(guard)clearTimeout(guard); guard=setTimeout(function(){if(!started){if(next())return;post('failed');}},ix+1<ids.length?5000:12000); }
function next(){
  if(started||!player||!player.loadVideoById)return false;
  var j=ix+1; while(j<ids.length&&!usable(j))j++;
  if(j>=ids.length)return false;
  ix=j; ccPicked=false; ccGot=false; if(timer){clearInterval(timer);timer=null;} lay(); player.loadVideoById(ids[ix]); arm(); return true;
}
// (أزرار يوتيوب مخفية من داخل المشغل نفسه — playerCSS — فالبوستر يختفي أول ما يمشي الفيديو)
var HOLD=0.25, ccOn=false, ccPicked=false;
// الترجمة: عربي لو موجودة، وإلا إنجليزي
// الترجمة تنحمل دايم من البداية (cc_load_policy:1) — يوتيوب ما يحمّلها لو انطلبت بعد ما يبدأ الفيديو.
// التطبيق يعرض النص بس لما زر CC شغال (ترجمة يوتيوب نفسها مخفية بالصفحة)
function setCC(on){ ccOn=on; if(on){ try{player.loadModule('captions');}catch(e){} ccTry(0); } }
function ccTry(n){
  if(n>40)return;
  try{
    var l=player.getOption('captions','tracklist')||[];
    if(n%3===0)post('diag:cc try '+n+' tracks='+l.map(function(t){return t.languageCode}).join('/'));
    if(l.length){
      // عربي لو موجود، وإلا نترجمه عربي من يوتيوب، وإلا نشغل ترجمته الأصلية (إنجليزي أول، وإلا أول مسار)
      ccApply(ccPick(l));
      return;
    }
  }catch(e){}
  if(n===14)post('diag:cc no tracks');
  if(n===7||n===18||n===29){try{player.unloadModule('captions');player.loadModule('captions');}catch(e){}}
  // يوتيوب أحياناً ما يعرض قائمة المسارات للتوليد التلقائي: نفرض اللغة مباشرة (عربي ثم إنجليزي مترجم عربي)
  if(n===12||n===24||n===36){try{player.setOption('captions','track',n===12?{languageCode:'ar'}:{languageCode:'en',translationLanguage:{languageCode:'ar',languageName:'Arabic'}});}catch(e){}}
  setTimeout(function(){ccTry(n+1);},700);
}
function isAsr(t){return t.kind==='asr'||/auto|تلقائ/i.test((t.displayName||'')+' '+(t.name&&t.name.simpleText||''));}
// الأولوية: عربي ← إنجليزي ← أي ترجمة مكتوبة ← التوليد التلقائي من الكلام (asr). الترجمة اليدوية تتقدّم على التلقائية بنفس اللغة
function ccPick(l){
  function find(f){var a=null;for(var i=0;i<l.length;i++){if(!f(l[i]))continue;if(!isAsr(l[i]))return l[i];if(!a)a=l[i];}return a;}
  return find(function(t){return t.languageCode==='ar';})
      || find(function(t){return (t.languageCode||'').indexOf('en')===0;})
      || find(function(t){return !isAsr(t);})
      || find(function(){return true;})
      || l[0];
}
var ccGot=false;
function ccApply(base){ ccGot=true;
  try{player.setOption('captions','track',{languageCode:base.languageCode});}catch(e){}
  if(base.languageCode==='ar')return;
  var tries=[{languageCode:base.languageCode,translationLanguage:{languageCode:'ar',languageName:'Arabic'}},
             {languageCode:base.languageCode,translationLanguage:'ar'}], k=0;
  function isAr(){try{var t=player.getOption('captions','track')||{},tl=t.translationLanguage;return !!tl&&((tl.languageCode||tl)==='ar');}catch(e){return false;}}
  function step(){
    if(isAr()){post('diag:cc translated ar');return;}
    if(k>=tries.length){try{player.setOption('captions','track',{languageCode:base.languageCode});}catch(e){} post('diag:cc original '+base.languageCode);return;}
    try{player.setOption('captions','track',tries[k]);}catch(e){}
    k++; setTimeout(step,900);
  }
  step();
}
function post(s){window.webkit.messageHandlers.urrox.postMessage(s);}
function want(){
  if(timer)return;
  var t0=player.getCurrentTime();
  timer=setInterval(function(){
    if(player.getPlayerState()!==1){clearInterval(timer);timer=null;return;}
    if(player.getCurrentTime()>t0+HOLD){clearInterval(timer);timer=null;started=true;shown=true;post('playing');}
  },80);
}
var ew=null;
function endWatch(){
  if(ew)return;
  ew=setInterval(function(){
    try{var d=player.getDuration(),t=player.getCurrentTime();
      if(d>5&&d-t<0.6){clearInterval(ew);ew=null;try{player.pauseVideo();}catch(x){}post('ended');}
    }catch(x){}
  },150);
}
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:ids[ix],host:'https://www.youtube.com',
    playerVars:{autoplay:1,mute:1,controls:0,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,disablekb:1,cc_load_policy:1,cc_lang_pref:'ar',hl:'ar',origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.mute();setTimeout(function(){if(player.getPlayerState()!==1&&player.getPlayerState()!==3)player.playVideo();},600);},
            onStateChange:function(e){
              window.webkit.messageHandlers.urrox.postMessage('diag:state '+e.data+' t='+(player.getCurrentTime?player.getCurrentTime().toFixed(1):''));
              if(e.data===1){if(!ccPicked){ccPicked=true;ccTry(0);}want();endWatch();return;}
              if(timer){clearInterval(timer);timer=null;}
              if(e.data===0){post('ended');return;}
              if(shown&&(e.data===2||e.data===3||e.data===-1)){shown=false;post('hide');}
              if(e.data===2)setTimeout(function(){player.playVideo();},300);},
            onApiChange:function(){try{if(ccPicked&&!ccGot&&(player.getOption('captions','tracklist')||[]).length)ccTry(0);}catch(x){}},
            onError:function(e){window.webkit.messageHandlers.urrox.postMessage('diag:error '+e.data);if(next())return;post('failed');}}});
}
arm();
</script></body></html>
""" }
}
