package com.example.kazumi

import com.meta.spatial.runtime.ButtonBits

/** Only a single right controller can complete the chord. Rearm after full release. */
internal class EnvironmentShortcut {
    private val keys = ButtonBits.ButtonTriggerR or ButtonBits.ButtonSqueezeR or
        ButtonBits.ButtonA or ButtonBits.ButtonB
    var consuming = false
        private set

    fun update(buttons: Int): Boolean {
        if (consuming || buttons and keys != keys) return false
        consuming = true
        return true
    }

    fun endFrame(allButtons: Int) {
        if (allButtons and keys == 0) reset()
    }

    fun reset() {
        consuming = false
    }
}
