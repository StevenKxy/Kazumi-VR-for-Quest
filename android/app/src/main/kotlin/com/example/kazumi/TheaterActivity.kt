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
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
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
    internal var tuning = ControllerTuning()
        private set

    private var environment = "pass"
    private var cinemaScene: CinemaScene? = null
    private var cinemaBlackout = false
    private var cinemaRestore: ScreenFrame? = null
    private lateinit var cinemaFront: Entity
    private lateinit var cinemaExit: Entity
    private lateinit var cinemaLights: Entity
    private lateinit var rowPanel: Entity
    private var rowSign: CinemaRowView? = null
    private var cinemaRow = CinemaLayout.firstRow
    private var pressedRowButton = 0
    private var lightSign: CinemaSignView? = null
    private var signPressed: Pair<Entity, Int>? = null
    val cinema get() = cinemaRestore != null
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
        val id: Int, var slot: Int, var frame: ScreenFrame, val direct: SideLease, val kind: String,
    ) {
        var visible = false
        var docked = true
    }

    private val sides = linkedMapOf<Entity, SideWindow>()
    private val sideEntities = mutableMapOf<Int, Entity>()
    val sidePanels get() = sides.keys
    val pointerPanels get() = if (cinema) sides.keys + listOf(cinemaExit, cinemaLights, rowPanel) else sides.keys
    private fun isSign(panel: Entity) = panel == cinemaExit || panel == cinemaLights || panel == rowPanel
    fun isVisible(panel: Entity) = panel == library ||
        (cinema && !cinemaBlackout && isSign(panel)) || sides[panel]?.visible == true
    fun movable(panel: Entity) = !isSign(panel)
    fun lockedScreen(panel: Entity) = panel == library && cinema

    private var overlay: TheaterOverlay? = null
    private var ambientEnabled = false
    private var strength = 65
    private var focused = false
    private var glow: Entity? = null
    private var glowObject: PanelSceneObject? = null
    private var glowView: AmbientView? = null
    private var lightColors: IntArray? = null
    private val sampler = AmbientSampler({ main.get()?.window }) { colors ->
        lightColors = colors
        if (cinema) cinemaScene?.reflect(colors, strength) else {
            glowView?.illuminate(colors, strength)
            setFeather(strength > 0)
            glow?.setComponent(Visible(true))
        }
    }

    private var feather = false
    private fun setFeather(enabled: Boolean) {
        if (feather == enabled) return
        feather = enabled
        channel?.invokeMethod("feather", enabled)
    }

    private fun glowConfig() = ui(3.24f, curveHeight * 1.8f, 576, 324,
        if (curved) SCREEN_ARC * 1.8f else 0f)

    private fun placeGlow() {
        if (!cinema && ambientEnabled) glow?.setComponents(listOf(
            Transform(frame.layerPose()), Scale(mainScale(frame.width, frame.height))))
    }

    private fun syncAmbient() {
        val enabled = activeSession != 0 && ambientEnabled && ratio > 0f
        if (!enabled) lightColors = null
        if (enabled && !cinema && glow == null) {
            glow = Entity.create(Panel(R.id.ambient_panel, MeshCollision.NoCollision),
                Transform(frame.layerPose()), Scale(mainScale(frame.width, frame.height)), Visible(false))
        }
        placeGlow()
        glow?.setComponent(Visible(enabled && !cinema && lightColors != null))
        setFeather(enabled && !cinema && lightColors != null && strength > 0)
        if (!cinema) lightColors?.let { glowView?.illuminate(it, strength) }
        cinemaScene?.reflect(if (cinema) lightColors else null, strength)
        sampler.run(enabled && focused && lastPlayback?.argument<Boolean>("playing") == true &&
            lastPlayback?.argument<Boolean>("buffering") != true, clear = !enabled)
    }

    private var overlayActive = false
    private var sessionNumber = 0
    private var firstBullet = true
    private var activeSession = 0
    val watchingVideo get() = activeSession != 0 && lastPlayback?.argument<Boolean>("playing") == true
    private var ratio = 0f
    private var lockVideoAspect = false

    fun videoAspectFor(panel: Entity): Float =
        if (panel == library && !cinema && ambientEnabled && lockVideoAspect && activeSession != 0) ratio else 0f

    private fun syncVideoAspectLock() {
        val aspect = videoAspectFor(library)
        if (aspect <= 0f) return
        finishMovieResize()
        updateFrame(library, frame.fitAspect(aspect))
    }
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
    private var lastStyle: MethodCall? = null
    private var lastPlayback: MethodCall? = null
    private val lighting = CinemaLighting()

    private fun updateCinemaLights(toggle: Boolean = false) {
        val playing = activeSession != 0 && lastPlayback?.argument<Boolean>("playing") == true
        if (lighting.update(cinema, playing, toggle)) {
            cinemaScene?.lights(lighting.dimmed)
            lightSign?.dimmed = lighting.dimmed
        }
    }
    var scrollBlocked = false
        private set
    var inputBlocked = false
        private set
    private var sky: Entity? = null
    @Volatile private var panoramaVersion = 0
    private val panoramaLoader = java.util.concurrent.Executors.newSingleThreadExecutor()
    private var skyTexture: SceneTexture? = null
    private var skyMaterial: SceneMaterial? = null

    fun frameOf(panel: Entity) = when (panel) {
        cinemaExit -> CinemaLayout.exit(frame)
        cinemaLights -> CinemaLayout.lightSwitch(frame)
        rowPanel -> CinemaLayout.rowPanel(frame)
        else -> sides[panel]?.frame ?: frame
    }

    private fun sideScale(screen: ScreenFrame) =
        Vector3(screen.width / sideShapeWidth, screen.height / sideShapeHeight, 1f)

    fun updateFrame(panel: Entity, requested: ScreenFrame) {
        val side = sides[panel]
        if (side == null && panel != library) return
        val next = if (lockedScreen(panel)) CinemaLayout.screen(requested, scene.getViewerPose().t, cinemaRow)
            else requested
        val previous = frameOf(panel)
        val scale = if (side != null) {
            side.frame = next
            sideScale(next)
        } else {
            frame = next
            if (curved && abs(1.8f / next.aspect - curveHeight) > .0001f) reshapePlayback()
            placeGlow()
            if (ratio > 0) placeOverlay()
            mainScale(next.width, next.height)
        }
        panel.setComponents(listOf(Transform(next.layerPose()), Scale(scale)))
        if (panel == library && cinema) placeCinema()
        if (abs(previous.aspect - next.aspect) > .000001f) sendLayout(panel)
    }

    fun blockPanelInput(blocked: Boolean, heldDirection: Boolean = false) {
        scrollBlocked = blocked || heldDirection
        blackoutCinema(cinema && gestures.adjustingMain)
        if (blocked == inputBlocked) return
        inputBlocked = blocked
        if (blocked) clearThumbKeys()
        Log.d("KazumiVR", "Window adjustment: blocked=$blocked, stickHeld=$heldDirection")
        if (blocked) {
            main.get()?.cancelPanelTouch()
            sides.values.forEach { it.direct.host?.cancelTouch() }
        }
    }

    private fun blackoutCinema(blackout: Boolean) {
        if (blackout == cinemaBlackout) return
        cinemaBlackout = blackout
        showCinema(cinema && !blackout)
    }

    private fun showCinema(visible: Boolean) {
        cinemaScene?.show(visible, cinemaRow)
        cinemaFront.setComponent(Visible(visible))
        cinemaExit.setComponent(Visible(visible))
        cinemaLights.setComponent(Visible(visible))
        rowPanel.setComponent(Visible(visible))
    }

    fun advanceCinemaLights() {
        if (cinema) cinemaScene?.advanceLights()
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
        else sides[panel]?.let { window ->
            window.direct.aspect = aspect
            window.direct.show()
        }
    }

    // Only the sky, controllers and rays use the stereo eye buffers. UI and
    // video have independent composition layers with their own pixel sizes.
    override fun renderConfiguration() = RenderConfiguration(suggestRenderSizeScale = .75f)

    override fun registerFeatures(): List<SpatialFeature> = listOf(
        VRFeature(this, shouldConsumeLeftRightInput = false, inputSystemType = VrInputSystemType.INTERACTION_SDK)
    )

    private fun ui(width: Float, height: Float, px: Int, py: Int,
                   arc: Float = 0f, dpi: Int = 160) = UIPanelSettings(
        input = PanelInputOptions(clickButtons = 0),
        shape = if (arc > 0f) CylinderShapeOptions(radius = width / arc, width = width, height = height)
            else QuadShapeOptions(width = width, height = height),
        // Callers specify texture pixels. Spatial SDK scales dp by dpi / 160.
        display = DpDisplayOptions(width = px * 160f / dpi, height = py * 160f / dpi, dpi = dpi),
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
        glowObject?.reshape(glowConfig().toPanelConfigOptions())
        // Reshaping can replace both composition layers.
        glowObject?.layer?.setZIndex(-1)
        libraryObject?.layer?.setZIndex(0)
        overlayObject?.reshape(overlayConfig.toPanelConfigOptions())
        overlayObject?.layer?.setZIndex(1)
    }

    // Reshape the live swapchain so switching modes doesn't restart Flutter or the player.
    private fun setCurved(enabled: Boolean) {
        if (cinema && enabled) return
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
        ViewPanelRegistration(
            R.id.cinema_curtain,
            dynamicViewCreator = { _, context ->
                android.view.View(context).also { curtainView = it }
            },
            settingsCreator = { ui(6f, 6f, 32, 32) },
            panelSetupWithRootView = { _, panel, _ -> panel.layer?.setZIndex(100) },
        ),
        ViewPanelRegistration(
            R.id.cinema_front,
            // A passive SDK ray target behind the screen and signs. Keep it
            // out of pointerPanels so the blank wall never handles clicks.
            dynamicViewCreator = { _, context -> android.view.View(context) },
            settingsCreator = { ui(CinemaLayout.surroundWidth + 7f, 32f, 256, 160) },
        ),
        ViewPanelRegistration(
            R.id.cinema_row,
            dynamicViewCreator = { _, context ->
                CinemaRowView(context).also {
                    rowSign = it
                    it.row = cinemaRow
                }
            },
            settingsCreator = { ui(CinemaLayout.rowPanelWidth, CinemaLayout.rowPanelHeight, 760, 188) },
        ),
        ViewPanelRegistration(
            R.id.cinema_exit,
            dynamicViewCreator = { _, context -> CinemaSignView(context) },
            settingsCreator = { ui(CinemaLayout.signWidth, CinemaLayout.signHeight, 420, 168) },
        ),
        ViewPanelRegistration(
            R.id.cinema_lights,
            dynamicViewCreator = { _, context ->
                CinemaSignView(context, lightSwitch = true).also {
                    lightSign = it
                    it.dimmed = lighting.dimmed
                }
            },
            settingsCreator = { ui(CinemaLayout.signWidth, CinemaLayout.signHeight, 420, 168) },
        ),
        ViewPanelRegistration(
            R.id.ambient_panel,
            dynamicViewCreator = { _, context -> AmbientView(context).also { view ->
                glowView = view
                lightColors?.let { view.illuminate(it, strength) }
            } },
            settingsCreator = { glowConfig() },
            panelSetupWithRootView = { _, panel, _ ->
                glowObject = panel
                panel.layer?.setZIndex(-1)
            },
        ),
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
                }.also { view ->
                    overlay = view
                    lastStyle?.let { view.style(it) }
                    lastPlayback?.let { view.sync(it) }
                }
            },
            settingsCreator = { ui(1f, 1f, 1920, 864) },
            panelSetupWithRootView = { _, panel, _ -> overlayObject = panel },
        ),
        ActivityPanelRegistration(
            R.id.side_a,
            classIdCreator = { SideActivityA::class.java },
            settingsCreator = { ui(sideShapeWidth, sideShapeHeight, 720, 960) },
            panelSetup = { panel, entity -> sides[entity]?.direct?.panel = panel },
        ),
        ActivityPanelRegistration(
            R.id.side_b,
            classIdCreator = { SideActivityB::class.java },
            settingsCreator = { ui(sideShapeWidth, sideShapeHeight, 720, 960) },
            panelSetup = { panel, entity -> sides[entity]?.direct?.panel = panel },
        ),
        ActivityPanelRegistration(
            R.id.side_c,
            classIdCreator = { SideActivityC::class.java },
            settingsCreator = { ui(sideShapeWidth, sideShapeHeight, 720, 960) },
            panelSetup = { panel, entity -> sides[entity]?.direct?.panel = panel },
        ),
        ActivityPanelRegistration(
            R.id.side_d,
            classIdCreator = { SideActivityD::class.java },
            settingsCreator = { ui(sideShapeWidth, sideShapeHeight, 720, 960) },
            panelSetup = { panel, entity -> sides[entity]?.direct?.panel = panel },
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
        curtain = Entity.create(Panel(R.id.cinema_curtain, MeshCollision.NoCollision),
            Transform(), Visible(false))
        cinemaFront = Entity.create(Panel(R.id.cinema_front), Transform(), Visible(false))
        cinemaExit = Entity.create(Panel(R.id.cinema_exit), Transform(), Visible(false))
        cinemaLights = Entity.create(Panel(R.id.cinema_lights), Transform(), Visible(false))
        cinemaRow = CinemaLayout.validRow(preferences.getInt("cinemaRow", CinemaLayout.firstRow))
        rowPanel = Entity.create(Panel(R.id.cinema_row), Transform(), Visible(false))
        lockVideoAspect = preferences.getBoolean("lockVideoAspect", false)
        ambientEnabled = preferences.getBoolean("ambient", false)
        strength = preferences.getInt("ambientStrength", 65).coerceIn(0, 100)
        tuning = ControllerTuning.from(preferences.all)
        gestures = ScreenGesture(this, library)
        systemManager.registerSystem(gestures)
        systemManager.findSystem<IsdkSystem>().apply {
            setScenePointerDistance(PANEL_RAY_LIMIT)
            registerObserver(gestures::onPointer)
        }
        // Migrate the old panorama-based cinema without bypassing the safety prompt.
        val savedEnvironment = preferences.getString("environment", "pass") ?: "pass"
        restoreEnvironment(if (savedEnvironment == "cinema") "pass" else savedEnvironment)
        if (preferences.getString("background", null) == "cinema") {
            preferences.edit().putString("background", "lakeside_night").apply()
        }
        SidePool.warm(this)
        Log.i("KazumiVR", "Library scene ready")
    }

    internal fun vibrate(left: Boolean) {
        val hand = if (left) com.meta.spatial.core.Hand.LEFT else com.meta.spatial.core.Hand.RIGHT
        spatial.applyHapticFeedback(hand, .24f, 18_000_000L, 180f)
    }

    fun readAxes(event: MotionEvent) {
        if (::gestures.isInitialized) gestures.readAxes(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        readAxes(event)
        return super.dispatchGenericMotionEvent(event)
    }

    // When Android supplies L3/R3, these physical edges remain unambiguous
    // even if a direction changes in exactly the same XR sample.
    private val thumbKeys = StickDoubleClick()
    private var keyState = 0
    private var lastRecenter = -1000L

    fun readThumbKey(event: android.view.KeyEvent) {
        val bit = when (event.keyCode) {
            android.view.KeyEvent.KEYCODE_BUTTON_THUMBL -> com.meta.spatial.runtime.ButtonBits.ButtonThumbLClick
            android.view.KeyEvent.KEYCODE_BUTTON_THUMBR -> com.meta.spatial.runtime.ButtonBits.ButtonThumbRClick
            else -> return
        }
        if (inputBlocked || event.isCanceled) {
            clearThumbKeys()
            return
        }
        if (event.repeatCount != 0) return
        val down = event.action == android.view.KeyEvent.ACTION_DOWN
        if (!down && event.action != android.view.KeyEvent.ACTION_UP) return
        val next = if (down) keyState or bit else keyState and bit.inv()
        if (keyState == next) return
        if (keyState == 0) thumbKeys.update(0, 0, false, event.eventTime)
        if (thumbKeys.update(next, bit, false, event.eventTime)) requestRecenter()
        keyState = next
    }

    private fun clearThumbKeys() {
        thumbKeys.reset()
        keyState = 0
    }

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        readThumbKey(event)
        return super.dispatchKeyEvent(event)
    }

    fun requestRecenter() {
        runOnUiThread {
            val now = android.os.SystemClock.uptimeMillis()
            if (current === this && !previewing && now - lastRecenter > 150) {
                lastRecenter = now
                channel?.invokeMethod("recenter", null)
            }
        }
    }

    private fun savedCenter() = Recenter(
        preferences.getFloat("centerDistance", 2.4f),
        preferences.getFloat("centerPitch", 0f),
        preferences.getFloat("centerRoll", 0f),
    )

    private fun beginPreview(): List<Double>? {
        if (previewing || playbackPage != 0 || cinema) return null
        gestures.cancel()
        val state = CenterPreview(scene.getViewerPose().copy(), frame, savedCenter())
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
        val anchor = scene.getViewerPose().copy()
        val pose = savedCenter().pose(anchor)
        if (cinema) {
            updateFrame(library, CinemaLayout.atSeat(anchor.t, pose.q, cinemaRow))
            return
        }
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

    fun rotateCinema(rotation: Quaternion) {
        updateFrame(library, CinemaLayout.atSeat(scene.getViewerPose().t, rotation, cinemaRow))
    }

    private fun moveSeat(button: Int) {
        val next = CinemaLayout.changeRow(cinemaRow, button)
        if (!cinema || cinemaBlackout || next == cinemaRow) return
        cinemaRow = next
        rotateCinema(frame.pose.q)
        cinemaScene?.occupy(next)
        rowSign?.row = next
        preferences.edit().putInt("cinemaRow", next).apply()
        Log.i("KazumiVR", "Cinema row=$next")
    }

    private fun showMovie(result: MethodChannel.Result) {
        if (cinema) {
            placeOverlay()
            overlayPanel.setComponent(Visible(overlayActive))
            result.success(true)
            return
        }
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
        if (cinema) return CinemaLayout.popup(frame, scene.getViewerPose().t, slot)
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
        if (!window.visible) return
        window.direct.pointer(action, x, y, time)
    }

    fun touch(panel: Entity, action: Int, x: Float, y: Float, start: Long, time: Long, device: Int) {
        if (isSign(panel)) {
            if (action == MotionEvent.ACTION_DOWN && cinema) {
                signPressed = panel to device
                pressedRowButton = if (panel == rowPanel) CinemaLayout.rowButton(x) else 0
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                val clicked = signPressed == (panel to device) && action == MotionEvent.ACTION_UP &&
                    x in 0f..1f && y in 0f..1f
                signPressed = null
                val button = pressedRowButton
                pressedRowButton = 0
                if (clicked && isVisible(panel)) runOnUiThread {
                    if (!cinema || cinemaBlackout) return@runOnUiThread
                    when (panel) {
                        cinemaExit -> switchCinema(false)
                        cinemaLights -> updateCinemaLights(toggle = true)
                        rowPanel -> if (button == CinemaLayout.rowButton(x)) moveSeat(button)
                    }
                }
            }
            return
        }
        if (panel != library) {
            sidePointer(panel, action, x, y, time)
            return
        }
        // Dispatch to the embedded display, not the Flutter activity. Android
        // chooses the top window (including Settings and permission dialogs)
        // and establishes IME focus while keeping the original touch target.
        when (action) {
            MotionEvent.ACTION_DOWN -> traceMain("send")
            MotionEvent.ACTION_UP -> traceMain("sendUp")
            MotionEvent.ACTION_CANCEL -> traceMain("sendCancel")
        }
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

    fun directSide(target: Entity) = sides[target]?.direct != null

    fun scrollWindow(target: Entity?, x: Float, y: Float, dx: Float, dy: Float, time: Long, device: Int) {
        val display = (if (target == null) libraryObject else sides[target]?.direct?.panel)?.display ?: return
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

    internal fun sideReady(id: Int) {
        val entity = sideEntities[id] ?: return
        val window = sides[entity] ?: return
        window.visible = true
        recordSide(window, "ready")
        traceMain("panelReady")
        entity.setComponents(listOf(Transform(window.frame.pose), Scale(sideScale(window.frame)), Visible(true)))
    }

    internal fun failSide(id: Int, reason: String) {
        val window = sides[sideEntities[id] ?: return] ?: return
        recordSide(window, "failed/$reason")
        closeSide(id)
        sideChannel?.invokeMethod("dismiss", id)
    }

    // Keep recent routing decisions available even when logcat has rotated.
    // Store only panel types and lifecycle events, never page data or URLs.
    private val sideHistory = ArrayDeque<String>()
    private val firstHistory = mutableListOf<String>()
    private var firstOpenedAt = 0L
    private var openedAt = 0L
    internal fun traceMain(event: String) {
        if (event == "focus" || event == "blur" || event == "send" || event == "sendUp" ||
            event == "sendCancel" || event == "blocked" || event.startsWith("flutter")) {
            Log.d("KazumiVR", "Main input $event")
        }
        val now = android.os.SystemClock.uptimeMillis()
        if (openedAt == 0L) {
            appendHistory("$now/$event")
            return
        }
        val first = now - firstOpenedAt
        if (first in 0L..8000L && firstHistory.size < 96) firstHistory.add("+$first/$event")
        val elapsed = now - openedAt
        appendHistory("main+$elapsed/$event")
    }

    private fun appendHistory(line: String) {
        if (sideHistory.size >= 256) sideHistory.removeFirst()
        sideHistory.addLast(line)
    }
    private fun recordSide(window: SideWindow, event: String) {
        val line = "${window.id}:${window.kind}:$event"
        appendHistory(line)
        Log.i("KazumiVR", "Side route $line")
    }

    override fun dump(prefix: String, fd: java.io.FileDescriptor?, writer: java.io.PrintWriter, args: Array<out String>?) {
        super.dump(prefix, fd, writer, args)
        writer.println("${prefix}KazumiVR first: ${firstHistory.joinToString(" ")}")
        writer.println("${prefix}KazumiVR routes: ${sideHistory.joinToString(" ")}")
    }

    private fun openSide(id: Int, state: String, kind: String) {
        if (sideEntities.containsKey(id)) return
        val limit = if (cinema) CinemaLayout.panelLimit else 4
        if (sides.size >= limit) {
            val oldest = sides.values.first().id
            closeSide(oldest)
            sideChannel?.invokeMethod("dismiss", oldest)
        }
        val slot = (0 until limit).first { slot -> sides.values.none { it.slot == slot } }
        // Keep the editor upright and within reach even at maximum roll or pitch.
        val frame = preview?.let {
            ScreenFrame(Recenter(1.35f, 0f, 0f).pose(
                it.anchor * Pose(Vector3(0f), Quaternion.fromEuler(0f, 47f, 0f))
            ), .54f, .72f)
        } ?: sideFrame(slot)
        val lease = SidePool.reserve(id, state) ?: return
        openedAt = android.os.SystemClock.uptimeMillis()
        if (firstOpenedAt == 0L) firstOpenedAt = openedAt
        gestures.displayChanged()
        val entity = Entity.create()
        val window = SideWindow(id, slot, frame, lease, kind)
        sides[entity] = window
        recordSide(window, "activity")
        sideEntities[id] = entity
        entity.setComponents(
            Panel(lease.registration),
            Transform(frame.pose),
            Scale(sideScale(frame)),
            Visible(true),
        )
        sendLayout(entity)
        Log.i("KazumiVR", "Side opened: id=$id slot=$slot count=${sides.size}")
    }

    // A fifth open can arrive while the previous host is finishing. Never
    // reuse its Activity registration before onDestroy has detached the engine.
    private class PendingSide(val state: String, val kind: String, val result: MethodChannel.Result)
    private val sideHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val pendingSides = linkedMapOf<Int, PendingSide>()

    internal fun resumeSideOpens() {
        while (pendingSides.isNotEmpty() && SidePool.available()) {
            val id = pendingSides.keys.first()
            val request = pendingSides.remove(id) ?: continue
            sideHandler.removeCallbacksAndMessages(request)
            openSide(id, request.state, request.kind)
            request.result.success(id in sideEntities)
        }
    }

    private fun closeSide(id: Int) {
        pendingSides.remove(id)?.let {
            sideHandler.removeCallbacksAndMessages(it)
            it.result.success(false)
        }
        val entity = sideEntities.remove(id) ?: return
        val window = sides.remove(entity) ?: return
        window.visible = false
        gestures.forgetSide(entity)
        val lease = window.direct
        if (!lease.close()) return
        // Stop hit testing and hide this layer immediately. Keep its container
        // and surface alive for the last queued input, including CANCEL.
        entity.setComponent(Visible(false))
        lease.panel?.setIsVisible(false)
        recordSide(window, "hidden")
        SidePool.drain(lease) {
            recordSide(window, "destroy")
            entity.destroy()
        }
    }

    fun handleSide(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openDirect" -> {
                val id = call.argument<Int>("id")!!
                val state = call.argument<String>("state")!!
                val kind = call.argument<String>("kind")!!
                openSide(id, state, kind)
                if (id in sideEntities) return result.success(true)
                val pending = PendingSide(state, kind, result)
                pendingSides[id] = pending
                sideHandler.postAtTime({
                    if (pendingSides[id] === pending) closeSide(id)
                }, pending, android.os.SystemClock.uptimeMillis() + 4500)
                return
            }
            "sync" -> {
                val id = call.argument<Int>("id")!!
                sideEntities[id]?.let { sides[it]?.direct }?.let {
                    it.state = call.argument<String>("state")!!
                    it.show()
                }
            }
            "close" -> closeSide(call.arguments as Int)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    fun back(panel: Entity) {
        if (isSign(panel)) return
        if (panel == library) navigation?.popRoute()
        else sides[panel]?.let {
            it.direct.host?.session?.channel?.invokeMethod("back", it.id)
        }
    }

    private fun endMovie(session: Int) {
        if (session == 0 || session != activeSession) return
        Log.i("KazumiVR", "Playback $session released")
        resize?.cancel()
        activeSession = 0
        lastPlayback = null
        updateCinemaLights()
        overlayPanel.setComponent(Visible(false))
        overlay?.clear()
        ratio = 0f
        syncAmbient()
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
        updateCinemaLights()
        val edit = preferences.edit().putString("environment", key)
        if (key != "pass") edit.putString("background", key)
        edit.apply()
        channel?.invokeMethod("environment", key)
    }

    private fun placeCinema() {
        cinemaScene?.place(frame.pose)
        cinemaFront.setComponent(Transform(frame.pose * Pose(Vector3(0f, 0f, .04f))))
        cinemaExit.setComponent(Transform(CinemaLayout.exit(frame).pose))
        cinemaLights.setComponent(Transform(CinemaLayout.lightSwitch(frame).pose))
        rowPanel.setComponent(Transform(CinemaLayout.rowPanel(frame).pose))
        sides.forEach { (entity, window) ->
            if (window.docked) updateFrame(entity, sideFrame(window.slot))
        }
    }

    private fun layoutSides() {
        val limit = if (cinema) CinemaLayout.panelLimit else 4
        while (sides.size > limit) {
            val oldest = sides.values.first().id
            closeSide(oldest)
            sideChannel?.invokeMethod("dismiss", oldest)
        }
        sides.entries.forEachIndexed { index, (entity, window) ->
            window.slot = index
            window.docked = true
            updateFrame(entity, sideFrame(index))
        }
    }

    private lateinit var curtain: Entity
    private var curtainView: android.view.View? = null
    private var transition: (() -> Unit)? = null
    private val curtainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var curtainFade: ValueAnimator? = null

    // Cover all spatial layers, including passthrough and the detached side windows.
    fun coveringCinemaChange(): Boolean {
        if (transition == null) return false
        val viewer = scene.getViewerPose()
        curtain.setComponent(Transform(viewer * Pose(Vector3(0f, 0f, .55f))))
        return true
    }

    private fun finishTransition() {
        val done = transition ?: return
        transition = null
        curtainHandler.removeCallbacksAndMessages(null)
        curtainFade?.removeAllListeners()
        curtainFade?.cancel()
        curtainFade = null
        curtainView?.setBackgroundColor(0)
        curtain.setComponent(Visible(false))
        done()
    }

    private fun fadeCurtain(from: Int, to: Int, after: () -> Unit) {
        curtainFade = ValueAnimator.ofInt(from, to).apply {
            duration = 160L
            addUpdateListener {
                curtainView?.setBackgroundColor((it.animatedValue as Int) shl 24)
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    curtainHandler.postDelayed({ after() }, 55L)
                }
            })
        }
        curtainFade?.start()
    }

    private fun switchCinema(enabled: Boolean, done: () -> Unit = {}) {
        if (transition != null || enabled == cinema) {
            done()
            return
        }
        changeBehindCurtain({ setCinema(enabled) }, done)
    }

    private fun changeBehindCurtain(change: () -> Unit, done: () -> Unit = {}) {
        if (transition != null) {
            done()
            return
        }
        gestures.cancel()
        transition = done
        coveringCinemaChange()
        curtain.setComponent(Visible(true))
        fadeCurtain(0, 255) {
            try {
                change()
            } finally {
                curtainHandler.postDelayed({ fadeCurtain(255, 0, ::finishTransition) }, 100L)
            }
        }
    }

    private fun setCinema(enabled: Boolean, restoreBackground: Boolean = true): Boolean {
        if (enabled == cinema) return cinema
        finishPreview(false)
        finishMovieResize()
        gestures.cancel()
        signPressed = null
        if (enabled) {
            try {
                if (cinemaScene == null) {
                    cinemaScene = CinemaScene(this, scene, systemManager.findSystem<SceneObjectSystem>())
                }
            } catch (error: Exception) {
                Log.e("KazumiVR", "Cinema scene creation failed", error)
                Toast.makeText(this, "影院场景加载失败", Toast.LENGTH_SHORT).show()
                return false
            }
            val original = frame
            setCurved(false)
            cinemaRestore = original
            panoramaVersion++
            pendingPanorama = false
            sky?.setComponent(Visible(false))
            scene.enablePassthrough(false)
            // Sample the current viewer pose on every entry, including re-entry.
            center()
            showCinema(true)
        } else {
            val original = cinemaRestore ?: return false
            val viewer = scene.getViewerPose().t
            val direction = frame.pose.forward()
            val pose = Pose(viewer + direction * (original.pose.t - viewer).length(), frame.pose.q)
            cinemaRestore = null
            showCinema(false)
            val restored = original.copy(pose = pose, curved = false)
            updateFrame(library, restored.fitAspect(videoAspectFor(library)))
            setCurved(playbackPage != 0 && preferences.getBoolean("curve", false))
            if (restoreBackground) restoreEnvironment(environment)
        }
        layoutSides()
        syncAmbient()
        updateCinemaLights()
        channel?.invokeMethod("curveState", curved)
        channel?.invokeMethod("cinema", cinema)
        Log.i("KazumiVR", "3D cinema enabled=$cinema row=$cinemaRow")
        return cinema
    }

    fun toggleEnvironment() {
        if (cinema) return
        if (pendingPanorama || environment != "pass") action("pass")
        else restoreEnvironment(preferences.getString("background", null) ?: "lakeside_night")
    }

    private fun restoreEnvironment(key: String) {
        if (cinema) setCinema(false, restoreBackground = false)
        when {
            key == "cinema" -> return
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
                if (cinema) setCinema(false, restoreBackground = false)
                panoramaVersion++
                pendingPanorama = false
                sky?.setComponent(Visible(false))
                scene.enablePassthrough(key == "pass")
                rememberEnvironment(key)
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (cinema && (call.method == "panorama" || call.method == "builtinPanorama" ||
                (call.method == "panel" && (call.arguments == "pass" || call.arguments == "dark")))) {
            changeBehindCurtain({
                val key = call.arguments as String
                if (call.method == "panorama") loadPanorama(key) else restoreEnvironment(key)
            }) { result.success(null) }
            return
        }
        when (call.method) {
            "beginCenterPreview" -> return result.success(beginPreview())
            "previewCenter" -> preview?.let {
                it.settings = Recenter.from(call.arguments as List<*>)
                updateFrame(library, initialFrame.copy(pose = it.settings.pose(it.anchor)))
            }
            "finishCenterPreview" -> finishPreview(call.arguments == true)
            "ambient" -> {
                ambientEnabled = call.arguments == true
                preferences.edit().putBoolean("ambient", ambientEnabled).apply()
                syncVideoAspectLock()
                syncAmbient()
            }
            "lockVideoAspect" -> {
                lockVideoAspect = call.arguments == true
                preferences.edit().putBoolean("lockVideoAspect", lockVideoAspect).apply()
                syncVideoAspectLock()
            }
            "featherWidth" -> {
                val width = (call.arguments as? Int ?: 15).coerceIn(0, 60)
                preferences.edit().putInt("featherWidth", width).apply()
            }
            "ambientStrength" -> {
                strength = (call.argument<Int>("level") ?: 65).coerceIn(0, 100)
                if (call.argument<Boolean>("save") == true) {
                    preferences.edit().putInt("ambientStrength", strength).apply()
                }
                if (ambientEnabled) syncAmbient()
            }
            "mainTouch" -> when (call.arguments) {
                0 -> traceMain("flutterDown")
                1 -> traceMain("flutterUp")
                2 -> traceMain("flutterMovedUp")
                3 -> traceMain("flutterCancel")
                else -> Unit
            }
            "preferences" -> return result.success(mapOf(
                "traceTouches" to packageName.endsWith(".dev"),
                "lockVideoAspect" to lockVideoAspect,
                "ambient" to ambientEnabled,
                "featherWidth" to preferences.getInt("featherWidth", 15).coerceIn(0, 60),
                "ambientStrength" to strength,
                "environment" to environment,
                "curved" to preferences.getBoolean("curve", false),
                "cinema" to cinema,
                "cinemaAcknowledged" to preferences.getBoolean("cinemaAcknowledged", false),
            ))
            "cinema" -> {
                if (call.argument<Boolean>("acknowledged") == true) {
                    preferences.edit().putBoolean("cinemaAcknowledged", true).apply()
                }
                val enabled = call.argument<Boolean>("enabled") == true
                // Native calls must also honour the persisted safety acknowledgement.
                if (enabled && !preferences.getBoolean("cinemaAcknowledged", false) &&
                    call.argument<Boolean>("confirmed") != true) return result.success(false)
                switchCinema(enabled) { result.success(cinema) }
                return
            }
            "getControls" -> return result.success(tuning.asMap())
            "setControls" -> {
                tuning = ControllerTuning.from(call.arguments as Map<*, *>)
                preferences.edit().putInt("threshold", tuning.threshold)
                    .putInt("angle", tuning.angle).putInt("smoothing", tuning.smoothing)
                    .putBoolean("vibration", tuning.vibration).apply()
            }
            "getRate" -> {
                val active = currentRate()
                if (call.arguments == active) preferences.edit().putInt("rate", active).apply()
                return result.success(active)
            }
            "setRate" -> return result.success(requestRate(call.arguments as Int))
            "curve" -> {
                if (cinema) return result.success(false)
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
                updateCinemaLights()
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
                syncAmbient()
                if (!fittedPlayback) {
                    fittedPlayback = true
                    return showMovie(result)
                }
                placeOverlay()
                overlayPanel.setComponent(Visible(overlayActive))
                return result.success(true)
            }
            "state" -> {
                lastPlayback = call
                syncAmbient()
                updateCinemaLights()
                val depth = if (call.argument<Boolean>("floating") != true) 0f
                    else (call.argument<Int>("depthPercent") ?: 24)
                    .coerceIn(0, 100) / 100f * .4f
                if (danmakuDepth != depth) {
                    danmakuDepth = depth
                    if (ratio > 0) placeOverlay()
                }
                overlay?.sync(call)
            }
            "panel" -> action(call.arguments as String)
            "pickerError" -> Toast.makeText(this, "无法打开图片选择器", Toast.LENGTH_SHORT).show()
            "bulletStyle" -> {
                lastStyle = call
                overlay?.style(call)
            }
            "bullets" -> {
                overlay?.add(call.arguments as List<*>)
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
        if (cinema) setCinema(false, restoreBackground = false)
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
        focused = state == SessionState.FOCUSED
        if (!focused) finishTransition()
        if (activeSession != 0) syncAmbient()
        if (state != SessionState.FOCUSED && ::gestures.isInitialized) {
            clearThumbKeys()
            gestures.cancel()
        }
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
        finishTransition()
        sampler.run(false, clear = true)
        finishMovieResize()
        if (current === this) {
            instance.clear()
            channel?.invokeMethod("pause", null)
        }
        panoramaVersion++
        panoramaLoader.shutdownNow()
        sideHandler.removeCallbacksAndMessages(null)
        pendingSides.values.forEach { it.result.success(false) }
        pendingSides.clear()
        SidePool.shutdown()
        sides.clear()
        sideEntities.clear()
        cinemaScene?.destroy()
        cinemaScene = null
        skyMaterial?.destroy()
        skyTexture?.destroy()
        super.onSpatialShutdown()
    }
}
