package com.urrox.player

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout

/**
 * التريلر داخل التطبيق (يوتيوب مضمّن بملء الشاشة) بدل ما يطلع لتطبيق يوتيوب.
 * الريموت: OK/تشغيل = إيقاف/تشغيل، يمين/يسار = ±10 ثواني، رجوع = إغلاق.
 * لو يوتيوب رفض التضمين (أو الجهاز ما فيه WebView) نرجع للطريقة القديمة (تطبيق يوتيوب/المتصفح).
 */
class TrailerActivity : Activity() {

    companion object {
        private const val EXTRA_ID = "vid"

        /** يستخرج رقم فيديو يوتيوب من الرابط أو الرقم نفسه. */
        fun videoId(t: String): String? =
            Regex("(?:v=|youtu\\.be/|embed/|shorts/)([A-Za-z0-9_-]{6,})").find(t)?.groupValues?.get(1)
                ?: t.trim().takeIf { it.isNotEmpty() && !it.contains('/') && !it.contains(' ') }

        fun open(ctx: Context, trailer: String) {
            val id = videoId(trailer)
            if (id == null) { external(ctx, trailer); return }
            ctx.startActivity(Intent(ctx, TrailerActivity::class.java).putExtra(EXTRA_ID, id))
        }

        /** الطريقة القديمة: تطبيق يوتيوب، ولو ما فيه = المتصفح. */
        fun external(ctx: Context, trailer: String) {
            val id = videoId(trailer)
            val tries = listOfNotNull(id?.let { "vnd.youtube:$it" },
                id?.let { "https://www.youtube.com/watch?v=$it" } ?: trailer.takeIf { it.startsWith("http") })
            for (u in tries) {
                try { ctx.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(u))); return } catch (_: Exception) {}
            }
            android.widget.Toast.makeText(ctx, "ما قدرت أفتح التريلر", android.widget.Toast.LENGTH_SHORT).show()
        }
    }

    private var web: WebView? = null
    private var vid = ""
    private var fellBack = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        vid = intent.getStringExtra(EXTRA_ID) ?: run { finish(); return }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
            or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION)
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val w = try { WebView(this) } catch (_: Throwable) { null }      // بعض الأجهزة ما فيها WebView
        if (w == null) { fallback(); return }
        web = w
        w.setBackgroundColor(Color.BLACK)
        w.settings.javaScriptEnabled = true
        w.settings.domStorageEnabled = true
        w.settings.mediaPlaybackRequiresUserGesture = false          // يشتغل على طول
        w.webChromeClient = WebChromeClient()
        w.webViewClient = WebViewClient()
        w.addJavascriptInterface(Bridge(), "URROX")
        w.isFocusable = true
        root.addView(w, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        setContentView(root)
        // أصل ثابت (يوتيوب يرفض التضمين بدون مصدر معروف)
        w.loadDataWithBaseURL("https://urrox.app/", html(vid), "text/html", "utf-8", null)
        w.requestFocus()
    }

    private fun html(id: String) = """
<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}#p{position:absolute;inset:0;width:100%;height:100%}</style></head>
<body><div id="p"></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
var player;
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:'$id',host:'https://www.youtube.com',
    playerVars:{autoplay:1,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.playVideo();},
            onStateChange:function(e){if(e.data===0)URROX.ended();},
            onError:function(e){URROX.failed(e.data);}}});
}
function toggle(){if(!player)return;if(player.getPlayerState()===1)player.pauseVideo();else player.playVideo();}
function seek(s){if(!player)return;player.seekTo(Math.max(0,player.getCurrentTime()+s),true);}
setTimeout(function(){if(!player||!player.getPlayerState)URROX.failed(-1);},15000);
</script></body></html>
""".trimIndent()

    private inner class Bridge {
        @JavascriptInterface fun ended() { runOnUiThread { finish() } }
        @JavascriptInterface fun failed(code: Int) { runOnUiThread { fallback() } }
    }

    /** يوتيوب رفض التضمين: نفتحه بالطريقة القديمة ونقفل هذي الشاشة. */
    private fun fallback() {
        if (fellBack || isFinishing) return
        fellBack = true
        external(this, vid)
        finish()
    }

    private fun js(s: String) { web?.evaluateJavascript(s, null) }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_SPACE -> { js("toggle()"); return true }
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { js("seek(10)"); return true }
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_MEDIA_REWIND -> { js("seek(-10)"); return true }
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN -> return true
        }
        if (event.keyCode in listOf(KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_LEFT,
                KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onPause() { super.onPause(); js("if(player&&player.pauseVideo)player.pauseVideo()") }

    override fun onDestroy() {
        web?.let { (it.parent as? FrameLayout)?.removeView(it); it.destroy() }
        web = null
        super.onDestroy()
    }
}
