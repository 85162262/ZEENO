package local.zeeno.android

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

object CastStatus {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArrayList<() -> Unit>()
    private val logLock = Any()
    private val timeFormat = SimpleDateFormat("HH:mm:ss", Locale.getDefault())

    @Volatile
    var state: String = "未开始"
        private set

    @Volatile
    var running: Boolean = false
        private set

    @Volatile
    private var logText: String = "等待操作…"

    fun setState(value: String) {
        state = value
        notifyChanged()
    }

    fun setRunning(value: Boolean) {
        running = value
        notifyChanged()
    }

    fun log(message: String) {
        val line = "${timeFormat.format(Date())}  $message"
        synchronized(logLock) {
            val current = if (logText == "等待操作…") "" else logText
            val merged = if (current.isEmpty()) line else "$current\n$line"
            val lines = merged.split('\n')
            logText = if (lines.size > 160) lines.takeLast(160).joinToString("\n") else merged
        }
        notifyChanged()
    }

    fun logSnapshot(): String = logText

    fun clearLog() {
        synchronized(logLock) { logText = "等待操作…" }
        notifyChanged()
    }

    fun addListener(listener: () -> Unit) {
        listeners.add(listener)
        mainHandler.post { listener() }
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    private fun notifyChanged() {
        mainHandler.post {
            for (listener in listeners) {
                try {
                    listener()
                } catch (_: Throwable) {
                }
            }
        }
    }
}