package com.example.kazumi

import com.meta.spatial.runtime.ButtonBits
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StickDoubleClickTest {
    private val detector = StickDoubleClick()
    private val left = ButtonBits.ButtonThumbLClick
    private val right = ButtonBits.ButtonThumbRClick
    private var previous = 0
    private var now = 0L

    private fun frame(buttons: Int, elapsed: Long = 80, adjusting: Boolean = false): Boolean {
        now += elapsed
        val changed = buttons xor previous
        previous = buttons
        return detector.update(buttons, changed, adjusting, now)
    }

    @Test fun sameStickRequiresTwoCompleteClicks() {
        for (stick in listOf(left, right)) {
            assertFalse(frame(0))
            assertFalse(frame(stick))
            assertFalse(detector.update(stick, stick, false, now + 10))
            assertFalse(frame(0))
            assertFalse(frame(stick))
            assertTrue(frame(0))
            assertFalse(frame(0))
        }
    }

    @Test fun scrollingAndWindowAdjustmentCancelPendingClicks() {
        val directions = listOf(
            ButtonBits.ButtonThumbLU, ButtonBits.ButtonThumbLD,
            ButtonBits.ButtonThumbLL, ButtonBits.ButtonThumbLR,
            ButtonBits.ButtonThumbRU, ButtonBits.ButtonThumbRD,
            ButtonBits.ButtonThumbRL, ButtonBits.ButtonThumbRR,
        )
        for (direction in directions) {
            assertFalse(frame(0, 150))
            assertFalse(frame(left))
            assertFalse(frame(0))
            assertFalse(frame(direction or left))
            assertFalse(frame(0))
            assertFalse(frame(direction))
            assertFalse(frame(0))
            assertFalse(frame(left))
            assertFalse(frame(0))
        }
        repeat(2) {
            assertFalse(frame(right, adjusting = true))
            assertFalse(frame(0))
        }
    }

    @Test fun touchLongPressMixedHandsAndTrackingLossDoNotCount() {
        assertFalse(frame(0))
        repeat(2) {
            assertFalse(frame(ButtonBits.ButtonThumbRTouch))
            assertFalse(frame(0))
        }
        assertFalse(frame(left))
        assertFalse(frame(0, 700))
        assertFalse(frame(left))
        assertFalse(frame(0))
        assertFalse(frame(right))
        assertFalse(frame(0))
        assertFalse(frame(right))
        assertFalse(detector.update(0, 0, false, now + 40))
        assertFalse(frame(0))
        assertFalse(frame(right))
        assertFalse(frame(0))
        assertFalse(frame(right, 500))
        assertFalse(frame(0))
    }
}
