package com.example.kazumi

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.SystemClock
import android.view.View
import io.flutter.plugin.common.MethodCall
import kotlin.math.min

/** Reuse the XR overlay for both modes. The middle 80% coincides with the
 * playback surface, including on the concentric cylinder. */
class TheaterOverlay(context: Context, private val onActive: (Boolean) -> Unit) : View(context) {
    private data class Bullet(
        val text: String, val color: Int, val type: String, val self: Boolean,
        val chat: Boolean, val line: Int, val start: Long, var width: Float,
    )

    private val active = ArrayList<Bullet>(96)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 35f
        strokeJoin = Paint.Join.ROUND
    }
    private val miSans by lazy {
        runCatching {
            Typeface.createFromAsset(context.assets, "flutter_assets/assets/fonts/MiSans-Regular.ttf")
        }.getOrDefault(Typeface.DEFAULT)
    }
    private var moving = false
    private var frozenAt = 0L
    private var resumedAt = 0L
    private var nextLine = 0
    private var floating = true
    private var massive = false
    private var opacity = 1f
    private var area = 1f
    private var lineHeight = 1.6f
    private var duration = 8000L
    private var hideTop = false
    private var hideBottom = false
    private var hideScroll = false
    var screenAspect = 16f / 9f
        set(value) {
            if (field == value) return
            field = value
            if (active.isNotEmpty()) invalidate()
        }

    // Flutter already scales duration for "follow playback speed". Stop this
    // clock on pause/buffering. Seeks and source changes explicitly clear it.
    private fun now() = frozenAt + if (moving) SystemClock.uptimeMillis() - resumedAt else 0L

    fun sync(state: MethodCall) {
        val playing = state.argument<Boolean>("playing") == true &&
            state.argument<Boolean>("buffering") != true
        if (moving != playing) {
            frozenAt = now()
            resumedAt = SystemClock.uptimeMillis()
            moving = playing
            if (moving && active.isNotEmpty()) postInvalidateOnAnimation()
        }
        floating = state.argument<Boolean>("floating") == true
        if (state.argument<Boolean>("danmaku") != true) clear()
    }

    fun style(call: MethodCall) {
        fun number(key: String) = requireNotNull(call.argument<Number>(key)).toFloat()
        val size = number("size").coerceIn(16f, 88f)
        val weight = number("weight").toInt().coerceIn(100, 900)
        val family = if (call.argument<Boolean>("systemFont") == true) Typeface.DEFAULT else miSans
        val face = Typeface.create(family, weight, false)
        if (paint.textSize != size || paint.typeface != face) {
            paint.textSize = size
            paint.typeface = face
            for (bullet in active) bullet.width = paint.measureText(bullet.text)
        }
        paint.strokeWidth = number("stroke").coerceIn(0f, 8f)
        opacity = number("opacity").coerceIn(0f, 1f)
        area = number("area").coerceIn(0f, 1f)
        lineHeight = number("height").coerceIn(.1f, 3f)
        massive = call.argument<Boolean>("massive") == true
        hideScroll = call.argument<Boolean>("hideScroll") == true
        hideTop = call.argument<Boolean>("hideTop") == true
        hideBottom = call.argument<Boolean>("hideBottom") == true
        val nextDuration = (number("seconds") * 1000).toLong().coerceIn(250, 120000)
        if (nextDuration != duration) {
            val time = now()
            for (i in active.indices) {
                val item = active[i]
                active[i] = item.copy(start = time - (time - item.start) * nextDuration / duration)
            }
            duration = nextDuration
        }
        if (active.isNotEmpty()) invalidate()
    }

    fun clear() {
        nextLine = 0
        if (active.isEmpty()) return
        active.clear()
        onActive(false)
        invalidate()
    }

    private val pitch get() = paint.textSize * lineHeight
    private val lanes get() = if (area <= 0f) 0 else
        (area * height / pitch).toInt().coerceIn(1, 96)
    private val span get() = height * screenAspect * if (floating) 1.25f else 1f

    private fun hidden(type: String) = when (type) {
        "top" -> hideTop
        "bottom" -> hideBottom
        else -> hideScroll
    }

    private fun chooseLane(type: String, width: Float, time: Long, count: Int): Int {
        // Avoid overtaking a shorter line before it leaves the screen.
        for (offset in 0 until count) {
            val line = (nextLine + offset) % count
            if (!massive && active.any { other ->
                    if (other.line != line || other.type != type) false
                    else if (type != "scroll") true
                    else {
                        val length = maxOf(width, other.width)
                        (time - other.start) * (span + length) < (length + 12f) * duration
                    }
                }) continue
            nextLine = (line + 1) % count
            return line
        }
        return -1
    }

    fun add(items: List<*>) {
        val count = lanes
        if (count == 0 || active.size >= 96) return
        val time = now()
        val before = active.size
        for (raw in items) {
            if (active.size >= 96) break
            val data = raw as? Map<*, *> ?: continue
            val text = (data["text"] as? String)?.take(160) ?: continue
            val type = data["type"] as? String ?: continue
            val chat = data["chat"] == true
            if (text.isBlank() || (!chat && hidden(type))) continue
            val color = (data["color"] as? Number)?.toInt() ?: Color.WHITE
            val width = paint.measureText(text)
            val line = chooseLane(type, width, time, count)
            if (line >= 0) active.add(Bullet(text, color, type, data["self"] == true, chat, line, time, width))
        }
        if (before == active.size) return
        if (before == 0) onActive(true)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        if (active.isEmpty()) return
        val time = now()
        active.removeAll { time - it.start >= duration || it.line >= lanes || (!it.chat && hidden(it.type)) }
        if (active.isEmpty()) {
            onActive(false)
            return
        }
        val logicalWidth = height * 1.25f * screenAspect
        val range = span
        canvas.save()
        canvas.scale(width / logicalWidth, 1f)
        canvas.translate((logicalWidth - range) * .5f, 0f)
        if (!floating) canvas.clipRect(0f, 0f, range, height.toFloat())
        for (i in active.indices) {
            val bullet = active[i]
            val t = ((time - bullet.start).toFloat() / duration).coerceIn(0f, 1f)
            val x = if (bullet.type == "scroll") range - (range + bullet.width) * t
                else (range - bullet.width) * .5f
            val offset = bullet.line * pitch
            val y = if (bullet.type == "bottom") height - paint.descent() - offset - 5f
                else paint.textSize + 5f + offset
            val fade = if (floating) min(1f, min(t, 1f - t) * 9) else 1f
            val alpha = (255 * opacity * fade).toInt()
            if (paint.strokeWidth > 0f) {
                paint.style = Paint.Style.STROKE
                paint.color = if (bullet.color == Color.BLACK) Color.WHITE else Color.BLACK
                paint.alpha = alpha
                canvas.drawText(bullet.text, x, y, paint)
            }
            paint.style = Paint.Style.FILL
            paint.color = bullet.color
            paint.alpha = alpha
            canvas.drawText(bullet.text, x, y, paint)
            if (bullet.self) canvas.drawLine(x, y + 4f, x + bullet.width, y + 4f, paint)
        }
        canvas.restore()
        if (moving) postInvalidateOnAnimation()
    }
}
