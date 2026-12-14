package com.example.kazumi

import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.MotionEvent
import com.meta.spatial.core.Entity
import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.Query
import com.meta.spatial.core.SystemBase
import com.meta.spatial.core.SystemDependencies
import com.meta.spatial.core.SystemDependencyConfig
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ButtonBits
import com.meta.spatial.toolkit.AvatarAttachment
import com.meta.spatial.toolkit.Controller
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.vr.InputSystem
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sign

private val interior = 0 to 0
// A 6 x 6 m screen grabbed at one corner can extend a full diagonal
// beyond the 12 m grab point. Keep the SDK and the handle hit test in sync.
internal const val PANEL_RAY_LIMIT = 22f
val panelButtons = ButtonBits.ButtonTriggerL or ButtonBits.ButtonTriggerR or ButtonBits.ButtonA

data class ScreenFrame(val pose: Pose, val width: Float, val height: Float) {
    val aspect get() = width / height

    // Work in the panel plane, including the space just outside the XR collider.
    fun intersect(ray: Pose): Vector3? {
        val local = pose.inverse() * ray
        val direction = local.forward()
        if (abs(direction.z) < .01f) return null
        val distance = -local.t.z / direction.z
        if (distance !in .01f..PANEL_RAY_LIMIT) return null
        return local.t + direction * distance
    }

    fun handle(local: Vector3): Pair<Int, Int>? {
        val dx = abs(local.x) - width / 2
        val dy = abs(local.y) - height / 2
        val margin = (min(width, height) * .13f).coerceIn(.07f, .16f)
        if (max(dx, dy) > margin) return null
        // Preserve the controls just inside the picture, especially the seek bar.
        if (max(dx, dy) < -.012f) return interior
        val x = sign(local.x).toInt()
        val y = sign(local.y).toInt()
        if (min(dx, dy) >= -margin) return x to y
        if (dx >= -.012f) return x to 0
        return 0 to y
    }

    // Fix the opposite corner. Each dimension follows its own axis.
    fun resize(edge: Pair<Int, Int>, delta: Vector3): ScreenFrame {
        val (x, y) = edge
        var w = (width + x * delta.x).coerceIn(.28f, 6f)
        var h = (height + y * delta.y).coerceIn(.28f, 6f)
        if (w > h * 5) w = h * 5
        else if (h > w * 5) h = w * 5
        val offset = Vector3(x * (w - width) / 2, y * (h - height) / 2, 0f)
        return ScreenFrame(Pose(pose * offset, pose.q), w, h)
    }
}

private data class Hit(
    val panel: Entity, val frame: ScreenFrame, val local: Vector3, val edge: Pair<Int, Int>,
)

private class Grab(val owner: Entity, val controller: Pose, val hit: Hit, val button: Int) {
    val frame = hit.frame
    val target = hit.panel
    val point = frame.pose * hit.local
    var lastUpdate = SystemClock.uptimeMillis()
    var depth = 0f
    var scale = 1f
    var preview: ScreenFrame? = null
}

/** One controller owns the gesture until release, even outside the panel. */
@Suppress("DEPRECATION")
class ScreenGesture(
    private val theater: TheaterActivity,
    private val library: Entity,
) : SystemBase() {
    private var grab: Grab? = null
    val adjustingMain get() = grab?.target == library
    private val grip = ButtonBits.ButtonSqueezeL or ButtonBits.ButtonSqueezeR
    private val controllers = Query.where { has(Controller.id, Transform.id) }.build()
    private var heldDirections = 0
    private val recenterClick = StickDoubleClick()
    private val scroll = SideScroll(theater)
    private val triggers = TriggerPressure()

    fun readAxes(event: MotionEvent) = triggers.read(event)

    override fun getDependencies() = SystemDependencies(
        mustRunBefore = mutableSetOf(SystemDependencyConfig(InputSystem::class)),
    )

    fun cancel() {
        grab = null
        heldDirections = 0
        recenterClick.reset()
        triggers.reset()
        scroll.finish(cancel = true)
        theater.guide(null)
        theater.blockPanelInput(false)
    }

    private fun hit(panel: Entity, pose: Pose): Hit? {
        val frame = theater.frameOf(panel)
        val local = frame.intersect(pose) ?: return null
        val edge = frame.handle(local) ?: return null
        return Hit(panel, frame, local, edge)
    }

    private fun target(pose: Pose): Hit? {
        fun distance(hit: Hit) = (hit.frame.pose * hit.local - pose.t).length()
        var nearest = hit(library, pose)
        for (panel in theater.sidePanels) {
            if (!theater.isVisible(panel)) continue
            val candidate = hit(panel, pose) ?: continue
            val current = nearest
            if (current == null ||
                (candidate.edge == interior && current.edge != interior) ||
                ((candidate.edge == interior) == (current.edge == interior) &&
                    distance(candidate) < distance(current))
            ) nearest = candidate
        }
        return nearest
    }

    override fun execute() {
        var hover: Hit? = null
        var scrolling: Hit? = null
        var scrollButtons = 0
        var allButtons = 0
        var changedButtons = 0
        var tracked = false
        var back: Hit? = null
        for (source in Query.eval(controllers)) {
            val controller = source.getComponent<Controller>()
            if (!controller.isActive) continue
            triggers.apply(source, controller)
            val buttons = controller.buttonState
            allButtons = allButtons or buttons
            changedButtons = changedButtons or controller.changedButtons
            val held = grab
            if (held != null && held.owner != source) continue
            val pose = source.getComponent<Transform>().transform
            if (held != null) {
                tracked = true
                if (!theater.isVisible(held.target)) {
                    grab = null
                } else if (buttons and held.button == 0) {
                    held.preview?.let { theater.updateFrame(held.target, it) }
                    grab = null
                } else {
                    update(held, pose, buttons)
                }
                continue
            }
            val down = buttons and controller.changedButtons
            if (down and (grip or panelButtons) != 0) theater.finishMovieResize()
            val hit = target(pose) ?: continue
            val moving = down and grip != 0
            if (moving || (hit.edge != interior && down and panelButtons != 0)) {
                val button = down and (if (moving) grip else panelButtons)
                grab = Grab(source, pose.copy(), hit, button)
                tracked = true
                continue
            }
            if (down and ButtonBits.ButtonB != 0) back = hit
            if (hit.edge != interior) hover = hit
            if (hit.panel != library && buttons and stickDirections != 0 && hit.edge == interior) {
                scrolling = hit
                scrollButtons = buttons
            }
        }
        if (!tracked) grab = null
        val held = grab
        // Release touches and back immediately. Only a direction carried over
        // from adjustment stays muted, until that direction is released.
        val adjusting = held != null || allButtons and grip != 0
        // Recenter also works when neither ray hits a panel.
        if (recenterClick.update(allButtons, changedButtons, adjusting, SystemClock.uptimeMillis())) {
            theater.requestRecenter()
        }
        heldDirections = if (adjusting) allButtons and stickDirections else heldDirections and allButtons
        theater.blockPanelInput(adjusting, heldDirections != 0)
        if (held != null) {
            scroll.finish(cancel = true)
            if (held.button and grip != 0) theater.guide(null)
            else theater.guide(held.preview ?: theater.frameOf(held.target),
                held.hit.edge, held.preview != null)
            return
        }
        theater.guide(hover?.frame, hover?.edge ?: interior)
        if (!adjusting && back != null) theater.back(back.panel)
        val directions = scrollButtons and stickDirections and heldDirections.inv()
        if (adjusting || scrolling == null || directions == 0 || allButtons and panelButtons != 0 || back != null) {
            scroll.finish(cancel = adjusting || back != null)
        } else {
            scroll.move(scrolling, directions)
        }
    }

    private fun update(held: Grab, pose: Pose, buttons: Int) {
        val start = held.frame
        if (held.button and grip == 0) {
            val delta = (start.intersect(pose) ?: return) - held.hit.local
            val (x, y) = held.hit.edge
            if (x != 0 && y != 0) {
                held.preview = start.resize(held.hit.edge, delta)
            } else {
                // Straight handles rotate around one local axis only.
                val rotation = if (x != 0) {
                    val yaw = (-delta.x / start.width * 120f).coerceIn(-85f, 85f)
                    start.pose.q * Quaternion.fromEuler(0f, yaw, 0f)
                } else {
                    val pitch = (delta.y / start.height * 100f).coerceIn(-85f, 85f)
                    start.pose.q * Quaternion.fromEuler(pitch, 0f, 0f)
                }
                theater.updateFrame(held.target, start.copy(pose = Pose(start.pose.t, rotation)))
            }
            return
        }
        val motion = pose * held.controller.inverse()
        val now = SystemClock.uptimeMillis()
        val dt = (now - held.lastUpdate).coerceIn(0, 50) / 1000f
        held.lastUpdate = now
        fun axis(plus: Int, minus: Int) = when {
            buttons and plus != 0 -> 1f
            buttons and minus != 0 -> -1f
            else -> 0f
        }
        val depth = axis(ButtonBits.ButtonThumbLU or ButtonBits.ButtonThumbRU,
            ButtonBits.ButtonThumbLD or ButtonBits.ButtonThumbRD)
        val zoom = axis(ButtonBits.ButtonThumbLR or ButtonBits.ButtonThumbRR,
            ButtonBits.ButtonThumbLL or ButtonBits.ButtonThumbRL)
        val distance = (held.point - held.controller.t).length()
        // Re-grabbing a far edge must not pull the whole screen forward.
        held.depth = (held.depth + depth * dt).coerceIn(.3f - distance, max(0f, 12f - distance))
        val minScale = .28f / min(start.width, start.height)
        val maxScale = 6f / max(start.width, start.height)
        held.scale = (held.scale * (1 + zoom * dt)).coerceIn(minScale, maxScale)
        val rotated = motion * start.pose
        val offset = (rotated.t - motion * held.point) * (held.scale - 1f)
        val moved = Pose(rotated.t + offset + pose.forward() * held.depth, rotated.q)
        val w = start.width * held.scale
        val h = start.height * held.scale
        theater.updateFrame(held.target, ScreenFrame(moved, w, h))
    }
}

// The side panel receives pixels rather than Android scroll widgets. Translate
// stick input into a single drag on its own Flutter hit path, including tabs.
private class SideScroll(private val theater: TheaterActivity) {
    private var panel: Entity? = null
    private var last = 0L
    private var x = 0f
    private var y = 0f

    fun move(hit: Hit, buttons: Int) {
        val now = SystemClock.uptimeMillis()
        if (panel != hit.panel) finish(cancel = true)
        if (now - last < 32) return
        val first = last == 0L
        if (first) {
            panel = hit.panel
            x = .5f + hit.local.x / hit.frame.width
            y = .5f - hit.local.y / hit.frame.height
            theater.sidePointer(hit.panel, 0, x, y, now - 1)
        }
        val step = if (first) .085f else (now - last).coerceAtMost(60) * .00125f
        last = now
        when {
            buttons and (ButtonBits.ButtonThumbLU or ButtonBits.ButtonThumbRU) != 0 -> y += step
            buttons and (ButtonBits.ButtonThumbLD or ButtonBits.ButtonThumbRD) != 0 -> y -= step
            buttons and (ButtonBits.ButtonThumbLL or ButtonBits.ButtonThumbRL) != 0 -> x += step
            buttons and (ButtonBits.ButtonThumbLR or ButtonBits.ButtonThumbRR) != 0 -> x -= step
        }
        theater.sidePointer(hit.panel, 2, x, y, now)
    }

    fun finish(cancel: Boolean) {
        val target = panel ?: return
        panel = null
        last = 0L
        theater.sidePointer(target, if (cancel) 3 else 1, x, y, SystemClock.uptimeMillis())
    }
}

// Spatial's simple controller reports digital clicks. When Android also supplies
// trigger axes, merge both signals before InputSystem so a full pull clicks once.
private class TriggerPressure {
    private var pressed = 0
    private var previous = 0
    private var logged = false

    fun read(event: MotionEvent) {
        if (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) ||
            event.actionMasked != MotionEvent.ACTION_MOVE) return
        fun sample(axis: Int, bit: Int) {
            val value = event.getAxisValue(axis)
            val threshold = if (pressed and bit == 0) .16f else .08f
            pressed = if (value >= threshold) pressed or bit else pressed and bit.inv()
        }
        sample(MotionEvent.AXIS_LTRIGGER, ButtonBits.ButtonTriggerL)
        sample(MotionEvent.AXIS_RTRIGGER, ButtonBits.ButtonTriggerR)
        if (!logged && pressed != 0) {
            logged = true
            Log.i("KazumiVR", "Analog trigger available")
        }
    }

    fun reset() {
        pressed = 0
        previous = 0
    }

    fun apply(source: Entity, controller: Controller) {
        if (pressed == 0 && previous == 0) return
        if (!source.hasComponent<AvatarAttachment>()) return
        val bit = when (source.getComponent<AvatarAttachment>().type) {
            "left_controller" -> ButtonBits.ButtonTriggerL
            "right_controller" -> ButtonBits.ButtonTriggerR
            else -> return
        }
        val raw = controller.buttonState
        val changed = controller.changedButtons
        val active = (raw or pressed) and bit
        val wasActive = ((raw xor changed) or previous) and bit
        previous = (previous and bit.inv()) or (pressed and bit)
        val next = raw or active
        val changes = (changed and bit.inv()) or (active xor wasActive)
        if (next != raw || changes != changed) {
            controller.buttonState = next
            controller.changedButtons = changes
            source.setComponent(controller)
        }
    }
}
