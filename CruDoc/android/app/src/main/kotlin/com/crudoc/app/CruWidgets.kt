package com.crudoc.app

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * The four home-screen widgets (the Dart side is the `crudoc/widgets`
 * channel). The app may not run for days, so every "today", "next" and
 * "late" is decided by the phone's clock at the moment of drawing.
 */
object CruWidgets {
    private const val EXTRA_ACTION = "com.crudoc.app.widget.ACTION"
    private const val HALF_HOUR_MS = 30 * 60 * 1000L

    /** Hears a tap while the app is running. */
    var listener: ((String) -> Unit)? = null

    /** One thread, so a sign-out can never be overtaken by an older update. */
    private val io = Executors.newSingleThreadExecutor()

    private val providers = linkedMapOf<String, Class<out CruWidgetProvider>>(
        "today" to TodayWidget::class.java,
        "next" to NextWidget::class.java,
        "actions" to ActionsWidget::class.java,
        "money" to MoneyWidget::class.java,
    )

    // ---- Channel and taps -------------------------------------------------

    /** Registers the channel. Returns the listener, to hand back to [detach]. */
    fun attach(activity: Activity, messenger: BinaryMessenger): (String) -> Unit {
        val app = activity.applicationContext
        val channel = MethodChannel(messenger, "crudoc/widgets")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setData" -> {
                    val json = call.argument<String>("json") ?: ""
                    io.execute {
                        CruWidgetStore.write(app, json)
                        refreshSafely(app)
                    }
                    result.success(null)
                }
                "setPlant" -> {
                    val png = call.argument<ByteArray>("png")
                    io.execute {
                        if (png != null) CruWidgetScene.savePlant(app, png)
                        refreshSafely(app)
                    }
                    result.success(null)
                }
                "clear" -> {
                    io.execute {
                        CruWidgetStore.delete(app)
                        refreshSafely(app)
                    }
                    result.success(null)
                }
                "takeAction" -> result.success(takeAction(activity.intent))
                "canPin" -> result.success(canPin(app))
                "pin" -> result.success(pin(app, call.argument<String>("kind")))
                else -> result.notImplemented()
            }
        }
        val heard: (String) -> Unit = { channel.invokeMethod("action", it) }
        listener = heard
        return heard
    }

    /** Leaves a newer engine's listener alone. */
    fun detach(heard: ((String) -> Unit)?) {
        if (listener === heard) listener = null
    }

    /** A tap that reached the running activity. */
    fun onNewIntent(activity: Activity, intent: Intent) {
        val action = intent.getStringExtra(EXTRA_ACTION) ?: return
        val heard = listener
        if (heard == null) {
            // Kept for takeAction.
            activity.intent = intent
        } else {
            intent.removeExtra(EXTRA_ACTION)
            heard(action)
        }
    }

    /** The tap that started the app, once. Not one replayed from Recents. */
    private fun takeAction(intent: Intent?): String? {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val action = intent.getStringExtra(EXTRA_ACTION)
        intent.removeExtra(EXTRA_ACTION)
        return action
    }

    private fun canPin(ctx: Context) = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        AppWidgetManager.getInstance(ctx).isRequestPinAppWidgetSupported

    private fun pin(ctx: Context, kind: String?): Boolean {
        val provider = providers[kind] ?: return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !canPin(ctx)) return false
        return try {
            AppWidgetManager.getInstance(ctx).requestPinAppWidget(ComponentName(ctx, provider), null, null)
        } catch (e: Exception) {
            false
        }
    }

    /** Never sets intent data: Flutter would read it as a deep link. */
    private fun tap(ctx: Context, action: String): PendingIntent = PendingIntent.getActivity(
        ctx, 0,
        Intent(ctx, MainActivity::class.java)
            .setAction("com.crudoc.app.widget:$action")
            .putExtra(EXTRA_ACTION, action)
            // Clear top: with a scanner or file picker open over the app, the tap
            // goes to the app underneath, never to a second copy of it.
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            ),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun outside(ctx: Context, intent: Intent): PendingIntent = PendingIntent.getActivity(
        ctx, 0, intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    // ---- Drawing ----------------------------------------------------------

    /** Redraws every placed widget. Costs next to nothing when there is none. */
    fun refreshAll(ctx: Context) {
        val manager = AppWidgetManager.getInstance(ctx) ?: return
        val placed = providers.mapValues { manager.getAppWidgetIds(ComponentName(ctx, it.value)) }
        if (placed.values.all { it.isEmpty() }) return
        val data = CruWidgetStore.read(ctx)
        placed.forEach { (kind, ids) -> ids.forEach { draw(ctx, manager, it, kind, data) } }
    }

    private fun refreshSafely(ctx: Context) {
        try {
            refreshAll(ctx)
        } catch (e: Exception) {
            // The launcher redraws on its own half-hour tick.
        }
    }

    /** A widget's current size in dp, and the person's font scale. */
    private class Size(val width: Int, val height: Int, val scale: Float)

    fun draw(ctx: Context, manager: AppWidgetManager, id: Int, kind: String, data: WidgetData?) {
        val o = manager.getAppWidgetOptions(id)
        val portrait = ctx.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        fun dp(key: String, fallback: Int) = o.getInt(key).takeIf { it > 0 } ?: fallback
        val wide = kind == "today" || kind == "actions"
        val size = Size(
            dp(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH else AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, if (wide) 250 else 160),
            dp(if (portrait) AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT else AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, if (kind == "actions") 90 else 160),
            ctx.resources.configuration.fontScale,
        )
        val now = System.currentTimeMillis()
        val views = when {
            data == null -> message(ctx, R.string.widget_sign_in, size, now)
            kind == "actions" -> actions(ctx, data, size, now)
            kind == "money" -> money(ctx, data, size, now)
            !data.schedule -> message(ctx, R.string.widget_no_schedule, size, now)
            kind == "today" -> today(ctx, data, size, now)
            else -> next(ctx, data, size, now)
        }
        manager.updateAppWidget(id, views)
    }

    private fun views(ctx: Context, layout: Int) = RemoteViews(ctx.packageName, layout)

    private fun RemoteViews.show(id: Int, visible: Boolean) =
        setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

    private fun RemoteViews.line(id: Int, text: CharSequence?) {
        show(id, text != null)
        if (text != null) setTextViewText(id, text)
    }

    /** Signed out, nothing booked, or something this person may not see. */
    private fun message(ctx: Context, text: Int, size: Size, now: Long, title: String? = null, book: Boolean = false, across: Boolean = false): RemoteViews {
        val v = views(ctx, R.layout.widget_message)
        v.setImageViewBitmap(R.id.w_scene, CruWidgetScene.message(ctx, size.width, size.height, now, across))
        v.line(R.id.w_title, title)
        v.setTextViewText(R.id.w_message, ctx.getString(text))
        v.show(R.id.w_book, book)
        if (book) v.setOnClickPendingIntent(R.id.w_book, tap(ctx, "do:book"))
        v.setOnClickPendingIntent(android.R.id.background, tap(ctx, "open"))
        return v
    }

    private fun today(ctx: Context, data: WidgetData, size: Size, now: Long): RemoteViews {
        val todayStart = dayStart(now)
        val tomorrow = dayStart(now, 1)
        val byDay = data.rows.groupBy { dayStart(it.at) }
        val todays = byDay[todayStart].orEmpty()
        val todayStillMatters = todays.any { it.state != "missed" } &&
            (todays.any { it.open } || Calendar.getInstance().apply { timeInMillis = now }.get(Calendar.HOUR_OF_DAY) < 20)
        val day = if (todayStillMatters) {
            todayStart
        } else {
            byDay.keys.filter { key -> key > todayStart && byDay.getValue(key).any { it.state != "missed" } }.minOrNull()
                ?: todayStart
        }
        val isToday = day == todayStart
        val rows = byDay[day].orEmpty()
        // With the doctor, then waiting (next in call order first), booked, skipped.
        val open = rows.filter { it.open }.sortedWith(
            compareBy<WidgetRow> {
                when {
                    it.state == "now" -> 0
                    it.state == "waiting" -> if (it.id == data.nextId) 1 else 2
                    it.state == "booked" -> 3
                    else -> 4
                }
            }.thenBy { it.at },
        )
        val seen = rows.count { it.state == "done" }
        val total = seen + open.size

        // Too narrow for a name beside its pill: the ring and the second line
        // say it instead.
        val narrow = size.width < 240 * size.scale

        val title = when (day) {
            todayStart -> ctx.getString(R.string.widget_today)
            tomorrow -> ctx.getString(R.string.widget_tomorrow)
            else -> format("EEE, d MMM", day)
        }
        if (open.isEmpty()) {
            // Only with room for the words above it.
            val book = seen == 0 && size.height >= 100 + 40 * size.scale && data.actions.any { it.first == "book" }
            val text = if (seen > 0) R.string.widget_all_seen else R.string.widget_empty_day
            return message(ctx, text, size, now, title, book).apply {
                setOnClickPendingIntent(android.R.id.background, tap(ctx, "schedule"))
            }
        }
        val v = views(ctx, R.layout.widget_today)
        v.setImageViewBitmap(R.id.w_scene, CruWidgetScene.list(ctx, size.width, size.height, now))
        v.setTextViewText(R.id.w_title, title)
        v.line(
            R.id.w_status,
            when {
                total == 0 || narrow && isToday -> null
                isToday -> ctx.getString(R.string.widget_seen, seen, total)
                total == 1 -> ctx.getString(R.string.widget_one_patient)
                else -> ctx.getString(R.string.widget_patients, total)
            },
        )
        v.show(R.id.w_ring, isToday && total > 0)
        if (isToday && total > 0) {
            v.setImageViewBitmap(R.id.w_ring_track, ring(ctx, 1f))
            v.setImageViewBitmap(R.id.w_ring_arc, ring(ctx, seen.toFloat() / total, ctx.getColor(R.color.widget_accent) to ctx.getColor(R.color.widget_treat_light)))
            v.setContentDescription(R.id.w_ring, ctx.getString(R.string.widget_progress))
        }
        val updated = updated(ctx, data, now)
        v.line(R.id.w_updated, updated)

        v.removeAllViews(R.id.w_rows)
        val rowHeight = maxOf(44f, 36 * size.scale + 4)
        var room = size.height - 32 - maxOf(24f, 20 * size.scale) - 4
        if (updated != null) room -= 14 * size.scale
        // The rest of the day is in the count above ("4 of 12 seen").
        val fit = maxOf(1, (room / rowHeight).toInt())
        open.take(fit).forEach { v.addView(R.id.w_rows, row(ctx, it, isToday, narrow, now)) }
        v.setOnClickPendingIntent(android.R.id.background, tap(ctx, "schedule"))
        return v
    }

    private fun row(ctx: Context, r: WidgetRow, isToday: Boolean, narrow: Boolean, now: Long): RemoteViews {
        val v = views(ctx, R.layout.widget_row)
        val late = r.state == "booked" && isToday && r.at < now
        val state = when {
            r.state == "now" -> R.string.widget_with_you
            r.state == "waiting" -> R.string.widget_waiting
            late -> R.string.widget_late
            else -> null
        }
        v.setTextViewText(R.id.w_time, format("h:mm", r.at))
        v.setTextViewText(R.id.w_ampm, format("a", r.at))
        v.setTextViewText(R.id.w_name, r.name)
        v.line(R.id.w_detail, if (narrow && state != null) ctx.getString(state) else r.detail)
        v.setInt(
            R.id.w_bar, "setBackgroundResource",
            when {
                r.state == "now" -> R.drawable.widget_bar_now
                r.state == "waiting" -> R.drawable.widget_bar_waiting
                late -> R.drawable.widget_bar_late
                else -> R.drawable.widget_bar_booked
            },
        )
        v.show(R.id.w_pill_now, !narrow && r.state == "now")
        v.show(R.id.w_pill_waiting, !narrow && r.state == "waiting")
        v.show(R.id.w_pill_late, !narrow && late)
        v.setOnClickPendingIntent(R.id.w_row, tap(ctx, open(r)))
        return v
    }

    private fun open(r: WidgetRow) = r.patientId?.let { "patient:$it" } ?: "schedule"

    private fun next(ctx: Context, data: WidgetData, size: Size, now: Long): RemoteViews {
        val today = dayStart(now)
        val rows = data.rows.sortedBy { it.at }
        val withYou = rows.firstOrNull { it.state == "now" && dayStart(it.at) == today }
        val next = rows.firstOrNull { it.id == data.nextId && it.state == "waiting" && dayStart(it.at) == today }
            ?: rows.lastOrNull {
                it.state == "booked" && dayStart(it.at) == today && it.at <= now && now - it.at <= HALF_HOUR_MS
            }
            ?: rows.firstOrNull { it.state == "booked" && it.at >= now }
        val r = next ?: withYou
            ?: return message(ctx, R.string.widget_no_one_next, size, now, across = true).apply {
                setOnClickPendingIntent(android.R.id.background, tap(ctx, "schedule"))
            }
        val v = views(ctx, R.layout.widget_next)
        v.setImageViewBitmap(R.id.w_scene, CruWidgetScene.sky(ctx, size.width, size.height, now))

        // At the smallest size when they are due matters more than the buttons.
        v.show(R.id.w_buttons, size.height >= 72 + 46 * size.scale)
        val tall = size.height >= 150 * size.scale
        // Always set both: a resize redraws over the views already there.
        val short = size.height < 140 * size.scale
        val pad = px(ctx, if (short) 12 else 16)
        v.setViewPadding(R.id.w_content, pad, pad, pad, pad)
        v.show(R.id.w_head, !short || next == null)
        v.setTextViewText(R.id.w_label, ctx.getString(if (next != null) R.string.widget_label_next else R.string.widget_with_you))
        v.line(
            R.id.w_with,
            if (next != null && withYou != null && size.width >= 250) {
                ctx.getString(R.string.widget_with_you_name, withYou.name)
            } else {
                null
            },
        )
        v.setTextViewText(R.id.w_name, r.name)
        v.setInt(R.id.w_name, "setMaxLines", if (size.height >= 170 * size.scale) 2 else 1)
        val clock = format("h:mm a", r.at)
        v.setTextViewText(
            R.id.w_time,
            when {
                r.state == "waiting" && r.since != null -> ctx.getString(R.string.widget_here_since, format("h:mm", r.since))
                dayStart(r.at) == today -> clock
                dayStart(r.at) == dayStart(now, 1) -> "${ctx.getString(R.string.widget_tomorrow)}, $clock"
                else -> "${format("EEE", r.at)}, $clock"
            },
        )
        v.line(R.id.w_detail, if (tall) r.detail else null)

        val narrow = size.width < 200
        fun button(button: Int, wide: Int, round: Int, intent: Intent?) {
            v.show(button, intent != null)
            v.show(wide, !narrow)
            v.show(round, narrow)
            if (intent != null) v.setOnClickPendingIntent(button, outside(ctx, intent))
        }
        button(
            R.id.w_call, R.id.w_call_wide, R.id.w_call_round,
            r.phone?.let { Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", it, null)) },
        )
        button(
            R.id.w_directions, R.id.w_directions_wide, R.id.w_directions_round,
            r.maps?.let { Intent(Intent.ACTION_VIEW, Uri.parse(it)) },
        )
        v.setOnClickPendingIntent(android.R.id.background, tap(ctx, open(r)))
        return v
    }

    /** Each action's glyph and tile colour. */
    private val actionLooks = mapOf(
        "checkin" to (R.drawable.ic_w_checkin to R.drawable.widget_tile_treat),
        "scan" to (R.drawable.ic_w_scan to R.drawable.widget_tile_safety),
        "book" to (R.drawable.ic_w_book to R.drawable.widget_tile_story),
        "patient" to (R.drawable.ic_w_patient to R.drawable.widget_tile_health),
        "payment" to (R.drawable.ic_w_payment to R.drawable.widget_tile_nerves),
        "invoice" to (R.drawable.ic_w_invoice to R.drawable.widget_tile_range),
        "dictate" to (R.drawable.ic_w_dictate to R.drawable.widget_tile_opinion),
        "medicine" to (R.drawable.ic_w_medicine to R.drawable.widget_tile_treat),
    )

    private fun actions(ctx: Context, data: WidgetData, size: Size, now: Long): RemoteViews {
        val shown = data.actions.filter { it.first in actionLooks }.take(8)
        if (shown.isEmpty()) return message(ctx, R.string.widget_label_actions, size, now)
        val v = views(ctx, R.layout.widget_actions)
        v.setImageViewBitmap(R.id.w_scene, CruWidgetScene.tiles(ctx, size.width, size.height, now))
        val labels = size.height >= 80
        val two = size.height >= 170 && shown.size > 4
        v.show(R.id.w_tiles_2, two)
        v.removeAllViews(R.id.w_tiles_1)
        v.removeAllViews(R.id.w_tiles_2)
        for (slot in 0 until if (two) 8 else 4) {
            val action = shown.getOrNull(slot)
            // A short first row spreads out; the second keeps its four columns.
            if (action == null && slot < 4) continue
            val tile = views(ctx, R.layout.widget_tile)
            if (action == null) {
                tile.setViewVisibility(R.id.w_tile, View.INVISIBLE)
            } else {
                val (id, label) = action
                val (icon, colour) = actionLooks.getValue(id)
                tile.setImageViewResource(R.id.w_icon, icon)
                tile.setInt(R.id.w_icon, "setBackgroundResource", colour)
                tile.setTextViewText(R.id.w_tile_label, label)
                tile.show(R.id.w_tile_label, labels)
                tile.setContentDescription(R.id.w_tile, label)
                tile.setOnClickPendingIntent(R.id.w_tile, tap(ctx, "do:$id"))
            }
            v.addView(if (slot < 4) R.id.w_tiles_1 else R.id.w_tiles_2, tile)
        }
        v.setOnClickPendingIntent(android.R.id.background, tap(ctx, "open"))
        return v
    }

    private val dayViews = intArrayOf(
        R.id.w_day_0, R.id.w_day_1, R.id.w_day_2, R.id.w_day_3, R.id.w_day_4, R.id.w_day_5, R.id.w_day_6,
    )

    private fun money(ctx: Context, data: WidgetData, size: Size, now: Long): RemoteViews {
        val money = data.money
        if (money == null) {
            return message(ctx, R.string.widget_no_money, size, now).apply {
                setOnClickPendingIntent(android.R.id.background, tap(ctx, "revenue"))
            }
        }
        val v = views(ctx, R.layout.widget_money)
        v.setImageViewBitmap(R.id.w_scene, CruWidgetScene.money(ctx, size.width, size.height, now))
        val isToday = money.day == format("yyyy-MM-dd", now)
        val date = parseDay(money.day)
        v.setTextViewText(
            R.id.w_label,
            when {
                isToday -> ctx.getString(R.string.widget_collected_today)
                money.day == format("yyyy-MM-dd", dayStart(now, -1)) -> ctx.getString(R.string.widget_collected_yesterday)
                else -> ctx.getString(R.string.widget_collected_on, date?.let { format("d MMM", it) } ?: money.day)
            },
        )
        v.setTextViewText(R.id.w_amount, rupees(money.today))
        val diff = money.today - money.lastWeek
        val compare = if (!isToday || date == null || (money.today == 0.0 && money.lastWeek == 0.0)) {
            null
        } else {
            val weekday = format("EEE", date)
            when {
                diff.roundToLong() == 0L -> ctx.getString(R.string.widget_same_as, weekday)
                diff > 0 -> ctx.getString(R.string.widget_more_than, rupees(diff), weekday)
                else -> ctx.getString(R.string.widget_less_than, rupees(-diff), weekday)
            }
        }
        v.line(R.id.w_compare, compare)
        val updated = updated(ctx, data, now)
        v.line(R.id.w_updated, updated)

        val letters = size.height >= 170 * size.scale
        var chart = size.height - 32 - 8 - (16 + 34) * size.scale
        if (compare != null) chart -= 20 * size.scale
        if (updated != null) chart -= 18 * size.scale
        if (letters) chart -= 4 + 14 * size.scale
        val bars = money.days.takeLast(7)
        val showChart = chart >= 16 && bars.isNotEmpty()
        // INVISIBLE keeps its share of the height, so the text stays at the top.
        v.setViewVisibility(R.id.w_chart, if (showChart) View.VISIBLE else View.INVISIBLE)
        v.show(R.id.w_days, showChart && letters)
        if (showChart) {
            val amounts = bars.map { it.second }
            v.setImageViewBitmap(R.id.w_bars, barChart(ctx, amounts, size.width - 32, chart.toInt(), last = false))
            v.setImageViewBitmap(R.id.w_bar_last, barChart(ctx, amounts, size.width - 32, chart.toInt(), last = true))
            dayViews.forEachIndexed { i, id ->
                val day = bars.getOrNull(i)?.let { parseDay(it.first) }
                v.setTextViewText(id, day?.let { format("EEEEE", it) } ?: "")
            }
        }
        v.setOnClickPendingIntent(android.R.id.background, tap(ctx, "revenue"))
        return v
    }

    // ---- Pictures ---------------------------------------------------------
    // Small shapes; the scenes are in CruWidgetScene. White ones are tinted by
    // the layout, so a change of theme applies without a redraw.

    private fun px(ctx: Context, dp: Int) = (dp * ctx.resources.displayMetrics.density).roundToInt()

    /** The first [fraction] of the 24dp progress ring, from 12 o'clock. */
    private fun ring(ctx: Context, fraction: Float, colours: Pair<Int, Int>? = null): Bitmap {
        val side = px(ctx, 24)
        val stroke = px(ctx, 3).toFloat()
        val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.STROKE
            strokeWidth = stroke
            strokeCap = Paint.Cap.ROUND
            if (colours != null) shader = LinearGradient(0f, 0f, 0f, side.toFloat(), colours.first, colours.second, Shader.TileMode.CLAMP)
        }
        val box = RectF(stroke / 2, stroke / 2, side - stroke / 2, side - stroke / 2)
        if (fraction > 0f) Canvas(bitmap).drawArc(box, -90f, 360f * fraction, false, paint)
        return bitmap
    }

    /** Seven bars: either the six earlier ones or only the last. */
    private fun barChart(ctx: Context, amounts: List<Double>, widthDp: Int, heightDp: Int, last: Boolean): Bitmap {
        // Capped density: a widget's bitmaps must stay small.
        val d = minOf(ctx.resources.displayMetrics.density, 2f)
        val width = (widthDp.coerceIn(56, 400) * d).toInt()
        val height = (heightDp.coerceIn(16, 240) * d).toInt()
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
        val top = maxOf(1.0, amounts.maxOf { abs(it) })
        // Seven equal columns, so the day letters below line up.
        val slot = width / 7f
        val radius = minOf(4 * d, slot * 0.35f)
        amounts.forEachIndexed { i, amount ->
            if ((i == amounts.lastIndex) != last) return@forEachIndexed
            val tall = maxOf(2 * d, (maxOf(0.0, amount) / top * height).toFloat())
            val left = i * slot + slot * 0.15f
            // Runs past the bottom edge, so only the top corners are round.
            canvas.drawRoundRect(RectF(left, height - tall, left + slot * 0.7f, height + radius), radius, radius, paint)
        }
        return bitmap
    }

    // ---- Words ------------------------------------------------------------

    private fun format(pattern: String, ms: Long): String =
        SimpleDateFormat(pattern, Locale.ENGLISH).format(Date(ms))

    private fun parseDay(day: String): Long? = try {
        SimpleDateFormat("yyyy-MM-dd", Locale.ENGLISH).parse(day)?.time
    } catch (e: Exception) {
        null
    }

    /** Midnight at the start of the day holding [ms], [plus] days on. */
    private fun dayStart(ms: Long, plus: Int = 0): Long = Calendar.getInstance().run {
        timeInMillis = ms
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
        add(Calendar.DAY_OF_MONTH, plus)
        timeInMillis
    }

    /** Said only when the data is from before today, so it is never taken as live. */
    private fun updated(ctx: Context, data: WidgetData, now: Long): String? {
        if (data.updatedAt >= dayStart(now)) return null
        // A week or more old, a weekday would be ambiguous.
        val pattern = if (data.updatedAt >= dayStart(now, -6)) "EEE, h:mm a" else "d MMM, h:mm a"
        return ctx.getString(R.string.widget_updated, format(pattern, data.updatedAt))
    }

    /** ₹21,300 in Indian grouping; above ₹9,99,999 as ₹12.5L. */
    private fun rupees(amount: Double): String {
        val value = amount.roundToLong()
        val sign = if (value < 0) "-" else ""
        val n = abs(value)
        if (n > 999_999) {
            val lakhs = String.format(Locale.ENGLISH, "%.1f", n / 100_000.0).removeSuffix(".0")
            return "$sign₹${lakhs}L"
        }
        val digits = n.toString()
        if (digits.length <= 3) return "$sign₹$digits"
        val head = digits.dropLast(3).reversed().chunked(2).joinToString(",").reversed()
        return "$sign₹$head,${digits.takeLast(3)}"
    }
}

/** What the four widgets share: draw when asked, and after a resize. */
abstract class CruWidgetProvider(private val kind: String) : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        val data = CruWidgetStore.read(context)
        appWidgetIds.forEach { draw(context, appWidgetManager, it, data) }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) = draw(context, appWidgetManager, appWidgetId, CruWidgetStore.read(context))

    private fun draw(context: Context, manager: AppWidgetManager, id: Int, data: WidgetData?) {
        try {
            CruWidgets.draw(context, manager, id, kind, data)
        } catch (e: Exception) {
            // A widget that can't be drawn must not take the app down.
        }
    }
}

class TodayWidget : CruWidgetProvider("today")

class NextWidget : CruWidgetProvider("next")

class ActionsWidget : CruWidgetProvider("actions")

class MoneyWidget : CruWidgetProvider("money")
