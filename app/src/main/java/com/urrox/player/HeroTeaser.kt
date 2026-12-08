package com.urrox.player

import android.content.Context
import android.view.View
import android.widget.FrameLayout

/**
 * التيزر/التريلر ورا البوستر الكبير (يوتيوب بدون صوت ولا أزرار): نفس اللي بالإعلان الكبير بالرئيسية —
 * أكواد مفصولة بفاصلة (الأول أول، والممنوع تضمينه يتخطاه للي بعده).
 */
object HeroTeaser {
    private const val DEAD = "dead"

    // ---------- الصوت: مكتوم من البداية، وزر 🔇/🔊 فوق يفتحه ويكتمه لكل التيزرات (لين يقفل التطبيق) ----------
    var muted = true
        private set
    private val webs = java.util.WeakHashMap<android.webkit.WebView, Boolean>()
    private val buttons = mutableListOf<java.lang.ref.WeakReference<android.widget.ImageView>>()
    fun track(w: android.webkit.WebView) { webs[w] = true }
    fun applyMute(w: android.webkit.WebView) {
        w.evaluateJavascript(if (muted) "try{player.mute()}catch(e){}" else "try{player.unMute();player.setVolume(100)}catch(e){}", null)
    }
    fun toggle() {
        muted = !muted
        webs.keys.toList().forEach { if (it.tag != DEAD) applyMute(it) }
        buttons.removeAll { it.get() == null }
        buttons.forEach { it.get()?.let { iv -> paint(iv) } }
    }
    private fun paint(iv: android.widget.ImageView) {
        iv.setImageResource(if (muted) R.drawable.ic_mute else R.drawable.ic_volume)
        (iv.parent as? View)?.contentDescription = if (muted) "تشغيل الصوت" else "كتم الصوت"
    }
    /** زر الصوت (دائرة زجاج غامقة زي Apple TV) — مخفي لين يشتغل التيزر */
    fun muteButton(ctx: Context): android.widget.FrameLayout = android.widget.FrameLayout(ctx).apply {
        val d = ctx.resources.displayMetrics.density
        background = android.graphics.drawable.GradientDrawable().apply {
            shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(0x8C1C1C1E.toInt()); setStroke((d).toInt(), 0x33FFFFFF)
        }
        isClickable = true; isFocusable = true; visibility = View.GONE; alpha = 0f
        val iv = android.widget.ImageView(ctx).apply { imageTintList = android.content.res.ColorStateList.valueOf(-0x1) }
        addView(iv, android.widget.FrameLayout.LayoutParams((20 * d).toInt(), (20 * d).toInt(), android.view.Gravity.CENTER))
        buttons += java.lang.ref.WeakReference(iv)
        paint(iv)
        setOnClickListener { toggle(); performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK) }
    }
    /** يطلع الزر بتلاشي لما يبدأ التيزر يعرض، ويختفي لما يوقف/يخلص */
    fun showButton(b: View?, on: Boolean) {
        b ?: return
        b.animate().cancel()
        if (on) { if (b.visibility != View.VISIBLE) { b.visibility = View.VISIBLE; b.alpha = 0f }; b.animate().alpha(1f).setDuration(250).start() }
        else if (b.visibility == View.VISIBLE) b.animate().alpha(0f).setDuration(200).withEndAction { b.visibility = View.GONE }.start()
    }
    /** يركّب التيزر داخل [slot] (بمقاس الصورة)؛ يطلع بتلاشي أول ما يبدأ يعرض. يرجع المشغل (عشان توقفه) */
    @android.annotation.SuppressLint("SetJavaScriptEnabled")
    fun start(ctx: Context, slot: FrameLayout, ids: String, onVisible: (Boolean) -> Unit = {}, onEnd: () -> Unit): android.webkit.WebView? {
        val w = try {
            object : android.webkit.WebView(ctx) {
                override fun dispatchTouchEvent(ev: android.view.MotionEvent) = false
                /** ضغطة وهمية داخل مشغل يوتيوب (تخفي زر الإيقاف اللي بالنص) — بعيد عن الزر نفسه */
                override fun performClick(): Boolean {
                    val x = width * 0.17f; val y = height * 0.5f; val t = android.os.SystemClock.uptimeMillis()
                    val d = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0)
                    val u = android.view.MotionEvent.obtain(t, t + 60, android.view.MotionEvent.ACTION_UP, x, y, 0)
                    super.dispatchTouchEvent(d); super.dispatchTouchEvent(u); d.recycle(); u.recycle()
                    return true
                }
            }
        } catch (_: Throwable) { return null }
        w.isFocusable = false; w.isVerticalScrollBarEnabled = false; w.isHorizontalScrollBarEnabled = false
        w.settings.javaScriptEnabled = true
        w.settings.domStorageEnabled = true
        w.settings.mediaPlaybackRequiresUserGesture = false
        w.webChromeClient = android.webkit.WebChromeClient()
        w.webViewClient = android.webkit.WebViewClient()
        w.alpha = 0f
        var done = false
        var tapped = false
        w.addJavascriptInterface(object {
            @android.webkit.JavascriptInterface fun playing() { w.post {
                if (w.tag == DEAD) return@post
                applyMute(w); onVisible(true)
                if (!tapped) { tapped = true; w.performClick(); w.postDelayed({ if (w.tag != DEAD) w.animate().alpha(1f).setDuration(900).start() }, 250) }
                else w.animate().alpha(1f).setDuration(900).start()
            } }
            @android.webkit.JavascriptInterface fun hide() { w.post { if (w.tag != DEAD) { w.animate().alpha(0f).setDuration(200).start(); onVisible(false) } } }
            @android.webkit.JavascriptInterface fun ended() { w.post { if (!done && w.tag != DEAD) { done = true; onVisible(false); onEnd() } } }
        }, "URROX")
        w.setBackgroundColor(0)
        coverVideo(w)
        slot.addView(w, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        track(w)
        w.loadDataWithBaseURL("https://urrox.app/", html(ids), "text/html", "utf-8", null)
        return w
    }

    /** داخل مشغل يوتيوب نفسه: الفيديو يعبّي المكان كامل دايم (التيزر الطولي/المربع كان يطلع بأشرطة سودا) — قبل التحميل */
    fun coverVideo(w: android.webkit.WebView) {
        runCatching {
            if (!androidx.webkit.WebViewFeature.isFeatureSupported(androidx.webkit.WebViewFeature.DOCUMENT_START_SCRIPT)) return
            androidx.webkit.WebViewCompat.addDocumentStartJavaScript(w,
                "(function(){var s=document.createElement('style');s.textContent='.html5-video-container,.html5-main-video,video{width:100%!important;height:100%!important;left:0!important;top:0!important;object-fit:cover!important}';(document.head||document.documentElement).appendChild(s);})();",
                setOf("https://www.youtube.com", "https://www.youtube-nocookie.com"))
        }
    }

    fun stop(w: android.webkit.WebView?) {
        w ?: return
        w.tag = DEAD
        w.animate().cancel()
        (w.parent as? android.view.ViewGroup)?.removeView(w)
        runCatching { w.stopLoading(); w.loadUrl("about:blank"); w.destroy() }
    }

    fun html(id: String) = """
<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;width:100%;height:100%;background:transparent;overflow:hidden}
#w{position:absolute;left:0;top:0;right:0;bottom:0;overflow:hidden;pointer-events:none}
#p{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);pointer-events:none}</style></head>
<body><div id="w"><div id="p"></div></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
var ids='$id'.split(','), ix=0, guard=null;
function next(){ if(started||!player||!player.loadVideoById||ix+1>=ids.length)return false; ix++; if(timer){clearInterval(timer);timer=null;} player.loadVideoById(ids[ix]); arm(); return true; }
(function(){var w=window.innerWidth,h=window.innerHeight,cw=Math.max(h*2.134,w*1.2),p=document.getElementById('p');p.style.width=cw+'px';p.style.height=(cw*0.5625)+'px';})();
var player, started=false, shown=false, timer=null;
function want(){
  if(timer)return;
  var t0=player.getCurrentTime();
  timer=setInterval(function(){
    if(player.getPlayerState()!==1){clearInterval(timer);timer=null;return;}
    if(player.getCurrentTime()>t0+0.25){clearInterval(timer);timer=null;started=true;shown=true;URROX.playing();}
  },80);
}
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:ids[0],host:'https://www.youtube.com',
    playerVars:{autoplay:1,mute:1,controls:0,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,disablekb:1,cc_load_policy:0,origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.mute();setTimeout(function(){if(player.getPlayerState()!==1&&player.getPlayerState()!==3)player.playVideo();},600);},
            onStateChange:function(e){
              if(e.data===1){want();return;}
              if(timer){clearInterval(timer);timer=null;}
              if(e.data===0){URROX.ended();return;}
              if(shown&&(e.data===2||e.data===3||e.data===-1)){shown=false;URROX.hide();}
              if(e.data===2)setTimeout(function(){player.playVideo();},300);},
            onError:function(e){if(next())return;URROX.ended();}}});
}
function arm(){ if(guard)clearTimeout(guard); guard=setTimeout(function(){if(!started){if(next())return;URROX.ended();}},ix+1<ids.length?5000:12000); }
arm();
</script></body></html>
"""
}
