package com.example.kazumi

import android.content.Context
import com.meta.spatial.runtime.*
import com.meta.spatial.toolkit.*
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.MotionEvent
import java.util.concurrent.CompletableFuture
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

// One Android component per concurrent panel. A registration is leased until
// its Activity has detached, independently of the window's docking slot.
internal class SideLease(val id: Int, val registration: Int, var state: String) {
    var host: SideActivity? = null
    var panel: PanelSceneObject? = null
    var aspect = .75
    val lifecycle = SideLifecycle()
    val closed get() = lifecycle.closed
    var ready = false
    var submitted = false
    var displayed = false
    private val opened = android.os.SystemClock.uptimeMillis()

    fun show() {
        if (closed) return
        host?.session?.let { it.channel.invokeMethod("show", listOf(id, state, aspect)) }
    }

    fun firstFrame() {
        if (ready || closed || !submitted || !displayed) return
        ready = true
        SidePool.stopTimeout(this)
        Log.i("KazumiVR", "Activity side id=$id readyMs=${android.os.SystemClock.uptimeMillis()-opened}")
        TheaterActivity.current?.sideReady(id)
    }

    fun pointer(action: Int, x: Float, y: Float, time: Long) {
        if (closed) return
        val display = panel?.display ?: return
        val start = lifecycle.pointer(action, x, y, time) ?: return
        inject(display, start, time, action, x, y)
    }

    private fun inject(display: PanelDisplay, start: Long, time: Long, action: Int, x: Float, y: Float) {
        val event = MotionEvent.obtain(start, time, action, x * display.widthInPx, y * display.heightInPx, 0)
        event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
        try {
            display.dispatchEvent(event, false)
            if (action != MotionEvent.ACTION_MOVE) Log.d("KazumiVR", "Side input id=$id queued action=$action")
        } catch (error: RuntimeException) {
            Log.w("KazumiVR", "Side input failed id=$id action=$action", error)
        } finally {
            event.recycle()
        }
    }

    fun close(): Boolean {
        if (!lifecycle.beginClose { start, x, y ->
            panel?.display?.let {
                inject(it, start, android.os.SystemClock.uptimeMillis(), MotionEvent.ACTION_CANCEL, x, y)
            }
        }) return false
        SidePool.stopTimeout(this)
        // The SDK injection is asynchronous. End the Flutter gesture locally
        // too, and consume late events at the Activity boundary.
        host?.cancelTouch()
        host?.session?.channel?.invokeMethod("hide", id)
        return true
    }
}

internal class SideSession(val engine: FlutterEngine) {
    val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.kazumi.vr/window")
    var lease: SideLease? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val current = lease
            if (current == null || current.closed || call.argument<Int>("id") != current.id) {
                result.success(null)
            } else when (call.method) {
                "painted" -> { current.submitted = true; current.firstFrame(); result.success(null) }
                "failed" -> { result.success(null); TheaterActivity.current?.failSide(current.id, "flutter") }
                "action" -> {
                    val main = TheaterActivity.sideChannel
                    if (main == null) result.success(null)
                    else main.invokeMethod("action", listOf(current.id, call.argument<String>("body")), result)
                }
                else -> result.notImplemented()
            }
        }
    }
}

internal object SidePool {
    private val slots = linkedMapOf<Int, SideLease>()
    private val handler = Handler(Looper.getMainLooper())
    private var group: FlutterEngineGroup? = null
    private var spare: SideSession? = null
    private val registrations = listOf(R.id.side_a, R.id.side_b, R.id.side_c, R.id.side_d)

    private fun create(context: Context): SideSession {
        val app = context.applicationContext
        val engines = group ?: FlutterEngineGroup(app).also { group = it }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        val options = FlutterEngineGroup.Options(app)
            .setDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "questWindowMain"))
            .setAutomaticallyRegisterPlugins(false)
        val engine = engines.createAndRunEngine(options)
        return SideSession(engine)
    }

    fun warm(context: Context) {
        // Prewarm at the first idle turn instead of racing the first click
        // with a fixed timer. Engine creation must run on the platform thread.
        handler.post { Looper.myQueue().addIdleHandler {
            if (TheaterActivity.current === context && spare == null && slots.isEmpty()) {
                runCatching { spare = create(context) }.onFailure { Log.w("KazumiVR", "Side prewarm failed", it) }
            }
            false
        } }
    }

    fun available() = registrations.any { it !in slots }

    fun reserve(id: Int, state: String): SideLease? {
        val registration = registrations.firstOrNull { it !in slots } ?: return null
        val lease = SideLease(id, registration, state)
        slots[registration] = lease
        handler.postAtTime({
            if (slots[registration] === lease && !lease.ready && !lease.closed)
                TheaterActivity.current?.failSide(id, "timeout")
        }, lease, android.os.SystemClock.uptimeMillis() + 4500)
        return lease
    }

    fun stopTimeout(lease: SideLease) {
        handler.removeCallbacksAndMessages(lease)
    }

    fun attach(activity: SideActivity): SideSession? {
        val lease = slots[activity.registration] ?: return null
        // A launch already queued by Android can arrive during closing.
        // Keep it bound to its original slot. show() suppresses closed leases.
        if (lease.host != null) return null
        val reused = spare != null
        val session = spare ?: create(activity)
        Log.i("KazumiVR", "Side attach id=${lease.id} reused=$reused")
        spare = null
        lease.host = activity
        session.lease = lease
        return session
    }

    // SDK 0.15.0 serializes injection and resolveInput() joins the last
    // submission. Never join on the UI thread or block another panel's input.
    fun drain(lease: SideLease, destroyEntity: () -> Unit) {
        val display = lease.panel?.display
        CompletableFuture.runAsync { display?.resolveInput() }.whenComplete { _, error ->
            handler.post {
                if (slots[lease.registration] !== lease || !lease.lifecycle.requestDestroy()) return@post
                if (error != null) Log.w("KazumiVR", "Side input drain failed id=${lease.id}", error)
                lease.panel = null
                // PanelCreationSystem.delete -> PanelDisplayBase.destroy ->
                // TaskContainer.close. Do not start a competing Activity.finish().
                destroyEntity()
                releaseIfDetached(lease)
            }
        }
    }

    private fun releaseIfDetached(lease: SideLease) {
        if (slots[lease.registration] !== lease || !lease.lifecycle.releaseIfDetached(lease.host != null)) return
        slots.remove(lease.registration)
        handler.post { TheaterActivity.current?.resumeSideOpens() }
    }

    fun detach(session: SideSession) {
        val lease = session.lease ?: return
        session.lease = null
        lease.host = null
        val reusable = lease.closed && lease.ready
        if (!lease.closed) TheaterActivity.current?.failSide(lease.id, "detached")
        val cache = spare == null && group != null && reusable
        if (cache) spare = session else session.engine.destroy()
        releaseIfDetached(lease)
        Log.i("KazumiVR", "Side detached id=${lease.id} cached=$cache")
    }

    fun shutdown() {
        handler.removeCallbacksAndMessages(null)
        group = null
        // Spatial shutdown owns every remaining entity, including pending drains.
        slots.values.toList().forEach {
            it.close()
            it.panel = null
        }
        slots.clear()
        spare?.engine?.destroy()
        spare = null
    }
}

abstract class SideActivity(internal val registration: Int) : FlutterActivity() {
    internal var session: SideSession? = null
    override fun getRenderMode() = RenderMode.texture
    override fun getTransparencyMode() = TransparencyMode.transparent
    override fun shouldDestroyEngineWithHost() = session == null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {}
    override fun provideFlutterEngine(context: Context): FlutterEngine? = session?.engine
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        session = runCatching { SidePool.attach(this) }.getOrNull()
        super.onCreate(savedInstanceState)
        val lease = session?.lease
        if (lease == null) {
            finish()
            return
        }
        // Keep launch from taking keyboard focus away from the library.
        // Android still delivers touch to a non-focusable window.
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
        lease.show()
    }
    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        session?.lease?.let { it.displayed = true; it.firstFrame() }
    }

    override fun getDartEntrypointFunctionName() = "questWindowMain"
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        session?.lease?.let { Log.i("KazumiVR", "Side focus id=${it.id} focused=$hasFocus closing=${it.closed}") }
    }

    override fun onDestroy() {
        val previous = session
        cancelTouch()
        super.onDestroy()
        session = null
        if (previous != null) SidePool.detach(previous)
    }
    private var down: MotionEvent? = null

    fun cancelTouch() {
        val event = down ?: return
        down = null
        event.action = MotionEvent.ACTION_CANCEL
        try { super.dispatchTouchEvent(event) } finally { event.recycle() }
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (session?.lease?.closed != false || TheaterActivity.current?.inputBlocked == true) return true
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            val flag = android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
            if (window.attributes.flags and flag != 0) window.clearFlags(flag)
            cancelTouch()
            down = MotionEvent.obtainNoHistory(event)
        } else if (down == null) return true
        if (event.actionMasked == MotionEvent.ACTION_CANCEL || event.actionMasked == MotionEvent.ACTION_UP) {
            down?.recycle()
            down = null
        }
        return super.dispatchTouchEvent(event)
    }

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
        val theater = TheaterActivity.current
        theater?.readThumbKey(event)
        if (theater?.scrollBlocked == true &&
            event.keyCode in android.view.KeyEvent.KEYCODE_DPAD_UP..android.view.KeyEvent.KEYCODE_DPAD_RIGHT) return true
        if (theater?.inputBlocked == true && (android.view.KeyEvent.isGamepadButton(event.keyCode) ||
            event.keyCode == android.view.KeyEvent.KEYCODE_DPAD_CENTER || event.keyCode == android.view.KeyEvent.KEYCODE_BACK)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (session?.lease?.closed != false) return true
        TheaterActivity.current?.readAxes(event)
        if (TheaterActivity.current?.inputBlocked == true ||
            (event.actionMasked == MotionEvent.ACTION_SCROLL && TheaterActivity.current?.scrollBlocked == true)) return true
        return super.dispatchGenericMotionEvent(event)
    }
}

class SideActivityA : SideActivity(R.id.side_a)
class SideActivityB : SideActivity(R.id.side_b)
class SideActivityC : SideActivity(R.id.side_c)
class SideActivityD : SideActivity(R.id.side_d)
