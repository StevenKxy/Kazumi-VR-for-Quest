package com.example.kazumi

import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.Vector3

internal data class Recenter(val distance: Float, val pitch: Float, val roll: Float) {
    fun pose(anchor: Pose): Pose {
        // Local +Z points into the picture. Positive elevation raises its center,
        // and clockwise roll moves the top edge toward the viewer's right.
        val facing = anchor.q * Quaternion.fromEuler(-pitch, 0f, 0f)
        val center = anchor.t + facing * Vector3(0f, 0f, distance)
        return Pose(center, facing * Quaternion.fromEuler(0f, 0f, -roll))
    }

    fun values() = listOf(distance.toDouble(), pitch.toDouble(), roll.toDouble())

    companion object {
        fun from(values: List<*>) = Recenter(
            (values[0] as Number).toFloat().coerceIn(1.5f, 3f),
            (values[1] as Number).toFloat().coerceIn(-30f, 30f),
            (values[2] as Number).toFloat().coerceIn(0f, 360f),
        )
    }
}
