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
    fun track(w: android.webkit.WebView) { webs[w] = true; bindCaptions(w) }
    fun applyMute(w: android.webkit.WebView) {
        w.evaluateJavascript(if (muted) "try{player.mute()}catch(e){}" else "try{player.unMute();player.setVolume(100)}catch(e){}", null)
    }
    /** الإعلان انغطى بالتمرير: يكتم هذا التيزر بس (بدون ما نغير اختيار المستخدم)، ويرجع صوته لما يظهر */
    fun cover(w: android.webkit.WebView?, covered: Boolean) {
        w ?: return
        if (w.tag == DEAD) return
        if (covered) w.evaluateJavascript("try{player.mute()}catch(e){}", null) else applyMute(w)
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
    /** يطلع الزر (وزر الترجمة اللي جنبه) بتلاشي لما يبدأ التيزر يعرض، ويختفي لما يوقف/يخلص */
    fun showButton(b: View?, on: Boolean) {
        if (!on) setCaption("")
        b ?: return
        val all = listOf(b) + ccButtons.mapNotNull { it.get() }.filter { it.parent != null && it.parent === b.parent }
        all.forEach { v ->
            v.animate().cancel()
            if (on) { if (v.visibility != View.VISIBLE) { v.visibility = View.VISIBLE; v.alpha = 0f }; v.animate().alpha(1f).setDuration(250).start() }
            else if (v.visibility == View.VISIBLE) v.animate().alpha(0f).setDuration(200).withEndAction { v.visibility = View.GONE }.start()
        }
    }

    // ---------- الترجمة (مثل Apple TV): من ترجمة يوتيوب نفسها (عربي، وإلا إنجليزي)، نص أبيض بالأعلى بدون صندوق ----------
    private val ccButtons = mutableListOf<java.lang.ref.WeakReference<android.widget.FrameLayout>>()
    private val ccViews = mutableListOf<java.lang.ref.WeakReference<android.widget.TextView>>()
    private var capText = ""
    fun setCaption(t: String) {
        capText = t
        val show = Store.heroCC && t.isNotEmpty()
        ccViews.removeAll { it.get() == null }
        ccViews.forEach { r -> r.get()?.let { tv -> if (show) { tv.text = t; tv.visibility = View.VISIBLE } else tv.visibility = View.GONE } }
    }
    /** علامة من داخل المشغل: الفيديو طولي وما قدرنا نعبّي به المكان — نتخطاه للي بعده (أو ننهي التيزر) */
    const val VMARK = "\u0001V"
    fun skipVertical(w: android.webkit.WebView) { w.evaluateJavascript("try{if(!next())URROX.ended();}catch(e){}", null) }
    fun applyCC(w: android.webkit.WebView) { w.evaluateJavascript("try{setCC(${Store.heroCC})}catch(e){}", null) }
    fun toggleCC() {
        Store.heroCC = !Store.heroCC
        if (!Store.heroCC) setCaption("") else setCaption(capText)
        webs.keys.toList().forEach { if (it.tag != DEAD) applyCC(it) }
        ccButtons.removeAll { it.get() == null }
        ccButtons.forEach { r -> r.get()?.let { paintCC(it) } }
    }
    private fun paintCC(b: android.widget.FrameLayout) {
        (b.getChildAt(0) as? android.widget.ImageView)?.setImageResource(if (Store.heroCC) R.drawable.ic_hero_cc_on else R.drawable.ic_hero_cc_off)
        b.contentDescription = if (Store.heroCC) "إيقاف الترجمة" else "تشغيل الترجمة"
    }
    /** زر الترجمة CC (دائرة زجاج غامقة جنب زر الصوت) — مخفي لين يشتغل التيزر */
    fun ccButton(ctx: Context): android.widget.FrameLayout = android.widget.FrameLayout(ctx).apply {
        val d = ctx.resources.displayMetrics.density
        background = android.graphics.drawable.GradientDrawable().apply {
            shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(0x8C1C1C1E.toInt()); setStroke((d).toInt(), 0x33FFFFFF)
        }
        isClickable = true; isFocusable = true; visibility = View.GONE; alpha = 0f
        // أبيض مثل أيقونة الصوت: شغالة = فقاعة ممتلئة، مطفية = فقاعة بخط مائل
        addView(android.widget.ImageView(ctx).apply { imageTintList = android.content.res.ColorStateList.valueOf(-0x1) },
            android.widget.FrameLayout.LayoutParams((20 * d).toInt(), (20 * d).toInt(), android.view.Gravity.CENTER))
        ccButtons += java.lang.ref.WeakReference(this)
        paintCC(this)
        setOnClickListener { toggleCC(); performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK) }
    }
    /** نص الترجمة: أبيض بظل خفيف بدون صندوق (يتحط بالأعلى تحت صف الأزرار) */
    fun captionView(ctx: Context): android.widget.TextView = android.widget.TextView(ctx).apply {
        val d = ctx.resources.displayMetrics.density
        setTextColor(-0x1); textSize = 15f; typeface = android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL)
        gravity = android.view.Gravity.CENTER; maxLines = 3
        setShadowLayer(4f * d, 0f, d, 0xE6000000.toInt())
        visibility = View.GONE; isClickable = false; isFocusable = false
        ccViews += java.lang.ref.WeakReference(this)
    }
    /** يستقبل نص الترجمة من داخل مشغل يوتيوب (إطار ثاني) بالطريقة الرسمية */
    private fun bindCaptions(w: android.webkit.WebView) {
        runCatching {
            if (!androidx.webkit.WebViewFeature.isFeatureSupported(androidx.webkit.WebViewFeature.WEB_MESSAGE_LISTENER)) return
            androidx.webkit.WebViewCompat.addWebMessageListener(w, "urroxcc",
                setOf("https://www.youtube.com", "https://www.youtube-nocookie.com")) { _, msg, _, _, _ ->
                if (w.tag != DEAD) { val d = msg.data ?: ""; if (d == VMARK) skipVertical(w) else setCaption(d) }
            }
        }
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
            @android.webkit.JavascriptInterface fun cc(t: String) { w.post { if (w.tag != DEAD) { if (t == VMARK) skipVertical(w) else setCaption(t) } } }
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
            androidx.webkit.WebViewCompat.addDocumentStartJavaScript(w, PLAYER_JS,
                setOf("https://www.youtube.com", "https://www.youtube-nocookie.com"))
        }
    }

    /** داخل صفحة مشغل يوتيوب: الفيديو يعبّي المكان، وترجمة يوتيوب نفسها تنخفي (نرسم نصها بأنفسنا) ونص الترجمة يوصل للتطبيق */
    private val PLAYER_JS = """
(function(){
  if (location.hostname.indexOf('youtube') < 0) return;
  var s = document.createElement('style');
  s.textContent = '.html5-video-container,.html5-main-video,video{width:100%!important;height:100%!important;left:0!important;top:0!important;object-fit:cover!important}.ytp-caption-window-container{opacity:0!important}';
  (document.head || document.documentElement).appendChild(s);
  var last = '', vbad = 0, vsent = false;
  function fit(){
    var v = document.querySelector('video'); if (!v) return;
    var c = document.querySelector('.html5-video-container');
    [v, c].forEach(function(e){ if (!e) return;
      e.style.setProperty('width','100%','important'); e.style.setProperty('height','100%','important');
      e.style.setProperty('left','0','important'); e.style.setProperty('top','0','important');
      if (e === v) e.style.setProperty('object-fit','cover','important'); });
    if (!vsent && v.videoWidth > 0 && v.videoHeight > v.videoWidth) {
      var r = v.getBoundingClientRect();
      // طولي ومع التعبئة لسا ما ملا العرض = نتخطاه
      if (r.width < window.innerWidth * 0.9) { if (++vbad >= 3) { vsent = true;
        try { if (window.urroxcc) window.urroxcc.postMessage('\u0001V'); else if (window.URROX && window.URROX.cc) window.URROX.cc('\u0001V'); } catch (e) {} } }
      else vbad = 0;
    }
  }
  setInterval(fit, 400);
  setInterval(function(){
    var segs = document.querySelectorAll('.ytp-caption-segment'), t = '';
    for (var i = 0; i < segs.length; i++) t += (t ? ' ' : '') + segs[i].textContent;
    t = t.replace(/\s+/g, ' ').trim();
    if (t.length < 140 && /الإعدادات|settings|Einstellungen|configuración|paramètres/i.test(t)) t = t.replace(/^.*?(الإعدادات|settings|Einstellungen|configuración|paramètres)/i, '').trim();
    if (t === last) return;
    last = t;
    try { if (window.urroxcc) window.urroxcc.postMessage(t); else if (window.URROX && window.URROX.cc) window.URROX.cc(t); } catch (e) {}
  }, 250);
})();
"""

    fun stop(w: android.webkit.WebView?) {
        w ?: return
        w.tag = DEAD
        w.animate().cancel()
        runCatching { w.evaluateJavascript("try{player.stopVideo()}catch(e){}", null) }     // يفك الفيديو والنت فورا
        (w.parent as? android.view.ViewGroup)?.removeView(w)
        runCatching { w.onPause(); w.stopLoading(); w.loadUrl("about:blank"); w.destroy() }
        webs.remove(w)
    }

    /** المشغل انفتح: أي تيزر باقي (بأي صفحة) يتقفل فورا عشان الفلم ياخذ النت وفك الفيديو كامل */
    fun killAll() { webs.keys.toList().forEach { if (it.tag != DEAD) stop(it) } }

    fun html(id: String) = """
<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>html,body{margin:0;width:100%;height:100%;background:transparent;overflow:hidden}
#w{position:absolute;left:0;top:0;right:0;bottom:0;overflow:hidden;pointer-events:none}
#p{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);pointer-events:none}</style></head>
<body><div id="w"><div id="p"></div></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
var ids='$id'.split(','), vert=ids.map(function(s){return s.indexOf('v:')===0;}), ix=0, guard=null;
// «v:» قبل الكود = تيزر طولي (شورتس): يتعبى بالمكان بنسبة ٩:١٦، ويتخطى لو المكان عريض (ما يصير يتقص)
ids=ids.map(function(s){return s.indexOf('v:')===0?s.slice(2):s;});
function usable(i){ return !vert[i] || window.innerWidth/window.innerHeight<=0.9; }
function lay(){
  var w=window.innerWidth,h=window.innerHeight,p=document.getElementById('p');
  if(vert[ix]){var s=Math.max(w/9,h/16);p.style.width=(9*s)+'px';p.style.height=(16*s)+'px';}
  else{var cw=Math.max(h*2.134,w*1.2);p.style.width=cw+'px';p.style.height=(cw*0.5625)+'px';}
}
while(ix<ids.length-1&&!usable(ix))ix++;
lay();
function next(){
  if(started||!player||!player.loadVideoById)return false;
  var j=ix+1; while(j<ids.length&&!usable(j))j++;
  if(j>=ids.length)return false;
  ix=j; ccPicked=false; ccGot=false; if(timer){clearInterval(timer);timer=null;} lay(); player.loadVideoById(ids[ix]); arm(); return true;
}
var player, started=false, shown=false, timer=null, ccPicked=false;
// الترجمة: تنحمل دايم من بداية الفيديو (يوتيوب ما يحمّلها لو انطلبت بعد ما يبدأ). عربي لو موجود، وإلا إنجليزي، وإلا أول مسار
function setCC(on){ if(on){ try{player.loadModule('captions');}catch(e){} ccTry(0); } }
function ccTry(n){
  if(n>40)return;
  try{
    var l=player.getOption('captions','tracklist')||[];
    if(l.length){
      // عربي لو موجود، وإلا نترجمه عربي من يوتيوب، وإلا نشغل ترجمته الأصلية (إنجليزي أول، وإلا أول مسار)
      ccApply(ccPick(l));
      return;
    }
  }catch(e){}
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
    if(isAr())return;
    if(k>=tries.length){try{player.setOption('captions','track',{languageCode:base.languageCode});}catch(e){}return;}
    try{player.setOption('captions','track',tries[k]);}catch(e){}
    k++; setTimeout(step,900);
  }
  step();
}
function want(){
  if(timer)return;
  var t0=player.getCurrentTime();
  timer=setInterval(function(){
    if(player.getPlayerState()!==1){clearInterval(timer);timer=null;return;}
    if(player.getCurrentTime()>t0+0.25){clearInterval(timer);timer=null;started=true;shown=true;URROX.playing();}
  },80);
}
var ew=null;
// قبل ما يوصل آخر التريلر بنص ثانية: نوقف ونرجع البوستر على طول (ما نترك يوتيوب يعرض شاشة النهاية والفيديوهات المقترحة)
function endWatch(){
  if(ew)return;
  ew=setInterval(function(){
    try{
      var d=player.getDuration(),t=player.getCurrentTime();
      if(d>5&&d-t<0.6){clearInterval(ew);ew=null;try{player.pauseVideo();}catch(x){}URROX.ended();}
    }catch(x){}
  },150);
}
function onYouTubeIframeAPIReady(){
  player=new YT.Player('p',{width:'100%',height:'100%',videoId:ids[ix],host:'https://www.youtube.com',
    playerVars:{autoplay:1,mute:1,controls:0,playsinline:1,rel:0,modestbranding:1,fs:0,iv_load_policy:3,disablekb:1,cc_load_policy:1,cc_lang_pref:'ar',hl:'ar',origin:'https://urrox.app'},
    events:{onReady:function(e){e.target.mute();setTimeout(function(){if(player.getPlayerState()!==1&&player.getPlayerState()!==3)player.playVideo();},600);},
            onStateChange:function(e){
              if(e.data===1){if(!ccPicked){ccPicked=true;ccTry(0);}want();endWatch();return;}
              if(timer){clearInterval(timer);timer=null;}
              if(e.data===0){URROX.ended();return;}
              if(shown&&(e.data===2||e.data===3||e.data===-1)){shown=false;URROX.hide();}
              if(e.data===2)setTimeout(function(){player.playVideo();},300);},
            onApiChange:function(){try{if(ccPicked&&!ccGot&&(player.getOption('captions','tracklist')||[]).length)ccTry(0);}catch(x){}},
            onError:function(e){if(next())return;URROX.ended();}}});
}
function arm(){ if(guard)clearTimeout(guard); guard=setTimeout(function(){if(!started){if(next())return;URROX.ended();}},ix+1<ids.length?5000:12000); }
arm();
</script></body></html>
"""
}
