package com.urrox.player

import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/** صورة الحساب: أول حرف (الافتراضي) أو وحدة من الصور الجاهزة — لكل حساب صورته */
/** حرف بنص المساحة بالضبط (أفقي وعمودي حسب شكله الفعلي) — عريض */
private class LetterDrawable(private val letter: String, color: Int, sizePx: Float) : android.graphics.drawable.Drawable() {
    private val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        this.color = color; textSize = sizePx; typeface = Fonts.bold
    }
    private val r = android.graphics.Rect()
    override fun draw(c: android.graphics.Canvas) {
        p.getTextBounds(letter, 0, letter.length, r)
        val b = bounds
        c.drawText(letter, b.exactCenterX() - r.exactCenterX(), b.exactCenterY() - r.exactCenterY(), p)
    }
    override fun setAlpha(alpha: Int) { p.alpha = alpha }
    override fun setColorFilter(cf: android.graphics.ColorFilter?) { p.colorFilter = cf }
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}

object Avatar {
    /** (لون الدائرة، الرمز) */
    val presets = listOf(
        0xFFD85A30.toInt() to "😀", 0xFF378ADD.toInt() to "🚀", 0xFF1D9E75.toInt() to "🦁", 0xFF7F77DD.toInt() to "🦄",
        0xFFD4537E.toInt() to "🐱", 0xFFBA7517.toInt() to "👑", 0xFF639922.toInt() to "⚽", 0xFF185FA5.toInt() to "🎮",
        0xFF993556.toInt() to "🎬", 0xFF0F6E56.toInt() to "🐼", 0xFFA32D2D.toInt() to "🔥", 0xFF534AB7.toInt() to "⭐",
    )
    private const val INITIAL_BG = 0xFF2B3A5C.toInt()
    private const val INITIAL_FG = 0xFFA9C1FF.toInt()

    /** تتنادى لما تتغير صورة (الدائرة فوق القائمة الجانبية تتحدّث) */
    var onChange: (() -> Unit)? = null

    private fun prefs(c: Context) = c.getSharedPreferences("avatars", Context.MODE_PRIVATE)
    /** صورة من الجهاز (مقصوصة دائرة وجاهزة) */
    const val CUSTOM = -2
    fun file(c: Context, accId: String) = java.io.File(c.filesDir, "avatar-${accId.hashCode()}.png")

    /** يحفظ صورة من الجهاز: نصغّرها (256) ونقصّها دائرة بحافة خفيفة */
    fun saveCustom(c: Context, accId: String, uri: android.net.Uri): Boolean = runCatching {
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        c.contentResolver.openInputStream(uri)?.use { android.graphics.BitmapFactory.decodeStream(it, null, o) }
        var sample = 1
        while (o.outWidth / (sample * 2) >= 256 && o.outHeight / (sample * 2) >= 256) sample *= 2
        val src = c.contentResolver.openInputStream(uri)?.use {
            android.graphics.BitmapFactory.decodeStream(it, null, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
        } ?: return false
        val size = 256
        val out = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
        val cv = android.graphics.Canvas(out)
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG)
        val side = minOf(src.width, src.height)
        val sr = android.graphics.Rect((src.width - side) / 2, (src.height - side) / 2, (src.width + side) / 2, (src.height + side) / 2)
        cv.drawCircle(size / 2f, size / 2f, size / 2f, p)
        p.xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.SRC_IN)
        cv.drawBitmap(src, sr, android.graphics.Rect(0, 0, size, size), p)
        p.xfermode = null; p.style = android.graphics.Paint.Style.STROKE; p.strokeWidth = 6f; p.color = 0x8CFFFFFF.toInt()
        cv.drawCircle(size / 2f, size / 2f, size / 2f - 3f, p)
        src.recycle()
        file(c, accId).outputStream().use { out.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        out.recycle()
        prefs(c).edit().putInt(accId, CUSTOM).apply()          // التحديث على الواجهة بعدها (notify)
        true
    }.getOrDefault(false)

    /** رقم الصورة الجاهزة، أو -1 = أول حرف، أو CUSTOM = من الجهاز */
    fun get(c: Context, accId: String): Int = prefs(c).getInt(accId, -1)
    fun set(c: Context, accId: String, i: Int) { prefs(c).edit().putInt(accId, i).apply(); onChange?.invoke() }
    fun notifyChanged() { onChange?.invoke() }

    /** يرسم الصورة داخل دائرة (نص: حرف أو رمز) */
    fun apply(tv: TextView, accId: String, name: String, radiusPx: Float, letterSp: Float, emojiSp: Float) {
        val i = get(tv.context, accId)
        val p = presets.getOrNull(i)
        tv.gravity = Gravity.CENTER
        tv.includeFontPadding = false
        val f = file(tv.context, accId)
        if (i == CUSTOM && f.exists()) {
            tv.text = ""
            tv.background = android.graphics.drawable.BitmapDrawable(tv.resources, android.graphics.BitmapFactory.decodeFile(f.path))
        } else if (p != null) {
            tv.text = p.second; tv.textSize = emojiSp
            tv.background = rounded(p.first, radiusPx, 0x8CFFFFFF.toInt(), (tv.resources.displayMetrics.density * 1.5f).toInt())
        } else {
            // الحرف: عريض وبنص الدائرة بالضبط (نرسمه حسب حدوده الفعلية — نص عادي يطلع مزحوح لفوق/تحت)
            val letter = name.trim().take(1).uppercase().ifEmpty { "؟" }
            tv.text = ""; tv.contentDescription = name
            val px = android.util.TypedValue.applyDimension(android.util.TypedValue.COMPLEX_UNIT_SP, letterSp, tv.resources.displayMetrics)
            tv.background = android.graphics.drawable.LayerDrawable(arrayOf(
                rounded(INITIAL_BG, radiusPx, 0x8CFFFFFF.toInt(), (tv.resources.displayMetrics.density * 1.5f).toInt()),
                LetterDrawable(letter, INITIAL_FG, px)))
        }
    }
}

/**
 * صفحة الحساب (التلفزيون — من الإعدادات): الصورة والاسم والحالة، كم باقي على الاشتراك، النوع والاتصالات،
 * بيانات الدخول، تعديل / كلمة المرور / حذف — كلها ألواح زجاج (ليكود جلاس) والمحدد قطرة.
 */
object AccountPage {
    fun show(a: MainActivity) {
        val acc = Store.current ?: return
        val ui = Session.userInfo
        val d = Dialog(a, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen)
        d.requestWindowFeature(Window.FEATURE_NO_TITLE)
        d.window?.setBackgroundDrawable(ColorDrawable(0xB3000000.toInt()))
        Glass.blurDialog(d)                 // اللي ورا النافذة ممَوّه
        val glass = Glass.on

        fun panel(v: View, r: Float) { v.background = if (glass) Glass.Pane(v, a.dpf(r)) else rounded(C.SURFACE2, a.dpf(r)) }
        fun label(t: String) = a.text(t, 12.5f, 0xFFC8CCD4.toInt())
        fun value(t: String, ltr: Boolean = false) = a.text(t, 16f, C.TEXT, bold = true).apply {
            maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
            if (ltr) { textDirection = View.TEXT_DIRECTION_LTR; textAlignment = View.TEXT_ALIGNMENT_VIEW_START }
        }
        fun button(t: String, danger: Boolean = false, onClick: () -> Unit) = a.text(t, 15f, if (danger) 0xFFFF6961.toInt() else C.TEXT, bold = true).apply {
            gravity = Gravity.CENTER; setPadding(a.dp(18), 0, a.dp(18), 0)
            isFocusable = true; isClickable = true
            background = if (glass) Glass.button(this, a.dpf(22f)) else a.focusBg(radius = 22)
            setOnClickListener { onClick() }
        }

        // --- البيانات
        val status = ui?.optString("status").orEmpty()
        val expSec = ui?.optString("exp_date")?.toLongOrNull() ?: 0L
        val createdSec = ui?.optString("created_at")?.toLongOrNull() ?: 0L
        val now = System.currentTimeMillis() / 1000
        val expired = (expSec in 1 until now) || status.equals("expired", true)
        val active = !expired && (status.isEmpty() || status.equals("active", true))
        val daysLeft = if (expSec > 0) maxOf(0L, (expSec - now) / 86_400) else -1L
        val stColor = when { !active -> 0xFFFF453A.toInt(); daysLeft in 0..7 -> 0xFFFF9F0A.toInt(); else -> 0xFF30D158.toInt() }
        val stText = when { expired -> "منتهي"; !active -> "موقوف"; else -> "فعّال" }
        val fmt = java.text.SimpleDateFormat("d MMMM yyyy", java.util.Locale("ar"))
        val maxCons = ui?.optString("max_connections")?.toIntOrNull() ?: 0
        val actCons = ui?.optString("active_cons")?.toIntOrNull() ?: 0
        val trial = ui?.optString("is_trial") == "1"

        val root = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL; layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(a.dp(28), a.dp(24), a.dp(28), a.dp(24))
        }
        panel(root, 28f)

        // --- يمين: الصورة والاسم والحالة
        val left = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL }
        val big = TextView(a)
        Avatar.apply(big, acc.id, acc.name, a.dpf(56f), 40f, 52f)
        left.addView(big, LinearLayout.LayoutParams(a.dp(112), a.dp(112)))
        left.addView(a.text(acc.name, 22f, C.TEXT, bold = true).apply { gravity = Gravity.CENTER; maxLines = 1 },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(12) })
        left.addView(a.text("●  $stText · الحساب الحالي", 13f, stColor, bold = true).apply {
            gravity = Gravity.CENTER; setPadding(a.dp(12), a.dp(4), a.dp(12), a.dp(4))
            background = rounded((stColor and 0x00FFFFFF) or 0x2E000000, a.dpf(14f))
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(8) })
        val change = button("تغيير الصورة") { pickAvatar(a, acc.id, acc.name) { Avatar.apply(big, acc.id, acc.name, a.dpf(56f), 40f, 52f) } }
        left.addView(change, LinearLayout.LayoutParams(a.dp(200), a.dp(44)).apply { topMargin = a.dp(18) })
        root.addView(left, LinearLayout.LayoutParams(a.dp(260), ViewGroup.LayoutParams.MATCH_PARENT))

        // --- يسار: الاشتراك والتفاصيل
        val right = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val days = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(a.dp(18), a.dp(14), a.dp(18), a.dp(14)) }
        panel(days, 20f)
        days.addView(label(if (expired) "انتهى الاشتراك" else "الاشتراك ينتهي بعد"))
        days.addView(a.text(if (daysLeft >= 0) "$daysLeft يوم" else "بدون انتهاء", 30f, C.TEXT, bold = true))
        if (expSec > 0 && createdSec in 1 until expSec) {
            val frac = ((now - createdSec).toFloat() / (expSec - createdSec)).coerceIn(0f, 1f)
            val track = FrameLayout(a).apply { background = rounded(0x26FFFFFF, a.dpf(3f)) }
            track.addView(View(a).apply { background = rounded(stColor, a.dpf(3f)) },
                FrameLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT).also { lp -> track.post { lp.width = (track.width * frac).toInt(); track.getChildAt(0).layoutParams = lp } })
            days.addView(track, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, a.dp(6)).apply { topMargin = a.dp(8); bottomMargin = a.dp(6) })
            days.addView(LinearLayout(a).apply {
                addView(label("بدأ " + fmt.format(java.util.Date(createdSec * 1000))), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(label("ينتهي " + fmt.format(java.util.Date(expSec * 1000))))
            })
        }
        right.addView(days, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        fun cell(l: String, v: View): View = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; setPadding(a.dp(16), a.dp(10), a.dp(16), a.dp(10))
            panel(this, 16f)
            addView(label(l)); addView(v)
        }
        fun pair(x: View, y: View) = LinearLayout(a).apply {
            addView(x, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = a.dp(10) })
            addView(y, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        val consText = if (maxCons > 0) "$actCons من $maxCons يعمل" else "—"
        right.addView(pair(cell("النوع", value(if (trial) "تجريبي" else "مدفوع")), cell("الاتصالات", value(consText))),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(10) })
        val host = android.net.Uri.parse(acc.server).let { u -> u.host?.let { h -> if (u.port > 0) "$h:${u.port}" else h } } ?: acc.server
        right.addView(pair(cell("اسم المستخدم", value(acc.username, ltr = true)), cell("الخادم", value(host, ltr = true))),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(10) })

        var shown = false
        val passBtn = button("كلمة المرور ••••") {}
        passBtn.setOnClickListener { shown = !shown; passBtn.text = if (shown) acc.password else "كلمة المرور ••••" }
        val actions = LinearLayout(a).apply {
            addView(button("تعديل") { d.dismiss(); a.showLogin(acc) }, LinearLayout.LayoutParams(0, a.dp(46), 1f).apply { marginEnd = a.dp(10) })
            addView(passBtn, LinearLayout.LayoutParams(0, a.dp(46), 1f).apply { marginEnd = a.dp(10) })
            addView(button("حذف الحساب", danger = true) {
                android.app.AlertDialog.Builder(a, dialogTheme)
                    .setTitle("حذف ${acc.name}؟")
                    .setMessage("يُحذف من الجهاز فقط (لا يتأثر اشتراكك)")
                    .setPositiveButton("حذف") { _, _ -> d.dismiss(); Store.removeAccount(acc.id); Store.current?.let { a.enter(it, true) } ?: a.showLogin() }
                    .setNegativeButton("إلغاء", null).show()
            }, LinearLayout.LayoutParams(0, a.dp(46), 1f))
        }
        right.addView(actions, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(14) })
        root.addView(right, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = a.dp(24) })

        val frame = FrameLayout(a)
        frame.addView(root, FrameLayout.LayoutParams(minOf(a.dp(860), a.resources.displayMetrics.widthPixels - a.dp(96)),
            ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        frame.setOnClickListener { d.dismiss() }
        root.isClickable = true
        d.setContentView(frame)
        d.show()
        change.requestFocus()
    }

    /** اختيار صورة الحساب: الصور الجاهزة + أول حرف */
    private fun pickAvatar(a: MainActivity, accId: String, name: String, done: () -> Unit) {
        val d = Dialog(a, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen)
        d.requestWindowFeature(Window.FEATURE_NO_TITLE)
        d.window?.setBackgroundDrawable(ColorDrawable(0x80000000.toInt()))
        Glass.blurDialog(d)
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
            setPadding(a.dp(28), a.dp(22), a.dp(28), a.dp(22))
            background = if (Glass.on) Glass.Pane(this, a.dpf(26f)) else rounded(C.SURFACE2, a.dpf(26f))
        }
        box.addView(a.text("اختر صورة لحسابك", 19f, C.TEXT, bold = true).apply { gravity = Gravity.CENTER })
        val grid = android.widget.GridLayout(a).apply { columnCount = 6; layoutDirection = View.LAYOUT_DIRECTION_RTL }
        val cur = Avatar.get(a, accId)
        var firstFocus: View? = null
        Avatar.presets.forEachIndexed { i, (col, emo) ->
            val cell = FrameLayout(a).apply {
                isFocusable = true; isClickable = true
                setPadding(a.dp(6), a.dp(6), a.dp(6), a.dp(6))
                background = if (Glass.on) Glass.button(this, a.dpf(40f), backdrop = false) else a.focusBg(radius = 40)
                addView(TextView(a).apply {
                    text = emo; textSize = 30f; gravity = Gravity.CENTER; includeFontPadding = false
                    background = rounded(col, a.dpf(32f))
                }, FrameLayout.LayoutParams(a.dp(64), a.dp(64)))
                setOnClickListener { Avatar.set(a, accId, i); done(); d.dismiss() }
            }
            if (i == cur || (firstFocus == null && cur < 0 && i == 0)) firstFocus = cell
            grid.addView(cell, android.widget.GridLayout.LayoutParams().apply { setMargins(a.dp(6), a.dp(6), a.dp(6), a.dp(6)) })
        }
        box.addView(grid, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(16) })
        val initial = a.text("أول حرف من الاسم (${name.take(1).uppercase()})", 15f, C.TEXT, bold = true).apply {
            gravity = Gravity.CENTER; setPadding(a.dp(20), 0, a.dp(20), 0)
            isFocusable = true; isClickable = true
            background = if (Glass.on) Glass.button(this, a.dpf(22f)) else a.focusBg(radius = 22)
            setOnClickListener { Avatar.set(a, accId, -1); done(); d.dismiss() }
        }
        val fromDevice = a.text("صورة من الجهاز", 15f, C.TEXT, bold = true).apply {
            gravity = Gravity.CENTER; setPadding(a.dp(20), 0, a.dp(20), 0)
            isFocusable = true; isClickable = true
            background = if (Glass.on) Glass.button(this, a.dpf(22f)) else a.focusBg(radius = 22)
            setOnClickListener { d.dismiss(); a.pickAvatarImage(accId) { done() } }
        }
        box.addView(LinearLayout(a).apply {
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            addView(fromDevice, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, a.dp(46)).apply { marginEnd = a.dp(12) })
            addView(initial, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, a.dp(46)))
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(14) })
        val frame = FrameLayout(a)
        frame.addView(box, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        frame.setOnClickListener { d.dismiss() }
        box.isClickable = true
        d.setContentView(frame)
        d.show()
        (firstFocus ?: initial).requestFocus()
    }
}
