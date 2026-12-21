package com.example.kazumi

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** One process-wide worker. Only compressed chunks survive a pause or process death. */
internal object EnhancementQueue {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private lateinit var app: Context
    private val jobs = mutableListOf<Job>()
    private var active: Job? = null
    @Volatile private var fastMode = false
    private val prefs get() = app.getSharedPreferences("anime4k", Context.MODE_PRIVATE)
    private val root by lazy { File(app.getExternalFilesDir(null) ?: app.filesDir, "enhancements") }
    private class Job(
        val source: String,
        val mode: Int,
        val targetHeight: Int = 0,
        val id: String = UUID.randomUUID().toString()
    ) {
        @Volatile var state = "queued"
        @Volatile var stage = ""
        @Volatile var progress = 0.0
        @Volatile var bytes = 0L
        var description = ""
        var stamp = ""
        val dir get() = File(root, id)
        val file get() = File(dir, "video.mp4")
        fun data() = mapOf("source" to source, "mode" to mode, "targetHeight" to targetHeight,
            "id" to id, "state" to state,
            "progress" to progress, "stage" to stage, "bytes" to bytes, "description" to description,
            "stamp" to stamp, "path" to file.path, "algorithm" to "Anime4K-v4.0-r1")
    }

    private class Stopped : Exception()
    private class Budget(val load: QuestLoad) {
        // Delay after each rendered frame. Level zero is deliberately slow;
        // each step is removed only after several safe device samples.
        private val frameDelayMs = intArrayOf(120, 80, 55, 38, 26, 18, 12, 8, 4, 0)
        private var speedLevel = 0
        private var sampleAt = 0L
        private var safeSamples = 0
        private var underLimitSamples = 0
        private var yielding = false

        fun pace(job: Job, stage: String): Int {
            while (job.state == "running") {
                if (fastMode) {
                    speedLevel = 0
                    safeSamples = 0
                    underLimitSamples = 0
                    yielding = false
                    job.stage = stage
                    return 0
                }
                val sample = load.sample(SystemClock.elapsedRealtime())
                if (sample == null && !yielding) {
                    speedLevel = 0
                    safeSamples = 0
                }
                if (sample != null && sample.at != sampleAt) {
                    sampleAt = sample.at
                    if (yielding) {
                        if (sample.peak < 50) {
                            underLimitSamples++
                            if (underLimitSamples >= 5) {
                                yielding = false
                                speedLevel = 0
                                safeSamples = 0
                                underLimitSamples = 0
                            }
                        } else {
                            underLimitSamples = 0
                        }
                    } else if (sample.peak > 70) {
                        safeSamples = 0
                        if (speedLevel > 0) {
                            speedLevel--
                        } else {
                            yielding = true
                            underLimitSamples = 0
                        }
                    } else if (stage == "处理" && sample.peak <= 65) {
                        safeSamples++
                        if (safeSamples >= 3 && speedLevel < frameDelayMs.lastIndex) {
                            speedLevel++
                            safeSamples = 0
                        } else if (speedLevel == frameDelayMs.lastIndex) {
                            safeSamples = 0
                        }
                    } else {
                        safeSamples = 0
                    }
                }
                if (yielding) {
                    job.stage = "负载让行"
                    Thread.sleep(200)
                    continue
                }
                job.stage = stage
                return if (stage == "处理") frameDelayMs[speedLevel] else 0
            }
            throw Stopped()
        }
    }

    private fun save() {
        prefs.edit().putString("jobs", JSONArray(jobs.map { JSONObject(it.data()) }).toString()).commit()
    }
    private fun restore() {
        val list = JSONArray(prefs.getString("jobs","[]") ?: "[]")
        for (i in 0 until list.length()) {
            val item = list.getJSONObject(i)
            val job = Job(
                item.getString("source"),
                item.getInt("mode"),
                item.optInt("targetHeight", 0),
                UUID.fromString(item.getString("id")).toString()
            )
            job.state = item.getString("state")
            job.description = item.optString("description")
            job.stamp = item.optString("stamp")
            job.stage = item.optString("stage")
            job.progress = item.optDouble("progress",0.0)
            job.bytes = item.optLong("bytes")
            if (job.state == "running") job.state = "queued"
            if (job.state == "ready" && job.file.length() != job.bytes) {
                job.state = "failed"
                job.stage = "文件缺失或不完整"
            }
            jobs.add(job)
        }
        val known = jobs.associate { it.id to it.state }
        worker.execute {
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            root.listFiles()?.forEach { dir ->
                if (dir.name !in known && runCatching { UUID.fromString(dir.name) }.isSuccess)
                    dir.deleteRecursively()
                else dir.listFiles()?.forEach {
                    if (it.name.endsWith(".tmp") ||
                        (known[dir.name]=="ready" && it.name.endsWith(".part"))) it.delete()
                }
            }
        }
        next()
    }
    private fun next() {
        if (active != null) return
        val job = jobs.firstOrNull { it.state == "queued" } ?: return
        active = job
        job.state = "running"
        job.stage = "准备"
        save()
        worker.execute {
            val result = QuestLoad().use { load ->
                val budget = Budget(load)
                synchronized(job) { runCatching {
                if (job.state!="running") throw Stopped()
                budget.pace(job, "准备")
                val source = File(job.source)
                val stamp = EpisodeInput(source).use { it.identity() }
                val encoder = EpisodeEncoder(job.dir,job.mode,job.targetHeight,{ name ->
                    app.assets.open("flutter_assets/assets/shaders/$name").bufferedReader().use { it.readText() }
                }) { count,total,size,stage ->
                    val delay = budget.pace(job,stage)
                    if (total>0) job.progress = (count.toDouble()/total).coerceIn(0.0,1.0)
                    job.bytes = size + if (stage != "整理分片" && job.source.endsWith(".m3u8"))
                        File(job.dir,"source.tmp").length() else 0L
                    delay
                }
                val description = encoder.run(source)
                description to stamp
                } }
            }
            val used = job.dir.listFiles()?.sumOf { it.length() } ?: 0L
            main.post {
                active = null
                job.bytes = used
                if (jobs.contains(job)) {
                    if (result.isSuccess) {
                        val (info, stamp) = result.getOrThrow()
                        job.state = "ready"
                        job.stamp = stamp
                        job.description = info
                        job.bytes = job.file.length()
                        job.stage = ""
                        job.progress = 1.0
                    } else if (job.state == "running") {
                        val error = result.exceptionOrNull()!!
                        Log.e("KazumiVR","Anime4K export",error)
                        job.state = "failed"
                        job.stage = (error.message ?: error.javaClass.simpleName).take(120)
                    }
                    save()
                    if (job.state == "ready") cleanup.execute {
                        job.dir.listFiles()?.filter { it.name.endsWith(".part") }?.forEach { it.delete() }
                    }
                }
                next()
            }
        }
    }
    fun attach(context: Context, messenger: BinaryMessenger) {
        fastMode = false
        if (!::app.isInitialized) {
            app = context.applicationContext
            restore()
        }
        MethodChannel(messenger,"com.kazumi.vr/enhance").setMethodCallHandler { call, reply ->
            val source = call.argument<String>("source").orEmpty()
            val mode = call.argument<Int>("mode") ?: 0
            val targetHeight = call.argument<Int>("targetHeight") ?: 0
            val requestedId = call.argument<String>("id")
            val job = if (requestedId != null) jobs.firstOrNull { it.id == requestedId }
                else jobs.firstOrNull {
                    it.source == source && it.mode == mode && it.targetHeight == targetHeight
                }
            when (call.method) {
                "list" -> return@setMethodCallHandler reply.success(jobs.map { it.data() })
                "setFastMode" -> {
                    fastMode = call.argument<Boolean>("enabled") ?: false
                    return@setMethodCallHandler reply.success(null)
                }
                "shader" -> {
                    return@setMethodCallHandler reply.success(null)
                }
                "versions" -> {
                    val ready = jobs.filter { it.source == source && it.state=="ready" }
                    if (ready.isEmpty()) return@setMethodCallHandler reply.success(emptyList<Map<String, Any>>())
                    val snapshot = ready.map { it to it.stamp }
                    validation.execute {
                        val stamp = runCatching { EpisodeInput(File(source)).use { it.identity() } }.getOrNull()
                        val valid = snapshot.filter { (j,s) -> s==stamp && j.file.length()==j.bytes }
                        main.post {
                            val invalid = snapshot.filter { it !in valid && jobs.contains(it.first) }
                            invalid.forEach { (entry,_) ->
                                entry.state = "failed"
                                entry.stage = "原片已变更或增强文件缺失，请重试"
                            }
                            if (invalid.isNotEmpty()) save()
                            reply.success(valid.filter { jobs.contains(it.first) }.map {
                                mapOf(
                                    "id" to it.first.id,
                                    "mode" to it.first.mode,
                                    "targetHeight" to it.first.targetHeight,
                                    "path" to it.first.file.path
                                )
                            })
                        }
                    }
                    return@setMethodCallHandler
                }
                "enqueue" -> {
                    if (source.isNotEmpty() && mode in 1..4 &&
                        targetHeight in listOf(0, 1080, 1440, 2160) && File(source).isFile) {
                        if (job == null) jobs.add(Job(source, mode, targetHeight))
                        else if (job.state == "failed") job.state = "queued"
                    }
                }
                "enqueueMany" -> {
                    val sources = call.argument<List<String>>("sources").orEmpty().distinct()
                    if (mode in 1..4 && targetHeight in listOf(0, 1080, 1440, 2160)) {
                        for (item in sources) {
                            if (item.isEmpty() || !File(item).isFile) continue
                            val existing = jobs.firstOrNull {
                                it.source == item && it.mode == mode && it.targetHeight == targetHeight
                            }
                            if (existing == null) jobs.add(Job(item, mode, targetHeight))
                            else if (existing.state == "failed") existing.state = "queued"
                        }
                    }
                }
                "pause" -> if (job!=null && job.state in listOf("queued","running")) job.state="paused"
                "resume" -> if (job!=null && job.state in listOf("paused","failed")) job.state="queued"
                "remove" -> {
                    val removed=if (requestedId != null) jobs.filter { it.id==requestedId }
                        else jobs.filter { it.source==source && (mode==0 || it.mode==mode) }
                    removed.forEach { it.state="cancelled" }
                    jobs.removeAll(removed)
                    save()
                    cleanup.execute {
                        removed.forEach { j ->
                            synchronized(j) { j.dir.deleteRecursively() }
                        }
                        main.post { reply.success(null) }
                    }
                    return@setMethodCallHandler
                }
                else -> return@setMethodCallHandler reply.notImplemented()
            }
            save()
            next()
            reply.success(null)
        }
    }
    private val validation = Executors.newSingleThreadExecutor()
    private val cleanup = Executors.newSingleThreadExecutor()
}
