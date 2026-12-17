package com.example.kazumi

import com.meta.spatial.runtime.ButtonBits
import kotlin.math.exp

internal data class ControllerTuning(
    val threshold: Int = 10,
    val vibration: Boolean = true,
    val smoothing: Int = 45,
    val angle: Int = 25,
) {
    fun pressed(value: Float, held: Boolean) =
        value >= threshold * (if (held) .006f else .01f)

    fun filterAmount(dt: Float, displacement: Float): Float {
        if (smoothing == 0 || dt > .1f) return 1f
        val speed = displacement / dt.coerceAtLeast(.001f)
        val tau = .001f * smoothing / (1f + speed * 3f)
        return 1f - exp(-dt.coerceAtLeast(.001f) / tau)
    }

    fun asMap() = mapOf("threshold" to threshold, "vibration" to vibration,
        "smoothing" to smoothing, "angle" to angle)

    companion object {
        val tactileButtons = ButtonBits.ButtonA or ButtonBits.ButtonB or
            ButtonBits.ButtonX or ButtonBits.ButtonY or ButtonBits.ButtonMenu or
            ButtonBits.ButtonSqueezeL or ButtonBits.ButtonSqueezeR or
            ButtonBits.ButtonTriggerL or ButtonBits.ButtonTriggerR or
            ButtonBits.ButtonThumbLClick or ButtonBits.ButtonThumbRClick

        fun from(values: Map<*, *>) = ControllerTuning(
            (values["threshold"] as? Int ?: 10).coerceIn(5, 95),
            values["vibration"] as? Boolean ?: true,
            (values["smoothing"] as? Int ?: 45).coerceIn(0, 100),
            (values["angle"] as? Int ?: 25).coerceIn(-45, 45),
        )
    }
}
