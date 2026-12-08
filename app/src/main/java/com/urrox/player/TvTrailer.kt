package com.urrox.player

import android.annotation.SuppressLint
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.LinearLayout

/**
 * التلفزيون: إعلان الفيلم/المسلسل بالخلفية (نفس فكرة الآيفون والجوال).
 * توقف على بوستر ٢٫٥ ثانية = إعلانه (يوتيوب) يطلع بهدوء مكان الصورة الكبيرة، بدون صوت،
 * وكبسولة صغيرة «الإعلان · بدون صوت» فيها خط التقدم. أي ضغطة بالريموت = يختفي بهدوء ويوقف،
 * وبعدها يرجع يعد من جديد (لو بقيت على نفس العمل).
 * مشغل واحد بس بأي وقت (خفيف على الأجهزة الضعيفة)، ويطفى من الإعدادات («تريلر الإعلان»).
 * [slot] = طبقة فوق الصورة الكبيرة وتحت التظليل والصفحة. الترجمة فوق بالنص.
 */
class TvTrailer(private val a: MainActivity, private val slot: FrameLayout) {
    private var web: android.webkit.WebView? = null
    private var cueKey: String? = null          // الشاشة اللي طلبت الإعلان (home/movies/series)
    private var cueYt: String? = null           // كود يوتيوب للعمل المحدد الحين
    private val start = Runnable { begin() }

    /** الصوت: يبدأ بعد ٤ ثواني من وقوفك على العمل، يرتفع خلال ثانيتين لـ ٦٠٪، والإعلان بحد أقصى دقيقة */
    private var cuedAt = 0L
    private val SOUND_AFTER = 4000L
    private val chipIcon = a.icon(R.drawable.ic_mute, 0xFFFFFFFF.toInt(), 15)
    private val chipText = a.text("الإعلان · بدون صوت", 12.5f, 0xFFFFFFFF.toInt(), bold = true)
    private fun chipSound(on: Boolean) {
        chipIcon.setImageResource(if (on) R.drawable.ic_volume else R.drawable.ic_mute)
        chipText.text = if (on) "الإعلان" else "الإعلان · بدون صوت"
    }
    private val chipBar = View(a).apply { background = rounded(0xE6FFFFFF.toInt(), a.dpf(1f)) }
    private val chip = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        alpha = 0f
        background = rounded(0x40FFFFFF, a.dpf(17f), 0x29FFFFFF, a.dp(1))
        setPadding(a.dp(14), a.dp(7), a.dp(14), a.dp(7))
        addView(LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            addView(chipIcon, LinearLayout.LayoutParams(a.dp(15), a.dp(15)))
            addView(chipText, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = a.dp(7) })
        })
        addView(FrameLayout(a).apply {
            background = rounded(0x33FFFFFF, a.dpf(1f))
            addView(chipBar, FrameLayout.LayoutParams(0, MATCH, Gravity.START))
        }, LinearLayout.LayoutParams(MATCH, a.dp(2)).apply { topMargin = a.dp(5) })
    }

    /** ترجمة التيزر: نفس ترجمة الإعلان من يوتيوب (عربي، وإلا إنجليزي)، تطلع فوق بالنص بعيد عن العنوان والبوستر */
    private val sub = a.text("", 17f, 0xFFFFFFFF.toInt(), bold = true).apply {
        gravity = Gravity.CENTER
        alpha = 0f
        maxLines = 2
        background = rounded(0xA6000000.toInt(), a.dpf(6f))
        setPadding(a.dp(14), a.dp(6), a.dp(14), a.dp(6))
        setShadowLayer(4f, 0f, 1f, 0xCC000000.toInt())
    }
    private class Cue(val s: Double, val e: Double, val t: String)
    @Volatile private var cues: List<Cue> = emptyList()
    private var cuesFor: String? = null
    private var subShown: String? = null

    /** يجيب ملف ترجمة الإعلان من يوتيوب (json3) بخيط ثاني */
    private fun loadCues(id: String) {
        if (cuesFor == id) return
        cuesFor = id; cues = emptyList(); showSub(null)
        Thread {
            var got: List<Cue> = emptyList()
            for (lang in listOf("ar", "en")) {
                got = runCatching { fetchCues(id, lang) }.getOrDefault(emptyList())
                if (got.isNotEmpty()) break
            }
            slot.post { if (cuesFor == id) cues = got }
        }.start()
    }

    private fun fetchCues(id: String, lang: String): List<Cue> {
        val c = java.net.URL("https://www.youtube.com/api/timedtext?v=$id&lang=$lang&fmt=json3").openConnection() as java.net.HttpURLConnection
        c.connectTimeout = 5000; c.readTimeout = 5000
        c.setRequestProperty("User-Agent", "Mozilla/5.0")
        val body = try { c.inputStream.bufferedReader().readText() } finally { c.disconnect() }
        if (body.isBlank()) return emptyList()
        val ev = org.json.JSONObject(body).optJSONArray("events") ?: return emptyList()
        val out = ArrayList<Cue>()
        for (i in 0 until ev.length()) {
            val e = ev.optJSONObject(i) ?: continue
            val segs = e.optJSONArray("segs") ?: continue
            val sb = StringBuilder()
            for (j in 0 until segs.length()) sb.append(segs.optJSONObject(j)?.optString("utf8").orEmpty())
            val t = sb.toString().replace('\n', ' ').trim()
            if (t.isEmpty()) continue
            val st = e.optLong("tStartMs") / 1000.0
            out += Cue(st, st + e.optLong("dDurationMs", 2000) / 1000.0, t)
        }
        return out
    }

    private fun showSub(t: String?) {
        if (t == subShown) return
        subShown = t
        sub.animate().cancel()
        if (t == null) { sub.animate().alpha(0f).setDuration(150).start(); return }
        sub.text = t
        sub.animate().alpha(1f).setDuration(150).start()
    }

    init {
        slot.addView(sub, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = a.dp(40) })
        sub.maxWidth = (a.resources.displayMetrics.widthPixels * 0.6f).toInt()
        slot.addView(chip, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END).apply { topMargin = a.dp(54); marginEnd = a.dp(48) })
    }

    /** العمل المحدد تغير: [yt] = كود إعلانه (null/فاضي = ما له — تبقى الصورة). */
    fun cue(screenKey: String, yt: String?) {
        stop()
        cueKey = screenKey
        cueYt = yt?.takeIf { it.isNotBlank() }
        cuedAt = android.os.SystemClock.uptimeMillis()
        rearm()
    }

    /** يعيد العد (٢٫٥ ثانية) للعمل اللي واقف عليه. */
    fun rearm() {
        slot.removeCallbacks(start)
        if (cueYt == null || web != null || !Store.heroTrailer) return
        slot.postDelayed(start, 2500)
    }

    /** ضغطة بالريموت: الإعلان يختفي ويرجع يعد. */
    fun poke() { if (web != null) stop(); cuedAt = android.os.SystemClock.uptimeMillis(); rearm() }

    /** طلعت من الشاشة / فتحت صفحة: يوقف وما يرجع إلا مع تحديد جديد. */
    fun clear() { cueYt = null; cueKey = null; stop() }

    fun stop() {
        slot.removeCallbacks(start)
        val w = web ?: return
        web = null
        chip.animate().cancel(); chip.animate().alpha(0f).setDuration(200).start()
        cuesFor = null; cues = emptyList(); showSub(null)
        runCatching { w.evaluateJavascript("try{soundOut(250,false)}catch(e){}", null) }      // الصوت ينزل بسرعة قبل ما يختفي
        w.animate().cancel()
        w.animate().alpha(0f).setDuration(280).withEndAction {
            slot.removeView(w)
            runCatching { w.stopLoading(); w.loadUrl("about:blank"); w.destroy() }
        }.start()
    }

    private fun ok() = Store.heroTrailer && a.current == cueKey && a.hasWindowFocus() && !a.isFinishing

    @SuppressLint("SetJavaScriptEnabled")
    private fun begin() {
        val yt = cueYt ?: return
        if (!ok() || web != null) return
        val w = try { android.webkit.WebView(a) } catch (_: Throwable) { return }      // جهاز بدون متصفح: تبقى الصورة
        HeroTeaser.coverVideo(w)
        web = w
        w.isFocusable = false; w.isFocusableInTouchMode = false
        w.isVerticalScrollBarEnabled = false; w.isHorizontalScrollBarEnabled = false
        w.setBackgroundColor(0)
        w.settings.javaScriptEnabled = true
        w.settings.domStorageEnabled = true
        w.settings.mediaPlaybackRequiresUserGesture = false
        w.webChromeClient = android.webkit.WebChromeClient()
        w.webViewClient = android.webkit.WebViewClient()
        w.alpha = 0f
        chipBar.layoutParams = (chipBar.layoutParams as FrameLayout.LayoutParams).apply { width = 0 }
        chipSound(false)
        var done = false
        w.addJavascriptInterface(object {
            // بدأ يعرض فعلا: يطلع بهدوء فوق الصورة
            @android.webkit.JavascriptInterface fun playing() { w.post {
                if (web !== w) return@post
                w.animate().alpha(1f).setDuration(600).start()
                chip.animate().alpha(1f).setDuration(400).start()
                // الصوت: بعد ٤ ثواني من وقوفك على العمل (لو التيزر تأخر يطلع على طول)
                val wait = (SOUND_AFTER - (android.os.SystemClock.uptimeMillis() - cuedAt)).coerceAtLeast(0L)
                w.postDelayed({ if (web === w) { w.evaluateJavascript("try{soundIn()}catch(e){}", null); chipSound(true) } }, wait)
            } }
            // يحمّل/وقف: الصورة ترجع فوقه لين يرجع يعرض
            @android.webkit.JavascriptInterface fun hide() { w.post { if (web === w) w.animate().alpha(0f).setDuration(200).start() } }
            @android.webkit.JavascriptInterface fun prog(f: Float) { w.post {
                if (web !== w) return@post
                val pw = (chipBar.parent as? View)?.width ?: return@post
                chipBar.layoutParams = (chipBar.layoutParams as FrameLayout.LayoutParams).apply { width = (pw * f.coerceIn(0f, 1f)).toInt() }
            } }
            // الإعلان اللي اشتغل فعلا (لو الأول رُفض ياخذ اللي بعده) = نجيب ترجمته
            @android.webkit.JavascriptInterface fun vid(id: String) { w.post { if (web === w) loadCues(id) } }
            // الوقت الحالي: نعرض سطر الترجمة اللي يطابقه
            @android.webkit.JavascriptInterface fun t(sec: Double) { w.post {
                if (web !== w || w.alpha < 0.5f) { showSub(null); return@post }
                showSub(cues.lastOrNull { sec >= it.s && sec < it.e }?.t)
            } }
            // خلص (أو يوتيوب رفضه): ترجع الصورة
            @android.webkit.JavascriptInterface fun ended() { w.post { if (!done && web === w) { done = true; cueYt = null; stop() } } }
        }, "URROX")
        slot.addView(w, 0, FrameLayout.LayoutParams(MATCH, MATCH))
        w.loadDataWithBaseURL("https://urrox.app/", html(yt), "text/html", "utf-8", null)
        // يراقب: طلعت من الشاشة أو انفتحت صفحة فوقها = يوقف
        val watch = object : Runnable {
            override fun run() {
                if (web !== w) return
                if (!ok()) { stop(); return }
                w.postDelayed(this, 1000)
            }
        }
        w.postDelayed(watch, 1000)
    }

    /** يوتيوب بدون صوت ولا أزرار، الفيديو يتعبى الشاشة كلها (الحواف تنقص: علامات يوتيوب برا) */
    private fun html(id: String) = """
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
var player, started=false, shown=false, timer=null, pt=null, vt=null, cap=null;
function soundIn(){ if(!player||!player.unMute)return; clearInterval(vt); var v=0; player.setVolume(0); player.unMute();
  vt=setInterval(function(){ v+=5; try{player.setVolume(Math.min(v,60));}catch(e){} if(v>=60)clearInterval(vt); },165); }
function soundOut(ms,end){ clearInterval(vt); if(!player||!player.getVolume){ if(end)URROX.ended(); return; } var v=player.getVolume(), st=Math.max(1,v/(ms/50));
  vt=setInterval(function(){ v-=st; try{player.setVolume(Math.max(v,0));}catch(e){} if(v<=0){clearInterval(vt); try{player.mute();}catch(e){} if(end)URROX.ended();} },50); }
function want(){
  if(timer)return;
  var t0=player.getCurrentTime();
  timer=setInterval(function(){
    if(player.getPlayerState()!==1){clearInterval(timer);timer=null;return;}
    if(player.getCurrentTime()>t0+0.25){clearInterval(timer);timer=null;started=true;shown=true;URROX.vid(ids[ix]);URROX.playing();}
  },80);
}
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:ids[0],host:'https://www.youtube.com',
    playerVars:{autoplay:1,mute:1,controls:0,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,disablekb:1,cc_load_policy:0,origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.mute();setTimeout(function(){if(player.getPlayerState()!==1&&player.getPlayerState()!==3)player.playVideo();},600);
              pt=setInterval(function(){try{var d=player.getDuration();if(d>0)URROX.prog(player.getCurrentTime()/d);}catch(x){}},500);
              setInterval(function(){try{if(started)URROX.t(player.getCurrentTime());}catch(x){}},250);},
            onStateChange:function(e){
              if(e.data===1){want(); if(!cap)cap=setTimeout(function(){soundOut(1000,true);},60000); return;}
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

// build trigger 1796768866
