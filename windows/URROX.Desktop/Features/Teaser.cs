using System.Windows;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;
using Urrox.Services;

namespace Urrox.Features;

/// <summary>
/// Hero teaser: the official YouTube IFrame Player (via WebView2) — no stream extraction, provider controls/branding are
/// left as YouTube renders them. Only official LANDSCAPE teasers/trailers from TMDB are used (Tmdb.Trailers verifies the shape; Shorts, portrait and square videos never get here).
///
/// There is exactly ONE web view in the whole app: it moves between heroes, so two teasers can never play together.
/// WebView2CompositionControl draws into the WPF visual tree, so the hero's shading, title and buttons sit above it.
/// Never touches the IPTV server.
/// If WebView2 is unavailable or YouTube refuses the video, the hero keeps its artwork.
/// </summary>
public static class Teaser
{
    static WebView2CompositionControl web;
    static Task<bool> init;
    static Panel host;
    static string playingId;
    static List<string> queue = new();
    static Action onStarted, onEnded;
    public static bool Muted { get; private set; } = true;
    public static bool Playing { get; private set; }
    public static event Action MuteChanged;

    static readonly string Folder = Path.Combine(Store.Dir, "web");

    static Task<bool> Init() => init ??= InitCore();

    static async Task<bool> InitCore()
    {
        try
        {
            Directory.CreateDirectory(Folder);
            File.WriteAllText(Path.Combine(Folder, "teaser.html"), Html);
            var opts = new CoreWebView2EnvironmentOptions("--autoplay-policy=no-user-gesture-required");
            var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(Store.Dir, "webview"), opts);
            web = new WebView2CompositionControl { DefaultBackgroundColor = System.Drawing.Color.Transparent, IsHitTestVisible = false, Focusable = false };
            // the control must be in a visual tree to initialize
            var tmpHost = host;
            if (tmpHost == null) return false;
            tmpHost.Children.Add(web);
            await web.EnsureCoreWebView2Async(env);
            var c = web.CoreWebView2;
            c.Settings.AreDefaultContextMenusEnabled = false;
            c.Settings.AreDevToolsEnabled = false;
            c.Settings.IsStatusBarEnabled = false;
            c.Settings.IsZoomControlEnabled = false;
            c.Settings.AreBrowserAcceleratorKeysEnabled = false;
            c.SetVirtualHostNameToFolderMapping("urrox.app", Folder, CoreWebView2HostResourceAccessKind.Allow);
            c.WebMessageReceived += (_, e) =>
            {
                var m = e.TryGetWebMessageAsString();
                if (m == "playing") { if (!Playing) { Playing = true; onStarted?.Invoke(); } }
                else if (m == "ended") { Playing = false; onEnded?.Invoke(); }
                else if (m == "error") { Playing = false; Next(); }
            };
            c.NewWindowRequested += (_, e) => e.Handled = true;
            return true;
        }
        catch (Exception e)
        {
            Diag.Error("teaser", e);
            return false;
        }
    }

    /// <summary>Plays the first working id into <paramref name="into"/>. started: the video is really playing (fade it in).</summary>
    public static async void Play(Panel into, List<string> ids, Action started, Action ended)
    {
        Stop();
        if (ids == null || ids.Count == 0 || into == null) return;
        host = into;
        onStarted = started; onEnded = ended;
        queue = ids.ToList();
        if (!await Init() || web == null) return;
        if (host != into) return;      // another hero asked meanwhile
        Attach(into);
        Next();
    }

    static void Attach(Panel into)
    {
        if (web.Parent is Panel p && p != into) p.Children.Remove(web);
        if (web.Parent == null) into.Children.Insert(0, web);
        web.Visibility = Visibility.Visible;
    }

    static void Next()
    {
        if (web?.CoreWebView2 == null || queue.Count == 0) { Playing = false; onEnded?.Invoke(); return; }
        playingId = queue[0]; queue.RemoveAt(0);
        var lang = Loc.Arabic ? "ar" : "en";
        web.CoreWebView2.Navigate($"https://urrox.app/teaser.html?v={Uri.EscapeDataString(playingId)}&mute={(Muted ? 1 : 0)}&lang={lang}");
    }

    public static void Stop()
    {
        Playing = false;
        onStarted = null; onEnded = null;
        queue.Clear();
        if (web?.CoreWebView2 != null) { try { web.CoreWebView2.Navigate("about:blank"); } catch { } }
        if (web != null) web.Visibility = Visibility.Collapsed;
    }

    /// <summary>Stop only if this panel owns the teaser (a hero leaving the screen)</summary>
    public static void StopIfIn(Panel p) { if (host == p) Stop(); }

    public static void SetMuted(bool m)
    {
        Muted = m;
        try { _ = web?.CoreWebView2?.ExecuteScriptAsync($"setMuted({(m ? "true" : "false")})"); } catch { }
        MuteChanged?.Invoke();
    }

    const string Html = """
<!doctype html><html><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;height:100%;background:transparent;overflow:hidden}#p{position:absolute;left:0;top:0;border:0;width:100vw;height:56.25vw}</style>
</head><body><div id="p"></div>
<script>
var q=new URLSearchParams(location.search),player,started=false;
// Landscape only: the video spans the whole hero width at its own 16:9 shape (never stretched). If the hero is only slightly taller
// than 16:9 the picture is scaled up evenly (<=12%) to fill it; a taller hero shows the artwork above/below instead of cropping the video.
function fit(){var e=document.getElementById('p'),W=innerWidth,H=innerHeight,w=W,h=W*9/16;
  if(h<H&&H/h<=1.12){var k=H/h;w*=k;h*=k;}
  e.style.width=w+'px';e.style.height=h+'px';e.style.left=((W-w)/2)+'px';e.style.top=((H-h)/2)+'px';}
addEventListener('resize',fit);fit();
function post(m){try{chrome.webview.postMessage(m)}catch(e){}}
function setMuted(m){try{if(m)player.mute();else{player.unMute();player.setVolume(70);}}catch(e){}}
var tag=document.createElement('script');tag.src='https://www.youtube.com/iframe_api';document.head.appendChild(tag);
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{videoId:q.get('v'),host:'https://www.youtube.com',
    playerVars:{autoplay:1,mute:q.get('mute')==='1'?1:0,controls:0,rel:0,playsinline:1,iv_load_policy:3,disablekb:1,fs:0,
      cc_load_policy:1,cc_lang_pref:q.get('lang'),hl:q.get('lang'),origin:'https://urrox.app',enablejsapi:1},
    events:{
      onReady:function(e){e.target.playVideo();},
      onStateChange:function(e){if(e.data===1&&!started){started=true;post('playing');}if(e.data===0)post('ended');},
      onError:function(){post('error');}
    }});
}
setTimeout(function(){if(!started)post('error');},12000);
</script></body></html>
""";
}
