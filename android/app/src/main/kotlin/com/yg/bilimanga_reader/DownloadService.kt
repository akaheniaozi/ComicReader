package com.yg.bilimanga_reader

import android.app.*
import android.content.Intent
import android.net.ConnectivityManager
import android.os.*
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class DownloadService : Service() {
    private val queue = DownloadQueue
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var lock: PowerManager.WakeLock? = null
    private var ready = false
    private val watchdog = Runnable {
        queue.pause("背景下載逾時，請重新繼續")
        stopSelf()
    }
    private val wake = Runnable { dispatch() }

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        queue.service = this
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("chapters", "漫畫下載", NotificationManager.IMPORTANCE_LOW))
        }
    }

    @Suppress("DEPRECATION")
    private fun notification(): Notification {
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val pause = PendingIntent.getService(this, 1,
            Intent(this, DownloadService::class.java).setAction("pause"), PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "chapters")
            else Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        val task = queue.current
        val progress = if (queue.total > 0) " · " + queue.count + "/" + queue.total + " 頁" else ""
        val title = task?.optString("title") ?: "漫畫庫"
        val label = task?.optString("label") ?: "準備下載"
        return builder.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title + " · 剩餘 " + queue.remaining() + " 話")
            .setContentText(label + progress + "  " + queue.phase)
            .setProgress(queue.total, queue.count, queue.total == 0)
            .setOnlyAlertOnce(true).setOngoing(true).setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(android.R.drawable.ic_media_pause, "全部暫停", pause).build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "pause") queue.pause()
        if (!queue.running) {
            if (queue.current == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        try {
            startForeground(418, notification())
            if (engine == null) {
                lock = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bilimanga:downloads")
                    .apply { setReferenceCounted(false) }
                heartbeat()
                val flutter = FlutterEngine(applicationContext)
                engine = flutter
                ReaderPlatform.install(flutter)
                channel = MethodChannel(flutter.dartExecutor.binaryMessenger, "bilimanga/worker").also {
                    it.setMethodCallHandler { call, result ->
                        when (call.method) {
                            "ready" -> {
                                ready = true
                                result.success(null)
                                handler.post(wake)
                            }
                            "progress" -> {
                                queue.count = call.argument<Int>("count") ?: 0
                                queue.total = call.argument<Int>("total") ?: 0
                                queue.phase = call.argument<String>("phase") ?: ""
                                if (queue.running) {
                                    heartbeat()
                                    getSystemService(NotificationManager::class.java).notify(418, notification())
                                }
                                result.success(null)
                            }
                            else -> result.notImplemented()
                        }
                    }
                }
                flutter.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(
                    io.flutter.FlutterInjector.instance().flutterLoader().findAppBundlePath(), "downloadMain"))
            } else dispatch()
        } catch (e: Exception) {
            queue.pause("無法啟動背景下載，請稍後再試")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun heartbeat() {
        handler.removeCallbacks(watchdog)
        handler.postDelayed(watchdog, 120000L)
        lock?.acquire(130000L)
    }

    fun cancel() {
        if (queue.current == null) stopSelf()
        else channel?.invokeMethod("cancel", null)
    }

    private fun dispatch() {
        if (queue.current != null || !ready) return
        val task = queue.next()
        if (!queue.running || task == null) {
            queue.running = false
            stopSelf()
            return
        }
        if (getSystemService(ConnectivityManager::class.java).activeNetwork == null) {
            queue.pause("網路已中斷，連線後請繼續下載")
            return
        }
        queue.current = task
        queue.total = 0
        queue.count = 0
        queue.phase = "讀取頁序"
        heartbeat()
        getSystemService(NotificationManager::class.java).notify(418, notification())
        channel?.invokeMethod("run", task.toString(), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (queue.service !== this@DownloadService) return
                val reply = result as? Map<*, *>
                queue.finish(this@DownloadService, task, reply?.get("error") as? String,
                    reply == null || reply["pause"] == true)
                if (!queue.running || queue.next() == null) dispatch()
                else handler.postDelayed(wake, 1000L)
            }
            override fun error(code: String, msg: String?, details: Any?) = success(null)
            override fun notImplemented() = success(null)
        })
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        queue.pause("系統限制背景執行時間，請回到下載管理繼續")
        stopSelf()
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        queue.service = null
        queue.running = false
        queue.current = null
        channel?.setMethodCallHandler(null)
        engine?.destroy()
        lock?.let { if (it.isHeld) it.release() }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
