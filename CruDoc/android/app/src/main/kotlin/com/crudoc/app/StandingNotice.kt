package com.crudoc.app

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.util.Calendar

/**
 * The one quiet notification that keeps "today at the clinic" in the shade
 * (lib/core/services/standing_notice.dart plans what it says).
 *
 * The app hands over a plan: a list of {at, title, body, quiet} entries,
 * each saying what to show from time `at` on. Everything after that runs
 * here, without the app, so it keeps going after the app is swiped away
 * and after the phone restarts:
 *
 *  - Every 15 minutes (an inexact, non-waking alarm: it waits for the
 *    screen to come on, which is the only time the shade is seen) the
 *    notification is brought up to date. Same id every time, silent
 *    channel, alert once: an update never buzzes or pops up.
 *  - Swiped away, it stays away for a while: 15 minutes after the first
 *    swipe of the day, then 30, 60, and at most 2 hours. During quiet
 *    hours (an entry with quiet = true, the night) it does not come back
 *    at all until the morning entry.
 *  - After a restart it is shown straight away, unless it was swiped away
 *    recently.
 */
object StandingNotice {
    private const val CHANNEL = "standing"
    private const val NOTIFICATION_ID = 7_400_001
    private const val PREFS = "standing_notice"
    private const val TICK_MS = 15 * 60 * 1000L
    private const val FIRST_COOLDOWN_MS = 15 * 60 * 1000L
    private const val MAX_COOLDOWN_MS = 2 * 60 * 60 * 1000L

    /** How long past its last entry a plan is still worth showing. */
    private const val STALE_MS = 12 * 60 * 60 * 1000L

    const val ACTION_TICK = "com.crudoc.app.standing.TICK"
    const val ACTION_DISMISSED = "com.crudoc.app.standing.DISMISSED"

    private data class Entry(val at: Long, val title: String, val body: String, val quiet: Boolean)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Stores a new plan from the app and shows its current entry. */
    fun setPlan(ctx: Context, json: String) {
        prefs(ctx).edit().putString("plan", json).apply()
        refresh(ctx, fromBoot = false)
    }

    /** Signed out: no plan, no notification, no alarm. */
    fun clear(ctx: Context) {
        prefs(ctx).edit().remove("plan").remove("shown").apply()
        manager(ctx).cancel(NOTIFICATION_ID)
        alarms(ctx).cancel(tickIntent(ctx))
    }

    /** The person swiped it away: remember when, and how often today. */
    fun onDismissed(ctx: Context) {
        val p = prefs(ctx)
        val today = dayKey(System.currentTimeMillis())
        val count = if (p.getString("dismissDay", null) == today) p.getInt("dismissCount", 0) else 0
        p.edit()
            .putString("dismissDay", today)
            .putInt("dismissCount", count + 1)
            .putLong("dismissedAt", System.currentTimeMillis())
            .remove("shown")
            .apply()
    }

    /**
     * Brings the notification up to date and sets the next tick. Shown if
     * it is missing and the swipe cool-down is over; updated in place only
     * if what it says changed.
     */
    fun refresh(ctx: Context, fromBoot: Boolean) {
        val entry = current(ctx)
        if (entry == null) {
            manager(ctx).cancel(NOTIFICATION_ID)
            alarms(ctx).cancel(tickIntent(ctx))
            return
        }
        val p = prefs(ctx)
        val signature = "${entry.title}\n${entry.body}"
        val active = isActive(ctx)
        when {
            active && p.getString("shown", null) == signature -> Unit
            active -> post(ctx, entry, signature)
            mayReturn(ctx, entry, fromBoot) -> post(ctx, entry, signature)
        }
        scheduleTick(ctx)
    }

    private fun mayReturn(ctx: Context, entry: Entry, fromBoot: Boolean): Boolean {
        val p = prefs(ctx)
        val now = System.currentTimeMillis()
        val dismissedAt = p.getLong("dismissedAt", 0L)
        if (dismissedAt == 0L) return true
        // Swiped away: during the night it waits for the morning entry.
        if (entry.quiet && !fromBoot) return false
        val count = if (p.getString("dismissDay", null) == dayKey(now)) p.getInt("dismissCount", 1) else 1
        val cooldown = minOf(FIRST_COOLDOWN_MS shl (count - 1).coerceIn(0, 4), MAX_COOLDOWN_MS)
        return now - dismissedAt >= cooldown
    }

    /** The plan entry in force now: the latest one whose time has come. */
    private fun current(ctx: Context): Entry? {
        val raw = prefs(ctx).getString("plan", null) ?: return null
        val now = System.currentTimeMillis()
        return try {
            val arr = JSONArray(raw)
            var best: Entry? = null
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val e = Entry(o.getLong("at"), o.getString("title"), o.optString("body"), o.optBoolean("quiet"))
                if (e.at <= now && (best == null || e.at > best.at)) best = e
            }
            // Not opened for a long time: what it planned is out of date.
            if (best != null && arr.length() > 0) {
                val last = arr.getJSONObject(arr.length() - 1).getLong("at")
                if (now - last > STALE_MS) {
                    best = Entry(now, "CruDoc", "Open CruDoc to see today's clinic", false)
                }
            }
            best ?: if (arr.length() > 0) {
                val o = arr.getJSONObject(0)
                Entry(o.getLong("at"), o.getString("title"), o.optString("body"), o.optBoolean("quiet"))
            } else null
        } catch (e: Exception) {
            null
        }
    }

    private fun post(ctx: Context, entry: Entry, signature: String) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ctx.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) return
        ensureChannel(ctx)
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        val open = launch?.let {
            PendingIntent.getActivity(ctx, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val dismissed = PendingIntent.getBroadcast(
            ctx, 1,
            Intent(ctx, StandingNoticeReceiver::class.java).setAction(ACTION_DISMISSED),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // The lock screen shows only this; the details need an unlock.
        val public = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("CruDoc")
            .setContentText("Today at the clinic")
            .build()
        val n = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(entry.title)
            .setContentText(entry.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(entry.body))
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
            .setAutoCancel(false)
            .setContentIntent(open)
            .setDeleteIntent(dismissed)
            .build()
        try {
            manager(ctx).notify(NOTIFICATION_ID, n)
            prefs(ctx).edit().putString("shown", signature).apply()
        } catch (e: SecurityException) {
            // Notifications turned off for the app.
        }
    }

    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val m = manager(ctx)
        if (m.getNotificationChannel(CHANNEL) != null) return
        m.createNotificationChannel(
            NotificationChannel(CHANNEL, "Today at the clinic", NotificationManager.IMPORTANCE_LOW).apply {
                description = "One quiet card with what's next. Never buzzes."
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            },
        )
    }

    private fun isActive(ctx: Context): Boolean = try {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            manager(ctx).activeNotifications.any { it.id == NOTIFICATION_ID }
    } catch (e: Exception) {
        false
    }

    private fun scheduleTick(ctx: Context) {
        val now = System.currentTimeMillis()
        // On the quarter hour, so it lines up with the plan's entries.
        val next = (now / TICK_MS + 1) * TICK_MS
        try {
            alarms(ctx).set(AlarmManager.RTC, next, tickIntent(ctx))
        } catch (e: Exception) {
            // Alarm limits reached: the next app start sets it again.
        }
    }

    private fun tickIntent(ctx: Context): PendingIntent = PendingIntent.getBroadcast(
        ctx, 0,
        Intent(ctx, StandingNoticeReceiver::class.java).setAction(ACTION_TICK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun manager(ctx: Context) =
        ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun alarms(ctx: Context) = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun dayKey(ms: Long): String {
        val c = Calendar.getInstance().apply { timeInMillis = ms }
        return "${c.get(Calendar.YEAR)}-${c.get(Calendar.DAY_OF_YEAR)}"
    }
}

/** Ticks, swipes, restarts and app updates for [StandingNotice]. */
class StandingNoticeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            StandingNotice.ACTION_DISMISSED -> StandingNotice.onDismissed(context)
            StandingNotice.ACTION_TICK -> StandingNotice.refresh(context, fromBoot = false)
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.intent.action.QUICKBOOT_POWERON",
            -> StandingNotice.refresh(context, fromBoot = true)
        }
        // The home-screen widgets ride the same ticks ("late", a new day).
        try {
            CruWidgets.refreshAll(context)
        } catch (e: Exception) {
            // Never at the notification's expense.
        }
    }
}
