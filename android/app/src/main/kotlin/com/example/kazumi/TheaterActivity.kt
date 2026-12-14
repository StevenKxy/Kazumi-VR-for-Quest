package com.example.kazumi

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.graphics.BitmapFactory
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
import com.meta.spatial.vr.InputSystem
import com.meta.spatial.vr.LocomotionSystem
import com.meta.spatial.vr.VRFeature
import com.meta.spatial.vr.VrInputSystemType
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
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

    private lateinit var library: Entity
    private lateinit var overlayPanel: Entity
    private lateinit var gestures: ScreenGesture
    private class SideWindow(val id: Int, val slot: Int, var frame: ScreenFrame) {
        var view: QuestSideView? = null
        var pending: ByteArray? = null
        var visible = false
    }

    private val sides = linkedMapOf<Entity, SideWindow>()
    private val sideEntities = mutableMapOf<Int, Entity>()
    val sidePanels get() = sides.keys
    fun isVisible(panel: Entity) = panel == library || sides[panel]?.visible == true

    private var overlay: TheaterOverlay? = null
    private var sessionNumber = 0
    private var firstBullet = true
    private var activeSession = 0
    private var ratio = 0f
    private val initialFrame = ScreenFrame(Pose(Vector3(0f, 0f, 2.4f)), 1.8f, 1.0125f)
    private var frame = initialFrame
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
            if (ratio > 0) placeOverlay()
            Vector3(next.width / 1.8f, next.height / 1.0125f, 1f)
        }
        panel.setComponents(listOf(Transform(next.pose), Scale(scale)))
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
        guidePanel.setComponents(listOf(
            Transform(next.pose * Pose(Vector3(0f, 0f, -.004f))),
            Scale(Vector3(next.width * 1.1f, next.height * 1.1f, 1f)),
        ))
        if (guideFrame == null) guidePanel.setComponent(Visible(true))
        guideFrame = next
    }

    private fun sendLayout(panel: Entity) {
        val aspect = frameOf(panel).aspect.toDouble()
        if (panel == library) channel?.invokeMethod("layout", aspect)
        else sides[panel]?.let { sideChannel?.invokeMethod("layout", listOf(it.id, aspect)) }
    }

    override fun registerFeatures(): List<SpatialFeature> = listOf(
        VRFeature(this, shouldConsumeLeftRightInput = false, inputSystemType = VrInputSystemType.SIMPLE_CONTROLLER)
    )

    private fun ui(width: Float, height: Float, px: Int, py: Int) = UIPanelSettings(
        input = PanelInputOptions(clickButtons = panelButtons),
        shape = QuadShapeOptions(width = width, height = height),
        display = DpDisplayOptions(width = px.toFloat(), height = py.toFloat(), dpi = 160),
        rendering = UIPanelRenderOptions(PanelRenderMode.Layer(PanelShapeLayerBlendType.ALPHA_BLEND)),
    )

    override fun registerPanels(): List<PanelRegistration> = listOf(
        ActivityPanelRegistration(
            R.id.library_panel,
            classIdCreator = { MainActivity::class.java },
            settingsCreator = {
                UIPanelSettings(
                    input = PanelInputOptions(clickButtons = panelButtons),
                    shape = QuadShapeOptions(width = 1.8f, height = 1.0125f),
                    display = DpDisplayOptions(width = 1920f, height = 1080f, dpi = 360),
                    rendering = UIPanelRenderOptions(
                        PanelRenderMode.Layer(PanelShapeLayerBlendType.ALPHA_BLEND)
                    ),
                )
            },
        ),
        ViewPanelRegistration(
            R.id.guide_panel,
            dynamicViewCreator = { _, context -> WindowGuide(context).also { guideView = it } },
            settingsCreator = { ui(1f, 1f, 1024, 768) },
            // Distance sorting can put a dragged corner behind the old window.
            panelSetupWithRootView = { _, panel, _ -> panel.layer?.setZIndex(10) },
        ),
        ViewPanelRegistration(
            R.id.overlay_panel,
            dynamicViewCreator = { _, context -> TheaterOverlay(context).also { overlay = it } },
            settingsCreator = { ui(1f, 1f, 1920, 864) },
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
        systemManager.findSystem<InputSystem>().apply {
            touchButtons = panelButtons
            selectButtons = panelButtons
            maxPointerDistance = PANEL_RAY_LIMIT
        }
        scene.setReferenceSpace(ReferenceSpace.LOCAL)
        scene.enablePassthrough(true)
        library = Entity.create(Panel(R.id.library_panel), Transform(frame.pose), Scale(), Visible(true))
        guidePanel = Entity.create(Panel(R.id.guide_panel, MeshCollision.NoCollision),
            Transform(), Scale(), Visible(false))
        overlayPanel = Entity.create(Panel(R.id.overlay_panel, MeshCollision.NoCollision),
            Transform(), Scale(), Visible(false))
        gestures = ScreenGesture(this, library)
        systemManager.registerSystem(gestures)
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
            if (current === this) channel?.invokeMethod("recenter", null)
        }
    }

    private fun center() {
        finishMovieResize()
        gestures.cancel()
        val anchor = scene.getViewerPose()
        if (ratio > 0) {
            val width = min(2.56f, 1.55f * ratio)
            updateFrame(library, ScreenFrame(anchor * initialFrame.pose, width, width / ratio))
        } else {
            updateFrame(library, initialFrame.copy(pose = anchor * initialFrame.pose))
        }
        sides.forEach { (entity, window) -> updateFrame(entity, sideFrame(window.slot)) }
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
            overlayPanel.setComponent(Visible(true))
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
            library.setComponent(Scale(Vector3(width / 1.8f, h / 1.0125f, 1f)))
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
        val hinge = Vector3(x * (frame.width / 2 + gap), y * (frame.height / 2 + gap), 0f)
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
        overlayPanel.setComponents(listOf(
            Transform(Pose(frame.pose.t + offset, frame.pose.q)),
            Scale(Vector3(frame.width * 1.25f * scale, frame.height * scale, 1f)),
        ))
    }

    fun sidePointer(entity: Entity, action: Int, x: Float, y: Float, time: Long) {
        val window = sides[entity] ?: return
        if (window.visible) sideChannel?.invokeMethod("pointer", listOf(window.id, action, x, y, time))
    }

    private fun drawSide(entity: Entity, window: SideWindow, bytes: ByteArray) {
        val view = window.view
        if (view == null) {
            // View creation is asynchronous. A static page may only ever send one frame.
            window.pending = bytes
            return
        }
        window.pending = null
        view.update(bytes)
        if (!window.visible) {
            window.visible = true
            entity.setComponent(Visible(true))
        }
    }

    private fun openSide(id: Int) {
        if (sideEntities.containsKey(id)) return
        if (sides.size >= 4) {
            val oldest = sides.values.first().id
            closeSide(oldest)
            sideChannel?.invokeMethod("dismiss", oldest)
        }
        val slot = (0..3).first { slot -> sides.values.none { it.slot == slot } }
        val frame = sideFrame(slot)
        val entity = Entity.create()
        sides[entity] = SideWindow(id, slot, frame)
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
        sides.remove(entity)?.view?.cancelTouch()
        entity.destroy()
        Log.d("KazumiVR", "Side closed: id=$id count=${sides.size}")
    }

    fun handleSide(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> openSide(call.arguments as Int)
            "close" -> closeSide(call.arguments as Int)
            "frame" -> {
                val args = call.arguments as List<*>
                val entity = sideEntities[args[0] as Int]
                if (entity != null) sides[entity]?.let { drawSide(entity, it, args[1] as ByteArray) }
            }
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
    }

    private fun action(key: String) {
        when (key) {
            "center" -> center()
            "pass", "dark" -> {
                panoramaVersion++
                sky?.setComponent(Visible(false))
                scene.enablePassthrough(key == "pass")
                channel?.invokeMethod("environment", key)
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "enterPlayback" -> {
                if (playbackPage != 0) leavePlayback()
                playbackPage = call.arguments as Int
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
                overlayPanel.setComponent(Visible(true))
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
            "builtinPanorama" -> loadPanorama(call.arguments as String, bundled = true)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun loadPanorama(path: String, bundled: Boolean = false) {
        val version = ++panoramaVersion
        CompletableFuture.supplyAsync({
            if (version != panoramaVersion) return@supplyAsync null
            if (bundled) {
                return@supplyAsync assets.open("flutter_assets/assets/quest_panorama/$path.jpg").use {
                    BitmapFactory.decodeStream(it)
                }
            }
            val options = BitmapFactory.Options().apply {
                inJustDecodeBounds = true
                inSampleSize = 1
            }
            BitmapFactory.decodeFile(path, options)
            while (options.outWidth / options.inSampleSize > 4096 ||
                options.outHeight / options.inSampleSize > 2048) options.inSampleSize *= 2
            options.inJustDecodeBounds = false
            BitmapFactory.decodeFile(path, options)
        }, panoramaLoader).whenComplete { bitmap, error ->
            runOnUiThread {
                if (version != panoramaVersion || current !== this) {
                    bitmap?.recycle()
                    return@runOnUiThread
                }
                if (bitmap == null) {
                    Log.w("KazumiVR", "Panorama decoding failed", error)
                    Toast.makeText(this, "全景图读取失败", Toast.LENGTH_SHORT).show()
                    return@runOnUiThread
                }
                try {
                    applyPanorama(SceneTexture(bitmap))
                    scene.enablePassthrough(false)
                    sky?.setComponent(Visible(true))
                    channel?.invokeMethod("environment", if (bundled) path else "custom")
                } catch (e: Exception) {
                    Log.e("KazumiVR", "Panorama update failed", e)
                    Toast.makeText(this, "全景图切换失败", Toast.LENGTH_SHORT).show()
                } finally {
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
    }

    override fun onSpatialShutdown() {
        finishMovieResize()
        if (current === this) {
            instance.clear()
            channel?.invokeMethod("pause", null)
        }
        panoramaVersion++
        panoramaLoader.shutdownNow()
        sides.clear()
        sideEntities.clear()
        skyMaterial?.destroy()
        skyTexture?.destroy()
        super.onSpatialShutdown()
    }
}
