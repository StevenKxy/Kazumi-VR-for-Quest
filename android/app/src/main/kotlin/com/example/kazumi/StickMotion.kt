package com.example.kazumi

import com.meta.spatial.runtime.ButtonBits
import kotlin.math.abs
import kotlin.math.sign
import kotlin.math.hypot

/** Coordinates follow the controller: right and up are positive. */
internal class StickMotion {
    data class Offset(val x: Float, val y: Float)

    companion object {
        val neutral = Offset(0f, 0f)
        private const val DEAD_ZONE = .10f
        private const val BASE_SPEED = .6f // previous fixed scroll rate

        fun speed(x: Float, y: Float, correction: Int = 0): Offset {
            val travel = hypot(x, y).coerceAtMost(1f)
            if (travel < DEAD_ZONE) return neutral
            val speed = BASE_SPEED * (1f + 2f * (travel - DEAD_ZONE) / (1f - DEAD_ZONE))
            // Keep diagonal travel from turning a page while scrolling a list.
            val radians = Math.toRadians(correction.toDouble())
            val cos = kotlin.math.cos(radians).toFloat()
            val sin = kotlin.math.sin(radians).toFloat()
            val horizontal = x * cos - y * sin
            val vertical = x * sin + y * cos
            return if (abs(vertical) >= abs(horizontal)) Offset(0f, speed * sign(vertical))
                else Offset(speed * sign(horizontal), 0f)
        }

        // The simple controller API only reports directions on some runtimes.
        fun digital(buttons: Int): Offset = when {
            buttons and (ButtonBits.ButtonThumbLU or ButtonBits.ButtonThumbRU) != 0 -> Offset(0f, BASE_SPEED)
            buttons and (ButtonBits.ButtonThumbLD or ButtonBits.ButtonThumbRD) != 0 -> Offset(0f, -BASE_SPEED)
            buttons and (ButtonBits.ButtonThumbLL or ButtonBits.ButtonThumbRL) != 0 -> Offset(-BASE_SPEED, 0f)
            buttons and (ButtonBits.ButtonThumbLR or ButtonBits.ButtonThumbRR) != 0 -> Offset(BASE_SPEED, 0f)
            else -> neutral
        }
    }

    private var analog: Offset? = null
    val active get() = analog != null && analog != neutral

    fun reset() {
        analog = null
    }

    fun sample(x: Float, y: Float, correction: Int = 0) {
        val next = speed(x, y, correction)
        if (analog != null || next != neutral) analog = next
    }

    fun motion(buttons: Int) = analog ?: digital(buttons)
}
