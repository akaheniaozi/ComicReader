package com.yg.bilimanga_reader

import android.app.job.*
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class CatalogJob : JobService() {
    companion object {
        private const val id = 4813
        private const val name = "bilimanga/catalog"
        private var front: FlutterEngine? = null
        private var updates: MethodChannel? = null
        private var busy = false
        private var manual = false

        fun install(context: Context, engine: FlutterEngine) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            val prefs = context.getSharedPreferences("catalog", Context.MODE_PRIVATE)
            front = engine
            updates = MethodChannel(engine.dartExecutor.binaryMessenger, name).also { channel ->
                channel.setMethodCallHandler { call, reply ->
                    when (call.method) {
                        "schedule" -> {
                            val enabled = call.arguments as? Boolean ?: prefs.getBoolean("enabled", true)
                            if (!enabled) jobs.cancel(id)
                            else if (jobs.getPendingJob(id) == null) {
                                val job = JobInfo.Builder(id, ComponentName(context, CatalogJob::class.java))
                                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
                                    .setPersisted(true).setPeriodic(12L * 60 * 60 * 1000).build()
                                if (jobs.schedule(job) != JobScheduler.RESULT_SUCCESS) {
                                    reply.error("schedule", "排程失敗", null)
                                    return@setMethodCallHandler
                                }
                            }
                            prefs.edit().putBoolean("enabled", enabled).apply()
                            reply.success(enabled)
                        }
                        "claim" -> {
                            val free = !busy && !manual
                            if (free) manual = true
                            reply.success(free)
                        }
                        "release" -> { manual = false; reply.success(null) }
                        else -> reply.notImplemented()
                    }
                }
            }
        }

        fun detach(engine: FlutterEngine) {
            if (front === engine) {
                updates?.setMethodCallHandler(null)
                updates = null
                front = null
                manual = false
            }
        }
    }

    private var engine: FlutterEngine? = null
    private val handler = Handler(Looper.getMainLooper())
    private var current: JobParameters? = null
    private val timeout = Runnable { finish(true) }

    override fun onStartJob(params: JobParameters): Boolean {
        if (manual || busy) return false
        busy = true
        current = params
        return try {
            val worker = FlutterEngine(applicationContext)
            engine = worker
            MethodChannel(worker.dartExecutor.binaryMessenger, name).setMethodCallHandler { call, reply ->
                if (call.method == "done") {
                    reply.success(null)
                    handler.post { if (worker === engine) finish(true) }
                } else reply.notImplemented()
            }
            handler.postDelayed(timeout, 240000)
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(
                io.flutter.FlutterInjector.instance().flutterLoader().findAppBundlePath(), "catalogMain"))
            true
        } catch (_: Exception) {
            finish(false)
            false
        }
    }

    private fun finish(report: Boolean) {
        val params = current ?: return
        current = null
        handler.removeCallbacks(timeout)
        engine?.destroy()
        engine = null
        busy = false
        updates?.invokeMethod("changed", null)
        if (report) jobFinished(params, false)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        finish(false)
        return false
    }
}
