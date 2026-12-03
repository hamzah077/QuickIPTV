package com.urrox.player

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Drawable
import android.view.View
import android.view.ViewGroup
import java.lang.ref.WeakReference

/**
 * ثيم «ليكود جلاس» (التلفزيون): زجاج شفاف فوق صورة العمل.
 *
 * عشان ما يثقّل أجهزة التلفزيون: الضبابية تنحسب مرة وحدة لكل صورة خلفية (نسخة صغيرة 96×54 ممَوّهة)،
 * وكل لوح زجاج يرسم بس الجزء اللي وراه منها + لون أبيض شفاف + حافة لامعة. بدون صورة = زجاج شفاف عادي.
 */
/** ثيم النوافذ المنبثقة: ليكود جلاس = لوحة زجاج كثيف، وإلا نوافذ أندرويد الغامقة. */
val dialogTheme: Int get() = if (Glass.on) R.style.GlassDialog else android.R.style.Theme_Material_Dialog_Alert

object Glass {
    /**
     * شفافية الزجاج (مثل سلايدر iOS 27): 0 واضح جداً · 1 افتراضي · 2 ملوّن (أوضح للقراءة).
     */
    val level get() = 1          // شفافية وحدة للتطبيق كله (الإعداد انشال)
    /** الزجاج الموحّد: نفس اللون والتثليج لكل لوح (القائمة، الصفحات، اللوحات، الفقاعات) */
    const val TINT = 0x14FFFFFF
    const val FROST = 0x4014161C          // نفس إضاءة الخلفية (3) — القائمة واللوحات تتوحد معها
    internal fun scaled(tint: Int): Int {
        val a = (tint ushr 24) * when (level) { 0 -> 0.55f; 2 -> 1.9f; else -> 1.25f }
        return (a.toInt().coerceIn(0, 255) shl 24) or (tint and 0xFFFFFF)
    }

    /** الجهاز تلفزيون (يتحدد مع فتح كل صفحة): الثيم للتلفزيون بس. */
    var tv = false
    val on get() = tv && Store.tvTheme == "glass"

    /** الصورة الممَوّهة الحالية (بحجم الشاشة كلها). */
    var blurred: Bitmap? = null
        private set
    /** يتنادى لما تتغير الصورة الممَوّهة (الخلفية الممَوّهة بـ MainActivity). */
    var onBlurred: ((Bitmap?) -> Unit)? = null
    private val hosts = ArrayList<WeakReference<View>>()

    fun register(v: View) { hosts.removeAll { it.get() == null || it.get() === v }; hosts.add(WeakReference(v)) }

    /** صورة خلفية جديدة: نصغّرها ونمَوّهها مرة وحدة، وكل ألواح الزجاج تعيد رسمها. */
    fun setBackdrop(d: Drawable?) {
        blurred = d?.let { runCatching { blur(it).also { b -> if (android.os.Build.VERSION.SDK_INT < 31) boxBlur(b, 2) } }.getOrNull() }
        onBlurred?.invoke(blurred)
        hosts.removeAll { it.get() == null }
        hosts.forEach { it.get()?.invalidate() }
    }

    private fun blur(d: Drawable): Bitmap {
        // أندرويد 12+ يكفيه نسخة صغيرة (الصورة نفسها ممَوّهة بالنظام) — الأقدم: أكبر شوي + تغبيش = نفس النعومة
        val old31 = android.os.Build.VERSION.SDK_INT < 31
        val w = if (old31) 192 else 96; val h = if (old31) 108 else 54
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        if (d is android.graphics.drawable.LayerDrawable) {
            // الخلفية الملوّنة (مقاساتها بحجم الشاشة): نرسمها بحجم الشاشة ونصغّرها
            val dm = android.content.res.Resources.getSystem().displayMetrics
            val old = Rect(d.bounds)
            c.save(); c.scale(w / dm.widthPixels.toFloat(), h / dm.heightPixels.toFloat())
            d.setBounds(0, 0, dm.widthPixels, dm.heightPixels); d.draw(c); c.restore()
            d.bounds = old
            return b
        }
        // centerCrop مثل ImageView
        val iw = d.intrinsicWidth.takeIf { it > 0 } ?: w; val ih = d.intrinsicHeight.takeIf { it > 0 } ?: h
        val s = maxOf(w / iw.toFloat(), h / ih.toFloat())
        val dw = (iw * s).toInt(); val dh = (ih * s).toInt()
        val old = d.bounds.let { Rect(it) }
        d.setBounds((w - dw) / 2, (h - dh) / 2, (w - dw) / 2 + dw, (h - dh) / 2 + dh)
        d.draw(c)
        d.bounds = old
        val px = IntArray(w * h)
        b.getPixels(px, 0, w, 0, 0, w, h)
        repeat(5) { boxBlur(px, w, h, 4) }       // (iOS 27) يموّه اللي ورا أكثر = الكلام فوق الزجاج أوضح
        b.setPixels(px, 0, w, 0, 0, w, h)
        return b
    }

    /** تمويه صندوقي أفقي ثم رأسي (3 مرات ≈ غاوسي). */
    private fun boxBlur(px: IntArray, w: Int, h: Int, r: Int) {
        val tmp = IntArray(px.size)
        fun pass(src: IntArray, dst: IntArray, len: Int, lines: Int, idx: (Int, Int) -> Int) {
            for (l in 0 until lines) {
                var ra = 0; var rr = 0; var rg = 0; var rb = 0
                for (i in -r..r) { val p = src[idx(l, i.coerceIn(0, len - 1))]; ra += p ushr 24; rr += p shr 16 and 255; rg += p shr 8 and 255; rb += p and 255 }
                val n = 2 * r + 1
                for (i in 0 until len) {
                    dst[idx(l, i)] = (ra / n shl 24) or (rr / n shl 16) or (rg / n shl 8) or (rb / n)
                    val a = src[idx(l, (i - r).coerceIn(0, len - 1))]; val z = src[idx(l, (i + r + 1).coerceIn(0, len - 1))]
                    ra += (z ushr 24) - (a ushr 24); rr += (z shr 16 and 255) - (a shr 16 and 255)
                    rg += (z shr 8 and 255) - (a shr 8 and 255); rb += (z and 255) - (a and 255)
                }
            }
        }
        pass(px, tmp, w, h) { l, i -> l * w + i }
        pass(tmp, px, h, w) { l, i -> i * w + l }
    }

    /**
     * لوح زجاج: [radiusPx] الزوايا، [tint] لون أبيض شفاف فوق الضبابية، [dark] = زجاج داكن (فوق الفيديو).
     */
    class Pane(private val host: View, private val radiusPx: Float, private val tint: Int = 0x2EFFFFFF, private val dark: Boolean = false,
               private val backdrop: Boolean = true,
               /** طبقة «مثلّجة» تحت اللون (0 = بدون): تغطي اللي ورا اللوح (مثل القائمة الجانبية) */
               private val frost: Int = 0) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val r = RectF(); private val src = Rect(); private val dst = RectF()
        private val path = Path()
        private val loc = IntArray(2)
        init { register(host) }

        override fun draw(c: Canvas) {
            val b = bounds
            r.set(b.left.toFloat(), b.top.toFloat(), b.right.toFloat(), b.bottom.toFloat())
            path.reset(); path.addRoundRect(r, radiusPx, radiusPx, Path.Direction.CW)
            val bmp = blurred
            if (bmp != null && !dark && backdrop) {
                host.getLocationOnScreen(loc)
                val dm = host.resources.displayMetrics
                val sx = bmp.width / dm.widthPixels.toFloat(); val sy = bmp.height / dm.heightPixels.toFloat()
                src.set(((loc[0] + b.left) * sx).toInt(), ((loc[1] + b.top) * sy).toInt(),
                    ((loc[0] + b.right) * sx).toInt().coerceAtLeast(1), ((loc[1] + b.bottom) * sy).toInt().coerceAtLeast(1))
                dst.set(r)
                c.save(); c.clipPath(path)
                paint.alpha = 140; c.drawBitmap(bmp, src, dst, paint)          // شفاف: اللي ورا اللوح يبان من خلاله
                c.restore()
            }
            paint.shader = null
            if (!dark) { paint.color = FROST; c.drawPath(path, paint) }          // نفس التثليج لكل الألواح
            paint.color = if (dark) 0x8C0E1016.toInt() else TINT
            c.drawPath(path, paint)
            if (dark) { paint.color = 0x14FFFFFF; c.drawPath(path, paint) }
            sheen(c, path, r, stroke, paint, radiusPx, host.resources.displayMetrics.density, dark)
        }

        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(cf: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }

    /**
     * طبقات «الزجاج السائل» فوق اللون: لمعة فوق (ضوء ينعكس)، ظل خفيف تحت (عمق)، وحافة لامعة عريضة
     * أقوى فوق-يمين وتخف بالنص — هذا اللي يخلي الزجاج يبان زجاج مو مستطيل رمادي.
     */
    internal fun sheen(c: Canvas, path: Path, r: RectF, stroke: Paint, paint: Paint, radiusPx: Float, density: Float, dark: Boolean) {
        c.save(); c.clipPath(path)
        paint.shader = LinearGradient(0f, r.top, 0f, r.top + r.height() * 0.5f,
            intArrayOf(if (dark) 0x1FFFFFFF else 0x47FFFFFF, 0x00FFFFFF), null, Shader.TileMode.CLAMP)
        c.drawRect(r, paint)
        paint.shader = LinearGradient(0f, r.bottom - r.height() * 0.35f, 0f, r.bottom,
            intArrayOf(0x00000000, if (dark) 0x33000000 else 0x24000000), null, Shader.TileMode.CLAMP)
        c.drawRect(r, paint)
        paint.shader = null
        c.restore()
        // (iOS 27) حافة خارجية غامقة تفصل الزجاج عن اللي وراه…
        stroke.shader = null
        stroke.strokeWidth = density * 1f
        stroke.color = if (dark) 0x80000000.toInt() else 0x66000000
        val ro = RectF(r); ro.inset(stroke.strokeWidth / 2, stroke.strokeWidth / 2)
        c.drawRoundRect(ro, radiusPx, radiusPx, stroke)
        // …وجوّاها لمعة (specular) أقوى: بيضاء ساطعة فوق-يمين وتخف بالنص (tvOS: مو خط شعري)
        stroke.strokeWidth = density * 2f
        stroke.shader = LinearGradient(r.right, r.top, r.left, r.bottom,
            intArrayOf(0xFFFFFFFF.toInt(), 0x33FFFFFF, 0xA6FFFFFF.toInt()), floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP)
        val inset = density * 1f + stroke.strokeWidth / 2
        val rr = RectF(r); rr.inset(inset, inset)
        c.drawRoundRect(rr, maxOf(0f, radiusPx - density), maxOf(0f, radiusPx - density), stroke)
    }

    /** لوح/صف زجاج بدون ما يحتاج صورة وراه (للأزرار والصفوف): لون + لمعة + ظل + حافة لامعة. */
    class Sheet(private val radiusPx: Float, private val tint: Int, private val density: Float) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val r = RectF(); private val path = Path()
        override fun draw(c: Canvas) {
            val b = bounds
            r.set(b.left.toFloat(), b.top.toFloat(), b.right.toFloat(), b.bottom.toFloat())
            path.reset(); path.addRoundRect(r, radiusPx, radiusPx, Path.Direction.CW)
            paint.shader = null
            paint.color = FROST; c.drawPath(path, paint)
            paint.color = TINT; c.drawPath(path, paint)
            sheen(c, path, r, stroke, paint, radiusPx, density, false)
        }
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(cf: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
        override fun getOutline(outline: android.graphics.Outline) { outline.setRoundRect(bounds, radiusPx); outline.alpha = 0f }
    }

    /**
     * خلفية الصفحات اللي ما فيها صورة (الإعدادات، المباشر، البحث…): ألوان ناعمة غامقة —
     * الزجاج يحتاج شي ملوّن وراه عشان يبان زجاج.
     */
    fun ambient(): Drawable {
        fun blob(color: Int, cx: Float, cy: Float, radius: Float) = android.graphics.drawable.GradientDrawable().apply {
            gradientType = android.graphics.drawable.GradientDrawable.RADIAL_GRADIENT
            colors = intArrayOf(color, color and 0x00FFFFFF)
            setGradientCenter(cx, cy); gradientRadius = radius
        }
        val dm = android.content.res.Resources.getSystem().displayMetrics
        val big = maxOf(dm.widthPixels, dm.heightPixels).toFloat()
        return android.graphics.drawable.LayerDrawable(arrayOf(
            android.graphics.drawable.ColorDrawable(0xFF0B0D14.toInt()),
            blob(0x8C3A4FD8.toInt(), 0.22f, 0.25f, big * 0.55f),
            blob(0x738A3FD1.toInt(), 0.82f, 0.72f, big * 0.5f),
            blob(0x591FA39A, 0.62f, 0.12f, big * 0.38f),
            blob(0x4DD96A3F, 0.12f, 0.88f, big * 0.4f),
        ))
    }

    /**
     * نافذة منبثقة (مو AlertDialog — هذيك بلرها من الثيم): كل اللي وراها يتموّه (أندرويد 12+).
     * نستدعيها قبل show().
     */
    fun blurDialog(d: android.app.Dialog, radiusDp: Float = 22f) {
        if (!on) return
        if (android.os.Build.VERSION.SDK_INT < 31) { snapshotBehind(d); return }
        val w = d.window ?: return
        w.addFlags(android.view.WindowManager.LayoutParams.FLAG_BLUR_BEHIND)
        w.attributes = w.attributes.also { it.blurBehindRadius = (radiusDp * w.context.resources.displayMetrics.density).toInt() }
    }

    /** زر زجاج: عادي = زجاج، محدد = أبيض (كبسولة). */
    fun button(host: View, radiusPx: Float, backdrop: Boolean = true): Drawable = markDroplet(android.graphics.drawable.StateListDrawable().apply {
        setEnterFadeDuration(120); setExitFadeDuration(120)
        val dn = host.resources.displayMetrics.density
        addState(intArrayOf(android.R.attr.state_pressed), pressedLens(radiusPx))     // ضغطة OK: العدسة تغمق لحظة (إحساس الضغط)
        addState(intArrayOf(android.R.attr.state_focused), Droplet(radiusPx, dn))     // المحدد = قطرة الزجاج نفسها
        // العادي: نفس زجاج كل أزرار البرنامج (موحّد — كانت بعضها لوح بخلفية ممَوّهة وبعضها رمادي مسطّح)
        addState(intArrayOf(), Sheet(radiusPx, TINT, dn))
    })

    /** خلفيات أزرار الزجاج (فيها قطرة التحديد): نعرف منها الزر عشان حركة التمطّط. */
    private val dropletBgs: MutableSet<Drawable> = java.util.Collections.newSetFromMap(java.util.WeakHashMap())
    fun <T : Drawable> markDroplet(d: T): T { dropletBgs.add(d); return d }

    /** العدسة وقت الضغط: أغمق شوي. */
    fun pressedLens(radiusPx: Float): Drawable = rounded(PRESSED, radiusPx)

    /**
     * تحديد البطاقات (بوستر/متابعة) بليكود جلاس: بدون خلفية رمادية خلف البطاقة —
     * الصورة نفسها تاخذ حافة زجاج بيضاء وتوهّج ناعم، والبطاقة تكبر وتطلع فوق جيرانها، والاسم يبقى أبيض.
     */
    fun focusCard(root: View, box: android.widget.FrameLayout, radiusPx: Float, scale: Float = 1.06f, onFocus: ((View, Boolean) -> Unit)? = null) {
        root.background = null
        root.setTag(R.id.own_focus_anim, true)
        root.setTag(R.id.poster_box, box); root.setTag(R.id.poster_radius, radiusPx)     // فقاعة الزجاج: الصورة بس فوق الزجاج
        // الإطار ينحط مباشرة مع التحديد (قبل: كان مربوط بحالة ما توصل للصورة = ما يطلع أبداً)
        root.setOnFocusChangeListener { v, has ->
            v.raiseOnFocus(has)                       // فوق اللي جنبه (بدون ظل/توهّج)
            ((v as? ViewGroup)?.let { g -> (0 until g.childCount).map { g.getChildAt(it) }.firstOrNull { it is android.widget.TextView } } as? android.widget.TextView)
                ?.let { tv -> if (tv.typeface != Fonts.bold || tv.getTag(R.id.keep_clip) == true) { tv.setTag(R.id.keep_clip, true); tv.typeface = if (has) Fonts.bold else Fonts.regular } }      // الاسم عريض وهو محدد
            v.animate().scaleX(if (has) scale else 1f).scaleY(if (has) scale else 1f).setDuration(140).start()
            onFocus?.invoke(v, has)
        }
    }

    /** المحدد: «عدسة زجاج» مضيئة — أبيض ونصّها الفوق أفتح، بحافة بيضاء. */
    fun lens(radiusPx: Float): Drawable = rounded(FOCUS, radiusPx)      // (مثل القائمة الجانبية: أبيض شفاف خفيف والكتابة تبقى بيضاء)

    /** ألوان تحديد ليكود جلاس — نفس القائمة الجانبية بكل الثيم. */
    const val FOCUS = 0x47FFFFFF
    const val PRESSED = 0x2EFFFFFF
    const val CURRENT = 0x4D5A5A64

    /**
     * قطرة الزجاج المنزلقة (مثل iOS 27): كل طرف له نابض — الطرف اللي باتجاه الحركة يسبق والخلفي يلحق،
     * فتتمطّط باتجاه حركتها وتنضغط من الجنبين، وتتجمّع على الهدف بارتداد. تلحق الهدف لو انتقل (تمرير).
     */
    /** قطرة زجاج ثابتة (للأزرار المحددة): نفس شكل القطرة المنزلقة */
    class Droplet(val radiusPx: Float, private val density: Float) : Drawable() {
        /** فقاعة منزلقة (FocusDroplet) ماسكة هالزر: هي اللي تبيّن التحديد، فالثابتة ما ترسم */
        var muted = false
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val r = RectF(); private val path = Path(); private val shine = RectF()
        override fun draw(c: Canvas) {
            r.set(bounds); if (muted || r.width() < 2 || r.height() < 2) return
            val rad = minOf(radiusPx, r.height() / 2)
            path.reset(); path.addRoundRect(r, rad, rad, Path.Direction.CW)
            // المحدد لازم يبان من بعيد حتى فوق فيديو فاتح (المشغّل): أبيض أوضح من الزر العادي بكثير
            paint.shader = null; paint.color = 0x66FFFFFF; c.drawPath(path, paint)
            c.save(); c.clipPath(path)
            paint.shader = android.graphics.RadialGradient(r.centerX(), r.centerY(), maxOf(r.width(), r.height()) * 0.7f,
                intArrayOf(0, 0, 0x33FFFFFF), floatArrayOf(0f, 0.6f, 1f), Shader.TileMode.CLAMP)
            c.drawRect(r, paint)
            paint.shader = null
            c.restore()
            stroke.strokeWidth = density * 1.6f
            stroke.shader = LinearGradient(r.left, r.top, r.right, r.bottom,
                intArrayOf(0xFFFFFFFF.toInt(), 0x66FFFFFF, 0x66FFFFFF, 0xE6FFFFFF.toInt()), floatArrayOf(0f, 0.38f, 0.62f, 1f), Shader.TileMode.CLAMP)
            val i = stroke.strokeWidth / 2
            c.drawRoundRect(r.left + i, r.top + i, r.right - i, r.bottom - i, rad, rad, stroke)
            stroke.shader = null
        }
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(cf: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }

    class Slider(private val host: View, var radiusPx: Float, private val backdrop: Boolean,
                 /** عدسة فوق المحتوى: وسطها شفاف (الصورة تبان صافية) وحركتها أهدى */
                 private val lens: Boolean = false,
                 /** القائمة الجانبية: أسرع */
                 private val quick: Boolean = false,
                 /** الإعدادات: أهدى من القائمة شوي (المسافات بين الصفوف أقصر فتبان أسرع) */
                 private val calm: Boolean = false,
                 /** أزرار (المشغّل وصفحة الفلم): أوضح — نفس القطرة الثابتة، لازم تبان فوق الفيديو */
                 private val bright: Boolean = false) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        // الأطراف: يسار، فوق، يمين، تحت — المكان والسرعة والهدف
        private val pos = FloatArray(4); private val vel = FloatArray(4); private val tgt = FloatArray(4)
        /** لكل طرف: يسبق (سريع) ولا يلحق (بطيء) */
        private val lead = BooleanArray(4) { true }
        private val drawR = RectF(); private val path = Path(); private val src = Rect(); private val loc = IntArray(2)
        private val shine = RectF()
        private var has = false
        private var motion = 0f                 // 0 واقفة · 1 تتحرك بسرعة
        var strong = true                       // مركّز (أوضح) أو القسم الحالي بس (أخف)
            set(v) { if (field != v) { field = v; invalidateSelf() } }
        /** مكان البوستر المحدد (بإحداثيات المضيف): الزجاج ما يترسم فوقه = الفقاعة تبان ورا البوستر */
        val hole = RectF(); var holeR = 0f; var holeOn = false
        /** زجاج كامل متصل: بدون الحزام والتوهّج الداخلي (الضبابية الحيّة تعطي الزجاج) — حافة رفيعة بس */
        var plain = false
        /** كل إطار: مكان القطرة وزواياها وشفافيتها (للضبابية الحيّة اللي تحتها) */
        var onFrame: ((RectF, Float, Float) -> Unit)? = null
        private val holePath = Path()
        var visible = false
            private set
        private var alpha = 0f

        /** هدف جديد (بإحداثيات المضيف). snap = بدون حركة */
        fun moveTo(l: Float, t: Float, r: Float, b: Float, snap: Boolean = false) {
            if (has && visible && !snap && kotlin.math.abs(tgt[0] - l) < 0.5f && kotlin.math.abs(tgt[1] - t) < 0.5f &&
                kotlin.math.abs(tgt[2] - r) < 0.5f && kotlin.math.abs(tgt[3] - b) < 0.5f) return
            val ocx = (tgt[0] + tgt[2]) / 2; val ocy = (tgt[1] + tgt[3]) / 2
            val ncx = (l + r) / 2; val ncy = (t + b) / 2
            if (has && !snap) {
                // رايحة يسار؟ اليسار يسبق واليمين يلحق (وبالعكس) — ونفس الشي فوق/تحت
                if (kotlin.math.abs(ncx - ocx) > 1f) { val toRight = ncx > ocx; lead[0] = !toRight; lead[2] = toRight }
                if (kotlin.math.abs(ncy - ocy) > 1f) { val down = ncy > ocy; lead[1] = !down; lead[3] = down }
            }
            tgt[0] = l; tgt[1] = t; tgt[2] = r; tgt[3] = b
            if (!has || snap || !visible && alpha < 0.05f) { for (i in 0..3) { pos[i] = tgt[i]; vel[i] = 0f }; has = true }
            visible = true
            invalidateSelf()
        }
        fun hide() { visible = false; invalidateSelf() }

        /** الصفحة تمرّرت: القطرة تتحرك مع المحتوى (بدون نابض) — عشان ما تجي من عكس اتجاهك */
        fun shift(dx: Float, dy: Float) {
            if (!has || (dx == 0f && dy == 0f)) return
            pos[0] += dx; pos[2] += dx; pos[1] += dy; pos[3] += dy
            tgt[0] += dx; tgt[2] += dx; tgt[1] += dy; tgt[3] += dy
            invalidateSelf()
        }

        override fun draw(c: Canvas) {
            if (!has) return
            // نابض لكل طرف (إطار ~60/ث): السابق خفيف وسريع، اللاحق ثقيل — هذا اللي يمطّطها
            var moving = false
            for (i in 0..3) {
                val k = when { bright -> if (lead[i]) 0.13f else 0.035f; calm -> if (lead[i]) 0.09f else 0.045f; quick -> if (lead[i]) 0.12f else 0.06f; lens -> if (lead[i]) 0.075f else 0.045f; else -> if (lead[i]) 0.042f else 0.012f }
                val d = when { bright -> if (lead[i]) 0.74f else 0.80f; calm -> if (lead[i]) 0.76f else 0.78f; quick -> if (lead[i]) 0.74f else 0.76f; lens -> if (lead[i]) 0.78f else 0.79f; else -> if (lead[i]) 0.83f else 0.86f }
                vel[i] = (vel[i] + (tgt[i] - pos[i]) * k) * d
                pos[i] += vel[i]
                if (kotlin.math.abs(tgt[i] - pos[i]) > 0.3f || kotlin.math.abs(vel[i]) > 0.3f) moving = true else { pos[i] = tgt[i]; vel[i] = 0f }
            }
            val targetA = if (visible) 1f else 0f
            alpha += (targetA - alpha) * 0.22f
            if (kotlin.math.abs(alpha - targetA) > 0.02f) moving = true else alpha = targetA
            if (alpha <= 0.01f) { onFrame?.invoke(drawR, 0f, 0f); if (moving) invalidateSelf(); return }
            // تمطّط على محور = انضغاط على الثاني (حجم القطرة ثابت تقريباً)
            val tw = maxOf(tgt[2] - tgt[0], 1f); val th = maxOf(tgt[3] - tgt[1], 1f)
            val w = pos[2] - pos[0]; val h = pos[3] - pos[1]
            val sx = (kotlin.math.abs(w - tw) / tw).coerceAtMost(0.8f)
            val sy = (kotlin.math.abs(h - th) / th).coerceAtMost(0.8f)
            val sq = if (lens) 0.12f else if (bright) 0.4f else 0.32f
            // الإعدادات (calm): بدون انضغاط من الجوانب — تتمطّط باتجاه الحركة بس (مثل القائمة الجانبية)
            val shrinkY = if (calm) 0f else h * sx * sq / 2; val shrinkX = if (calm) 0f else w * sy * (if (lens) 0.1f else 0.25f) / 2
            drawR.set(pos[0] + shrinkX, pos[1] + shrinkY, pos[2] - shrinkX, pos[3] - shrinkY)
            if (drawR.width() < 2f || drawR.height() < 2f) { if (moving) invalidateSelf(); return }
            val rad = minOf(radiusPx, drawR.height() / 2, drawR.width() / 2)
            path.reset(); path.addRoundRect(drawR, rad, rad, Path.Direction.CW)
            // iOS 27: وهي تتحرك = عدسة زجاج صافية تكبر شوي وحوافها تلمع، ولما توقف = كبسولة هادية
            val speed = maxOf(kotlin.math.abs(vel[0]), kotlin.math.abs(vel[1]), kotlin.math.abs(vel[2]), kotlin.math.abs(vel[3]))
            motion += ((speed / 6f).coerceIn(0f, 1f) - motion) * 0.25f
            if (motion > 0.02f) moving = true
            val grow = if (calm) 1f else 1f + motion * 0.06f          // الإعدادات: ما تكبر من الجوانب — تمطّط باتجاه الحركة بس
            val cx = drawR.centerX(); val cy = drawR.centerY()
            drawR.set(cx - drawR.width() * grow / 2, cy - drawR.height() * grow / 2, cx + drawR.width() * grow / 2, cy + drawR.height() * grow / 2)
            val rr = minOf(radiusPx * grow, drawR.height() / 2, drawR.width() / 2)
            path.reset(); path.addRoundRect(drawR, rr, rr, Path.Direction.CW)
            onFrame?.invoke(drawR, rr, alpha)
            // البوستر المحدد فوق الزجاج: نقص مكانه من كل طبقات القطرة
            val saved = c.save()
            if (holeOn) {
                holePath.reset(); holePath.addRoundRect(hole, holeR, holeR, Path.Direction.CW)
                if (android.os.Build.VERSION.SDK_INT >= 26) c.clipOutPath(holePath)
                else @Suppress("DEPRECATION") c.clipPath(holePath, android.graphics.Region.Op.DIFFERENCE)
            }
            val a = (alpha * 255).toInt().coerceIn(0, 255)
            fun withA(col: Int, extra: Float = 1f) = ((((col ushr 24) * alpha * extra).toInt().coerceIn(0, 255)) shl 24) or (col and 0xFFFFFF)
            val bmp = blurred
            if (backdrop && bmp != null) {
                host.getLocationOnScreen(loc)
                val dm = host.resources.displayMetrics
                val fx = bmp.width / dm.widthPixels.toFloat(); val fy = bmp.height / dm.heightPixels.toFloat()
                src.set(((loc[0] + drawR.left) * fx).toInt(), ((loc[1] + drawR.top) * fy).toInt(),
                    ((loc[0] + drawR.right) * fx).toInt().coerceAtLeast(1), ((loc[1] + drawR.bottom) * fy).toInt().coerceAtLeast(1))
                c.save(); c.clipPath(path)
                paint.shader = null; paint.alpha = (a * (1f - motion * 0.6f)).toInt(); c.drawBitmap(bmp, src, drawR, paint)
                c.restore()
            }
            // الجسم: واقفة = رمادي فاتح هادي، تتحرك = أصفى (عدسة)
            paint.alpha = 255; paint.shader = null
            val body = if (bright) 0x4DFFFFFF else if (plain) 0x1AFFFFFF else if (lens) 0x0DFFFFFF else if (strong) 0x2EFFFFFF else 0x1FFFFFFF
            paint.color = withA(body, 1f - motion * 0.55f)
            c.drawPath(path, paint)
            val d = host.resources.displayMetrics.density
            if (plain) {
                // زجاج كامل: لمعة ناعمة من فوق + حافة رفيعة وحدة (بدون حزام = ما تبان حدود منفصلة)
                c.save(); c.clipPath(path)
                paint.shader = LinearGradient(0f, drawR.top, 0f, drawR.top + drawR.height() * 0.45f, intArrayOf(withA(0x1FFFFFFF), 0), null, Shader.TileMode.CLAMP)
                c.drawRect(drawR, paint); paint.shader = null
                c.restore()
                stroke.strokeWidth = d
                stroke.shader = null; stroke.color = withA(0x8CFFFFFF.toInt(), 0.8f + motion * 0.2f)
                c.drawRoundRect(drawR.left + d / 2, drawR.top + d / 2, drawR.right - d / 2, drawR.bottom - d / 2, rr, rr, stroke)
                c.restoreToCount(saved)
                if (moving) invalidateSelf()
                return
            }
            // توهّج داخلي خفيف من الحواف (يعطي سماكة الزجاج)
            c.save(); c.clipPath(path)
            paint.shader = android.graphics.RadialGradient(drawR.centerX(), drawR.centerY(), maxOf(drawR.width(), drawR.height()) * 0.7f,
                intArrayOf(0, 0, withA(0x1FFFFFFF, 0.6f + motion)), floatArrayOf(0f, 0.6f, 1f), Shader.TileMode.CLAMP)
            c.drawRect(drawR, paint)
            paint.shader = null
            c.restore()
            // سماكة الزجاج: حزام مثلّج من الحواف لجوّا (الوسط يبقى صافي) + لمعة ناعمة فوق
            c.save(); c.clipPath(path)
            val band = minOf(drawR.width(), drawR.height()) * 0.5f
            paint.shader = android.graphics.RadialGradient(drawR.centerX(), drawR.centerY(), maxOf(drawR.width(), drawR.height()) * 0.62f,
                intArrayOf(0, 0, withA(0x33FFFFFF), withA(0x4DFFFFFF)), floatArrayOf(0f, 0.55f, 0.85f, 1f), Shader.TileMode.CLAMP)
            c.drawRect(drawR, paint)
            paint.shader = LinearGradient(0f, drawR.top, 0f, drawR.top + band, intArrayOf(withA(0x2EFFFFFF), 0), null, Shader.TileMode.CLAMP)
            c.drawRect(drawR, paint)
            paint.shader = null
            c.restore()
            // الحافة: لمعتين (فوق-يسار وتحت-يمين) والنص خافت — مثل زجاج iOS 27؛ تقوى وهي تتحرك
            stroke.strokeWidth = d * ((if (bright) 1.6f else 1f) + motion * 0.8f)
            val mid = if (bright) 0x66FFFFFF else 0x1FFFFFFF
            stroke.shader = LinearGradient(drawR.left, drawR.top, drawR.right, drawR.bottom,
                intArrayOf(withA(if (bright) 0xFFFFFFFF.toInt() else 0xD9FFFFFF.toInt(), 0.75f + motion * 0.25f), withA(mid), withA(mid),
                    withA(if (bright) 0xE6FFFFFF.toInt() else 0xA6FFFFFF.toInt(), 0.7f + motion * 0.3f)),
                floatArrayOf(0f, 0.38f, 0.62f, 1f), Shader.TileMode.CLAMP)
            val inset = stroke.strokeWidth / 2
            c.drawRoundRect(drawR.left + inset, drawR.top + inset, drawR.right - inset, drawR.bottom - inset, rr, rr, stroke)
            stroke.shader = null
            c.restoreToCount(saved)
            if (moving) invalidateSelf()
        }

        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(cf: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }

    /**
     * ضبابية حيّة ورا لوح زجاج (أندرويد 12+): ترسم اللي ورا اللوح (الصورة والصفحة) وتمَوّهها،
     * بمقاس اللوح وحوافه. تتحدّث مع التمرير والتنقّل والحركات (مو كل إطار — عشان ما تثقّل).
     */
    /** زر زجاج؟ (خلفيته فيها قطرة التحديد) */
    fun hasDroplet(v: View): Boolean {
        // (قبل: كنا ندوّر بـ constantState — ويرجع null لأن رسوماتنا ما لها ConstantState = التمطّط ما اشتغل أبداً)
        val bg = v.background ?: return false
        if (bg !in dropletBgs) return false
        // عناصر القوائم (قنوات/تصنيفات/صفوف) ما تتمطّط: تطلع من مكانها وتنقص على حدود القائمة
        if (v.parent is androidx.recyclerview.widget.RecyclerView) return false
        val w = v.resources.displayMetrics.widthPixels
        return v.width in 1..(w * 0.4f).toInt()          // أزرار بس — مو الصفوف العريضة (القنوات/الإعدادات)
    }

    private class StretchState { var sx = 1f; var sy = 1f; var vx = 0f; var vy = 0f; var t = 0f; var vt = 0f; var horiz = true; var running = false }

    /**
     * الزر اللي يتحدد يتمطّط شوي باتجاه حركتك (يسار = يمتد يسار، فوق = يمتد فوق) وينضغط من الجنبين،
     * وبعدها يرجع بارتداد ويبقى مكبّر شوي وهو محدد. [old] = اللي كان محدد (منه نعرف الاتجاه).
     */
    fun stretch(old: View?, new: View?) {
        if (new == null || !hasDroplet(new)) return
        val a = IntArray(2); val b = IntArray(2)
        var dx = 0f; var dy = 0f
        if (old != null && old.isAttachedToWindow) {
            old.getLocationOnScreen(a); new.getLocationOnScreen(b)
            val ox = a[0] + old.width / 2f; val oy = a[1] + old.height / 2f
            val nx = b[0] + new.width / 2f; val ny = b[1] + new.height / 2f
            if (kotlin.math.abs(nx - ox) >= kotlin.math.abs(ny - oy)) dx = kotlin.math.sign(nx - ox) else dy = kotlin.math.sign(ny - oy)
        }
        // بعد مستمعات التحديد الثانية (اللي تكبّر الزر بحركتها): نوقفها ونمسك الحركة
        new.post {
            if (!new.isFocused) return@post
            new.animate().cancel()
            val s = (new.getTag(R.id.stretch_state) as? StretchState) ?: StretchState().also { new.setTag(R.id.stretch_state, it) }
            s.sx = new.scaleX; s.sy = new.scaleY
            val d = new.resources.displayMetrics.density
            s.horiz = dx != 0f
            // الدفعة: تمطّط واضح باتجاه الحركة (والطرف الثاني ثابت) + انضغاط خفيف بالمحور الثاني + زحفة صغيرة لنفس الجهة
            if (dx != 0f) { new.pivotX = if (dx < 0) new.width.toFloat() else 0f; new.pivotY = new.height / 2f; s.vx += 0.03f; s.vy -= 0.01f; s.vt += dx * d * 0.9f }
            else if (dy != 0f) { new.pivotY = if (dy < 0) new.height.toFloat() else 0f; new.pivotX = new.width / 2f; s.vy += 0.04f; s.vx -= 0.012f; s.vt += dy * d * 0.9f }
            else { new.pivotX = new.width / 2f; new.pivotY = new.height / 2f }
            if (s.running) return@post
            s.running = true
            val base = 1.05f
            fun step() {
                if (!new.isFocused || !new.isAttachedToWindow) {
                    s.running = false; s.vx = 0f; s.vy = 0f; s.vt = 0f; s.t = 0f
                    new.animate().scaleX(1f).scaleY(1f).translationX(0f).translationY(0f).setDuration(140).start()
                    return
                }
                // خفيف واحترافي: نابض هادي ومخمّد (تمطّط بسيط يرجع بنعومة بدون ارتداد واضح)
                s.vx = (s.vx + (base - s.sx) * 0.075f) * 0.80f; s.sx += s.vx
                s.vy = (s.vy + (base - s.sy) * 0.075f) * 0.80f; s.sy += s.vy
                s.vt = (s.vt + (0f - s.t) * 0.075f) * 0.80f; s.t += s.vt
                new.scaleX = s.sx; new.scaleY = s.sy
                if (s.horiz) new.translationX = s.t else new.translationY = s.t
                if (kotlin.math.abs(base - s.sx) < 0.0008f && kotlin.math.abs(s.vx) < 0.0008f && kotlin.math.abs(base - s.sy) < 0.0008f && kotlin.math.abs(s.vy) < 0.0008f &&
                    kotlin.math.abs(s.t) < 0.3f && kotlin.math.abs(s.vt) < 0.3f) {
                    new.scaleX = base; new.scaleY = base; new.translationX = 0f; new.translationY = 0f
                    s.running = false; s.vx = 0f; s.vy = 0f; s.vt = 0f; s.t = 0f
                    // يرجع لحجمه لما يطلع منه التحديد (حتى الأزرار اللي ما لها حركة خاصة)
                    new.viewTreeObserver.addOnGlobalFocusChangeListener(object : android.view.ViewTreeObserver.OnGlobalFocusChangeListener {
                        override fun onGlobalFocusChanged(o: View?, n: View?) {
                            if (o === new) { new.viewTreeObserver.removeOnGlobalFocusChangeListener(this); if (!new.isFocused) new.animate().scaleX(1f).scaleY(1f).setDuration(140).start() }
                        }
                    })
                    return
                }
                new.postOnAnimation { step() }
            }
            step()
        }
    }

    /**
     * ضبابية حيّة للفيديو ورا لوح زجاج (أندرويد 12+، الفيديو لازم TextureView): منظر يجلس تحت [target] بنفس
     * مكانه وحجمه وزواياه، يرسم الفيديو ممَوّه ويتحدّث كل إطار طول ما اللوح ظاهر.
     */
    fun videoBlur(container: ViewGroup, target: View, radiusPx: Float, blurPx: Float, sources: () -> List<View>) {
        if (!videoBlurSupported || target.parent !== container) return
        val lb = liveBlur(container.context, sources, radiusPx, blurPx, video = true)
        lb.setTag(R.id.video_blur, true)
        container.addView(lb, container.indexOfChild(target), android.widget.FrameLayout.LayoutParams(1, 1, android.view.Gravity.TOP or android.view.Gravity.LEFT))
        container.viewTreeObserver.addOnPreDrawListener {
            val on = target.isShown && target.alpha > 0.01f && target.width > 0
            if (!on) { if (lb.visibility != View.GONE) lb.visibility = View.GONE }
            else {
                if (lb.visibility != View.VISIBLE) lb.visibility = View.VISIBLE
                val lp = lb.layoutParams
                if (lp.width != target.width || lp.height != target.height) { lp.width = target.width; lp.height = target.height; lb.layoutParams = lp }
                if (lb.x != target.x) lb.x = target.x
                if (lb.y != target.y) lb.y = target.y
                if (lb.alpha != target.alpha) lb.alpha = target.alpha
                (lb as Live).pulse(120)            // الفيديو يتحرك: نعيد الرسم كل إطار طول ما اللوح ظاهر
            }
            true
        }
    }

    /**
     * الضبابية الحيّة داخل فقاعة الزجاج (أندرويد 12+): تتبع القطرة كل إطار (مكانها وزواياها)، ترسم اللي ورا
     * ممَوّه ومشبّع الألوان، وتترك مكان البوستر المحدد فاضي (البوستر فوق الزجاج).
     */
    @android.annotation.TargetApi(31)
    class GlassBlur(ctx: android.content.Context, private val sources: () -> List<View>, blurPx: Float) : View(ctx) {
        private val own = IntArray(2); private val src = IntArray(2)
        private var rad = 0f
        val hole = RectF(); var holeR = 0f; var holeOn = false
        private val hp = Path()
        init {
            val sat = android.graphics.ColorMatrix().apply { setSaturation(1.7f) }
            val bright = android.graphics.ColorMatrix(floatArrayOf(1.15f, 0f, 0f, 0f, 8f, 0f, 1.15f, 0f, 0f, 8f, 0f, 0f, 1.15f, 0f, 8f, 0f, 0f, 0f, 1f, 0f))
            sat.postConcat(bright)
            setRenderEffect(android.graphics.RenderEffect.createChainEffect(
                android.graphics.RenderEffect.createColorFilterEffect(android.graphics.ColorMatrixColorFilter(sat)),
                android.graphics.RenderEffect.createBlurEffect(blurPx, blurPx, Shader.TileMode.CLAMP)))
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, rad) }
            }
            clipToOutline = true
            isFocusable = false; isClickable = false
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            visibility = GONE
        }
        /** مكان القطرة (بإحداثيات الأب) */
        fun place(r: RectF, radius: Float, a: Float) {
            if (a <= 0.01f || r.width() < 2f) { if (visibility != GONE) visibility = GONE; return }
            if (visibility != VISIBLE) visibility = VISIBLE
            val l = r.left.toInt(); val t = r.top.toInt(); val rr = r.right.toInt(); val b = r.bottom.toInt()
            if (left != l || top != t || right != rr || bottom != b) { own_ = true; layout(l, t, rr, b); own_ = false }
            if (rad != radius) { rad = radius; invalidateOutline() }
            alpha = a
            invalidate()
        }
        override fun onDraw(c: Canvas) {
            getLocationOnScreen(own)
            val save = c.save()
            if (holeOn) {
                hp.reset(); hp.addRoundRect(hole.left - left, hole.top - top, hole.right - left, hole.bottom - top, holeR, holeR, Path.Direction.CW)
                c.clipOutPath(hp)
            }
            for (v in sources()) {
                if (v.visibility != VISIBLE || v.alpha <= 0f) continue
                v.getLocationOnScreen(src)
                c.save()
                c.translate((src[0] - own[0]).toFloat(), (src[1] - own[1]).toFloat())
                if (v.alpha < 1f) c.saveLayerAlpha(0f, 0f, v.width.toFloat(), v.height.toFloat(), (v.alpha * 255).toInt())
                v.draw(c)
                c.restore()
            }
            c.restoreToCount(save)
        }
        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {}
        // مكانها نحدده إحنا كل إطار (مو الأب): لو الصفحة رتّبت نفسها ما ترجع لمكان/مقاس غلط
        private var own_ = false
        override fun layout(l: Int, t: Int, r: Int, b: Int) { if (own_ || width == 0) super.layout(l, t, r, b) }
    }

    /** لوح زجاج "حي" (يغبّش اللي وراه وهو يتحرك) — [pulse] = حدّث لفترة */
    interface Live { fun pulse(ms: Long = 700) }

    /** الفيديو ورا ألواح الزجاج (TextureView): أندرويد 7+ — الأقدم يبقى زجاج ملوّن بدون تغبيش */
    val videoBlurSupported get() = android.os.Build.VERSION.SDK_INT >= 24

    /** زجاج حي: أندرويد 12+ بتغبيش النظام، الأقدم بلقطة صغيرة ممَوّهة ([SoftBlur]) */
    fun liveBlur(ctx: android.content.Context, sources: () -> List<View>, radiusPx: Float, blurPx: Float, video: Boolean = false): View =
        if (android.os.Build.VERSION.SDK_INT >= 31) LiveBlur(ctx, sources, radiusPx, blurPx)
        else SoftBlur(ctx, sources, radiusPx, blurPx, video)

    /** تغبيش سريع على صورة صغيرة (مربعين أفقي وعمودي، مرتين = قريب من الضبابية الحقيقية) */
    fun boxBlur(b: Bitmap, r: Int) {
        if (r < 1) return
        val w = b.width; val h = b.height
        val a = IntArray(w * h); val t = IntArray(w * h)
        b.getPixels(a, 0, w, 0, 0, w, h)
        repeat(2) { boxPass(a, t, w, h, r, true); boxPass(t, a, w, h, r, false) }
        b.setPixels(a, 0, w, 0, 0, w, h)
    }
    internal fun boxPass(inp: IntArray, out: IntArray, w: Int, h: Int, r: Int, horiz: Boolean) {
        val len = if (horiz) w else h; val lines = if (horiz) h else w
        val div = 2 * r + 1
        for (line in 0 until lines) {
            val base = if (horiz) line * w else line
            val step = if (horiz) 1 else w
            var sa = 0; var sr = 0; var sg = 0; var sb = 0
            for (i in -r..r) {
                val p = inp[base + i.coerceIn(0, len - 1) * step]
                sa += p ushr 24; sr += (p shr 16) and 255; sg += (p shr 8) and 255; sb += p and 255
            }
            for (i in 0 until len) {
                out[base + i * step] = ((sa / div) shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                val pin = inp[base + (i + r + 1).coerceAtMost(len - 1) * step]
                val pout = inp[base + (i - r).coerceAtLeast(0) * step]
                sa += (pin ushr 24) - (pout ushr 24)
                sr += ((pin shr 16) and 255) - ((pout shr 16) and 255)
                sg += ((pin shr 8) and 255) - ((pout shr 8) and 255)
                sb += (pin and 255) - (pout and 255)
            }
        }
    }

    /**
     * أندرويد 11 وأقل: نفس الزجاج الحي بدون تغبيش النظام — لقطة صغيرة (١/٨) للي ورا اللوح، تتغبّش بسرعة
     * وتنرسم مكبّرة داخل زوايا اللوح. تتحدّث بس وقت الحركة (٣٠ مرة بالثانية، والفيديو ١٥)، ولما يوقف كل شي توقف.
     * الفيديو (TextureView) ناخذ صورته منه مباشرة. أي خطأ بالرسم = نوقفها (الزجاج يبقى ملوّن بدون تغبيش).
     */
    class SoftBlur(ctx: android.content.Context, private val sources: () -> List<View>, private val radiusPx: Float,
                   blurPx: Float, private val video: Boolean = false) : View(ctx), Live {
        private val scale = 8
        private val r = maxOf(1, (blurPx / scale / 2f).toInt())
        private var small: Bitmap? = null
        private var frame: Bitmap? = null
        private var pix = IntArray(0); private var tmp = IntArray(0)
        private val own = IntArray(2); private val src = IntArray(2); private val tvLoc = IntArray(2)
        private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        private val clip = Path(); private val dst = Rect()
        private var pulseUntil = 0L; private var lastShot = 0L
        private var dead = false
        /** جهاز بطيء (اللقطة تاخذ وقت): نقلّل مرات التحديث بدل ما نعلّق الواجهة */
        private var slowHits = 0; private var gap = if (video) 66L else 33L
        init {
            isFocusable = false; isClickable = false
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            setWillNotDraw(false)
        }
        override fun pulse(ms: Long) {
            pulseUntil = maxOf(pulseUntil, android.os.SystemClock.uptimeMillis() + ms); postInvalidateOnAnimation()
        }
        override fun onDraw(c: Canvas) {
            if (dead || width < 2 || height < 2) return
            val now = android.os.SystemClock.uptimeMillis()
            if (small == null || now - lastShot >= gap) {
                lastShot = now
                val t0 = android.os.SystemClock.elapsedRealtime()
                capture()
                val took = android.os.SystemClock.elapsedRealtime() - t0
                if (took > 14) { if (++slowHits >= 3 && gap < 200) { gap *= 2; slowHits = 0 } } else slowHits = 0
            }
            small?.let { b ->
                clip.reset(); clip.addRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radiusPx, radiusPx, Path.Direction.CW)
                dst.set(0, 0, width, height)
                val sc = c.save(); c.clipPath(clip); c.drawBitmap(b, null, dst, paint); c.restoreToCount(sc)
            }
            if (now < pulseUntil) postInvalidateOnAnimation()
        }
        private fun capture() {
            val w = maxOf(2, width / scale); val h = maxOf(2, height / scale)
            val b = small?.takeIf { it.width == w && it.height == h } ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { small = it }
            b.eraseColor(0)
            val cs = Canvas(b)
            cs.scale(w / width.toFloat(), h / height.toFloat())
            getLocationOnScreen(own)
            try {
                for (v in sources()) {
                    if (v === this || v.visibility != VISIBLE || v.alpha <= 0f) continue
                    v.getLocationOnScreen(src)
                    val tv = if (video) findTexture(v) else null          // الفيديو: صورته من TextureView مباشرة
                    if (tv != null) drawTexture(cs, tv)
                    else {
                        cs.save(); cs.translate((src[0] - own[0]).toFloat(), (src[1] - own[1]).toFloat())
                        v.draw(cs)
                        cs.restore()
                    }
                }
            } catch (e: Throwable) { dead = true; small = null; return }
            val n = w * h
            if (pix.size != n) { pix = IntArray(n); tmp = IntArray(n) }
            b.getPixels(pix, 0, w, 0, 0, w, h)
            repeat(2) { Glass.boxPass(pix, tmp, w, h, r, true); Glass.boxPass(tmp, pix, w, h, r, false) }
            b.setPixels(pix, 0, w, 0, 0, w, h)
        }
        /** الفيديو: صورته الحالية (مصغّرة) بمكانه */
        private fun drawTexture(cs: Canvas, tv: android.view.TextureView) {
            if (!tv.isAvailable || tv.width < 2) return
            val fw = maxOf(2, tv.width / scale); val fh = maxOf(2, tv.height / scale)
            val f = frame?.takeIf { it.width == fw && it.height == fh } ?: Bitmap.createBitmap(fw, fh, Bitmap.Config.ARGB_8888).also { frame = it }
            tv.getBitmap(f)
            tv.getLocationOnScreen(tvLoc)
            val l = (tvLoc[0] - own[0]).toFloat(); val t = (tvLoc[1] - own[1]).toFloat()
            cs.drawBitmap(f, null, RectF(l, t, l + tv.width, t + tv.height), paint)
        }
        private fun findTexture(v: View): android.view.TextureView? {
            if (v is android.view.TextureView) return v
            if (v is ViewGroup) for (i in 0 until v.childCount) findTexture(v.getChildAt(i))?.let { return it }
            return null
        }
        override fun onDetachedFromWindow() { super.onDetachedFromWindow(); small = null; frame = null }
    }

    /**
     * أندرويد 11 وأقل: النافذة المنبثقة — لقطة ممَوّهة للشاشة تحتها (تطلع ورا النافذة وتختفي لما تتقفل).
     */
    private fun snapshotBehind(d: android.app.Dialog) {
        var ctx = d.context
        while (ctx is android.content.ContextWrapper && ctx !is android.app.Activity) ctx = ctx.baseContext
        val act = ctx as? android.app.Activity ?: return
        val dv = act.window?.decorView as? ViewGroup ?: return
        if (dv.width < 2) return
        val shot = runCatching {
            val w = maxOf(2, dv.width / 8); val h = maxOf(2, dv.height / 8)
            Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { b ->
                val c = Canvas(b); c.scale(w / dv.width.toFloat(), h / dv.height.toFloat()); dv.draw(c)
                boxBlur(b, 3)
            }
        }.getOrNull() ?: return
        val iv = android.widget.ImageView(act).apply {
            setImageBitmap(shot); scaleType = android.widget.ImageView.ScaleType.FIT_XY
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            alpha = 0f; animate().alpha(1f).setDuration(180).start()
        }
        dv.addView(iv, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        // النافذة تتقفل: الصورة تروح (بدون ما نلمس مستمع الإغلاق حق الصفحة)
        d.window?.decorView?.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) {}
            override fun onViewDetachedFromWindow(v: View) { dv.removeView(iv) }
        })
    }

    @android.annotation.TargetApi(31)
    class LiveBlur(ctx: android.content.Context, private val sources: () -> List<View>, radiusPx: Float, blurPx: Float) : View(ctx), Live {
        private val own = IntArray(2); private val src = IntArray(2)
        private var pulseUntil = 0L
        init {
            setRenderEffect(android.graphics.RenderEffect.createBlurEffect(blurPx, blurPx, Shader.TileMode.CLAMP))
            outlineProvider = object : android.view.ViewOutlineProvider() {
                override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, radiusPx) }
            }
            clipToOutline = true
            isFocusable = false; isClickable = false
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        override fun onDraw(c: Canvas) {
            getLocationOnScreen(own)
            for (v in sources()) {
                if (v.visibility != VISIBLE || v.alpha <= 0f) continue
                v.getLocationOnScreen(src)
                c.save()
                c.translate((src[0] - own[0]).toFloat(), (src[1] - own[1]).toFloat())
                if (v.alpha < 1f) c.saveLayerAlpha(0f, 0f, v.width.toFloat(), v.height.toFloat(), (v.alpha * 255).toInt())
                v.draw(c)
                c.restore()
            }
            if (android.os.SystemClock.uptimeMillis() < pulseUntil) postInvalidateOnAnimation()
        }
        /** حدّث الضبابية لفترة (حركات/انتقالات) */
        override fun pulse(ms: Long) { pulseUntil = maxOf(pulseUntil, android.os.SystemClock.uptimeMillis() + ms); postInvalidateOnAnimation() }
    }

    /**
     * قطرة التحديد فوق صفحة كاملة (مثل الرئيسية) — لصفحات ثانية (صفحة الفيلم/المسلسل):
     * تلحق البطاقة المحددة وتمشي مع التمرير، واللي جنبها بنفس الصف يبتعدون عنها.
     */
    /**
     * قطرة التحديد المنزلقة فوق صفحة: البطاقات (عدسة، والجيران يبتعدون) والأزرار الزجاجية (قطرة واضحة
     * تتمطّط باتجاه انتقالك من زر لزر). [cards] = false: الأزرار بس (المشغّل).
     */
    class FocusDroplet(private val host: android.widget.FrameLayout, private val area: View, private val cards: Boolean = true) {
        private val view = View(host.context).apply {
            isFocusable = false; isClickable = false; importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        private val d = host.resources.displayMetrics.density
        private val sl = Slider(view, 22f * d, backdrop = false, lens = true)
        private val bs = Slider(view, 21f * d, backdrop = false, quick = true, bright = true)
        private val hLoc = IntArray(2); private val vLoc = IntArray(2)
        private var spreadParent: WeakReference<ViewGroup>? = null
        private val interp = android.view.animation.OvershootInterpolator(1.1f)

        /** يلاحق هدف (ويمشي معه لو الصفحة تمرّرت) */
        private inner class Track(val s: Slider, val card: Boolean) {
            var target: WeakReference<View>? = null
            var last: View? = null; var lastL = 0f; var lastT = 0f
            fun set(v: View?) { target = v?.let { WeakReference(it) }; if (v == null) s.hide() else update() }
            fun update() {
                val v = target?.get()
                if (v == null || !v.isAttachedToWindow || !v.isShown || !v.hasFocus()) { if (v != null) { target = null; s.hide() }; return }
                view.getLocationOnScreen(hLoc); v.getLocationOnScreen(vLoc)
                val w = v.width * v.scaleX; val h = v.height * v.scaleY
                val l = (vLoc[0] - hLoc[0]).toFloat(); val t = (vLoc[1] - hLoc[1]).toFloat()
                if (last === v) s.shift(l - lastL, t - lastT)          // تمرير: القطرة تمشي معها (ما تجي من عكس اتجاهك)
                last = v; lastL = l; lastT = t
                if (card) {
                    val px = maxOf(8f * d, w * 0.05f)
                    s.moveTo(l - px, t - 8f * d, l + w + px, t + h + 10f * d)
                } else s.moveTo(l, t, l + w, t + h)
            }
        }
        private val cardT = Track(sl, true)
        private val btnT = Track(bs, false)

        init {
            view.background = android.graphics.drawable.LayerDrawable(arrayOf(sl, bs))
            host.addView(view, android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            host.viewTreeObserver.addOnGlobalFocusChangeListener { _, f -> onFocus(f) }
            host.viewTreeObserver.addOnPreDrawListener { cardT.update(); btnT.update(); true }
        }

        private fun inArea(v: View): Boolean {
            var p: Any? = v
            while (p is View) { if (p === area) return true; p = p.parent }
            return false
        }

        /** زر زجاج (قطرته الثابتة ظاهرة وهو محدد)؟ نطفّيها والمنزلقة تاخذ مكانها */
        private fun droplet(f: View): Droplet? {
            // (مستمع التركيز العام يجي قبل ما الزر يحدّث حالته — فندوّر بكل حالاته مو بالحالية)
            val bg = f.background as? android.graphics.drawable.StateListDrawable ?: return null
            val st = bg.constantState as? android.graphics.drawable.DrawableContainer.DrawableContainerState ?: return null
            return st.children.firstOrNull { it is Droplet } as? Droplet
        }

        private fun onFocus(f: View?) {
            val inside = f != null && inArea(f)
            val card = inside && (cards || f!!.getTag(R.id.glide_card) == true) && f!!.getTag(R.id.own_focus_anim) == true && f.background == null
            if ((card || inside) && host.indexOfChild(view) != host.childCount - 1) view.bringToFront()      // فوق أي لوح انضاف بعدنا (قائمة الحلقات…)
            if (card) { cardT.set(f); spread(f) } else { cardT.set(null); spread(null) }
            // الأزرار: ما تنزلق لها قطرة — الزر نفسه يتمطّط باتجاه حركتك (Glass.stretch)
        }

        private fun spread(f: View?) {
            val parent = f?.parent as? ViewGroup
            spreadParent?.get()?.let { old -> if (old !== parent) for (i in 0 until old.childCount) old.getChildAt(i).let { c ->
                if (c.translationX != 0f) c.animate().translationX(0f).setDuration(520).setInterpolator(interp).start() } }
            spreadParent = parent?.let { WeakReference(it) }
            if (f == null || parent == null) return
            val shift = maxOf(10f * d, f.width * 0.06f) + f.width * 0.03f + 2f * d
            val fc = f.left + f.width / 2f
            for (i in 0 until parent.childCount) {
                val c = parent.getChildAt(i)
                val tx = when {
                    c === f -> 0f
                    kotlin.math.abs(c.top - f.top) > f.height / 2 -> 0f
                    c.left + c.width / 2f < fc -> -shift
                    else -> shift
                }
                if (c.translationX != tx) c.animate().translationX(tx).setDuration(520).setInterpolator(interp).start()
            }
        }
    }
}
