package com.yg.bilimanga_reader

import android.graphics.Bitmap
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.KeyEvent
import comic.reader.PagePolicy
import comic.reader.ReadingTimer
import android.graphics.ImageDecoder
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

/**
 * 站點章節圖是 AVIF，Flutter 自帶解碼器不認，這裡做一條專用解碼鏈路：
 *
 *  1. ImageDecoder（API 28+，系統 AVIF 解碼器），按 maxSide 降採樣，軟體點陣圖；
 *  2. 失敗則退回 BitmapFactory（部分 ROM 的 AVIF 走這條）；
 *  3. 再失敗就把 maxSide 砍半重試最多兩次（大圖在低內存機上容易 OOM）；
 *  4. 產出一律轉 JPEG（畫質 88）——PNG 體積大 3~5 倍，對閱讀器來說沒必要。
 *
 * 回傳 {data, width, height, via}，`via` 用於診斷是哪條路解出來的。
 */
class MainActivity : FlutterActivity() {
    private val comics by lazy { ComicImport(this) }

    @Deprecated("Activity result callback")
    override fun onActivityResult(requestCode:Int, resultCode:Int, data:Intent?) {
        if (requestCode == ComicImport.REQUEST) {
            comics.receive(if(resultCode == RESULT_OK) data else null)
        } else super.onActivityResult(requestCode, resultCode, data)
    }

    private var immersiveReading = false
    private fun updateReadingBars() {
        val controller = androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)
        val bars = androidx.core.view.WindowInsetsCompat.Type.systemBars()
        if (immersiveReading) {
            controller.systemBarsBehavior = androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(bars)
        } else {
            controller.systemBarsBehavior = androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
            controller.show(bars)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && immersiveReading) updateReadingBars()
    }

    private var volumeChannel: MethodChannel? = null
    private var volumePaging = false
    private val pressed = mutableSetOf<Int>()

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val code = event.keyCode
        if (code == KeyEvent.KEYCODE_VOLUME_DOWN || code == KeyEvent.KEYCODE_VOLUME_UP) {
            if (event.action == KeyEvent.ACTION_UP && pressed.remove(code)) return true
            if (event.action == KeyEvent.ACTION_DOWN) {
                if (event.repeatCount > 0 && code in pressed) return true
                if (volumePaging && hasWindowFocus() && event.repeatCount == 0) {
                    pressed.add(code)
                    volumeChannel?.invokeMethod("turn", code == KeyEvent.KEYCODE_VOLUME_DOWN)
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        volumePaging = false
        volumeChannel?.setMethodCallHandler(null)
        volumeChannel = null
        CatalogJob.detach(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ReadingTimer.create(this, savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        ReadingTimer.action(this, intent)
    }

    override fun onResume() {
        super.onResume()
        ReadingTimer.attach(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilimanga/readingBars")
            .setMethodCallHandler { call, result ->
                if (call.method != "set") result.notImplemented()
                else {
                    immersiveReading = call.arguments == true
                    updateReadingBars()
                    result.success(null)
                }
            }
        // 軟體更新：用系統瀏覽器打開 GitHub 的 Release / APK 下載連結。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilimanga/update")
            .setMethodCallHandler { call, result ->
                if (call.method != "openUrl") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.arguments as? String
                if (url == null || !(url.startsWith("https://") || url.startsWith("http://"))) {
                    result.error("args", "不支援的連結", null)
                    return@setMethodCallHandler
                }
                try {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(intent)
                    result.success(true)
                } catch (error: Throwable) {
                    result.error("open", error.message ?: "找不到可用的瀏覽器", null)
                }
            }
        comics.attach(MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"bilimanga/local"))
        // Only the main engine can synchronise this app's own site session.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilimanga/siteSession")
            .setMethodCallHandler { call, result ->
                if (call.method != "current") {
                    result.notImplemented()
                } else {
                    try {
                        val manager = android.webkit.CookieManager.getInstance()
                        val header = manager.getCookie("https://www.bilimanga.net/").orEmpty()
                        result.success(header)
                    } catch (_: Exception) {
                        result.error("unavailable", "無法連線至系統 WebView", null)
                    }
                }
            }
        CatalogJob.install(this,flutterEngine)
        volumeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bilimanga/volume").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "enable") {
                    volumePaging = call.arguments == true
                    result.success(null)
                } else result.notImplemented()
            }
        }
        ReaderPlatform.install(flutterEngine)
        DownloadQueue.attach(this, flutterEngine.dartExecutor.binaryMessenger)
    }
}

object ReaderPlatform {
    // 只對原生閱讀器用來取得章節清單的 WebView 生效。網頁閱讀器仍可正常載圖。
    private class ReaderImages : FlutterPlugin {
        private var backgroundView: android.webkit.WebView? = null
        private var channel: MethodChannel? = null
        override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
            ReaderTraffic.register(binding.applicationContext, binding.binaryMessenger)
            channel = MethodChannel(binding.binaryMessenger, "bilimanga/readerImages").also {
                it.setMethodCallHandler { call, result ->
                    val id = call.argument<Number>("id")
                    if (call.method == "release" && id != null) {
                        val view = WebViewFlutterAndroidExternalApi.getWebView(binding, id.toLong())
                        if (view === backgroundView) backgroundView = null
                        view?.destroy()
                        result.success(null)
                    } else if (call.method != "configure" || id == null) {
                        result.notImplemented()
                    } else {
                        val view = WebViewFlutterAndroidExternalApi.getWebView(binding, id.toLong())
                        if (view != null && call.argument<Boolean>("worker") == true) {
                            // A separate WebView profile keeps the public queue independent of login.
                            if (backgroundView !== view && androidx.webkit.WebViewFeature.isFeatureSupported(
                                    androidx.webkit.WebViewFeature.MULTI_PROFILE)) {
                                try {
                                    androidx.webkit.WebViewCompat.setProfile(view, "publicDownloads")
                                } catch (e: IllegalStateException) {
                                    result.error("profile", "無法初始化下載環境", null)
                                    return@setMethodCallHandler
                                }
                            }
                            backgroundView = view
                            val metrics = view.resources.displayMetrics
                            val w = metrics.widthPixels.coerceAtLeast(360)
                            val h = metrics.heightPixels.coerceAtLeast(640)
                            val spec = android.view.View.MeasureSpec.EXACTLY
                            view.measure(android.view.View.MeasureSpec.makeMeasureSpec(w, spec),
                                android.view.View.MeasureSpec.makeMeasureSpec(h, spec))
                            view.layout(0, 0, w, h)
                        }
                        view?.settings?.blockNetworkImage = call.argument<Boolean>("block") == true
                        result.success(view != null)
                    }
                }
            }
        }
        override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
            backgroundView?.destroy()
            backgroundView = null
            channel?.setMethodCallHandler(null)
            channel = null
        }
    }

    fun install(flutterEngine: FlutterEngine) {
        flutterEngine.plugins.add(ReaderImages())
        // 避免 AVIF 解碼及 JPEG 壓縮阻塞 Android 主執行緒。
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "bilimanga/codec", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "decode" -> decode(call.argument<ByteArray>("bytes"), call.argument<Int>("maxSide") ?: 2400, call.argument<Boolean>("page") == true, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun decode(bytes: ByteArray?, maxSide: Int, page: Boolean, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty()) {
            result.error("args", "bytes 為空", null)
            return
        }
        var side = PagePolicy.limit(maxSide)
        var lastError: Throwable? = null
        // 先試原尺寸，再逐級減半（最多 3 次），避免大圖 OOM。
        for (attempt in 0..2) {
            var via = "imagedecoder"
            var bitmap: Bitmap? = null
            try {
                bitmap = try {
                    decodeWithImageDecoder(bytes, side, page)
                } catch (error: Exception) {
                    lastError = error
                    null
                }
                if (bitmap == null) {
                    via = "bitmapfactory"
                    bitmap = PagePolicy.fallback(bytes, side, page)
                }
            } catch (error: OutOfMemoryError) {
                lastError = error
            } catch (error: Exception) {
                lastError = error
            }
            if (bitmap != null) {
                try {
                    if (page && (minOf(bitmap.width, bitmap.height) < 50 ||
                                bitmap.width.toLong() * bitmap.height < 40000L)) {
                        result.error("decode", "圖片尺寸過小", null)
                        return
                    }
                    if (PagePolicy.blank(bitmap)) {
                        result.error("decode", "空白點陣圖", null)
                        return
                    }
                    val out = ByteArrayOutputStream(PagePolicy.capacity(bitmap))
                    if (bitmap.compress(Bitmap.CompressFormat.JPEG, 88, out) && out.size() > 0) {
                        result.success(mapOf(
                            "data" to out.toByteArray(),
                            "width" to bitmap.width,
                            "height" to bitmap.height,
                            "via" to if (attempt == 0) via else "$via/retry$attempt"
                        ))
                        return
                    }
                } catch (error: OutOfMemoryError) {
                    lastError = error
                } finally {
                    bitmap.recycle()
                }
            }
            if (side <= 640) break
            side = (side / 2).coerceAtLeast(640)
        }
        result.error(
            "decode",
            lastError?.message ?: "AVIF 解碼失敗（系統可能缺少解碼器）",
            null
        )
    }

    private fun decodeWithImageDecoder(bytes: ByteArray, requested: Int, page: Boolean): Bitmap? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.isMutableRequired = false
            val w = info.size.width
            val h = info.size.height
            val maxSide = PagePolicy.side(w, h, requested, page)
            val longest = maxOf(w, h)
            if (longest > maxSide && longest > 0) {
                val scale = maxSide.toFloat() / longest
                decoder.setTargetSize(
                    (w * scale).toInt().coerceAtLeast(1),
                    (h * scale).toInt().coerceAtLeast(1)
                )
            }
        }
    }

}
