package com.urrox.player

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.tv.TvContract
import android.net.Uri
import android.os.Build

/**
 * Google TV / Android TV: صف "متابعة المشاهدة" (Watch Next) بالشاشة الرئيسية للتلفزيون.
 * نفس "متابعة المشاهدة" اللي بالتطبيق: الأفلام والحلقات اللي بديتها — الضغط عليها يكمل من وين وقفت.
 * (من أندرويد 8 — بدون مكتبات إضافية. أي خطأ = نتجاهله: الصف ميزة إضافية بس)
 */
object WatchNext {
    private const val MAX = 10

    /** يحدّث الصف (بالخلفية): يمسح اللي حطيناه قبل ويحط آخر شي من "متابعة المشاهدة" */
    @android.annotation.TargetApi(Build.VERSION_CODES.O)          // أندرويد 8+ (نفحصها أول سطر)
    fun sync(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !ctx.isTv()) return
        val app = ctx.applicationContext
        Thread {
            runCatching {
                val cr = app.contentResolver
                // نمسح اللي حطيناه قبل (الاستعلام يرجّع صفوف تطبيقنا بس)
                cr.query(TvContract.WatchNextPrograms.CONTENT_URI, arrayOf(ID), null, null, null)?.use { c ->
                    while (c.moveToNext()) runCatching { cr.delete(TvContract.buildWatchNextProgramUri(c.getLong(0)), null, null) }
                }
                if (Store.current == null) return@runCatching
                Store.continueWatching().take(MAX).forEach { h -> runCatching { cr.insert(TvContract.WatchNextPrograms.CONTENT_URI, values(app, h)) } }
            }
        }.apply { priority = Thread.MIN_PRIORITY }.start()
    }

    // أسماء الأعمدة والقيم (من TvContract) مكتوبة هنا: أغلبها معرّفة بواجهات داخلية بأندرويد،
    // وكوتلن ما يوصل لها عن طريق WatchNextPrograms (بالجافا يوصل) — فنكتبها بأسمائها الثابتة
    private const val ID = "_id"
    private const val TYPE = "type"
    private const val TYPE_MOVIE = 0
    private const val TYPE_TV_EPISODE = 3
    private const val WATCH_NEXT_TYPE = "watch_next_type"
    private const val WATCH_NEXT_CONTINUE = 0
    private const val TITLE = "title"
    private const val EPISODE_TITLE = "episode_title"
    private const val SEASON_NUMBER = "season_display_number"
    private const val EPISODE_NUMBER = "episode_display_number"
    private const val POSTER_URI = "poster_art_uri"
    private const val POSTER_RATIO = "poster_art_aspect_ratio"
    private const val RATIO_MOVIE_POSTER = 5
    private const val POSITION_MS = "last_playback_position_millis"
    private const val DURATION_MS = "duration_millis"
    private const val ENGAGED_MS = "last_engagement_time_utc_millis"
    private const val INTENT_URI = "intent_uri"
    private const val PROVIDER_ID = "internal_provider_id"

    private fun values(ctx: Context, h: HistoryItem) = ContentValues().apply {
        val ep = h.type == "episode"
        put(TYPE, if (ep) TYPE_TV_EPISODE else TYPE_MOVIE)
        put(WATCH_NEXT_TYPE, WATCH_NEXT_CONTINUE)
        put(TITLE, h.title)
        if (ep) {
            if (h.sub.isNotEmpty()) put(EPISODE_TITLE, h.sub)
            if (h.season > 0) put(SEASON_NUMBER, h.season.toString())
            if (h.epNum > 0) put(EPISODE_NUMBER, h.epNum.toString())
        }
        if (h.image.startsWith("http")) {
            put(POSTER_URI, h.image)
            put(POSTER_RATIO, RATIO_MOVIE_POSTER)
        }
        // السجل بالثواني — الشاشة الرئيسية تبغاها بالملّي ثانية (عشان خط التقدّم)
        put(POSITION_MS, (h.pos * 1000).toInt())
        put(DURATION_MS, (h.dur * 1000).toInt())
        put(ENGAGED_MS, h.ts)
        put(PROVIDER_ID, h.key)
        // الضغط عليه بالشاشة الرئيسية: يفتح التطبيق ويكمل التشغيل من وين وقفت
        val open = Intent(ctx, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("resume", h.key)
        put(INTENT_URI, Uri.parse(open.toUri(Intent.URI_INTENT_SCHEME)).toString())
    }
}
