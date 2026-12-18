package com.yg.bilimanga_reader

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

// 所有入口均在 Android 主執行緒。一次只有服務能寫入章節檔案。
// 只保存書目與待辦順序，不把圖片網址、Cookie 或帳戶交給背景引擎。
internal object DownloadQueue {
    private val tasks = linkedMapOf<String, JSONObject>()
    private var loaded = false
    private var revision = 0L
    private var message = ""
    var service: DownloadService? = null
    var current: JSONObject? = null
    var running = false
    var count = 0
    var total = 0
    var phase = ""
    private var failures = 0

    private fun prefs(context: Context) =
        context.getSharedPreferences("chapter_queue", Context.MODE_PRIVATE)

    fun key(task: JSONObject) = task.getLong("book").toString() + "-" + task.getLong("chapter")
    private fun load(context: Context) {
        if (loaded) return
        val rows = JSONArray(prefs(context).getString("pending", "[]"))
        for (i in 0 until rows.length()) {
            val task = rows.getJSONObject(i)
            tasks[key(task)] = task
        }
        loaded = true
    }
    private fun save(context: Context) {
        revision++
        prefs(context).edit().putString("pending", JSONArray(tasks.values).toString()).apply()
    }
    fun next() = tasks.values.firstOrNull { !it.has("error") }
    fun remaining() = tasks.values.count { !it.has("error") }

    fun pause(reason: String = "已暫停，可繼續下載") {
        if (!running) return
        message = reason
        running = false
        service?.cancel()
    }

    fun finish(context: Context, task: JSONObject, error: String?, stop: Boolean) {
        current = null
        if (!running) return
        if (stop) {
            pause(error ?: "下載中斷，請重試")
            return
        }
        if (error == null) {
            tasks.remove(key(task))
            failures = 0
        } else {
            task.put("error", error)
            failures++
        }
        save(context)
        if (failures >= 3 && next() != null) pause("連續三話失敗，請檢查網路或站點後再繼續")
    }

    private fun start(activity: Activity) {
        if (running || next() == null) return
        check(current == null) { "正在暫停，請稍後再試" }
        running = true
        message = ""
        failures = 0
        try {
            val intent = Intent(activity, DownloadService::class.java)
            if (Build.VERSION.SDK_INT >= 26) activity.startForegroundService(intent)
            else activity.startService(intent)
        } catch (e: Exception) {
            running = false
            message = "未能啟動背景服務，請在下載管理繼續"
            throw IllegalStateException(message, e)
        }
        if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(
                android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !prefs(activity).getBoolean("asked", false)) {
            prefs(activity).edit().putBoolean("asked", true).apply()
            activity.requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 418)
        }
    }

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, "bilimanga/downloads").setMethodCallHandler { call, result ->
            try {
                load(activity)
                when (call.method) {
                    "status" -> {
                        val task = current
                        val snapshot = JSONObject()
                            .put("revision", revision)
                            .put("running", running)
                            .put("active", task?.let { key(it) } ?: "")
                            .put("count", count).put("total", total).put("phase", phase)
                            .put("message", message)
                        if (call.argument<Number>("revision")?.toLong() != revision) {
                            snapshot.put("tasks", JSONArray(tasks.values))
                        }
                        result.success(snapshot.toString())
                    }
                    "enqueue" -> {
                        val rows = JSONArray(call.argument<String>("rows"))
                        val add = linkedMapOf<String, JSONObject>()
                        for (i in 0 until rows.length()) {
                            val row = rows.getJSONObject(i)
                            require(row.getLong("book") > 0 && row.getLong("chapter") > 0)
                            val id = key(row)
                            if (!tasks.containsKey(id)) add[id] = row
                        }
                        if (add.isNotEmpty()) {
                            tasks.putAll(add)
                            save(activity)
                            start(activity)
                        }
                        result.success(add.size)
                    }
                    "pause" -> { pause(); result.success(null) }
                    "resume", "retry" -> {
                        if (call.method == "retry") {
                            val id = call.argument<String>("key")
                            tasks.forEach { (k,v) -> if (id == null || id == k) v.remove("error") }
                            save(activity)
                        }
                        start(activity)
                        result.success(null)
                    }
                    "remove" -> {
                        val id = call.argument<String>("key")!!
                        check(current?.let { key(it) } != id) { "請先暫停本話" }
                        tasks.remove(id)
                        save(activity)
                        result.success(null)
                    }
                    "clear" -> {
                        check(!running && current == null) { "請先暫停下載" }
                        tasks.clear()
                        save(activity)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("queue", (e as? IllegalStateException)?.message ?: "無法更新下載佇列", null)
            }
        }
    }
}
