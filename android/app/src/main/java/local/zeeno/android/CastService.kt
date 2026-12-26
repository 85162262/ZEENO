package local.zeeno.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

class CastService : Service() {

    companion object {
        const val ACTION_START = "local.zeeno.android.action.START"
        const val ACTION_STOP = "local.zeeno.android.action.STOP"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        const val EXTRA_TARGET_IP = "targetIp"

        private const val CHANNEL_ID = "zeeno_cast"
        private const val NOTIFICATION_ID = 20086

        fun start(context: Context, resultCode: Int, data: Intent, targetIp: String) {
            val intent = Intent(context, CastService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_RESULT_CODE, resultCode)
                putExtra(EXTRA_RESULT_DATA, data)
                putExtra(EXTRA_TARGET_IP, targetIp)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, CastService::class.java).apply { action = ACTION_STOP }
            context.startService(intent)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var client: ZeehoClient? = null
    private var encoder: ScreenEncoder? = null
    private var projection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null
    private var encoderStarted = false
    private var stopping = false

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> handleStart(intent)
            ACTION_STOP -> {
                if (!stopping) stopSession("已停止")
            }
            else -> {
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun handleStart(intent: Intent) {
        cleanupCurrent()
        stopping = false
        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
        @Suppress("DEPRECATION")
        val resultData = intent.getParcelableExtra<Intent>(EXTRA_RESULT_DATA)
        val targetIp = intent.getStringExtra(EXTRA_TARGET_IP)?.trim().takeUnless { it.isNullOrEmpty() } ?: "192.168.0.1"
        if (resultData == null) {
            CastStatus.setState("未获得录屏权限")
            CastStatus.log("启动失败：没有 MediaProjection 授权数据")
            stopSelf()
            return
        }

        CastStatus.setRunning(true)
        CastStatus.setState("正在启动投屏服务…")
        CastStatus.log("目标仪表：$targetIp")
        try {
            startForegroundCompat("正在连接极核仪表…")
            val projectionManager = getSystemService(MediaProjectionManager::class.java)
            val mediaProjection = projectionManager.getMediaProjection(resultCode, resultData)
                ?: throw IllegalStateException("getMediaProjection 返回 null")
            projection = mediaProjection
            val callback = object : MediaProjection.Callback() {
                override fun onStop() {
                    handler.post {
                        if (!stopping) stopSession("录屏权限已结束")
                    }
                }
            }
            projectionCallback = callback
            mediaProjection.registerCallback(callback, handler)

            val enc = ScreenEncoder(
                applicationContext,
                mediaProjection,
                1024,
                600,
                { message -> CastStatus.log(message) },
                { message ->
                    handler.post {
                        if (!stopping) stopSession("编码失败：$message")
                    }
                }
            )
            encoder = enc

            val zeeho = ZeehoClient(
                applicationContext,
                targetIp,
                enc,
                { message -> CastStatus.log(message) },
                { status -> CastStatus.setState(status) },
                { startEncoderIfNeeded() },
                { reason ->
                    handler.post {
                        if (!stopping) stopSession(reason)
                    }
                }
            )
            client = zeeho
            zeeho.start()
        } catch (t: Throwable) {
            val message = "启动失败：${t.message ?: t.javaClass.simpleName}"
            CastStatus.log(message)
            stopSession(message)
        }
    }

    private fun startEncoderIfNeeded() {
        if (stopping || encoderStarted) return
        val enc = encoder ?: return
        try {
            enc.start()
            encoderStarted = true
            handler.post {
                if (!stopping) updateNotification("投屏中 · 1024×600 · 30 FPS")
            }
        } catch (t: Throwable) {
            val message = "屏幕编码启动失败：${t.message ?: t.javaClass.simpleName}"
            CastStatus.log(message)
            handler.post {
                if (!stopping) stopSession(message)
            }
        }
    }

    private fun stopSession(reason: String) {
        if (stopping) return
        stopping = true
        CastStatus.setRunning(false)
        CastStatus.setState(reason)
        CastStatus.log(reason)
        cleanupCurrent()
        handler.removeCallbacksAndMessages(null)
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
        }
        stopSelf()
    }

    private fun cleanupCurrent() {
        val currentClient = client
        client = null
        try { currentClient?.close() } catch (_: Throwable) {}

        encoderStarted = false
        val currentEncoder = encoder
        encoder = null
        try { currentEncoder?.release() } catch (_: Throwable) {}

        val callback = projectionCallback
        projectionCallback = null
        val currentProjection = projection
        projection = null
        try {
            if (callback != null) currentProjection?.unregisterCallback(callback)
        } catch (_: Throwable) {}
        try { currentProjection?.stop() } catch (_: Throwable) {}
    }

    override fun onDestroy() {
        stopping = true
        cleanupCurrent()
        CastStatus.setRunning(false)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startForegroundCompat(text: String) {
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotification(text: String) {
        try {
            val manager = getSystemService(NotificationManager::class.java)
            manager.notify(NOTIFICATION_ID, buildNotification(text))
        } catch (_: Throwable) {
        }
    }

    private fun buildNotification(text: String): Notification {
        val intent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_cast)
            .setContentTitle("ZEENO 安卓版")
            .setContentText(text)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "ZEENO 投屏",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "CarLife 画面投到极核仪表"
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }
}