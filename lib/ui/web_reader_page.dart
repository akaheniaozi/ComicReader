import 'ui_language.dart';

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/models.dart';
import '../core/net.dart';
import '../core/reader_progress.dart';
import '../core/reader_session.dart';
import '../core/reader_web_progress.dart';
import '../core/store.dart';
import 'image_reader_page.dart';
import 'reader_controls.dart';
import 'widgets.dart';
import 'volume_paging.dart';

/// 章節閱讀：正文交給系統 Chromium（WebView），外殼留在 Flutter。
///
/// 為什麼不是純 HTTP：同一個章節地址，Dart 的 HttpClient 拿到的是
/// 「章節不支持桌面電腦端瀏覽器顯示」空殼（站點認的是會話/指紋，跟 UA、帳號都無關），
/// 而真瀏覽器內核能正常出圖。另外**必須先過一次首頁**再進章節頁，
/// 讓站點自己的 JS 把 Cookie 種下去，否則同一個 WebView 也是空殼。
class WebReaderPage extends StatefulWidget {
  const WebReaderPage({
    super.key,
    required this.manga,
    required this.chapters,
    required this.initialIndex,
    this.initialRatio = 0,
  });

  final Manga manga;
  final List<MangaChapter> chapters;
  final int initialIndex;

  /// 上次讀到這一話的滾動比例（0–1），進頁面自動滾回去。
  final double initialRatio;

  @override
  State<WebReaderPage> createState() => _WebReaderPageState();
}

class _WebReaderPageState extends State<WebReaderPage>
    with WidgetsBindingObserver {
  late final WebViewController _controller;
  late int _index = widget.initialIndex;

  bool _loading = true;
  bool _atBottom = false;
  int _imageCount = 0;
  final _ratio = ValueNotifier(0.0);
  String? _error;
  int _generation = 0;
  bool _leaving = false;
  bool _warming = true;
  final _homeReady = ReaderPageReady('${Net.siteBase}/');
  late MangaStore _store;
  late final _progress = ReaderProgressWriter(
    (value) => _store.saveProgress(value, manga: widget.manga),
  );

  bool _matches(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority || uri.scheme != 'https') return false;
    return '${uri.origin}${uri.path}' == _url;
  }

  bool _current(int generation) =>
      mounted && !_leaving && _generation == generation;

  MangaChapter get _chapter => widget.chapters[_index];

  String get _url =>
      '${Net.siteBase}/read/${widget.manga.id}/${_chapter.id}.html';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ratio.value = widget.initialRatio.clamp(0.0, 1.0);
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0B0B0D))
      ..setUserAgent(Net.mobileUserAgent)
      ..addJavaScriptChannel('MangaBridge', onMessageReceived: _onBridge)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (!mounted || _leaving || !_matches(url)) return;
            setState(() {
              _loading = true;
              _error = null;
            });
          },
          onPageFinished: (url) {
            if (_warming) {
              _homeReady.report(url);
              return;
            }
            if (!mounted || _leaving || !_matches(url) || _error != null) {
              return;
            }
            setState(() => _loading = false);
            final generation = _generation;
            unawaited(_tidy(generation));
            // 補處理延遲加入的圖片。已掛上的閱讀進度監聽器只會重新量測。
            for (final ms in [700, 2000]) {
              Future<void>.delayed(Duration(milliseconds: ms), () {
                if (_current(generation)) unawaited(_tidy(generation));
              });
            }
          },
          onWebResourceError: (error) {
            if (!mounted ||
                _leaving ||
                _warming ||
                !(error.isForMainFrame ?? false)) {
              return;
            }
            final url = error.url;
            if (url != null && !_matches(url)) return;
            setState(() {
              _loading = false;
              _error = error.description;
            });
          },
        ),
      );
    unawaited(_applyAndroidSettings());
    unawaited(_warmUpThenLoad());
  }

  /// 開雙指縮放 + 寬視口。
  Future<void> _applyAndroidSettings() async {
    final platform = _controller.platform;
    if (platform is! AndroidWebViewController) return;
    try {
      await platform.enableZoom(true);
      await platform.setUseWideViewPort(true);
      await platform.setVerticalScrollBarEnabled(false);
    } catch (_) {
      // 老版本 WebView 不支援某些開關，忽略即可。
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progress.flush();
    _ratio.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = MangaScope.of(context).store;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _progress.flush();
  }

  void _onBridge(JavaScriptMessage message) {
    if (!mounted || _leaving || _warming || _loading || _error != null) return;
    final position = readWebReaderPosition(
      message.message,
      chapter: _url,
      generation: _generation,
    );
    if (position == null) return;
    if (position.images != _imageCount || position.atBottom != _atBottom) {
      setState(() {
        _imageCount = position.images;
        _atBottom = position.atBottom;
      });
    }
    _ratio.value = position.ratio;
    _progress.update(
      mangaId: widget.manga.id,
      chapter: _chapter,
      ratio: position.ratio,
    );
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _progress.flush();
    }
  }

  /// 先過一遍首頁，讓站點自己種 Cookie，再進章節頁。少這一步就只有空殼。
  Future<void> _warmUpThenLoad() async {
    final generation = _generation;
    try {
      await _controller.loadRequest(Uri.parse('${Net.siteBase}/'));
      await _homeReady.wait(const Duration(milliseconds: 1200));
    } catch (_) {
      // 首頁失敗就直接進章節頁。
    }
    if (!_current(generation)) return;
    await _request(generation);
  }

  Future<void> _request(int generation) async {
    _warming = false;
    try {
      await _controller.loadRequest(Uri.parse(_url));
    } catch (_) {
      if (!_current(generation)) return;
      setState(() {
        _loading = false;
        _error = '網頁載入失敗，請稍後重試';
      });
    }
  }

  Future<void> _loadChapter(int index) async {
    if (!mounted || _leaving || index < 0 || index >= widget.chapters.length) {
      return;
    }
    _progress.flush();
    _generation++;
    if (index != _index) _ratio.value = 0;
    setState(() {
      _index = index;
      _loading = true;
      _error = null;
      _atBottom = false;
      _imageCount = 0;
    });
    await _request(_generation);
  }

  Future<void> _tidy(int generation) async {
    if (!_current(generation) || _error != null || _loading) return;
    final script = webReaderProgressScript(
      generation: generation,
      ratio: _ratio.value,
    );
    try {
      await _controller.runJavaScript('''
      (function () {
        if (location.origin + location.pathname !== ${jsonEncode(_url)}) return;
        var old = document.getElementById('manga-tidy-css');
        if (!old) {
          var css = document.createElement('style');
          css.id = 'manga-tidy-css';
          css.innerHTML = `
            header, #header, #footlink, .footlink, #guide, .guide,
            .ad-slot, ins.adsbygoogle, .global-tip, #operatetip,
            .module, footer, .foot, .bottom-tip, .toptext, .bottomtext,
            .center-note, .readtools, #toolbar, .toolbar,
            .footlink a, .footlink, #footlink { display: none !important; }
            body, .main, #abox, .apage { background: #0b0b0d !important; }
            .atitle { padding: 8px 10px 0 !important; }
            .atitle h1, .atitle h3 { color: #b9b9b9 !important; font-size: 15px !important; }
            #acontentz img, .bcontent img {
              width: 100% !important; height: auto !important; display: block !important;
              opacity: 1 !important; margin: 0 auto 2px !important;
            }
            body { padding: 0 !important; margin: 0 !important; }
            a, button, .icon, .atitle { pointer-events: none !important; }
          `;
          document.head.appendChild(css);
        }
        // 站點自己的工具列/翻頁按鈕全部關掉，改成我們的手勢。
        document.querySelectorAll('a').forEach(function (a) {
          a.style.pointerEvents = 'none';
        });
        document.querySelectorAll('#acontentz img, .bcontent img').forEach(function (img) {
          var src = img.getAttribute('data-src') || img.getAttribute('data-original');
          if (src && img.src !== src) img.src = src;
        });

        $script
      })();
    ''');
    } catch (_) {
      // 使用者在腳本執行時離開本話，舊文件可能已被釋放。
    }
  }

  Future<void> _seekRatio(double ratio) async {
    if (!_current(_generation) ||
        _loading ||
        _imageCount == 0 ||
        _error != null) {
      return;
    }
    try {
      await _controller.runJavaScript(
        'if (window.__readerSeek) window.__readerSeek(${jsonEncode(_url)}, $_generation, $ratio);',
      );
    } catch (_) {
      // 已離開或網頁正在換話，不能用舊目標覆蓋新進度。
    }
  }

  Future<void> _advanceAtEnd() async {
    final generation = _generation;
    if (!_atBottom ||
        _loading ||
        _error != null ||
        _index + 1 >= widget.chapters.length) {
      return;
    }
    try {
      final atEnd = await _controller.runJavaScriptReturningResult(
        '(!window.visualViewport || window.visualViewport.scale <= 1.01) && window.scrollY + window.innerHeight >= Math.max(document.documentElement.scrollHeight,document.body.scrollHeight) - 4',
      );
      if (_current(generation) && _atBottom && atEnd == true) {
        await _loadChapter(_index + 1);
      }
    } catch (_) {
      // Keep the normal next-chapter button available if the page is changing.
    }
  }

  void _openNativeMode() {
    if (_leaving) return;
    _leaving = true;
    _progress.flush();
    final reader = ImageReaderPage(
      manga: widget.manga,
      chapters: widget.chapters,
      initialIndex: _index,
      initialRatio: _ratio.value,
    );
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute<void>(builder: (_) => reader));
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _store.readingPreferences;
    return ListenableBuilder(
      listenable: prefs,
      builder: (_, child) => VolumePaging(
        enabled: prefs.volume && !_loading && _error == null,
        reverse: prefs.reverseVolume,
        turn: (next) async {
          if (next && _atBottom && _index + 1 < widget.chapters.length) {
            final generation = _generation;
            await _advanceAtEnd();
            if (!_current(generation)) return;
          }
          try {
            await _controller.runJavaScript(
              'window.scrollBy(0, window.innerHeight * ${next ? 0.9 : -0.9})',
            );
          } catch (_) {}
        },
        child: child!,
      ),
      child: ReaderControls(
        title: widget.manga.title,
        chapterTitle: _chapter.title,
        chapters: widget.chapters,
        index: _index,
        web: true,
        onPullNext: _advanceAtEnd,
        imageCount: _imageCount,
        progress: _ratio,
        onSeekRatio: _error == null ? _seekRatio : null,
        onChapter: _loadChapter,
        onSwitchMode: _openNativeMode,
        atBottom: _atBottom && _error == null,
        loading: _loading,
        child: Stack(
          fit: StackFit.expand,
          children: [
            WebViewWidget(controller: _controller),
            if (_error != null)
              Positioned.fill(
                child: Container(
                  color: const Color(0xFF0B0B0D),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(Icons.wifi_off, color: Colors.white54),
                          const SizedBox(height: 8),
                          UiText(
                            '載入失敗：$_error',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: () => _loadChapter(_index),
                            child: const UiText('重試'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
