package com.example.kazumi

import android.content.Context
import android.graphics.*
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.Window
import kotlin.math.*

internal class AmbientSampler(private val window: () -> Window?, private val output: (IntArray) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val sample = Bitmap.createBitmap(48, 27, Bitmap.Config.ARGB_8888)
    private val pixels = IntArray(48 * 27)
    private val colors = IntArray(16)
    private var epoch = 0
    private var active = false
    private var busy = false
    private val next = Runnable { capture() }

    fun run(enabled: Boolean, clear: Boolean = false) {
        if (clear) colors.fill(0)
        if (enabled == active && !clear) return
        active = enabled
        epoch++
        handler.removeCallbacks(next)
        if (active && !busy) handler.post(next)
    }

    private fun capture() {
        if (!active || busy) return
        val token = epoch
        val source = window()
        if (source == null || !source.decorView.isAttachedToWindow) {
            handler.postDelayed(next, 300)
            return
        }
        busy = true
        try {
            PixelCopy.request(source, sample, { result ->
                busy = false
                if (active && token == epoch && result == PixelCopy.SUCCESS) {
                    sample.getPixels(pixels, 0, 48, 0, 0, 48, 27)
                    // Clockwise groups of four along top, right, bottom and left.
                    for (i in colors.indices) {
                        var red = 0
                        var green = 0
                        var blue = 0
                        val n = i % 4
                        for (t in 0..5) for (d in 2..5) {
                            val x = when (i / 4) {
                                0 -> n * 12 + t * 2
                                1 -> 47 - d
                                2 -> 47 - n * 12 - t * 2
                                else -> d
                            }
                            val y = when (i / 4) {
                                0 -> d
                                1 -> 1 + n * 6 + t
                                2 -> 26 - d
                                else -> 25 - n * 6 - t
                            }
                            val pixel = pixels[y * 48 + x]
                            red += Color.red(pixel)
                            green += Color.green(pixel)
                            blue += Color.blue(pixel)
                        }
                        val old = colors[i]
                        fun smooth(previous: Int, sum: Int) = (previous * 2 + sum / 24) / 3
                        colors[i] = Color.rgb(smooth(Color.red(old), red),
                            smooth(Color.green(old), green), smooth(Color.blue(old), blue))
                    }
                    output(colors)
                }
                if (active) handler.postDelayed(next, 125)
            }, handler)
        } catch (_: IllegalArgumentException) {
            busy = false
            if (active) handler.postDelayed(next, 350)
        }
    }
}

internal class AmbientView(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val colors = IntArray(16)

    private var strength = 65
    fun illuminate(values: IntArray, level: Int) {
        if (values.contentEquals(colors) && strength == level) return
        strength = level
        values.copyInto(colors)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        // Keep the maximum feather width (6%) and a margin for rounded corners.
        val w = width / 1.8f
        val h = height / 1.8f
        canvas.translate((width - w) / 2, (height - h) / 2)
        val inset = min(w, h) * .07f
        val inner = Path().apply {
            addRoundRect(RectF(inset, inset, w - inset, h - inset), inset, inset, Path.Direction.CW)
        }
        canvas.clipOutPath(inner)
        val power = strength / 100f
        val spread = .12f + .28f * power
        val gain = 1f + 3f * power
        for (i in colors.indices) {
            val t = (i % 4 + .5f) / 4
            val side = i / 4
            val x = when (side) { 0 -> t; 1 -> 1f; 2 -> 1 - t; else -> 0f }
            val y = when (side) { 0 -> 0f; 1 -> t; 2 -> 1f; else -> 1 - t }
            val raw = colors[i]
            val peak = maxOf(Color.red(raw), Color.green(raw), Color.blue(raw))
            if (peak == 0 || strength == 0) continue
            val boost = min(gain, 255f / peak)
            val color = Color.rgb((Color.red(raw) * boost).toInt(), (Color.green(raw) * boost).toInt(),
                (Color.blue(raw) * boost).toInt())
            val alpha = min(255f, (110f + peak) * power * 1.8f).toInt()
            canvas.save()
            canvas.translate(w * x, h * y)
            canvas.scale(w * (if (side % 2 == 0) .36f else spread),
                h * (if (side % 2 == 0) spread else .36f))
            paint.shader = RadialGradient(0f, 0f, 1f,
                (color and 0xffffff) or (alpha shl 24), color and 0xffffff, Shader.TileMode.CLAMP)
            canvas.drawCircle(0f, 0f, 1f, paint)
            canvas.restore()
        }
    }
}
