import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'chapter_download.dart';
import 'image_loader.dart';
import 'models.dart';
import 'net.dart';
import 'reader_session.dart';

/// 只在前台服務的 Flutter 引擎中執行，與閱讀器的路由和生命週期隔離。
class DownloadWorker {
  static const _bridge = MethodChannel('bilimanga/worker');
  final _web = WebViewController();
  late final MangaImages _images;
  ReaderSession? _session;
  bool _warm = false;

  Future<void> start() async {
    final base = await getApplicationSupportDirectory();
    _images = MangaImages(
      Net(),
      cacheDirectory: Directory('${base.path}/imgcache'),
      memoryLimitBytes: 0,
    );
    final configured = await ReaderSession.configureImages(_web, worker: true);
    await _web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _web.setUserAgent(Net.mobileUserAgent);
    await _web.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (url) => _session?.onPageFinished(url),
      ),
    );
    _bridge.setMethodCallHandler((call) async {
      if (call.method == 'cancel') {
        _session?.cancel();
        return null;
      }
      if (call.method != 'run') throw MissingPluginException();
      if (!configured) {
        return {'error': '無法初始化下載環境，請更新系統 WebView 後再試', 'pause': true};
      }
      return _run(jsonDecode(call.arguments as String) as Map<String, dynamic>);
    });
    await _bridge.invokeMethod<void>('ready');
  }

  Future<Map<String, Object>> _run(Map<String, dynamic> row) async {
    final book = Manga(id: row['book'] as int, title: row['title'] as String);
    final chapter = MangaChapter(
      id: row['chapter'] as int,
      title: row['label'] as String,
    );
    final address = '${Net.siteBase}/read/${book.id}/${chapter.id}.html';
    final session = _session = ReaderSession(_web, address, (_) {});
    bool active() => session.active;
    try {
      final existing = await ChapterDownload.find(book.id, chapter.id);
      if (existing?.complete == true || !active()) return {};
      final doc = await session
          .extract(warmUp: !_warm)
          .timeout(const Duration(seconds: 45));
      if (doc == null || doc.pending != 0) {
        return {'error': '未取得完整頁序，請確認本話是否公開或需要驗證'};
      }
      _warm = true;
      final item = await ChapterDownload.prepare(book, chapter, doc.urls);
      void report(int count, [String phase = '']) {
        if (active()) {
          unawaited(
            _bridge.invokeMethod<void>('progress', {
              'count': count,
              'total': item.total,
              'phase': phase,
            }),
          );
        }
      }

      await item.save(
        active: active,
        progress: report,
        load: (i) async {
          for (var attempt = 0; ; attempt++) {
            try {
              return await _images.downloadPage(
                doc.urls[i],
                referer: address,
                decode: session.decode,
                current: active,
              );
            } on NetException catch (e) {
              final wait = e.retryAfter ?? const Duration(seconds: 60);
              if (e.statusCode != 429 || attempt > 0 || wait.inSeconds > 300) {
                rethrow;
              }
              final seconds = wait.inSeconds + 1;
              for (var left = seconds; left > 0 && active(); left--) {
                if ((seconds - left) % 10 == 0) {
                  report(item.count, '限流，等待 $left 秒');
                }
                await Future<void>.delayed(const Duration(seconds: 1));
              }
              if (!active()) rethrow;
            }
          }
        },
      );
      return {};
    } on FileSystemException {
      return {'error': '無法寫入，請檢查剩餘空間再繼續', 'pause': true};
    } on FormatException catch (e) {
      return {'error': e.message};
    } on NetException catch (e) {
      return {'error': e.message, 'pause': e.blocked || e.transient};
    } on TimeoutException {
      return {'error': '載入逾時，請檢查網路後重試'};
    } catch (_) {
      return {'error': '無法載入本話，請稍後重試'};
    } finally {
      session.cancel();
      _session = null;
    }
  }
}
