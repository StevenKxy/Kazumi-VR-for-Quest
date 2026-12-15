package com.example.kazumi

import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ButtonBits
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestInputTest {
    @Test fun stickSpeedIsLinearOutsideDeadZoneAndReturnsToNeutral() {
        val stick = StickMotion()
        assertTrue(stick.motion(ButtonBits.ButtonThumbRD).y < 0f)
        stick.sample(0f, .0999f)
        assertFalse(stick.active)
        val base = StickMotion.digital(ButtonBits.ButtonThumbRU).y
        for (percent in 10..100) {
            val expected = base * (1f + 2f * (percent - 10) / 90f)
            stick.sample(0f, percent / 100f)
            assertEquals(expected, stick.motion(0).y, .0001f)
            stick.sample(-percent / 100f, 0f)
            assertEquals(-expected, stick.motion(0).x, .0001f)
        }
        stick.sample(0f, 0f)
        assertEquals(StickMotion.neutral, stick.motion(ButtonBits.ButtonThumbRD))
    }

    @Test fun environmentRequiresAllFourButtonsAndFullRelease() {
        val keys = ButtonBits.ButtonTriggerR or ButtonBits.ButtonSqueezeR or
            ButtonBits.ButtonA or ButtonBits.ButtonB
        val shortcut = EnvironmentShortcut()
        for (key in listOf(ButtonBits.ButtonA, ButtonBits.ButtonB,
                ButtonBits.ButtonSqueezeR, ButtonBits.ButtonTriggerR)) {
            assertFalse(shortcut.update(keys xor key))
            assertTrue(shortcut.update(keys))
            shortcut.endFrame(key)
            assertFalse(shortcut.update(keys))
            shortcut.endFrame(0)
        }
    }

    @Test fun recenterUsesEyeLevelAndClockwiseRollAroundTheViewingAxis() {
        val viewer = Pose(Vector3(1f, 2f, 3f), Quaternion.fromEuler(0f, 0f, 22f))
        val anchor = viewer.removePitchAndRoll()
        val level = Recenter(2.4f, 0f, 0f).pose(anchor)
        assertEquals(2f, level.t.y, .0001f)
        assertEquals(5.4f, level.t.z, .0001f)
        assertEquals(1f, level.up().y, .0001f)
        for (pitch in listOf(-30f, 30f)) {
            val pose = Recenter(3f, pitch, 90f).pose(anchor)
            assertEquals(3f, (pose.t - viewer.t).length(), .0001f)
            assertEquals(2f + pitch / 20f, pose.t.y, .0001f)
            assertEquals(1f, pose.up().x, .0001f)
            assertEquals(0f, (pose.t - viewer.t - pose.forward() * 3f).length(), .0001f)
        }
    }

    @Test fun cylinderCenterAndArcStayRegisteredWithTheFlatPicture() {
        val pose = Pose(Vector3(0f, .1f, 2.4f), Quaternion.fromEuler(12f, 50f, 33f))
        for (width in listOf(1.8f, 2.56f, 6f)) {
            val curve = ScreenFrame(pose, width, 1.2f, true)
            val axis = curve.layerPose()
            for (u in listOf(-.5f, 0f, .5f)) {
                val angle = SCREEN_ARC * u
                val mesh = axis * (Vector3(kotlin.math.sin(angle), 0f, kotlin.math.cos(angle)) *
                    (width / SCREEN_ARC))
                assertEquals(0f, (mesh - pose * curve.pointAt(width * u, 0f)).length(), .0001f)
            }
        }
    }

    @Test fun capturedRayRetainsOriginalCoordinatesOutsideEitherEdge() {
        for (curved in listOf(false, true)) {
            val frame = ScreenFrame(Pose(Vector3(0f, 0f, 2.4f)), 2f, 1f, curved)
            for (x in listOf(-1.4f, -.9f, 0f, .9f, 1.4f)) {
                val point = frame.pointAt(x, .25f)
                val hit = requireNotNull(frame.intersect(Pose(Vector3(point.x, point.y, 0f))))
                assertEquals(x, hit.x, .0001f)
                assertEquals(.25f, hit.y, .0001f)
            }
        }
    }
}
