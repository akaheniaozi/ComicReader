import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:flutter/services.dart';

import 'net.dart';
import 'reader_document.dart';

/// 指定文件載入完畢時可提前開始取樣。未收到對應回呼時沿用原本的等待時間。
class ReaderPageReady {
  ReaderPageReady(this.address);
  final String address;
  final _signal = Completer<void>();
  bool _consumed = false;

  void report(String url) {
    if (url == address && !_signal.isCompleted) _signal.complete();
  }

  Future<void> wait(Duration fallback) async {
    if (_consumed) return Future<void>.delayed(fallback);
    await _signal.future.timeout(fallback, onTimeout: () {});
    _consumed = _signal.isCompleted;
  }
}

/// 續讀時與頁序確認並行的單張本地快取讀取。只有最終頁序中相同網址才能取用。
class ReaderPageLookup {
  ReaderPageLookup(this.url, Future<Uint8List?> Function(String) read)
    : _result = _lookup(url, read);

  final String url;
  final Future<Uint8List?> _result;

  static Future<Uint8List?> _lookup(
    String url,
    Future<Uint8List?> Function(String) read,
  ) async {
    try {
      return await read(url);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> resolve(
    String confirmed,
    Future<Uint8List> Function() load,
  ) async {
    if (url == confirmed) {
      final bytes = await _result;
      if (bytes != null) return bytes;
    }
    return load();
  }
}

/// 只允許一個章節擁有 WebView。換話時舊的輪詢和解碼工作立即失效。
class ReaderSession {
  ReaderSession(this.web, this.chapter, this.log);
  final WebViewController web;
  final String chapter;
  final void Function(String) log;
  bool _cancelled = false;
  final _confirmed = Completer<bool>();
  String lastReason = 'no-document';
  int _job = 0;
  Future<void> _queue = Future<void>.value();
  Future<void>? _codecReady;
  ReaderPageReady? _waiting;

  void onPageFinished(String url) {
    if (active) _waiting?.report(url);
  }

  bool get active => !_cancelled;
  void cancel() {
    _cancelled = true;
    if (!_confirmed.isCompleted) _confirmed.complete(false);
  }

  void _check() {
    if (!active) throw StateError('章節已關閉');
  }

  Future<Object> _evaluate(String script) {
    _check();
    return web
        .runJavaScriptReturningResult(script)
        .timeout(const Duration(seconds: 2));
  }

  void useConfirmedOrder() {
    _check();
    _confirmed.complete(true);
    lastReason = 'ready';
  }

  Future<ChapterSnapshot?> extract({
    required bool warmUp,
    void Function(List<String> urls)? onFirstCandidate,
  }) async {
    var started = false;
    _check();
    if (warmUp) {
      // 只在首次開啟閱讀器預熱，首頁一旦就緒就進章節，不等廣告。
      try {
        final warm = _waiting = ReaderPageReady('$site/');
        await web.loadRequest(Uri.parse('$site/'));
        for (var i = 0; i < 9; i++) {
          await warm.wait(const Duration(milliseconds: 125));
          final ready = await _evaluate(
            "location.origin === '$site' && document.readyState !== 'loading'",
          );
          if (ready == true) break;
        }
      } catch (_) {
        _check();
        log('warm-up unavailable');
      }
    }
    for (var attempt = 0; attempt < 3; ++attempt) {
      _check();
      log('request $chapter attempt=${attempt + 1}');
      final loaded = _waiting = ReaderPageReady(chapter);
      await web.loadRequest(Uri.parse(chapter));
      final stability = ChapterStability();
      final elapsed = Stopwatch()..start();
      var empty = 0;
      Map<String, dynamic>? latest;
      lastReason = 'no-document';
      const interval = Duration(milliseconds: 165);
      while (elapsed.elapsed < const Duration(seconds: 12)) {
        // 僅在尚無章節文件時響應載入完成事件，後續頁序穩定性取樣維持原間隔。
        if (latest == null && empty == 0) {
          await loaded.wait(interval);
        } else {
          await Future<void>.delayed(interval);
        }
        _check();
        ChapterSnapshot? sample;
        try {
          final raw = await _evaluate(chapterScript);
          _check();
          Map<String, dynamic>? diag;
          sample = ChapterSnapshot.read(
            raw,
            chapter,
            report: (value) => diag = value,
          );
          if (diag != null) latest = diag;
          if (sample != null) {
            empty = 0;
            lastReason = 'unstable';
            if (!started && onFirstCandidate != null) {
              started = true;
              onFirstCandidate(sample.urls);
            }
          } else if (diag?['complete'] == true ||
              (diag == null &&
                  await _evaluate(
                        "location.origin + location.pathname === ${jsonEncode(chapter)} "
                        "&& document.readyState === 'complete'",
                      ) ==
                      true)) {
            lastReason = diag?['stub'] == true
                ? 'stub'
                : ((diag?['pending'] ?? 0) > 0 ? 'pending' : 'no-images');
            empty++;
          } else {
            empty = 0;
          }
        } catch (error) {
          _check();
          log('sample: ${error.runtimeType}');
        }
        _check();
        // 穩定性判定針對當前順序，早期較長或等長的清單可能仍含隱藏副本。
        if (stability.add(sample) && sample != null) {
          // 頁序已確認後停止網頁繼續請求圖片。後續由原生佇列控制快取與節流。
          try {
            await web
                .runJavaScript('window.stop()')
                .timeout(const Duration(milliseconds: 400));
          } catch (_) {}
          _check();
          _confirmed.complete(true);
          lastReason = 'ready';
          log(
            'count=${sample.urls.length} diag=${jsonEncode(sample.diag)} pairs=${sample.pairs}',
          );
          return sample;
        }
        if (empty >= (lastReason == 'pending' ? 12 : 7)) break;
      }
      _check();
      log(
        'attempt=${attempt + 1} reason=$lastReason diag=${jsonEncode(latest)}',
      );
      if (attempt < 2) {
        await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
      }
    }
    if (!_confirmed.isCompleted) _confirmed.complete(false);
    return null;
  }

  static const site = Net.siteBase;

  static Future<void> releasePreview(WebViewController web) async {
    final platform = web.platform;
    if (platform is AndroidWebViewController) {
      try {
        await const MethodChannel('bilimanga/readerImages')
            .invokeMethod<void>('release', {'id': platform.webViewIdentifier});
      } catch (_) {}
    }
  }

  static Future<bool> configureImages(
    WebViewController web, {
    bool block = true,
    bool worker = false,
  }) async {
    final platform = web.platform;
    if (platform is! AndroidWebViewController) return false;
    try {
      return await const MethodChannel('bilimanga/readerImages')
              .invokeMethod<bool>('configure', {
                'id': platform.webViewIdentifier,
                'block': block,
                if (worker) 'worker': true,
              }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 切離遠端文件，防止第三方 JS 存取本機解碼資料，也釋放網頁圖片。
  Future<void> _prepare() async {
    _check();
    await web
        .loadHtmlString(
          '<!doctype html><meta charset="utf-8"><title>reader-codec</title>',
        )
        .timeout(const Duration(seconds: 2));
    for (var n = 0; n < 25; ++n) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (await _evaluate(
            "(location.protocol === 'data:' || location.href === 'about:blank') && "
            "document.title === 'reader-codec'",
          ) ==
          true) {
        return;
      }
    }
    throw TimeoutException('解碼頁未就緒');
  }

  Future<Uint8List> decode(Uint8List bytes) async {
    _check();
    // 首張圖片可以先下載，清單確認後 WebView 才可切換成本機解碼頁。
    if (!await _confirmed.future) throw StateError('章節已關閉');
    _check();
    final result = _queue.then((_) => _convert(bytes));
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Uint8List> _convert(Uint8List bytes) async {
    _check();
    try {
      await (_codecReady ??= _prepare());
    } catch (_) {
      _codecReady = null;
      rethrow;
    }
    _check();
    final token = ++_job;
    final src = 'data:image/avif;base64,${base64Encode(bytes)}';
    final began = await _evaluate(
      "(location.protocol === 'data:' || location.href === 'about:blank') && "
      "$decodeScript($token,${jsonEncode(src)})",
    );
    if (began != true) {
      _codecReady = null;
      throw StateError('無法啟動解碼');
    }
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final value = webValue(
        await _evaluate(
          "window.readerJob === $token ? window.readerResult : 'cancelled'",
        ),
      );
      _check();
      if (value == '') continue;
      if (value is! String || !value.startsWith('data:')) {
        throw FormatException('解碼失敗 ($value)');
      }
      final jpeg = decodeCanvasJpeg(value);
      log('local JPEG: ${jpeg.length} bytes');
      return jpeg;
    }
    throw TimeoutException('單頁解碼逾時');
  }
}
