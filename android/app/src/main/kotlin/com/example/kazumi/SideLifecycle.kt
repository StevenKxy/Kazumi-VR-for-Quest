package com.example.kazumi

import android.view.MotionEvent

/** Main-thread state. A detached host and a drained input queue may arrive in either order. */
internal class SideLifecycle {
    private enum class Phase { OPEN, DRAINING, DESTROY_REQUESTED, RELEASED }
    private var phase = Phase.OPEN
    val closed get() = phase != Phase.OPEN
    var downTime: Long? = null
        private set
    var x = 0f
        private set
    var y = 0f
        private set

    fun pointer(action: Int, x: Float, y: Float, time: Long): Long? {
        if (closed) return null
        if (action == MotionEvent.ACTION_DOWN) {
            if (downTime != null) return null
            downTime = time
        }
        val start = downTime ?: return null
        this.x = x
        this.y = y
        if (action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP) downTime = null
        return start
    }

    fun beginClose(cancel: (Long, Float, Float) -> Unit): Boolean {
        if (closed) return false
        phase = Phase.DRAINING
        val start = downTime
        downTime = null
        if (start != null) cancel(start, x, y)
        return true
    }

    fun requestDestroy(): Boolean {
        if (phase != Phase.DRAINING) return false
        phase = Phase.DESTROY_REQUESTED
        return true
    }

    fun releaseIfDetached(attached: Boolean): Boolean {
        if (attached || phase != Phase.DESTROY_REQUESTED) return false
        phase = Phase.RELEASED
        return true
    }
}
