package com.urrox.player

import android.content.Context
import android.content.res.ColorStateList
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.recyclerview.widget.RecyclerView
import coil.load

/** صف قناة: الرقم، الشعار، الاسم، البرنامج الحالي + شريط التقدم. */
class ChannelAdapter(
    private val ctx: Context,
    private val onClick: (Channel, Int) -> Unit,
    private val onLong: (Channel, Int) -> Unit,
    /** الجوال: القلب بكل سطر يضيف/يشيل من المفضلة (بعد التبديل) */
    private val onFav: ((Channel) -> Unit)? = null,
) : RecyclerView.Adapter<ChannelAdapter.VH>() {
    private val phone = !ctx.isTv()

    var items: List<Channel> = emptyList()
        set(v) { field = v; notifyDataSetChanged() }
    var playingId: String = ""
        set(v) {
            val old = items.indexOfFirst { it.id == field }
            field = v
            if (old >= 0) notifyItemChanged(old)
            val n = items.indexOfFirst { it.id == v }
            if (n >= 0) notifyItemChanged(n)
        }

    class VH(val root: LinearLayout, val num: TextView, val logo: ImageView, val name: TextView,
             val prog: TextView, val bar: ProgressBar, val fav: ImageView, val link: ImageView,
             val next: TextView, val barRow: LinearLayout) : RecyclerView.ViewHolder(root)

    override fun getItemCount() = items.size

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): VH = with(ctx) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            // الجوال: الطول على المحتوى (أقله ٧٦) — الخط الكبير بالجوال ما يخلي الأسطر تدخل على بعض
            layoutParams = RecyclerView.LayoutParams(MATCH, if (phone) WRAP else dp(62)).apply { bottomMargin = dp(2) }
            if (phone) minimumHeight = dp(76)
            pressScale(0.98f)
            setPadding(dp(10), if (phone) dp(8) else 0, dp(10), if (phone) dp(8) else 0)
            // ليكود جلاس (التلفزيون): كل قناة صف زجاج خفيف (المحددة عدسة)
            // ليكود جلاس (التلفزيون): بدون صندوق لكل قناة — التحديد بس (أخف وأنظف)
            background = if (isTv() && Glass.on) focusBg(normal = 0, radius = 16) else focusBg()
            isFocusable = true
            isClickable = true
            isLongClickable = true
        }
        val num = text("", 12f, C.FAINT).apply { layoutParams = lp(dp(30), WRAP); gravity = Gravity.CENTER }
        val logoBox = FrameLayout(this).apply {
            // الجوال (أسلوب Apple TV): صورة عريضة 16:9 والشعار بنصها
            // (أسلوب Apple TV بالجوال: أعرض شوي وزوايا أنعم)
            layoutParams = (if (isTv()) lp(dp(58), dp(40)) else lp(dp(92), dp(52))).apply { marginStart = if (phone) 0 else dp(4); marginEnd = dp(12) }
            background = rounded(if (isTv() && Glass.on) 0x0FFFFFFF else C.SURFACE2, dpf(if (phone) 11f else 7f))
        }
        val logo = ImageView(this).apply {
            layoutParams = FrameLayout.LayoutParams(MATCH, MATCH).apply { val m = if (phone) dp(8) else dp(4); setMargins(m, m, m, m) }
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        logoBox.addView(logo)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; layoutParams = lp(0, WRAP, 1f) }
        val nameRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val name = text("", 14f, C.TEXT, bold = true).apply { layoutParams = lp(0, WRAP, 1f); textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        val link = icon(R.drawable.ic_link, C.ACCENT, 14).apply { visibility = View.GONE }
        // الجوال: الرقم قبل الاسم بلون أخف (بدل عمود)
        if (phone) { num.layoutParams = lp(WRAP, WRAP).apply { marginEnd = dp(6) }; num.setTextColor(C.MUTED); nameRow.addView(num) }
        nameRow.addView(name); nameRow.addView(link)
        val prog = text("", if (phone) 12.5f else 12f, if (phone) C.TEXT2 else C.MUTED).apply { setPadding(0, dp(3), 0, 0) }
        val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            layoutParams = if (phone) lp(dp(54), dp(3)) else lp(MATCH, dp(3)).apply { topMargin = dp(5) }
            max = 1000
            progressTintList = ColorStateList.valueOf(if (phone) C.LIVE else C.ACCENT)
            progressBackgroundTintList = ColorStateList.valueOf(C.SURFACE3)
            layoutDirection = View.LAYOUT_DIRECTION_LTR
        }
        // الجوال: تحت البرنامج الحالي — خط تقدم قصير والتالي بوقته
        val next = text("", 11.5f, C.MUTED).apply { layoutParams = lp(0, WRAP, 1f).apply { marginStart = dp(8) }; textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        val barRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; layoutParams = lp(MATCH, WRAP).apply { topMargin = dp(6) } }
        col.addView(nameRow); col.addView(prog)
        if (phone) { barRow.addView(bar); barRow.addView(next); col.addView(barRow) } else col.addView(bar)
        val fav = icon(R.drawable.ic_heart, C.HEART, 16).apply {
            layoutParams = lp(dp(16), dp(16)).apply { marginStart = dp(8) }
        }
        if (phone) {
            // قلب يضغط (يضيف/يشيل من المفضلة) — منطقة لمس 44
            fav.layoutParams = lp(dp(42), dp(44)).apply { marginStart = dp(4) }
            fav.scaleType = ImageView.ScaleType.CENTER_INSIDE
            fav.setPadding(dp(10), dp(11), dp(10), dp(11))
            fav.background = focusBg(radius = 22)
            fav.isClickable = true
        }
        if (!phone) root.addView(num)
        root.addView(logoBox); root.addView(col); root.addView(fav)
        VH(root, num, logo, name, prog, bar, fav, link, next, barRow)
    }

    override fun onBindViewHolder(h: VH, pos: Int) {
        val ch = items[pos]
        h.num.text = if (phone) (if (ch.num > 0) ch.num.toString() else (pos + 1).toString()) else (pos + 1).toString()
        h.name.text = ch.name
        if (ch.icon.isNotEmpty()) h.logo.load(ch.icon) { size(160, 110); placeholder(null); error(R.drawable.ic_live) }
        else { h.logo.setImageResource(R.drawable.ic_live); h.logo.imageTintList = ColorStateList.valueOf(C.FAINT) }
        if (ch.icon.isNotEmpty()) h.logo.imageTintList = null
        val progs = Epg.programsFor(ch)
        val now = progs?.firstOrNull { it.isNow } ?: Live.nowCache[ch.id]?.takeIf { it.isNow }
        if (now != null) {
            h.prog.text = if (phone) now.title else "${now.title}  ·  ${remaining(now.end)}"
            h.prog.visibility = View.VISIBLE
            h.bar.visibility = View.VISIBLE
            h.bar.progress = (now.progress * 1000).toInt()
            if (phone) {
                val nx = progs?.firstOrNull { it.start >= now.end }
                h.next.text = nx?.let { "التالي ${hhmm(it.start)} · ${it.title}" } ?: remaining(now.end)
                h.barRow.visibility = View.VISIBLE
            }
        } else {
            h.prog.visibility = View.GONE
            h.bar.visibility = View.GONE
            h.barRow.visibility = View.GONE
        }
        val isFav = Store.isFav("live", ch.id)
        if (phone) {
            h.fav.setImageResource(if (isFav) R.drawable.ic_heart_fill else R.drawable.ic_heart)
            h.fav.imageTintList = ColorStateList.valueOf(if (isFav) C.HEART else C.FAINT)
            h.fav.contentDescription = if (isFav) "إزالة من المفضلة" else "أضف للمفضلة"
            h.fav.setOnClickListener {
                Store.toggleFav("live", ch.id)
                it.performHapticFeedback(android.view.HapticFeedbackConstants.CONTEXT_CLICK)
                h.bindingAdapterPosition.takeIf { p -> p >= 0 }?.let { p -> notifyItemChanged(p) }
                onFav?.invoke(ch)
            }
        } else h.fav.visibility = if (isFav) View.VISIBLE else View.GONE
        h.link.visibility = if (Epg.mode(ch) == "manual") View.VISIBLE else View.GONE
        h.root.isActivated = ch.id == playingId
        h.root.setOnClickListener { onClick(ch, h.bindingAdapterPosition) }
        h.root.setOnLongClickListener { onLong(ch, h.bindingAdapterPosition); true }
    }
}

/** كم باقي على نهاية البرنامج: "باقي 34 د" / "باقي 1 س 20 د" (end بالثواني) */
fun remaining(end: Long): String {
    val m = ((end - System.currentTimeMillis() / 1000 + 59) / 60).coerceAtLeast(0)
    return when {
        m < 1 -> "ينتهي الآن"
        m < 60 -> "باقي $m د"
        m % 60 == 0L -> "باقي ${m / 60} س"
        else -> "باقي ${m / 60} س ${m % 60} د"
    }
}

/** بوستر فيلم/مسلسل (الصورة بحجمها المعروض بس = ذاكرة أقل). */
class PosterAdapter(
    private val ctx: Context,
    private val posterW: Int,   // لا تسمه width: داخل apply{} يصير View.width (= صفر)
    private val onClick: (Vod) -> Unit,
) : RecyclerView.Adapter<PosterAdapter.VH>() {

    var items: List<Vod> = emptyList()
        set(v) { field = v; notifyDataSetChanged() }

    /** خانة «المزيد» بآخر الصف (التلفزيون): تفتح التصنيف كامل بصفحة. null = بدونها. */
    var onMore: (() -> Unit)? = null
        set(v) { if ((field == null) != (v == null)) { field = v; notifyDataSetChanged() } else field = v }

    class VH(val root: LinearLayout, val img: ImageView, val title: TextView, val badge: TextView) : RecyclerView.ViewHolder(root)

    override fun getItemCount() = items.size + if (onMore != null && items.isNotEmpty()) 1 else 0

    /** نوع الخانة = عرضها: المخزن المشترك ما يخلط بين بوسترات بأحجام مختلفة. (سالب = «المزيد») */
    override fun getItemViewType(position: Int) = if (position >= items.size) -posterW else posterW

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): VH = with(ctx) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = RecyclerView.LayoutParams(posterW, WRAP).apply { setMargins(dp(5), dp(5), dp(5), dp(8)) }
            setPadding(dp(3), dp(3), dp(3), dp(3))
            background = focusBg(radius = 12)
            isFocusable = true
            isClickable = true
            focusScale(if (Glass.on && isTv()) 1.08f else 1.06f)
        }
        val box = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(MATCH, (posterW * 1.45f).toInt())
            background = rounded(C.SURFACE2, dpf(9f))
            clipToOutline = true
        }
        val img = ImageView(this).apply {
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO      // زينة: الاسم مكتوب تحتها (قارئ الشاشة ما يكرر)
            layoutParams = FrameLayout.LayoutParams(MATCH, MATCH)
            scaleType = ImageView.ScaleType.CENTER_CROP
        }
        val badge = text("", 10f, C.PRIMARY_TEXT, bold = true).apply {
            layoutParams = FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START).apply { setMargins(dp(5), dp(5), 0, 0) }
            background = rounded(if (Device.tvNow()) 0xE6F1F3F7.toInt() else 0xE6B9C8FF.toInt(), dpf(5f))
            setPadding(dp(5), dp(2), dp(5), dp(2))
        }
        box.addView(img); box.addView(badge)
        val title = text("", 12.5f, C.TEXT, lines = 2).apply { setPadding(dp(2), dp(6), dp(2), 0); textDirection = View.TEXT_DIRECTION_FIRST_STRONG }
        root.addView(box); root.addView(title)
        if (Glass.on && isTv()) { box.background = rounded(C.SURFACE2, dpf(12f)); Glass.focusCard(root, box, dpf(12f)) }
        else if (isAppleTv()) { box.background = rounded(C.SURFACE2, dpf(12f)); appleCard(root, box) }
        if (viewType < 0) {
            // «المزيد»: نفس مقاس البوستر، دائرة + بالنص
            box.background = rounded(0x1FFFFFFF, dpf(9f))
            img.scaleType = ImageView.ScaleType.CENTER
            img.setImageResource(R.drawable.ic_plus)
            img.imageTintList = android.content.res.ColorStateList.valueOf(C.TEXT)
            badge.visibility = View.GONE
            title.text = "المزيد"; title.gravity = Gravity.CENTER
            root.contentDescription = "المزيد"
        }
        VH(root, img, title, badge)
    }

    override fun onBindViewHolder(h: VH, pos: Int) {
        if (pos >= items.size) {
            h.root.setOnClickListener { onMore?.invoke() }
            h.root.setTag(R.id.hero_item, null)
            return
        }
        val v = items[pos]
        h.title.text = v.name
        h.img.load(v.icon.ifEmpty { null }) {
            size(posterW, (posterW * 1.45f).toInt())
            placeholder(null)
            error(null)
        }
        val r = v.rating.toDoubleOrNull()
        if (r != null && r > 0) { h.badge.text = "★ %.1f".format(java.util.Locale.US, r); h.badge.visibility = View.VISIBLE } else h.badge.visibility = View.GONE
        h.root.setOnClickListener { onClick(v) }
        h.root.setTag(R.id.hero_item, v)          // التلفزيون: الرئيسية تعرض تفاصيله فوق لما يتحدد
    }
}

/** تصنيف: نص بس (قائمة جانبية على التلفزيون، أزرار أفقية على الجوال). */
class CategoryAdapter(
    private val ctx: Context,
    private val horizontal: Boolean,
    private val onClick: (Category) -> Unit,
) : RecyclerView.Adapter<CategoryAdapter.VH>() {

    var items: List<Category> = emptyList()
        set(v) { field = v; notifyDataSetChanged() }
    /** عدد العناصر بكل تصنيف (المباشر) — يطلع جنب الاسم بلون أخف. فاضي = بدون عدد */
    var counts: Map<String, Int> = emptyMap()
        set(v) { field = v; notifyDataSetChanged() }
    var selectedId: String = ""
        set(v) {
            field = v
            // نحدث الظاهر بمكانه (بدون notify): الكبسولة المحددة ما تنعاد بنايتها، فالتحديد ما يضيع والريموت يكمل
            val r = rv
            if (r == null || r.isComputingLayout) { notifyDataSetChanged(); return }
            for (i in 0 until r.childCount) {
                val h = r.getChildViewHolder(r.getChildAt(i)) as? VH ?: continue
                val pos = h.bindingAdapterPosition
                if (pos in items.indices) onBindViewHolder(h, pos)
            }
        }
    private var rv: RecyclerView? = null
    override fun onAttachedToRecyclerView(recyclerView: RecyclerView) { rv = recyclerView }
    override fun onDetachedFromRecyclerView(recyclerView: RecyclerView) { if (rv === recyclerView) rv = null }

    class VH(val t: TextView) : RecyclerView.ViewHolder(t)

    override fun getItemCount() = items.size

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): VH = with(ctx) {
        val t = text("", if (horizontal) 13f else 14f, C.TEXT2).apply {
            layoutParams = if (horizontal) RecyclerView.LayoutParams(WRAP, dp(36)).apply { marginEnd = dp(6) }
            else RecyclerView.LayoutParams(MATCH, dp(46)).apply { bottomMargin = dp(2) }
            gravity = Gravity.CENTER_VERTICAL or if (horizontal) Gravity.CENTER_HORIZONTAL else Gravity.START
            setPadding(dp(14), 0, dp(14), 0)
            background = if (horizontal) focusBg(normal = C.SURFACE, radius = 18, selected = C.PRIMARY) else focusBg()
            isFocusable = true
            isClickable = true
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
        }
        VH(t)
    }

    override fun onBindViewHolder(h: VH, pos: Int) {
        val c = items[pos]
        val n = counts[c.id]
        h.t.text = if (n == null) c.name else android.text.SpannableString("${c.name}  $n").apply {
            val st = c.name.length + 2
            setSpan(android.text.style.ForegroundColorSpan(C.MUTED), st, length, 0)
            setSpan(android.text.style.RelativeSizeSpan(0.85f), st, length, 0)
        }
        val sel = c.id == selectedId
        h.t.isSelected = sel
        h.t.setTextColor(if (sel) (if (horizontal) C.PRIMARY_TEXT else C.TEXT) else C.TEXT2)
        h.t.typeface = if (sel) Fonts.bold else Fonts.regular
        // التلفزيون (كبسولات بسطر): نفس نظام القائمة الجانبية — المختار رمادي أوضح والتحديد رمادي فاتح
        if (horizontal && ctx.isTv()) { h.t.background = ctx.focusBg(normal = if (sel) 0x29FFFFFF else 0x14FFFFFF, radius = 18); h.t.setTextColor(if (sel) C.TEXT else C.TEXT2) }
        h.t.setOnClickListener { onClick(c) }
    }
}
