package com.example.kazumi

import com.meta.spatial.runtime.ButtonBits

// ThumbMotionMask also includes capacitive thumb rests at neutral.
internal val stickDirections = ButtonBits.ButtonThumbLU or ButtonBits.ButtonThumbLD or
    ButtonBits.ButtonThumbLL or ButtonBits.ButtonThumbLR or
    ButtonBits.ButtonThumbRU or ButtonBits.ButtonThumbRD or
    ButtonBits.ButtonThumbRL or ButtonBits.ButtonThumbRR

internal class StickDoubleClick {
    private val clicks = ButtonBits.ButtonThumbLClick or ButtonBits.ButtonThumbRClick
    private var pressed = 0
    private var pressedAt = 0L
    private var first = 0
    private var firstRelease = 0L
    private var waitForNeutral = true
    private var ignoreUntil = 0L
    private var moving = false

    fun reset() {
        pressed = 0
        first = 0
        waitForNeutral = true
    }

    fun update(buttons: Int, changed: Int, adjusting: Boolean, now: Long, scrolling: Boolean = false): Boolean {
        val down = buttons and clicks
        // A push and its synthetic click can start together. A held
        // direction, however, must allow independent press/release edges.
        val startedMotion = scrolling && !moving
        moving = scrolling
        val directionEdge = changed and stickDirections != 0
        if (adjusting || down == clicks || ((startedMotion || directionEdge) &&
                (pressed != 0 || down != 0))) {
            reset()
            ignoreUntil = now + 100
            return false
        }
        if (waitForNeutral) {
            if (down == 0 && now >= ignoreUntil) waitForNeutral = false
            return false
        }
        if (down == pressed) return false
        if (down != 0) {
            if (pressed != 0 || changed and down == 0) {
                reset()
                return false
            }
            pressed = down
            pressedAt = now
            return false
        }

        // Only an explicit release completes a click. Losing tracking also
        // clears buttonState, but must never complete a pending pair.
        val released = pressed
        pressed = 0
        if (changed and released == 0 || now - pressedAt !in 20L..400L) {
            first = 0
            return false
        }
        if (first == released && now - firstRelease in 60L..450L) {
            first = 0
            return true
        }
        first = released
        firstRelease = now
        return false
    }
}
