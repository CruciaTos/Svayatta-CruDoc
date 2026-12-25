package com.crudoc.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import java.io.File
import java.lang.ref.SoftReference
import java.util.Calendar

/**
 * The pictures behind the widgets: the light outside at this hour, with the
 * leaves of the person's own money plant (drawn by the app, see
 * plantSprigsPng), arranged differently on each widget. On the sky the words
 * sit at the top, so it is always the darkest part.
 */
object CruWidgetScene {
    private class Sky(val hour: Float, val dark: Int, val bright: Int)

    private val day = listOf(
        Sky(0f, 0xFF0B1038.toInt(), 0xFF2F3A8C.toInt()),
        Sky(5f, 0xFF0B1038.toInt(), 0xFF2F3A8C.toInt()),
        Sky(6.3f, 0xFF3A3F96.toInt(), 0xFFF08A6B.toInt()),
        Sky(8.5f, 0xFF1D55C9.toInt(), 0xFF46BFE0.toInt()),
        Sky(13f, 0xFF1B4FCB.toInt(), 0xFF3FB4EE.toInt()),
        Sky(16.5f, 0xFF2A4CBF.toInt(), 0xFFF0A65A.toInt()),
        Sky(18.4f, 0xFF3B3A92.toInt(), 0xFFF4795B.toInt()),
        Sky(19.6f, 0xFF1C1F5C.toInt(), 0xFF7A4B8E.toInt()),
        Sky(20.8f, 0xFF0B1038.toInt(), 0xFF2F3A8C.toInt()),
        Sky(24f, 0xFF0B1038.toInt(), 0xFF2F3A8C.toInt()),
    )

    private fun hour(now: Long) = Calendar.getInstance().run {
        timeInMillis = now
        get(Calendar.HOUR_OF_DAY) + get(Calendar.MINUTE) / 60f
    }

    private fun mix(a: Int, b: Int, t: Float): Int {
        fun part(shift: Int): Int {
            val from = a shr shift and 0xFF
            return (from + ((b shr shift and 0xFF) - from) * t).toInt() shl shift
        }
        return (0xFF shl 24) or part(16) or part(8) or part(0)
    }

    private fun alpha(color: Int, a: Float) = (color and 0xFFFFFF) or ((a * 255).toInt() shl 24)

    private fun skyAt(hour: Float): Sky {
        val after = day.first { it.hour >= hour }
        val before = day.last { it.hour <= hour }
        val t = if (after.hour == before.hour) 0f else (hour - before.hour) / (after.hour - before.hour)
        return Sky(hour, mix(before.dark, after.dark, t), mix(before.bright, after.bright, t))
    }

    /** Draws in dp on a rounded card. Capped: a widget's bitmaps must stay small. */
    private fun card(ctx: Context, width: Int, height: Int, paint: Canvas.(Float, Float) -> Unit): Bitmap {
        val density = ctx.resources.displayMetrics.density
        val w = width.coerceIn(60, 480).toFloat()
        val h = height.coerceIn(40, 480).toFloat()
        val d = minOf(density, 2f)
        val bitmap = Bitmap.createBitmap((w * d).toInt(), (h * d).toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.scale(d, d)
        canvas.paint(w, h)
        // Older launchers do not clip a widget to its corners.
        val r = ctx.resources.getDimension(R.dimen.widget_radius) / density
        val outside = Path().apply {
            fillType = Path.FillType.INVERSE_WINDING
            addRoundRect(RectF(0f, 0f, w, h), r, r, Path.Direction.CW)
        }
        canvas.drawPath(
            outside,
            Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) },
        )
        return bitmap
    }

    private fun fill(color: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }

    /** Where each piece is on the app's sheet of leaves, in dp (PlantSprig in Dart). */
    private enum class Sprig(val top: Float, val width: Float, val height: Float) {
        CORNER(0f, 150f, 170f), TRAIL(170f, 360f, 44f), HANGING(214f, 44f, 200f), CLIMBING(414f, 44f, 200f)
    }

    private const val SHEET_WIDTH = 360f

    private fun plantFile(ctx: Context) = File(ctx.noBackupFilesDir, "widget_plant.png")

    /** Read once, as every widget uses it several times; let go when memory is short. */
    private var sheet = SoftReference<Bitmap>(null)
    private var sheetSaved = 0L

    @Synchronized
    private fun sheet(ctx: Context): Bitmap? {
        val file = plantFile(ctx)
        val saved = file.lastModified()
        sheet.get()?.let { if (saved == sheetSaved) return it }
        return BitmapFactory.decodeFile(file.path)?.also {
            sheet = SoftReference(it)
            sheetSaved = saved
        }
    }

    fun savePlant(ctx: Context, png: ByteArray) {
        val tmp = File(ctx.noBackupFilesDir, "widget_plant.tmp")
        tmp.writeBytes(png)
        tmp.renameTo(plantFile(ctx))
    }

    /** Puts [sprig] on the card with its top left at ([x], [y]). [flip]: growing from the left. */
    private fun Canvas.leaves(ctx: Context, now: Long, sprig: Sprig, x: Float, y: Float, scale: Float, flip: Boolean = false) {
        val sheet = sheet(ctx) ?: return
        val per = sheet.width / SHEET_WIDTH
        val from = Rect(
            0, (sprig.top * per).toInt(), (sprig.width * per).toInt(), ((sprig.top + sprig.height) * per).toInt(),
        )
        // As on Home's desk, they dim with the room.
        val hour = hour(now)
        val night = maxOf((6.5f - hour) / 1.5f, (hour - 18.5f) / 2f).coerceIn(0f, 1f)
        val to = RectF(x, y, x + sprig.width * scale, y + sprig.height * scale)
        save()
        if (flip) scale(-1f, 1f, to.centerX(), 0f)
        drawBitmap(
            sheet, from, to,
            Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
                colorFilter = PorterDuffColorFilter(mix(Color.WHITE, 0xFFA7A5C0.toInt(), night), PorterDuff.Mode.MULTIPLY)
            },
        )
        restore()
    }

    /** The light of the hour, for white words: leaves fan out from the corner and run along the bottom. */
    fun sky(ctx: Context, width: Int, height: Int, now: Long): Bitmap = card(ctx, width, height) { w, h ->
        light(w, h, now)
        // Only the vine in the margin goes as high as the words.
        val scale = minOf(h * 0.8f / 170f, if (w < 250) 0.72f else 1f)
        leaves(ctx, now, Sprig.TRAIL, 0f, h - 34f, 0.8f, flip = true)
        leaves(ctx, now, Sprig.CORNER, w - 150f * scale, h - 170f * scale, scale)
    }

    /** The same light behind a few words: a vine right across, or leaves up the side too. */
    fun message(ctx: Context, width: Int, height: Int, now: Long, across: Boolean): Bitmap = card(ctx, width, height) { w, h ->
        light(w, h, now)
        if (across) {
            leaves(ctx, now, Sprig.TRAIL, w - 360f, h - 78f, 1f)
            leaves(ctx, now, Sprig.TRAIL, 0f, h - 36f, 1f, flip = true)
        } else {
            val scale = minOf(h * (if (w < 250) 0.6f else 0.95f) / 170f, 1.4f)
            leaves(ctx, now, Sprig.TRAIL, 0f, h - 38f, 1f, flip = true)
            leaves(ctx, now, Sprig.CORNER, w - 150f * scale, h - 170f * scale, scale)
        }
    }

    private fun Canvas.light(w: Float, h: Float, now: Long) {
        val sky = skyAt(hour(now))
        drawRect(0f, 0f, w, h, Paint().apply {
            shader = LinearGradient(
                0f, 0f, h * 0.12f, h, intArrayOf(sky.dark, mix(sky.dark, sky.bright, 0.28f), sky.bright),
                floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP,
            )
        })
    }

    /** A hint of the light, faint enough for dark or white words, over leaves that peek in along the bottom and the left. */
    fun list(ctx: Context, width: Int, height: Int, now: Long): Bitmap = card(ctx, width, height) { w, h ->
        val light = skyAt(hour(now)).bright
        drawRect(0f, 0f, w, h, Paint().apply {
            shader = LinearGradient(w, 0f, w * 0.35f, h, alpha(light, 0.34f), alpha(light, 0.04f), Shader.TileMode.CLAMP)
        })
        leaves(ctx, now, Sprig.TRAIL, 0f, h - 25f, 1f, flip = true)
        leaves(ctx, now, Sprig.CLIMBING, -13f, h - 200f * 0.7f, 0.7f, flip = true)
    }

    /** Leaves peeking in over the tiles, all along the top and a little down the right. */
    fun tiles(ctx: Context, width: Int, height: Int, now: Long): Bitmap = card(ctx, width, height) { w, _ ->
        leaves(ctx, now, Sprig.TRAIL, 0f, -18f, 0.8f, flip = true)
        leaves(ctx, now, Sprig.HANGING, w - 17f, -6f, 0.55f)
    }

    /** Emerald, with a coin catching the light under vines along the top and down the side. */
    fun money(ctx: Context, width: Int, height: Int, now: Long): Bitmap = card(ctx, width, height) { w, h ->
        drawRect(0f, 0f, w, h, Paint().apply {
            shader = LinearGradient(0f, 0f, w, h, 0xFF07564A.toInt(), 0xFF128C66.toInt(), Shader.TileMode.CLAMP)
        })
        drawCircle(w - 14f, 12f, 62f, fill(alpha(Color.WHITE, 0.05f)))
        drawCircle(w - 14f, 12f, 42f, fill(alpha(Color.WHITE, 0.06f)))
        leaves(ctx, now, Sprig.TRAIL, w - 360f * 0.7f, -18f, 0.7f)
        leaves(ctx, now, Sprig.HANGING, w - 20f, -4f, 0.7f)
        coin(w - 33f, 24f, 11f)
    }

    private fun Canvas.coin(x: Float, y: Float, r: Float) {
        drawCircle(x, y + 1.6f, r, fill(0xFFC98A12.toInt()))
        drawCircle(x, y, r, fill(0xFFFFCF52.toInt()))
        drawCircle(x, y, r * 0.78f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFE5A92B.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 1f
        })
        drawText("₹", x, y + r * 0.42f, fill(0xFF8A5A00.toInt()).apply {
            textSize = r * 1.15f
            textAlign = Paint.Align.CENTER
            isFakeBoldText = true
        })
    }
}
