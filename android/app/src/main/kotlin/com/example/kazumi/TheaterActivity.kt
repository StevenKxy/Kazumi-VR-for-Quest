package com.example.kazumi

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.graphics.BitmapFactory
import android.hardware.display.DisplayManager
import android.view.Display
import android.view.InputDevice
import android.util.Log
import android.view.MotionEvent
import android.widget.Toast
import com.meta.spatial.core.Entity
import com.meta.spatial.core.Pose
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.SpatialFeature
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.*
import com.meta.spatial.toolkit.*
import com.meta.spatial.isdk.IsdkSystem
import com.meta.spatial.vr.LocomotionSystem
import com.meta.spatial.vr.VRFeature
import com.meta.spatial.vr.VrInputSystemType
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import java.util.concurrent.CompletableFuture
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min

class TheaterActivity : AppSystemActivity() {
    companion object {
        private var instance = WeakReference<TheaterActivity>(null)
        val current get() = instance.get()
        var main = WeakReference<MainActivity>(null)
        var channel: MethodChannel? = null
        var sideChannel: MethodChannel? = null
        var navigation: io.flutter.embedding.engine.systemchannels.NavigationChannel? = null
    }

    private val preferences by lazy { getSharedPreferences("quest", MODE_PRIVATE) }
    private var environment = "pass"
    private var loadedPanorama: String? = null
    private var pendingPanorama = false
    private var curved = false
    private var curveHeight = 1.0125f
    private var libraryObject: PanelSceneObject? = null
    private var overlayObject: PanelSceneObject? = null
    private var guideObject: PanelSceneObject? = null
    private var guideMeshAspect = 0f
    private var guideLayerAspect = 0f
    private var restoreRate = true
    private lateinit var library: Entity
    private lateinit var overlayPanel: Entity
    private lateinit var gestures: ScreenGesture
    private class SideWindow(
        val id: Int, val slot: Int, var frame: ScreenFrame, val messenger: BinaryMessenger,
    ) {
        val frameChannel = "com.kazumi.vr/side/frame/$id"
        var view: QuestSideView? = null
        var pending: ByteBuffer? = null
        var visible = false
        var docked = true
    }

    private val sides = linkedMapOf<Entity, SideWindow>()
    private val sideEntities = mutableMapOf<Int, Entity>()
    val sidePanels get() = sides.keys
    fun isVisible(panel: Entity) = panel == library || sides[panel]?.visible == true

    private var overlay: TheaterOverlay? = null
    private var overlayActive = false
    private var sessionNumber = 0
    private var firstBullet = true
    private var activeSession = 0
    private var ratio = 0f
    private val initialFrame = ScreenFrame(Pose(Vector3(0f, 0f, 2.4f)), 1.8f, 1.0125f)
    private var frame = initialFrame
    private data class CenterPreview(val anchor: Pose, val original: ScreenFrame, var settings: Recenter)
    private var preview: CenterPreview? = null
    val previewing get() = preview != null
    private var fittedPlayback = false
    private var playbackPage = 0
    private var resize: ValueAnimator? = null
    private val sideShapeWidth = .735f
    private val sideShapeHeight = .98f
    private val sideWidthRatio = sideShapeWidth / 1.8f
    private val sideHeightRatio = sideShapeHeight / 1.0125f
    private lateinit var guidePanel: Entity
    private var guideView: WindowGuide? = null
    private var guideFrame: ScreenFrame? = null
    private var danmakuDepth = .096f
    var scrollBlocked = false
        private set
    var inputBlocked = false
        private set
    private var sky: Entity? = null
    @Volatile private var panoramaVersion = 0
    private val panoramaLoader = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var skyTexture: SceneTexture? = null
    private var skyMaterial: SceneMaterial? = null

    fun frameOf(panel: Entity) = sides[panel]?.frame ?: frame

    private fun sideScale(screen: ScreenFrame) =
        Vector3(screen.width / sideShapeWidth, screen.height / sideShapeHeight, 1f)

    fun updateFrame(panel: Entity, next: ScreenFrame) {
        val side = sides[panel]
        if (side == null && panel != library) return
        val previous = frameOf(panel)
        val scale = if (side != null) {
            side.frame = next
            sideScale(next)
        } else {
            frame = next
            if (curved && abs(1.8f / next.aspect - curveHeight) > .0001f) reshapePlayback()
            if (ratio > 0) placeOverlay()
            mainScale(next.width, next.height)
        }
        panel.setComponents(listOf(Transform(next.layerPose()), Scale(scale)))
        if (abs(previous.aspect - next.aspect) > .000001f) sendLayout(panel)
    }

    fun blockPanelInput(blocked: Boolean, heldDirection: Boolean = false) {
        scrollBlocked = blocked || heldDirection
        if (blocked == inputBlocked) return
        inputBlocked = blocked
        Log.d("KazumiVR", "Window adjustment: blocked=$blocked, stickHeld=$heldDirection")
        if (blocked) {
            main.get()?.cancelPanelTouch()
            sides.values.forEach { it.view?.cancelTouch() }
        }
    }

    fun guide(next: ScreenFrame?, edge: Pair<Int, Int> = 0 to 0, preview: Boolean = false) {
        if (next == null) {
            if (guideFrame != null) guidePanel.setComponent(Visible(false))
            guideFrame = null
            return
        }
        guideView?.show(edge, next.aspect, preview)
        if (guideFrame === next) return
        // Cylinder layers derive height from the arc length and aspect. Use a
        // matching mesh at rest and update only the layer during a corner drag.
        val aspect = if (next.curved) next.aspect else 0f
        val arc = SCREEN_ARC * 1.1f
        if ((guideMeshAspect > 0f) != next.curved ||
            (!preview && abs(guideMeshAspect - aspect) > .001f)) {
            val config = if (next.curved) ui(1f, 1f / aspect, 1024, 768, arc)
                else ui(1f, 1f, 1024, 768)
            val panel = guideObject ?: return
            panel.reshape(config.toPanelConfigOptions())
            panel.layer?.setZIndex(10)
            guideMeshAspect = aspect
            guideLayerAspect = aspect
            guideView?.invalidate()
        }
        if (next.curved && abs(guideLayerAspect - aspect) > .001f) {
            val layer = guideObject?.layer as? SceneCylinderLayer
            layer?.updateLayer(1f / arc, arc, aspect, .5f, .5f, StereoMode.None.ordinal)
            guideLayerAspect = aspect
        }
        val w = next.width * 1.1f
        val h = next.height * 1.1f
        val scale = if (next.curved) Vector3(w, h * guideMeshAspect, w) else Vector3(w, h, 1f)
        guidePanel.setComponents(listOf(
            Transform(next.layerPose() * Pose(Vector3(0f, 0f, -.004f))),
            Scale(scale),
        ))
        if (guideFrame == null) guidePanel.setComponent(Visible(true))
        guideFrame = next
    }

    private fun sendLayout(panel: Entity) {
        val aspect = frameOf(panel).aspect.toDouble()
        if (panel == library) channel?.invokeMethod("layout", aspect)
        else sides[panel]?.let { sideChannel?.invokeMethod("layout", listOf(it.id, aspect)) }
    }

    // Only the sky, controllers and rays use the stereo eye buffers. UI and
    // video have independent composition layers with their own pixel sizes.
    override fun renderConfiguration() = RenderConfiguration(suggestRenderSizeScale = .85f)

    override fun registerFeatures(): List<SpatialFeature> = listOf(
        VRFeature(this, shouldConsumeLeftRightInput = false, inputSystemType = VrInputSystemType.INTERACTION_SDK)
    )

    private fun ui(width: Float, height: Float, px: Int, py: Int,
                   arc: Float = 0f, dpi: Int = 160) = UIPanelSettings(
        input = PanelInputOptions(clickButtons = 0),
        shape = if (arc > 0f) CylinderShapeOptions(radius = width / arc, width = width, height = height)
            else QuadShapeOptions(width = width, height = height),
        display = DpDisplayOptions(width = px.toFloat(), height = py.toFloat(), dpi = dpi),
        rendering = UIPanelRenderOptions(PanelRenderMode.Layer(PanelShapeLayerBlendType.ALPHA_BLEND)),
    )

    private fun mainScale(width: Float, height: Float) =
        Vector3(width / 1.8f, height / curveHeight, if (curved) width / 1.8f else 1f)

    // Match the two cylinders' radii and heights in mesh space. Scaling a
    // square cylinder non-uniformly distorts glyphs on the compositor layer.
    private fun reshapePlayback() {
        curveHeight = if (curved) 1.8f / frame.aspect else 1.0125f
        val arc = if (curved) SCREEN_ARC else 0f
        libraryObject?.reshape(ui(1.8f, curveHeight, 1920, 1080, arc, 360).toPanelConfigOptions())
        val overlayConfig = if (curved) ui(2.25f, curveHeight, 1920, 864, arc * 1.25f)
            else ui(1f, 1f, 1920, 864)
        overlayObject?.reshape(overlayConfig.toPanelConfigOptions())
        overlayObject?.layer?.setZIndex(1)
    }

    // Reshape the live swapchain so switching modes doesn't restart Flutter or the player.
    private fun setCurved(enabled: Boolean) {
        if (enabled == curved) return
        finishMovieResize()
        curved = enabled
        reshapePlayback()
        updateFrame(library, frame.copy(curved = enabled))
        sides.forEach { (entity, window) ->
            if (window.docked) updateFrame(entity, sideFrame(window.slot))
        }
    }

    override fun registerPanels(): List<PanelRegistration> = listOf(
        ActivityPanelRegistration(
            R.id.library_panel,
            classIdCreator = { MainActivity::class.java },
            settingsCreator = { ui(1.8f, 1.0125f, 1920, 1080, dpi = 360) },
            panelSetup = { panel, _ -> libraryObject = panel },
        ),
        ViewPanelRegistration(
            R.id.guide_panel,
            dynamicViewCreator = { _, context -> WindowGuide(context).also { guideView = it } },
            settingsCreator = { ui(1f, 1f, 1024, 768) },
            // Distance sorting can put a dragged corner behind the old window.
            panelSetupWithRootView = { _, panel, _ ->
                guideObject = panel
                panel.layer?.setZIndex(10)
            },
        ),
        ViewPanelRegistration(
            R.id.overlay_panel,
            dynamicViewCreator = { _, context ->
                TheaterOverlay(context) { active ->
                    overlayActive = active
                    if (ratio > 0f && resize == null && current === this) {
                        overlayPanel.setComponent(Visible(active))
                    }
                }.also { overlay = it }
            },
            settingsCreator = { ui(1f, 1f, 1920, 864) },
            panelSetupWithRootView = { _, panel, _ -> overlayObject = panel },
        ),
        ViewPanelRegistration(
            R.id.side_panel,
            dynamicViewCreator = { entity, context ->
                val view = QuestSideView(context) { action, x, y, time ->
                    sidePointer(entity, action, x, y, time)
                }
                sides[entity]?.let { window ->
                    window.view = view
                    window.pending?.let { drawSide(entity, window, it) }
                }
                view
            },
            settingsCreator = { ui(sideShapeWidth, sideShapeHeight, 720, 960) },
        ),
    )

    @Suppress("DEPRECATION")
    override fun onSceneReady() {
        super.onSceneReady()
        instance = WeakReference(this)
        systemManager.findSystem<LocomotionSystem>().enableLocomotion(false)

        scene.setReferenceSpace(ReferenceSpace.LOCAL)
        scene.setPanelControllerScrollFactor(0f)
        scene.enablePassthrough(true)
        library = Entity.create(Panel(R.id.library_panel), Transform(frame.pose), Scale(), Visible(true))
        guidePanel = Entity.create(Panel(R.id.guide_panel, MeshCollision.NoCollision),
            Transform(), Scale(), Visible(false))
        overlayPanel = Entity.create(Panel(R.id.overlay_panel, MeshCollision.NoCollision),
            Transform(), Scale(), Visible(false))
        gestures = ScreenGesture(this, library)
        systemManager.registerSystem(gestures)
        systemManager.findSystem<IsdkSystem>().apply {
            setScenePointerDistance(PANEL_RAY_LIMIT)
            registerObserver(gestures::onPointer)
        }
        restoreEnvironment(preferences.getString("environment", "pass") ?: "pass")
        Log.i("KazumiVR", "Library scene ready")
    }

    fun readAxes(event: MotionEvent) {
        if (::gestures.isInitialized) gestures.readAxes(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        readAxes(event)
        return super.dispatchGenericMotionEvent(event)
    }

    fun requestRecenter() {
        runOnUiThread {
            if (current === this && !previewing) channel?.invokeMethod("recenter", null)
        }
    }

    private fun savedCenter() = Recenter(
        preferences.getFloat("centerDistance", 2.4f),
        preferences.getFloat("centerPitch", 0f),
        preferences.getFloat("centerRoll", 0f),
    )

    private fun beginPreview(): List<Double>? {
        if (previewing || playbackPage != 0) return null
        gestures.cancel()
        val state = CenterPreview(scene.getViewerPose().removePitchAndRoll(), frame, savedCenter())
        preview = state
        updateFrame(library, initialFrame.copy(pose = state.settings.pose(state.anchor)))
        return state.settings.values()
    }

    private fun finishPreview(save: Boolean) {
        val state = preview ?: return
        preview = null
        if (save) {
            preferences.edit()
                .putFloat("centerDistance", state.settings.distance)
                .putFloat("centerPitch", state.settings.pitch)
                .putFloat("centerRoll", state.settings.roll)
                .apply()
        } else {
            updateFrame(library, state.original)
        }
    }

    private fun center() {
        if (previewing) return
        finishMovieResize()
        gestures.cancel()
        val pose = savedCenter().pose(scene.getViewerPose().removePitchAndRoll())
        if (ratio > 0) {
            val width = min(2.56f, 1.55f * ratio)
            updateFrame(library, ScreenFrame(pose, width, width / ratio, curved))
        } else {
            updateFrame(library, initialFrame.copy(pose = pose, curved = curved))
        }
        sides.forEach { (entity, window) ->
            window.docked = true
            updateFrame(entity, sideFrame(window.slot))
        }
    }

    fun finishMovieResize() {
        resize?.end()
    }

    private fun showMovie(result: MethodChannel.Result) {
        val start = frame
        val diagonal = hypot(start.width, start.height)
        val height = (diagonal / hypot(1f, ratio))
            .coerceIn(maxOf(.28f, .28f / ratio), minOf(6f, 6f / ratio))
        val target = start.copy(width = height * ratio, height = height)
        fun ready() {
            if (!gestures.adjustingMain) updateFrame(library, target)
            else placeOverlay()
            overlayPanel.setComponent(Visible(overlayActive))
            result.success(true)
        }
        if (gestures.adjustingMain || abs(start.aspect / ratio - 1f) < .015f) {
            ready()
            return
        }

        // Animate only the loading quad. Flutter lays out once, before revealing video.
        val animator = ValueAnimator.ofFloat(0f, 1f)
        resize = animator
        animator.duration = 180L
        animator.addUpdateListener {
            val t = it.animatedFraction
            val width = start.width + (target.width - start.width) * t
            val h = start.height + (target.height - start.height) * t
            val intermediate = start.copy(width = width, height = h)
            library.setComponents(listOf(Transform(intermediate.layerPose()), Scale(mainScale(width, h))))
        }
        animator.addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationCancel(animation: Animator) {
                // Exiting during the loading animation keeps the current dimensions.
                resize = null
                val t = animator.animatedFraction
                updateFrame(library, start.copy(
                    width = start.width + (target.width - start.width) * t,
                    height = start.height + (target.height - start.height) * t,
                ))
                result.success(false)
            }

            override fun onAnimationEnd(animation: Animator) {
                if (resize !== animator) return
                resize = null
                ready()
            }
        })
        animator.start()
    }

    // Hinge the inner edge to the screen in its own coordinate system.
    // The 30 degree inward fold gives a 150 degree interior angle.
    private fun sideFrame(slot: Int): ScreenFrame {
        val gap = .08f
        val sideWidth = frame.width * sideWidthRatio
        val sideHeight = frame.height * sideHeightRatio
        val direction = if (slot % 2 == 0) 1f else -1f
        val horizontal = slot < 2
        val x = if (horizontal) direction else 0f
        val y = if (horizontal) 0f else direction
        val turn = Quaternion.fromEuler(-30f * y, 30f * x, 0f)
        val hinge = frame.pointAt(x * frame.width / 2, y * frame.height / 2) + Vector3(x * gap, y * gap, 0f)
        val center = hinge + turn * Vector3(x * sideWidth / 2, y * sideHeight / 2, 0f)
        return ScreenFrame(frame.pose * Pose(center, turn), sideWidth, sideHeight)
    }

    private fun placeOverlay() {
        overlay?.screenAspect = frame.aspect
        // Keep the selected offset in centimetres across different screen depths.
        val viewer = scene.getViewerPose().t
        val towardViewer = viewer - frame.pose.t
        val screenDistance = towardViewer.length()
        val distance = minOf(danmakuDepth, (screenDistance - .05f).coerceAtLeast(0f))
        val fraction = if (screenDistance > 0f) distance / screenDistance else 0f
        val offset = towardViewer * fraction
        val scale = 1f - fraction
        val surface = frame.copy(pose = Pose(frame.pose.t + offset, frame.pose.q),
            width = frame.width * scale, height = frame.height * scale)
        val size = if (curved) mainScale(surface.width, surface.height)
            else Vector3(surface.width * 1.25f, surface.height, 1f)
        overlayPanel.setComponents(listOf(Transform(surface.layerPose()), Scale(size)))
    }

    fun sidePointer(entity: Entity, action: Int, x: Float, y: Float, time: Long) {
        val window = sides[entity] ?: return
        if (window.visible) sideChannel?.invokeMethod("pointer", listOf(window.id, action, x, y, time))
    }

    fun touch(panel: Entity, action: Int, x: Float, y: Float, start: Long, time: Long, device: Int) {
        if (panel != library) {
            sidePointer(panel, action, x, y, time)
            return
        }
        // Dispatch to the embedded display, not the Flutter activity. Android
        // chooses the top window (including Settings and permission dialogs)
        // and establishes IME focus while keeping the original touch target.
        val display = libraryObject?.display ?: return
        val event = MotionEvent.obtain(start, time, action, x * display.widthInPx, y * display.heightInPx,
            1f, 1f, 0, 1f, 1f, device, 0)
        event.source = InputDevice.SOURCE_TOUCHSCREEN
        try {
            display.dispatchEvent(event, false)
        } finally {
            event.recycle()
        }
    }

    fun scrollMain(x: Float, y: Float, dx: Float, dy: Float, time: Long, device: Int) {
        val display = libraryObject?.display ?: return
        val coords = MotionEvent.PointerCoords()
        coords.x = x * display.widthInPx
        coords.y = y * display.heightInPx
        coords.setAxisValue(MotionEvent.AXIS_HSCROLL, dx)
        coords.setAxisValue(MotionEvent.AXIS_VSCROLL, dy)
        val pointer = MotionEvent.PointerProperties().apply {
            id = 0
            toolType = MotionEvent.TOOL_TYPE_MOUSE
        }
        val event = MotionEvent.obtain(time, time, MotionEvent.ACTION_SCROLL, 1,
            arrayOf(pointer), arrayOf(coords), 0, 0, 1f, 1f, device, 0, InputDevice.SOURCE_MOUSE, 0)
        try {
            display.dispatchEvent(event, true)
        } finally {
            event.recycle()
        }
    }

    fun undock(panel: Entity) {
        sides[panel]?.docked = false
    }

    private fun drawSide(entity: Entity, window: SideWindow, bytes: ByteBuffer) {
        val view = window.view
        if (view == null) {
            // View creation is asynchronous. A static page may only ever send one frame.
            // Flutter owns the direct buffer only for the life of this callback.
            window.pending = ByteBuffer.allocate(bytes.remaining()).apply {
                put(bytes)
                flip()
            }
            return
        }
        window.pending = null
        view.update(bytes)
        if (!window.visible) {
            window.visible = true
            entity.setComponent(Visible(true))
        }
    }

    private fun openSide(id: Int, messenger: BinaryMessenger) {
        if (sideEntities.containsKey(id)) return
        if (sides.size >= 4) {
            val oldest = sides.values.first().id
            closeSide(oldest)
            sideChannel?.invokeMethod("dismiss", oldest)
        }
        val slot = (0..3).first { slot -> sides.values.none { it.slot == slot } }
        // Keep the editor upright and within reach even at maximum roll or pitch.
        val frame = preview?.let {
            ScreenFrame(Recenter(1.35f, 0f, 0f).pose(
                it.anchor * Pose(Vector3(0f), Quaternion.fromEuler(0f, 47f, 0f))
            ), .54f, .72f)
        } ?: sideFrame(slot)
        val entity = Entity.create()
        val window = SideWindow(id, slot, frame, messenger)
        sides[entity] = window
        messenger.setMessageHandler(window.frameChannel) { pixels, reply ->
            try {
                if (pixels != null && sides[entity] === window) drawSide(entity, window, pixels)
            } finally {
                reply.reply(null)
            }
        }
        sideEntities[id] = entity
        entity.setComponents(
            Panel(R.id.side_panel),
            Transform(frame.pose),
            Scale(sideScale(frame)),
            Visible(false),
        )
        sendLayout(entity)
        Log.d("KazumiVR", "Side opened: id=$id slot=$slot count=${sides.size}")
    }

    private fun closeSide(id: Int) {
        val entity = sideEntities.remove(id) ?: return
        sides.remove(entity)?.let {
            it.messenger.setMessageHandler(it.frameChannel, null)
            it.view?.cancelTouch()
        }
        entity.destroy()
        Log.d("KazumiVR", "Side closed: id=$id count=${sides.size}")
    }

    fun handleSide(call: MethodCall, result: MethodChannel.Result, messenger: BinaryMessenger) {
        when (call.method) {
            "open" -> openSide(call.arguments as Int, messenger)
            "close" -> closeSide(call.arguments as Int)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    fun back(panel: Entity) {
        if (panel == library) navigation?.popRoute()
        else sides[panel]?.let { sideChannel?.invokeMethod("back", it.id) }
    }

    private fun endMovie(session: Int) {
        if (session == 0 || session != activeSession) return
        Log.i("KazumiVR", "Playback $session released")
        resize?.cancel()
        activeSession = 0
        overlayPanel.setComponent(Visible(false))
        overlay?.clear()
        ratio = 0f
    }

    // A route may own several players during retries or episode changes.
    private fun leavePlayback() {
        endMovie(activeSession)
        gestures.cancel()
        fittedPlayback = false
        playbackPage = 0
        setCurved(false)
    }

    private fun currentRate(): Int {
        // Only use the physical display for readback. The XR runtime handles
        // requests, and its frame period may span multiple refresh intervals.
        val headset = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
        return (headset?.mode?.refreshRate ?: scene.getConfirmedFrameRate()).roundToInt()
    }

    private fun requestRate(rate: Int): Boolean {
        if (rate != 60 && rate != 72 && rate != 90 && rate != 120) return false
        val accepted = runCatching { scene.requestExactDisplayRate(rate.toFloat()) }.getOrDefault(false)
        Log.i("KazumiVR", "Requested $rate Hz, accepted=$accepted")
        return accepted
    }

    private fun rememberEnvironment(key: String) {
        environment = key
        val edit = preferences.edit().putString("environment", key)
        if (key != "pass") edit.putString("background", key)
        edit.apply()
        channel?.invokeMethod("environment", key)
    }

    fun toggleEnvironment() {
        if (pendingPanorama || environment != "pass") action("pass")
        else restoreEnvironment(preferences.getString("background", null) ?: "lakeside_night")
    }

    private fun restoreEnvironment(key: String) {
        when {
            key == "pass" || key == "dark" -> action(key)
            loadedPanorama == key && sky != null -> {
                panoramaVersion++
                pendingPanorama = false
                scene.enablePassthrough(false)
                sky?.setComponent(Visible(true))
                rememberEnvironment(key)
            }
            key == "custom" -> loadPanorama(File(filesDir, "panorama").path)
            else -> loadPanorama(key, bundled = true)
        }
    }

    private fun action(key: String) {
        when (key) {
            "center" -> center()
            "pass", "dark" -> {
                panoramaVersion++
                pendingPanorama = false
                sky?.setComponent(Visible(false))
                scene.enablePassthrough(key == "pass")
                rememberEnvironment(key)
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "beginCenterPreview" -> return result.success(beginPreview())
            "previewCenter" -> preview?.let {
                it.settings = Recenter.from(call.arguments as List<*>)
                updateFrame(library, initialFrame.copy(pose = it.settings.pose(it.anchor)))
            }
            "finishCenterPreview" -> finishPreview(call.arguments == true)
            "preferences" -> return result.success(mapOf(
                "environment" to environment,
                "curved" to preferences.getBoolean("curve", false),
            ))
            "getRate" -> {
                val active = currentRate()
                if (call.arguments == active) preferences.edit().putInt("rate", active).apply()
                return result.success(active)
            }
            "setRate" -> return result.success(requestRate(call.arguments as Int))
            "curve" -> {
                if (playbackPage == 0) return result.success(null)
                setCurved(call.arguments as Boolean)
                preferences.edit().putBoolean("curve", curved).apply()
                return result.success(curved)
            }
            "enterPlayback" -> {
                finishPreview(false)
                if (playbackPage != 0) leavePlayback()
                playbackPage = call.arguments as Int
                setCurved(preferences.getBoolean("curve", false))
            }
            "leavePlayback" -> if (call.arguments == playbackPage) leavePlayback()
            "acquire" -> {
                endMovie(activeSession)
                activeSession = ++sessionNumber
                firstBullet = true
                Log.i("KazumiVR", "Playback $activeSession opening")
                return result.success(activeSession)
            }
            "release" -> endMovie(call.arguments as Int)
            "aspect" -> {
                if (call.argument<Int>("session") != activeSession) return result.success(false)
                if (ratio != 0f) return result.success(true)
                ratio = call.argument<Double>("ratio")!!.toFloat().coerceIn(.2f, 5f)
                Log.i("KazumiVR", "Playback $sessionNumber video aspect $ratio")
                if (!fittedPlayback) {
                    fittedPlayback = true
                    return showMovie(result)
                }
                placeOverlay()
                overlayPanel.setComponent(Visible(overlayActive))
                return result.success(true)
            }
            "state" -> {
                val depth = (call.argument<Int>("depthPercent") ?: 24)
                    .coerceIn(0, 100) / 100f * .4f
                if (danmakuDepth != depth) {
                    danmakuDepth = depth
                    if (ratio > 0) placeOverlay()
                }
                overlay?.sync(call)
            }
            "panel" -> action(call.arguments as String)
            "pickerError" -> Toast.makeText(this, "无法打开图片选择器", Toast.LENGTH_SHORT).show()
            "bullet" -> {
                overlay?.add(call)
                if (firstBullet && overlay != null) {
                    firstBullet = false
                    Log.i("KazumiVR", "Playback $sessionNumber received first danmaku")
                }
            }
            "clear" -> overlay?.clear()
            "panorama" -> loadPanorama(call.arguments as String)
            "builtinPanorama" -> restoreEnvironment(call.arguments as String)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun loadPanorama(path: String, bundled: Boolean = false) {
        val version = ++panoramaVersion
        pendingPanorama = true
        val saved = File(filesDir, "panorama")
        val importing = !bundled && path != saved.path
        val staged = if (importing) File(filesDir, "panorama-$version.tmp") else null
        CompletableFuture.supplyAsync({
            if (version != panoramaVersion) return@supplyAsync null
            if (bundled) {
                return@supplyAsync assets.open("flutter_assets/assets/quest_panorama/$path.jpg").use {
                    BitmapFactory.decodeStream(it)
                }
            }
            // The Android picker may return an evictable cache file.
            val source = staged?.let { File(path).copyTo(it, overwrite = true).path } ?: path
            val options = BitmapFactory.Options().apply {
                inJustDecodeBounds = true
                inSampleSize = 1
            }
            BitmapFactory.decodeFile(source, options)
            while (options.outWidth / options.inSampleSize > 4096 ||
                options.outHeight / options.inSampleSize > 2048) options.inSampleSize *= 2
            options.inJustDecodeBounds = false
            BitmapFactory.decodeFile(source, options)
        }, panoramaLoader).whenComplete { bitmap, error ->
            runOnUiThread {
                if (version != panoramaVersion || current !== this) {
                    bitmap?.recycle()
                    staged?.delete()
                    return@runOnUiThread
                }
                pendingPanorama = false
                if (bitmap == null) {
                    staged?.delete()
                    Log.w("KazumiVR", "Panorama decoding failed", error)
                    if (!bundled && !importing) {
                        restoreEnvironment("lakeside_night")
                        return@runOnUiThread
                    }
                    Toast.makeText(this, "全景图读取失败", Toast.LENGTH_SHORT).show()
                    return@runOnUiThread
                }
                try {
                    if (staged != null) check(staged.renameTo(saved))
                    applyPanorama(SceneTexture(bitmap))
                    scene.enablePassthrough(false)
                    sky?.setComponent(Visible(true))
                    val key = if (bundled) path else "custom"
                    loadedPanorama = key
                    rememberEnvironment(key)
                } catch (e: Exception) {
                    Log.e("KazumiVR", "Panorama update failed", e)
                    Toast.makeText(this, "全景图切换失败", Toast.LENGTH_SHORT).show()
                } finally {
                    staged?.delete()
                    bitmap.recycle()
                }
            }
        }
    }

    private fun applyPanorama(texture: SceneTexture) {
        val previous = skyTexture
        try {
            val material = skyMaterial
            if (material == null) {
                val unlit = SceneMaterial(texture).apply { setUnlit(true) }
                val entity = Entity.create(Transform())
                try {
                    val obj = SceneObject(scene, SceneMesh.skybox(80f, unlit), "Panorama", entity)
                    systemManager.findSystem<SceneObjectSystem>().addSceneObject(
                        entity, CompletableFuture.completedFuture(obj)
                    )
                } catch (e: Exception) {
                    entity.destroy()
                    unlit.destroy()
                    throw e
                }
                sky = entity
                skyMaterial = unlit
            } else {
                // The SDK's built-in material has no custom "albedoSampler" binding.
                material.setAlbedoTexture(texture)
            }
        } catch (e: Exception) {
            texture.destroy()
            throw e
        }
        skyTexture = texture
        previous?.destroy()
    }

    override fun onSessionStateChanged(state: SessionState) {
        super.onSessionStateChanged(state)
        if (state != SessionState.FOCUSED && ::gestures.isInitialized) gestures.cancel()
        if (state == SessionState.STOPPING && activeSession != 0) channel?.invokeMethod("pause", null)
        if (state == SessionState.FOCUSED && ::gestures.isInitialized) {
            if (restoreRate) {
                restoreRate = false
                val saved = preferences.getInt("rate", 0)
                if (saved > 0) requestRate(saved)
            }
            Log.i("KazumiVR", "Headset display: ${currentRate()} Hz")
        }
    }

    override fun onSpatialShutdown() {
        finishMovieResize()
        if (current === this) {
            instance.clear()
            channel?.invokeMethod("pause", null)
        }
        panoramaVersion++
        panoramaLoader.shutdownNow()
        sides.values.forEach { it.messenger.setMessageHandler(it.frameChannel, null) }
        sides.clear()
        sideEntities.clear()
        skyMaterial?.destroy()
        skyTexture?.destroy()
        super.onSpatialShutdown()
    }
}
