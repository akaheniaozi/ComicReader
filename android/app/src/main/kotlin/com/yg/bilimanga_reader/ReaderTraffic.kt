package com.yg.bilimanga_reader

import android.content.Context
import android.net.ConnectivityManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// Both Flutter engines run these callbacks on the Android main thread.
internal object ReaderTraffic {
    private val cooldown = mutableMapOf<String, Long>()
    private var readingUntil = 0L
    fun register(context: Context, messenger: BinaryMessenger) {
        val network = context.getSystemService(ConnectivityManager::class.java)
        MethodChannel(messenger, "bilimanga/traffic").setMethodCallHandler { call, result ->
            val now = SystemClock.elapsedRealtime()
            val host = call.argument<String>("host") ?: ""
            when (call.method) {
                "connected" -> result.success(network.activeNetwork != null)
                "metered" -> result.success(network.activeNetwork == null || network.isActiveNetworkMetered)
                "limit" -> {
                    val ms = call.argument<Number>("ms")?.toLong() ?: 60000L
                    cooldown[host] = maxOf(cooldown[host] ?: 0L, now + ms)
                    result.success(null)
                }
                "check" -> {
                    if (call.argument<Boolean>("reading") == true) readingUntil = now + 2200L
                    result.success(listOf(maxOf(0L, (cooldown[host] ?: 0L) - now),
                        maxOf(0L, readingUntil - now)))
                }
                else -> result.notImplemented()
            }
        }
    }
}
