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
import java.nio.ByteBuffer
import kotlin.math.min

internal class CinemaRowView(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        typeface = android.graphics.Typeface.DEFAULT_BOLD
    }
    var row = CinemaLayout.firstRow
        set(value) {
            field = value
            postInvalidate()
        }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawColor(Color.rgb(30, 32, 39))
        paint.textSize = h * .35f
        val baseline = (h - paint.ascent() - paint.descent()) / 2
        fun button(left: Float, label: String, enabled: Boolean) {
            paint.color = if (enabled) Color.rgb(126, 83, 42) else Color.rgb(48, 49, 54)
            canvas.drawRoundRect(left + 6, 6f, left + w * .30f - 6, h - 6, 16f, 16f, paint)
            paint.color = if (enabled) Color.WHITE else Color.GRAY
            canvas.drawText(label, left + w * .15f, baseline, paint)
        }
        button(0f, "前移", row > CinemaLayout.firstRow)
        button(w * .70f, "后移", row < CinemaLayout.rowCount)
        paint.color = Color.WHITE
        canvas.drawText("第${row}排", w / 2, baseline, paint)
    }
}

/** Compositor signs stay readable independently of the room material. */
class CinemaSignView(context: Context, private val lightSwitch: Boolean = false) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    var dimmed = false
        set(value) {
            field = value
            postInvalidate()
        }

    override fun onDraw(canvas: Canvas) {
        val label = when {
            !lightSwitch -> "Exit"
            dimmed -> "开灯"
            else -> "关灯"
        }
        canvas.drawColor(when {
            !lightSwitch -> Color.rgb(15, 91, 58)
            dimmed -> Color.rgb(64, 52, 42)
            else -> Color.rgb(142, 83, 22)
        })
        paint.color = Color.WHITE
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = height * .035f
        canvas.drawRoundRect(width * .025f, height * .06f, width * .975f,
            height * .94f, height * .08f, height * .08f, paint)
        paint.style = Paint.Style.FILL
        paint.textSize = height * .57f
        paint.typeface = android.graphics.Typeface.DEFAULT_BOLD
        paint.textAlign = Paint.Align.CENTER
        canvas.drawText(label, width * .5f, height * .5f -
            (paint.ascent() + paint.descent()) / 2, paint)
    }
}

class QuestSideView(
    context: Context,
    private val pointer: (Int, Float, Float, Long) -> Unit,
) : View(context) {
    private val bitmaps = Array(2) { Bitmap.createBitmap(720, 960, Bitmap.Config.ARGB_8888) }
    private var front = 0
    private var pending = false
    private var ready = false
    private val bounds = android.graphics.Rect()
    private val filter = Paint(Paint.FILTER_BITMAP_FLAG)
    private var start = 0L
    private var last = 0L
    private var received = 0
    private var drawn = 0

    fun update(bytes: ByteBuffer) {
        val back = bitmaps[1 - front]
        if (bytes.remaining() != back.byteCount) return
        // Keep the last displayed bitmap stable while RenderThread consumes it.
        back.copyPixelsFromBuffer(bytes)
        val now = SystemClock.uptimeMillis()
        if (now - last > 250L || start == 0L) {
            start = now
            received = 0
            drawn = 0
        }
        last = now
        received++
        if (!pending) {
            pending = true
            invalidate()
        }
    }

    override fun onDraw(canvas: Canvas) {
        if (pending) {
            front = 1 - front
            pending = false
            ready = true
            drawn++
            val elapsed = SystemClock.uptimeMillis() - start
            if (elapsed >= 1000L) {
                android.util.Log.i("KazumiVR", "Side ${hashCode()} received=$received drawn=$drawn in ${elapsed}ms displayHz=${display?.refreshRate}")
                start = 0L
            }
        }
        if (!ready) return
        val current = bitmaps[front]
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
