package com.example.kazumi

import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.Vector3
import kotlin.math.cos
import kotlin.math.sin

/** Metres in the cinema's screen-centred coordinate system. */
internal object CinemaLayout {
    const val distance = 30f
    const val surroundWidth = 36f / 1.43f * 16f / 9f
    const val width = surroundWidth - 4f
    const val height = width * 9f / 16f
    private val elevation = Math.toRadians(3.0).toFloat()
    val eye = Vector3(0f, -distance * sin(elevation), -distance * cos(elevation))
    const val signWidth = 2.1f
    const val signHeight = .84f
    const val signX = surroundWidth / 2 + 1.32f
    const val signY = -11.08f
    const val rowPanelWidth = 3.8f
    const val rowPanelHeight = .94f
    const val panelLimit = 3
    const val popupDistance = .86f
    const val rowSpacing = 1.5f
    const val viewerRow = 17
    const val rowCount = 24
    const val firstRow = viewerRow + 1
    const val rowStep = 3
    val selectableRows = firstRow..rowCount step rowStep
    fun validRow(row: Int) = if (row in selectableRows) row else firstRow
    fun changeRow(row: Int, button: Int) = (row + button * rowStep).coerceIn(firstRow, rowCount)
    fun rowButton(x: Float) = when {
        x in 0f..0.30f -> -1
        x in .70f..1f -> 1
        else -> 0
    }
    const val seatSpacing = .90f
    const val aisleX = 7.5f * seatSpacing
    const val eyeHeight = 1.38f
    const val eyeForward = .22f
    // An odd centre block puts a seat directly underneath the default viewer.
    val banks = listOf(-24..-9, -6..6, 9..24)

    fun rowZ(row: Int) = eye.z - eyeForward + (viewerRow - row) * rowSpacing
    // Connect the front row to the stage floor while keeping the sightline clear.
    const val stageFloor = -13.8f
    private val frontSlope = (eye.y - eyeHeight - stageFloor) / (viewerRow * rowSpacing)
    fun floorAt(z: Float): Float {
        val depth = rowZ(viewerRow) - z
        return eye.y - eyeHeight + depth * (if (depth <= 0) frontSlope else .36f)
    }

    // UI and preferences are one-based. Seat geometry is zero-based.
    fun eyeAt(row: Int): Vector3 {
        val z = rowZ(validRow(row) - 1)
        return Vector3(0f, floorAt(z) + eyeHeight, z + eyeForward)
    }

    // Rotate the entire auditorium around the seated eye, including the three-degree rise.
    fun atSeat(viewer: Vector3, orientation: Quaternion, row: Int = firstRow) =
        ScreenFrame(Pose(viewer - orientation * eyeAt(row), orientation), width, height)

    fun screen(requested: ScreenFrame, viewer: Vector3, row: Int = firstRow): ScreenFrame {
        val offset = requested.pose.t - viewer
        val direction = if (offset.length() > .01f) offset.normalize() else requested.pose.forward()
        return ScreenFrame(Pose(viewer + direction * eyeAt(row).length(), requested.pose.q), width, height)
    }

    fun popup(screen: ScreenFrame, viewer: Vector3, slot: Int): ScreenFrame {
        val axis = Quaternion.lookRotation((screen.pose.t - viewer).normalize(), screen.pose.up())
        val yaw = when (slot) { 1 -> -24f; 2 -> 24f; else -> 0f }
        val rotation = axis * Quaternion.fromEuler(0f, yaw, 0f) * Quaternion.fromEuler(36f, 0f, 0f)
        // Start at the same physical width as the grip's lower zoom limit.
        val lateral = when (slot) { 1 -> -.09f; 2 -> .09f; else -> 0f }
        return ScreenFrame(Pose(viewer + rotation * Vector3(lateral, 0f, popupDistance), rotation),
            MIN_PANEL_SIZE, MIN_PANEL_SIZE * 4f / 3f)
    }

    fun exit(screen: ScreenFrame) = sign(screen, -signX)
    fun lightSwitch(screen: ScreenFrame) = sign(screen, signX)
    fun rowPanel(screen: ScreenFrame) = ScreenFrame(
        screen.pose * Pose(Vector3(signX - .95f, signY + 1.27f, -.52f)), rowPanelWidth, rowPanelHeight,
    )

    private fun sign(screen: ScreenFrame, x: Float) = ScreenFrame(
        screen.pose * Pose(Vector3(x, signY, -.45f)), signWidth, signHeight,
    )
}
