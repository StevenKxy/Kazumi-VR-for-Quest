package com.example.kazumi

import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.Closeable

/** VrApi writes system CPU (average and busiest core) and GPU load once a second
 * under the owning XR process. Read only our own PID; no READ_LOGS required. */
internal class QuestLoad : Closeable {
    data class Sample(val cpu: Int, val gpu: Int, val at: Long) {
        val peak get() = maxOf(cpu, gpu)
    }

    @Volatile private var latest: Sample? = null
    @Volatile private var lastOutput = 0L
    private val stream = runCatching {
        ProcessBuilder("/system/bin/logcat", "-b", "main", "-T", "1",
            "--pid=${Process.myPid()}", "-v", "raw", "VrApi:I", "*:S")
            .redirectErrorStream(true).start()
    }.getOrNull()
    private val reader = stream?.let { process ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            runCatching {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        val sample = parse(line, SystemClock.elapsedRealtime()) ?: return@forEach
                        if (latest == null) Log.i("KazumiVR", "Anime4K VrApi CPU/GPU sampling active")
                        latest = sample
                        lastOutput = sample.at
                    }
                }
            }
        }, "Anime4K-VrApi").apply { isDaemon = true; start() }
    }

    fun sample(now: Long): Sample? = latest?.takeIf { now - it.at <= 2300 }
    fun available(now: Long): Boolean = sample(now) != null
    override fun close() { stream?.destroy(); reader?.interrupt() }

    companion object {
        private val gpu = Regex("(?:^|,)GPU%=(\\d+(?:\\.\\d+)?)")
        private val cpu = Regex("(?:^|,)CPU%=(\\d+(?:\\.\\d+)?)(?:\\(W(\\d+(?:\\.\\d+)?)\\))?")
        fun parse(line: String, at: Long): Sample? {
            val g = gpu.find(line)?.groupValues ?: return null
            val c = cpu.find(line)?.groupValues ?: return null
            val u = c[1].toDoubleOrNull() ?: return null
            val w = c[2].toDoubleOrNull() ?: u
            val v = g[1].toDoubleOrNull() ?: return null
            if (u !in 0.0..1.0 || w !in 0.0..1.0 || v !in 0.0..1.0) return null
            return Sample(kotlin.math.ceil(maxOf(u, w) * 100).toInt(),
                kotlin.math.ceil(v * 100).toInt(), at)
        }
    }
}
