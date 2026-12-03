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
    fun sync(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !ctx.isTv()) return
        val app = ctx.applicationContext
        Thread {
            runCatching {
                val cr = app.contentResolver
                // نمسح اللي حطيناه قبل (الاستعلام يرجّع صفوف تطبيقنا بس)
                cr.query(TvContract.WatchNextPrograms.CONTENT_URI, arrayOf(TvContract.WatchNextPrograms._ID), null, null, null)?.use { c ->
                    while (c.moveToNext()) runCatching { cr.delete(TvContract.buildWatchNextProgramUri(c.getLong(0)), null, null) }
                }
                if (Store.current == null) return@runCatching
                Store.continueWatching().take(MAX).forEach { h -> runCatching { cr.insert(TvContract.WatchNextPrograms.CONTENT_URI, values(app, h)) } }
            }
        }.apply { priority = Thread.MIN_PRIORITY }.start()
    }

    private fun values(ctx: Context, h: HistoryItem) = ContentValues().apply {
        val ep = h.type == "episode"
        put(TvContract.WatchNextPrograms.COLUMN_TYPE,
            if (ep) TvContract.WatchNextPrograms.TYPE_TV_EPISODE else TvContract.WatchNextPrograms.TYPE_MOVIE)
        put(TvContract.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE, TvContract.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
        put(TvContract.WatchNextPrograms.COLUMN_TITLE, h.title)
        if (ep) {
            if (h.sub.isNotEmpty()) put(TvContract.WatchNextPrograms.COLUMN_EPISODE_TITLE, h.sub)
            if (h.season > 0) put(TvContract.WatchNextPrograms.COLUMN_SEASON_DISPLAY_NUMBER, h.season.toString())
            if (h.epNum > 0) put(TvContract.WatchNextPrograms.COLUMN_EPISODE_DISPLAY_NUMBER, h.epNum.toString())
        }
        if (h.image.startsWith("http")) {
            put(TvContract.WatchNextPrograms.COLUMN_POSTER_ART_URI, h.image)
            put(TvContract.WatchNextPrograms.COLUMN_POSTER_ART_ASPECT_RATIO, TvContract.WatchNextPrograms.ASPECT_RATIO_MOVIE_POSTER)
        }
        // السجل بالثواني — الشاشة الرئيسية تبغاها بالملّي ثانية (عشان خط التقدّم)
        put(TvContract.WatchNextPrograms.COLUMN_LAST_PLAYBACK_POSITION_MILLIS, (h.pos * 1000).toInt())
        put(TvContract.WatchNextPrograms.COLUMN_DURATION_MILLIS, (h.dur * 1000).toInt())
        put(TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS, h.ts)
        put(TvContract.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID, h.key)
        // الضغط عليه بالشاشة الرئيسية: يفتح التطبيق ويكمل التشغيل من وين وقفت
        val open = Intent(ctx, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("resume", h.key)
        put(TvContract.WatchNextPrograms.COLUMN_INTENT_URI, Uri.parse(open.toUri(Intent.URI_INTENT_SCHEME)).toString())
    }
}
