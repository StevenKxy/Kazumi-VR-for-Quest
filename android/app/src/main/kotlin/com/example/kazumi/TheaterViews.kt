package com.example.kazumi

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Bitmap
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import io.flutter.plugin.common.MethodCall
import java.nio.ByteBuffer
import kotlin.math.min

class QuestSideView(
    context: Context,
    private val pointer: (Int, Float, Float, Long) -> Unit,
) : View(context) {
    private val full by lazy { Bitmap.createBitmap(720, 960, Bitmap.Config.ARGB_8888) }
    private val scrolling by lazy { Bitmap.createBitmap(360, 480, Bitmap.Config.ARGB_8888) }
    private var frame: Bitmap? = null
    private val bounds = android.graphics.Rect()
    private val filter = Paint(Paint.FILTER_BITMAP_FLAG)

    fun update(bytes: ByteBuffer) {
        val target = when (bytes.remaining()) {
            720 * 960 * 4 -> full
            360 * 480 * 4 -> scrolling
            else -> return
        }
        target.copyPixelsFromBuffer(bytes)
        frame = target
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val current = frame ?: return
        bounds.set(0, 0, width, height)
        canvas.drawBitmap(current, null, bounds, filter)
    }

    private var touching = false

    fun cancelTouch() {
        if (touching) pointer(MotionEvent.ACTION_CANCEL, 0f, 0f, SystemClock.uptimeMillis())
        touching = false
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (width <= 0 || height <= 0) return false
        if (TheaterActivity.current?.inputBlocked == true) return true
        if (event.actionMasked == MotionEvent.ACTION_DOWN) touching = true
        if (!touching) return true
        pointer(event.actionMasked, event.x / width, event.y / height, event.eventTime)
        if (event.actionMasked != MotionEvent.ACTION_MOVE && event.actionMasked != MotionEvent.ACTION_DOWN) {
            touching = false
        }
        return true
    }
}

/** One reusable transparent layer. Only its transform changes during a resize. */
class WindowGuide(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }
    private val path = Path()
    private var edge = 0 to 0
    private var aspect = 1f
    private var outline = false

    fun show(handle: Pair<Int, Int>, ratio: Float, preview: Boolean) {
        if (edge == handle && outline == preview &&
            kotlin.math.abs(aspect - ratio) < .001f) return
        edge = handle
        aspect = ratio
        outline = preview
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val (x, y) = edge
        if (x == 0 && y == 0) return
        // Guide is 110% of panel size. Work in isotropic coordinates.
        val w = 800f * aspect
        val h = 800f
        val unit = min(aspect, 1f)
        canvas.save()
        canvas.scale(width / (1.1f * w), height / (1.1f * h))
        canvas.translate(.05f * w, .05f * h)
        if (outline) {
            paint.strokeWidth = 9f * unit
            paint.color = 0xcc000000.toInt()
            canvas.drawRoundRect(0f, 0f, w, h, 28f * unit, 28f * unit, paint)
            paint.strokeWidth = 5f * unit
            paint.color = Color.WHITE
            canvas.drawRoundRect(0f, 0f, w, h, 28f * unit, 28f * unit, paint)
        }
        canvas.translate(if (x > 0) w else 0f, if (y < 0) h else 0f)
        canvas.scale(if (x > 0) -unit else unit, if (y < 0) -unit else unit)
        path.reset()
        if (x != 0 && y != 0) {
            path.moveTo(-20f, 62f)
            path.arcTo(RectF(-20f, -20f, 72f, 72f), 180f, 90f, false)
            path.lineTo(62f, -20f)
        } else if (x == 0) {
            val center = w / (2 * unit)
            path.moveTo(center - 80f, -20f)
            path.lineTo(center + 80f, -20f)
        } else {
            val center = h / (2 * unit)
            path.moveTo(-20f, center - 80f)
            path.lineTo(-20f, center + 80f)
        }
        paint.color = 0xe6000000.toInt()
        paint.strokeWidth = 15f
        canvas.drawPath(path, paint)
        paint.color = Color.WHITE
        paint.strokeWidth = 9f
        canvas.drawPath(path, paint)
        canvas.restore()
    }
}

/** A transparent quad just in front of the screen. Times are measured in media milliseconds. */
class TheaterOverlay(context: Context, private val onActive: (Boolean) -> Unit) : View(context) {
    private data class Bullet(
        val text: String, val color: Int, val opacity: Float, val start: Long,
        val duration: Long, val line: Int, val type: String, val width: Float, val size: Float
    )

    private val active = mutableListOf<Bullet>()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 35f
        setShadowLayer(4f, 1f, 2f, Color.BLACK)
    }
    private var clock = 0L
    private var updated = SystemClock.uptimeMillis()
    private var rate = 0.0
    private var nextLine = 0
    var screenAspect = 16f / 9f
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    fun sync(state: MethodCall) {
        val position = state.argument<Int>("position")?.toLong() ?: 0L
        val nextRate = if (state.argument<Boolean>("playing") == true &&
            state.argument<Boolean>("buffering") != true
        ) state.argument<Double>("speed") ?: 1.0 else 0.0
        // Freeze at the last rendered instant. A player's cached timestamp can
        // trail the overlay by a few frames, including on the first resume tick.
        val current = now()
        clock = when {
            active.isEmpty() -> position
            nextRate == 0.0 -> current
            position < current && current - position < 300 -> current
            else -> position
        }
        val resuming = rate == 0.0 && nextRate > 0.0
        updated = SystemClock.uptimeMillis()
        rate = nextRate
        if (state.argument<Boolean>("danmaku") != true) clear()
        if (active.isNotEmpty() && resuming) postInvalidateOnAnimation()
    }

    private fun now() = clock + ((SystemClock.uptimeMillis() - updated) * rate).toLong()

    fun clear() {
        if (active.isEmpty()) return
        active.clear()
        onActive(false)
        invalidate()
    }

    fun add(call: MethodCall) {
        if (active.size >= 96) return
        val text = call.argument<String>("text")?.take(160) ?: return
        paint.textSize = (call.argument<Double>("size") ?: 35.0).toFloat().coerceIn(16f, 88f)
        val lines = ((call.argument<Double>("area") ?: 1.0) * height / (paint.textSize * 1.4f)).toInt().coerceAtLeast(1)
        active.add(Bullet(
            text, call.argument<Number>("color")!!.toInt(),
            call.argument<Double>("opacity")!!.toFloat().coerceIn(0f, 1f), now(),
            (call.argument<Double>("seconds")!! * 1000).toLong().coerceIn(1500, 30000),
            nextLine++ % lines, call.argument<String>("type")!!, paint.measureText(text), paint.textSize
        ))
        if (active.size == 1) onActive(true)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val time = now()
        if (active.isEmpty()) return
        active.removeAll { time - it.start >= it.duration }
        if (active.isEmpty()) {
            onActive(false)
            return
        }
        val logicalWidth = height * 1.25f * screenAspect
        canvas.save()
        canvas.scale(width / logicalWidth, 1f)
        for (bullet in active) {
            val t = ((time - bullet.start).toFloat() / bullet.duration).coerceIn(0f, 1f)
            val x = if (bullet.type == "scroll") logicalWidth - (logicalWidth + bullet.width) * t
                else (logicalWidth - bullet.width) / 2
            paint.textSize = bullet.size
            val offset = bullet.line * bullet.size * 1.4f
            val y = if (bullet.type == "bottom") height - 18f - offset else bullet.size + 8f + offset
            paint.color = bullet.color
            paint.alpha = (255 * bullet.opacity * min(1f, min(t, 1f - t) * 9)).toInt()
            canvas.drawText(bullet.text, x, y, paint)
        }
        canvas.restore()
        if (active.isNotEmpty() && rate > 0) postInvalidateOnAnimation()
    }
}
