package com.example.kazumi

import android.view.MotionEvent
import org.junit.Assert.*
import org.junit.Test

class SideLifecycleTest {
    @Test fun closeDuringDragCancelsOnceAtLastPointAndRejectsLateEvents() {
        val state = SideLifecycle()
        assertEquals(20L, state.pointer(MotionEvent.ACTION_DOWN, .2f, .3f, 20))
        assertNull(state.pointer(MotionEvent.ACTION_DOWN, .7f, .1f, 21))
        assertEquals(20L, state.pointer(MotionEvent.ACTION_MOVE, .6f, .4f, 22))
        var cancels = 0
        assertTrue(state.beginClose { start, x, y ->
            assertTrue(state.closed)
            assertEquals(20L, start)
            assertEquals(.6f, x, 0f)
            assertEquals(.4f, y, 0f)
            assertNull(state.pointer(MotionEvent.ACTION_DOWN, x, y, 23))
            cancels++
        })
        assertFalse(state.beginClose { _, _, _ -> cancels++ })
        assertEquals(1, cancels)
        assertNull(state.pointer(MotionEvent.ACTION_UP, .6f, .4f, 24))
        assertNull(state.pointer(MotionEvent.ACTION_MOVE, .6f, .4f, 25))
    }

    @Test fun immediateCloseAfterUpOrCancelDoesNotInjectSecondTerminalEvent() {
        for (action in listOf(MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL)) {
            val state = SideLifecycle()
            assertNull(state.pointer(action, 0f, 0f, 0))
            state.pointer(MotionEvent.ACTION_DOWN, .5f, .5f, 1)
            assertEquals(1L, state.pointer(action, .5f, .5f, 1))
            assertTrue(state.beginClose { _, _, _ -> fail() })
        }
    }

    @Test fun detachBeforeDrainCannotReleaseOrDestroyTwice() {
        val state = SideLifecycle()
        assertFalse(state.requestDestroy())
        assertTrue(state.beginClose { _, _, _ -> fail() })
        assertFalse(state.releaseIfDetached(false))
        assertTrue(state.requestDestroy())
        assertFalse(state.requestDestroy())
        assertTrue(state.releaseIfDetached(false))
        assertFalse(state.releaseIfDetached(false))
        assertFalse(state.beginClose { _, _, _ -> fail() })
    }

    @Test fun drainBeforeDetachKeepsRegistrationReservedUntilHostLeaves() {
        repeat(1000) {
            val state = SideLifecycle()
            state.beginClose { _, _, _ -> fail() }
            assertTrue(state.requestDestroy())
            assertFalse(state.releaseIfDetached(true))
            assertTrue(state.releaseIfDetached(false))
            assertFalse(state.releaseIfDetached(false))
        }
    }
}
