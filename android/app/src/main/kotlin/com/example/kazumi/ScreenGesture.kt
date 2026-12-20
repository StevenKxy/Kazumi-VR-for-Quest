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
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ButtonBits
import com.meta.spatial.toolkit.AvatarAttachment
import com.meta.spatial.toolkit.Controller
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.runtime.PointerEvent
import com.meta.spatial.runtime.PointerEventType
import com.meta.spatial.runtime.SemanticType
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sign

private val interior = 0 to 0
// A 6 x 6 m screen grabbed at one corner can extend a full diagonal
// beyond the 12 m grab point. Keep the SDK and the handle hit test in sync.
internal const val PANEL_RAY_LIMIT = 60f
internal const val SCREEN_ARC = .8f
internal const val MIN_PANEL_SIZE = .28f
val panelButtons = ButtonBits.ButtonTriggerL or ButtonBits.ButtonTriggerR or ButtonBits.ButtonA

data class ScreenFrame(val pose: Pose, val width: Float, val height: Float, val curved: Boolean = false) {
    val aspect get() = width / height
    fun gripScale(requested: Float): Float {
        // Always permit the starting pose, including panels created by a layout.
        val lower = min(1f, MIN_PANEL_SIZE / min(width, height))
        val upper = max(1f, 6f / max(width, height))
        return requested.coerceIn(lower, upper)
    }
    // The logical pose is the middle pixel. Spatial's cylinder mesh and layer
    // are both anchored at the axis, one radius behind that pixel in local Z.
    fun layerPose(): Pose = if (!curved) pose
        else Pose(pose * Vector3(0f, 0f, -width / SCREEN_ARC), pose.q)

    fun pointAt(x: Float, y: Float): Vector3 {
        if (!curved) return Vector3(x, y, 0f)
        val radius = width / SCREEN_ARC
        val angle = x / radius
        return Vector3(radius * sin(angle), y, radius * (cos(angle) - 1f))
    }

    // Work in the panel plane, including the space just outside the XR collider.
    fun intersect(ray: Pose): Vector3? {
        val local = pose.inverse() * ray
        val direction = local.forward()
        if (curved) {
            // The center of the screen is tangent to z = 0. Unwrap arc length
            // into the same texture coordinates used by the flat panel.
            val radius = width / SCREEN_ARC
            val x = local.t.x
            val z = local.t.z + radius
            val a = direction.x * direction.x + direction.z * direction.z
            val b = x * direction.x + z * direction.z
            val discriminant = b * b - a * (x * x + z * z - radius * radius)
            if (a < .0001f || discriminant < 0f) return null
            val distance = (sqrt(discriminant) - b) / a
            if (distance !in .01f..PANEL_RAY_LIMIT) return null
            val point = local.t + direction * distance
            val angle = atan2(point.x, point.z + radius)
            if (abs(angle) > 1.57f) return null
            return Vector3(angle * radius, point.y, 0f)
        }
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

    fun fitAspect(ratio: Float): ScreenFrame {
        if (ratio <= 0f) return this
        val h = sqrt((width * width + height * height) / (1f + ratio * ratio))
            .coerceIn(max(MIN_PANEL_SIZE, MIN_PANEL_SIZE / ratio), min(6f, 6f / ratio))
        return copy(width = h * ratio, height = h)
    }

    // Fix the opposite corner. Each dimension follows its own axis.
    fun resize(edge: Pair<Int, Int>, delta: Vector3, ratio: Float = 0f): ScreenFrame {
        val (x, y) = edge
        var w = (width + x * delta.x).coerceIn(min(width, MIN_PANEL_SIZE), max(width, 6f))
        var h = (height + y * delta.y).coerceIn(min(height, MIN_PANEL_SIZE), max(height, 6f))
        if (ratio > 0f) {
            // Project the dragged corner onto the video's diagonal.
            h = ((ratio * (width + x * delta.x) + height + y * delta.y) / (1f + ratio * ratio))
                .coerceIn(max(MIN_PANEL_SIZE, MIN_PANEL_SIZE / ratio), min(6f, 6f / ratio))
            w = ratio * h
        } else if (w > h * 5) w = h * 5
        else if (h > w * 5) h = w * 5
        val offset = Vector3(x * (w - width) / 2, y * (h - height) / 2, 0f)
        return copy(pose = Pose(pose * offset, pose.q), width = w, height = h)
    }
}

// Main panel is 1920 x 1080 at 360 dpi. Preserve the press point during
// small trigger-induced ray motion. Once a drag starts, never snap it back.
internal class MainTapAnchor {
    private var dragging = false
    fun hold(dx: Float, dy: Float, elapsedMs: Long): Boolean {
        if (dragging) return false
        val x = dx * 1920f
        val y = dy * 1080f
        val radius = 24f * 360f / 160f
        dragging = elapsedMs > 160L || x*x + y*y > radius*radius
        return !dragging
    }
}

private data class Hit(
    val panel: Entity, val frame: ScreenFrame, val local: Vector3, val edge: Pair<Int, Int>,
) {
    val world get() = frame.pose * frame.pointAt(local.x, local.y)
}

private class Grab(val owner: Entity, val controller: Pose, val hit: Hit, val button: Int) {
    val frame = hit.frame
    val target = hit.panel
    val point = hit.world
    var filtered = controller
    var lastUpdate = SystemClock.uptimeMillis()
    var depth = 0f
    var scale = 1f
    var preview: ScreenFrame? = null
}

// Project every move onto the original surface, even after crossing a panel
// boundary. A ray parallel to the surface keeps the last valid position.
private class PanelTouch(val owner: Entity, val hit: Hit, val started: Long, val button: Int, val anchor: MainTapAnchor?) {
    var point = hit.local
    var sentDown = false

    fun dispatch(theater: TheaterActivity, action: Int, now: Long) {
        val x = .5f + point.x / hit.frame.width
        val y = .5f - point.y / hit.frame.height
        theater.touch(hit.panel, action, x, y, started, now, owner.id.toInt())
    }

    fun move(theater: TheaterActivity, ray: Pose, released: Boolean) {
        val now = SystemClock.uptimeMillis()
        // Allow the grip and face buttons to settle before starting a touch.
        if (!sentDown) {
            if (!released && now - started < 65) return
            dispatch(theater, MotionEvent.ACTION_DOWN, started)
            sentDown = true
        }
        val next = hit.frame.intersect(ray)
        if (next != null && next != point && anchor?.hold(
                (next.x - hit.local.x) / hit.frame.width,
                (next.y - hit.local.y) / hit.frame.height,
                now - started,
            ) != true) {
            point = next
            dispatch(theater, MotionEvent.ACTION_MOVE, now)
        }
        if (released) dispatch(theater, MotionEvent.ACTION_UP, now)
    }
}

/** One controller owns the gesture until release, even outside the panel. */
@Suppress("DEPRECATION")
class ScreenGesture(
    private val theater: TheaterActivity,
    private val library: Entity,
) : SystemBase() {
    private var grab: Grab? = null
    private var touch: PanelTouch? = null
    private var backTarget: Entity? = null
    private val shortcut = EnvironmentShortcut()
    val adjustingMain get() = grab?.target == library
    private val grip = ButtonBits.ButtonSqueezeL or ButtonBits.ButtonSqueezeR
    private val controllers = Query.where { has(Controller.id, Transform.id) }.build()
    private var heldDirections = 0
    private val recenterClick = StickDoubleClick()
    private val scroll = PanelScroll(theater, library)
    private val leftStick = StickMotion()
    private val rightStick = StickMotion()
    // ISDK publishes scroll input in EARLY, before this NORMAL system runs.
    private val xrScroll = mutableMapOf<Entity, StickMotion.Offset>()
    private val loggedSpeeds = BooleanArray(4)

    private fun hand(source: Entity): String? = if (source.hasComponent<AvatarAttachment>())
        source.getComponent<AvatarAttachment>().type else null

    private fun motion(source: Entity, buttons: Int): StickMotion.Offset {
        val stick = when (hand(source)) {
            "left_controller" -> leftStick
            "right_controller" -> rightStick
            else -> null
        }
        if (stick?.active == true) return stick.motion(buttons)
        return xrScroll[source] ?: stick?.motion(buttons) ?: StickMotion.digital(buttons)
    }

    fun onPointer(event: PointerEvent) {
        if (event.semanticType != SemanticType.Scroll.id) return
        if (event.type == PointerEventType.Unselect.id ||
            event.type == PointerEventType.Unhover.id || event.type == PointerEventType.Cancel.id) {
            xrScroll.remove(event.source)
            return
        }
        val axes = event.scrollInfo
        val correction = if (hand(event.source) == "left_controller") -theater.tuning.angle else theater.tuning.angle
        val motion = StickMotion.speed(axes.x, axes.y, correction)
        xrScroll[event.source] = motion
        if (motion != StickMotion.neutral) {
            val band = (4 * max(abs(axes.x), abs(axes.y))).toInt().coerceIn(0, 3)
            if (!loggedSpeeds[band]) {
                loggedSpeeds[band] = true
                Log.i("KazumiVR", "Interaction SDK thumbstick x=${axes.x} y=${axes.y}, speed=$motion")
            }
        }
    }
    private var loggedAnalog = false
    private var waitForStickRelease = false
    private val leftTrigger = TriggerInput()
    private val rightTrigger = TriggerInput()

    fun displayChanged() {
        leftTrigger.displayChanged()
        rightTrigger.displayChanged()
    }

    fun readAxes(event: MotionEvent) {
        if (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) ||
            event.actionMasked != MotionEvent.ACTION_MOVE) return
        leftTrigger.sample(event.getAxisValue(MotionEvent.AXIS_LTRIGGER), event.eventTime, theater.tuning)
        rightTrigger.sample(event.getAxisValue(MotionEvent.AXIS_RTRIGGER), event.eventTime, theater.tuning)
        leftStick.sample(event.getAxisValue(MotionEvent.AXIS_X), -event.getAxisValue(MotionEvent.AXIS_Y), -theater.tuning.angle)
        val rx = event.getAxisValue(MotionEvent.AXIS_RX)
        val ry = event.getAxisValue(MotionEvent.AXIS_RY)
        rightStick.sample(
            if (rx != 0f) rx else event.getAxisValue(MotionEvent.AXIS_Z),
            if (ry != 0f) -ry else -event.getAxisValue(MotionEvent.AXIS_RZ), theater.tuning.angle,
        )
        if (!loggedAnalog && (leftStick.active || rightStick.active)) {
            loggedAnalog = true
            Log.i("KazumiVR", "Analog thumbstick motion available")
        }
    }

    fun cancel() {
        cancelTouch()
        shortcut.reset()
        backTarget = null
        grab = null
        heldDirections = 0
        recenterClick.reset()
        leftTrigger.reset()
        rightTrigger.reset()
        leftStick.reset()
        rightStick.reset()
        xrScroll.clear()
        waitForStickRelease = false
        scroll.finish(cancel = true)
        theater.guide(null)
        theater.blockPanelInput(false)
    }

    // The lease cancels any injected touch. Drop only this panel's local
    // owners so a later release cannot end a new panel's gesture.
    fun forgetSide(panel: Entity) {
        if (touch?.hit?.panel == panel) touch = null
        if (grab?.target == panel) grab = null
        if (backTarget == panel) backTarget = null
        scroll.forget(panel)
    }

    private fun cancelTouch() {
        val active = touch ?: return
        touch = null
        if (active.sentDown) active.dispatch(theater, MotionEvent.ACTION_CANCEL, SystemClock.uptimeMillis())
    }

    private fun hit(panel: Entity, pose: Pose): Hit? {
        val frame = theater.frameOf(panel)
        val local = frame.intersect(pose) ?: return null
        val edge = frame.handle(local) ?: return null
        if (!theater.movable(panel) && edge != interior) return null
        if (theater.lockedScreen(panel) && edge.first != 0 && edge.second != 0) return null
        return Hit(panel, frame, local, edge)
    }

    private fun target(pose: Pose): Hit? {
        fun distance(hit: Hit) = (hit.world - pose.t).length()
        var nearest = hit(library, pose)
        for (panel in theater.pointerPanels) {
            if (!theater.isVisible(panel)) continue
            val candidate = hit(panel, pose) ?: continue
            val current = nearest
            // A nearer resize handle occludes content behind it, including
            // the part of the handle outside the visible panel collider.
            if (current == null || distance(candidate) < distance(current)) nearest = candidate
        }
        return nearest
    }

    override fun execute() {
        theater.advanceCinemaLights()
        if (theater.coveringCinemaChange()) return
        var hover: Hit? = null
        var scrolling: Hit? = null
        var scrollDevice = 0
        var scrollMotion = StickMotion.neutral
        var allButtons = 0
        var changedButtons = 0
        var tracked = false
        var touchTracked = false
        var back: Hit? = null
        var releasedBack: Entity? = null
        for (source in Query.eval(controllers)) {
            val controller = source.getComponent<Controller>()
            if (!controller.isActive) continue
            val type = hand(source)
            val raw = controller.buttonState
            var buttons = raw
            var changed = controller.changedButtons
            val trigger = when (type) {
                "left_controller" -> leftTrigger
                "right_controller" -> rightTrigger
                else -> null
            }
            if (trigger != null) {
                val bit = if (trigger === leftTrigger) ButtonBits.ButtonTriggerL else ButtonBits.ButtonTriggerR
                val edge = trigger.update(raw and bit != 0, changed and bit != 0, SystemClock.uptimeMillis())
                buttons = if (trigger.down) raw or bit else raw and bit.inv()
                changed = if (edge) changed or bit else changed and bit.inv()
                if (edge) theater.traceMain((if (trigger.digital) "key" else "axis") +
                    (if (trigger.down) "+" else "-"))
            }
            allButtons = allButtons or buttons
            changedButtons = changedButtons or changed
            val down = buttons and changed
            if (theater.tuning.vibration && down and ControllerTuning.tactileButtons != 0 &&
                (type == "left_controller" || type == "right_controller")) {
                theater.vibrate(type == "left_controller")
            }
            if (shortcut.update(buttons)) theater.toggleEnvironment()
            if (shortcut.consuming) {
                cancelTouch()
                backTarget = null
                grab = null
                continue
            }
            if (buttons and grip != 0) {
                cancelTouch()
                backTarget = null
            }
            if (controller.changedButtons and ButtonBits.ButtonB != 0 && buttons and ButtonBits.ButtonB == 0) {
                releasedBack = backTarget
                backTarget = null
            }
            val held = grab
            if (held != null && held.owner != source) continue
            val pose = source.getComponent<Transform>().transform
            val pressed = touch
            if (pressed != null) {
                if (pressed.owner != source) continue
                touchTracked = true
                if (!theater.isVisible(pressed.hit.panel) || buttons and ButtonBits.ButtonB != 0) {
                    cancelTouch()
                } else {
                    val released = buttons and pressed.button == 0
                    pressed.move(theater, pose, released)
                    if (released) touch = null
                }
                continue
            }
            if (held != null) {
                tracked = true
                if (!theater.isVisible(held.target)) {
                    grab = null
                } else if (buttons and held.button == 0) {
                    held.preview?.let { theater.updateFrame(held.target, it.fitAspect(theater.videoAspectFor(held.target))) }
                    grab = null
                } else if (held.button and grip == 0 || buttons and (panelButtons or ButtonBits.ButtonB) == 0) {
                    update(held, pose, buttons)
                }
                continue
            }
            if (down and (grip or panelButtons) != 0) theater.finishMovieResize()
            val hit = target(pose)
            if (down and panelButtons != 0) theater.traceMain(when {
                hit == null -> "miss"
                hit.panel != library -> "other"
                hit.edge != interior -> "handle"
                else -> "main"
            })
            if (hit == null) continue
            if (buttons and ButtonBits.ButtonB != 0) {
                if (down and ButtonBits.ButtonB != 0 && buttons and (panelButtons or grip) == 0) back = hit
                continue
            }
            if (theater.previewing && hit.panel == library) continue
            val moving = down and grip != 0
            if (theater.movable(hit.panel) && (moving || (hit.edge != interior && down and panelButtons != 0))) {
                val button = down and (if (moving) grip else panelButtons)
                theater.undock(hit.panel)
                grab = Grab(source, pose.copy(), hit, button)
                tracked = true
                continue
            }
            if (down and panelButtons != 0 && buttons and grip == 0) {
                scroll.finish(cancel = true)
                touch = PanelTouch(source, hit, SystemClock.uptimeMillis(),
                    Integer.lowestOneBit(down and panelButtons),
                    if (hit.panel == library) MainTapAnchor() else null)
                touchTracked = true
                continue
            }
            if (!theater.movable(hit.panel)) continue
            if (hit.edge != interior) hover = hit
            if (hit.edge == interior && (xrScroll.containsKey(source) || buttons and stickDirections != 0 ||
                    leftStick.active || rightStick.active)) {
                val motion = motion(source, buttons)
                if (motion != StickMotion.neutral) {
                    scrolling = hit
                    scrollMotion = motion
                    scrollDevice = source.id.toInt()
                }
            }
        }
        if (!tracked) grab = null
        if (!touchTracked) cancelTouch()
        shortcut.endFrame(allButtons)
        val held = grab
        // Release touches and back immediately. Only a direction carried over
        // from adjustment stays muted, until that direction is released.
        val adjusting = held != null || allButtons and grip != 0 || shortcut.consuming
        // Recenter also works when neither ray hits a panel.
        val stickMoved = leftStick.active || rightStick.active || xrScroll.values.any { it != StickMotion.neutral }
        // ISDK produces a Move event per hover frame. Never carry motion
        // over a lost ray, a different panel, or a disconnected controller.
        fun StickMotion.Offset.strong() = max(abs(x), abs(y)) >= 1.2f
        val strongMotion = leftStick.motion(0).strong() || rightStick.motion(0).strong() ||
            xrScroll.values.any { it.strong() }
        xrScroll.clear()
        if (recenterClick.update(allButtons, changedButtons, adjusting, SystemClock.uptimeMillis(), strongMotion)) {
            theater.requestRecenter()
        }
        heldDirections = if (adjusting) allButtons and stickDirections else heldDirections and allButtons
        waitForStickRelease = stickMoved && (adjusting || waitForStickRelease)
        val muted = adjusting || heldDirections != 0 || waitForStickRelease
        theater.blockPanelInput(adjusting, muted)
        if (held != null) {
            scroll.finish(cancel = true)
            if (held.button and grip != 0) theater.guide(null)
            else theater.guide(held.preview ?: theater.frameOf(held.target),
                held.hit.edge, held.preview != null)
            return
        }
        theater.guide(hover?.frame, hover?.edge ?: interior)
        if (!adjusting && back != null) backTarget = back.panel
        if (!adjusting && releasedBack != null && theater.isVisible(releasedBack)) theater.back(releasedBack)
        if (muted || scrolling == null || allButtons and panelButtons != 0 || back != null) {
            scroll.finish(cancel = muted || back != null)
        } else {
            scroll.move(scrolling, scrollMotion, scrollDevice)
        }
    }

    private fun update(held: Grab, raw: Pose, buttons: Int) {
        val now = SystemClock.uptimeMillis()
        val seconds = (now - held.lastUpdate).coerceAtLeast(0L) / 1000f
        held.lastUpdate = now
        val dt = seconds.coerceAtMost(.05f)
        val deltaRay = (raw.forward() - held.filtered.forward()).length()
        val distanceMoved = (raw.t - held.filtered.t).length() + deltaRay
        val pose = held.filtered.lerp(raw, theater.tuning.filterAmount(seconds, distanceMoved))
        held.filtered = pose
        val start = held.frame
        if (held.button and grip == 0) {
            val delta = (start.intersect(pose) ?: return) - held.hit.local
            val (x, y) = held.hit.edge
            if (x != 0 && y != 0) {
                held.preview = start.resize(held.hit.edge, delta, theater.videoAspectFor(held.target))
            } else {
                // Straight handles rotate around one local axis only.
                val rotation = if (x != 0) {
                    val yaw = (-delta.x / start.width * 120f).coerceIn(-85f, 85f)
                    start.pose.q * Quaternion.fromEuler(0f, yaw, 0f)
                } else {
                    val pitch = (delta.y / start.height * 100f).coerceIn(-85f, 85f)
                    start.pose.q * Quaternion.fromEuler(pitch, 0f, 0f)
                }
                if (theater.lockedScreen(held.target)) theater.rotateCinema(rotation)
                else theater.updateFrame(held.target, start.copy(pose = Pose(start.pose.t, rotation)))
            }
            return
        }
        val transform = pose * held.controller.inverse()
        if (theater.lockedScreen(held.target)) {
            // The viewer-to-screen axis stays fixed in length. Translation changes
            // its direction, while controller rotation moves the entire room.
            theater.updateFrame(held.target, start.copy(pose = transform * start.pose))
            return
        }
        val direction = motion(held.owner, buttons)
        val depth = sign(direction.y)
        val zoom = sign(direction.x)
        val distance = (held.point - held.controller.t).length()
        // Re-grabbing a far edge must not pull the whole screen forward.
        if (depth != 0f) {
            held.depth = (held.depth + depth * dt).coerceIn(min(0f, .3f - distance), max(0f, 12f - distance))
        }
        if (zoom != 0f) held.scale = start.gripScale(held.scale * (1 + zoom * dt))
        val rotated = transform * start.pose
        val offset = (rotated.t - transform * held.point) * (held.scale - 1f)
        val moved = Pose(rotated.t + offset + pose.forward() * held.depth, rotated.q)
        val w = start.width * held.scale
        val h = start.height * held.scale
        theater.updateFrame(held.target, start.copy(pose = moved, width = w, height = h))
    }
}

// Use wheel events for continuous vertical scrolling. PageView still needs a horizontal drag.
private class PanelScroll(private val theater: TheaterActivity, private val library: Entity) {
    private var panel: Entity? = null
    private var last = 0L
    private var x = 0f
    private var y = 0f
    private var travel = 0f
    private var wheel = false

    fun move(hit: Hit, motion: StickMotion.Offset, device: Int) {
        val now = SystemClock.uptimeMillis()
        val useWheel = hit.panel == library || (motion.x == 0f && theater.directSide(hit.panel))
        if (panel != hit.panel || wheel != useWheel) finish(cancel = true)
        wheel = useWheel
        if (now == last) return
        val first = last == 0L
        if (first || wheel) {
            panel = hit.panel
            travel = 0f
            x = .5f + hit.local.x / hit.frame.width
            y = .5f - hit.local.y / hit.frame.height
            if (!wheel) theater.sidePointer(hit.panel, 0, x, y, now - 1)
        }
        val seconds = (if (first) 16L else (now - last).coerceAtMost(50)) / 1000f
        last = now
        if (wheel) {
            val step = seconds * 10f
            theater.scrollWindow(hit.panel.takeUnless { it == library }, x, y, motion.x * step, motion.y * step, now, device)
            return
        }
        val step = seconds * .85f
        travel += step * max(abs(motion.x), abs(motion.y))
        x -= motion.x * step
        y += motion.y * step
        theater.sidePointer(hit.panel, 2, x, y, now)
    }

    fun forget(target: Entity) {
        if (panel == target) {
            panel = null
            last = 0L
        }
    }

    fun finish(cancel: Boolean) {
        val target = panel ?: return
        panel = null
        last = 0L
        if (wheel) return
        // A nudge below Flutter's drag slop must never click the item underneath.
        val action = if (cancel || travel < .07f) MotionEvent.ACTION_CANCEL else MotionEvent.ACTION_UP
        theater.sidePointer(target, action, x, y, SystemClock.uptimeMillis())
    }
}
