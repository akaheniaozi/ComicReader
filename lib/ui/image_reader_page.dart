import 'ui_language.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';
import '../core/chapter_download.dart';
import '../core/reading_window.dart';
import '../core/image_loader.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/probe_log.dart';
import '../core/reader_progress.dart';
import '../core/reading_preferences.dart';
import '../core/reader_session.dart';
import '../core/store.dart';
import 'reader_controls.dart';
import 'reading_preferences_sheet.dart';
import 'reader_catalog.dart' show chapterLabel;
import 'download_page.dart';
import 'web_reader_page.dart';
import 'widgets.dart';
import 'volume_paging.dart';
import 'reader_backdrop.dart';

/// 原生閱讀器：頁面圖由 Flutter 自己渲染（連續滾動、雙指縮放、進度記憶），
/// 只借用一個離屏 WebView 去「取」圖片地址 —— 章節頁本身對純 HTTP 是鎖死的，
/// 但真瀏覽器內核能拿到 `#acontentz img`。
class ImageReaderPage extends StatefulWidget {
  const ImageReaderPage({
    super.key,
    required this.manga,
    required this.chapters,
    required this.initialIndex,
    this.initialRatio = 0,
    this.initialPlaceholder,
  });

  final Manga manga;
  final List<MangaChapter> chapters;
  final int initialIndex;
  final double initialRatio;
  final Widget? initialPlaceholder;

  @override
  State<ImageReaderPage> createState() => _ImageReaderPageState();
}

class _ImageReaderPageState extends State<ImageReaderPage>
    with WidgetsBindingObserver {
  late final WebViewController _web;
  final _ratio = ValueNotifier(0.0);
  final _pageIndex = ValueNotifier(0);
  final _magnified = <Object>{};
  var _stripKey = GlobalKey<_ReaderPageStripState>();
  late ReadingAnchor _anchor;
  late final _progress = ReaderProgressWriter(
    (value) => _store.saveProgress(value, manga: widget.manga),
  );

  late int _index = widget.initialIndex;
  bool _extracting = true;
  bool _initialLoad = true;
  String? _error;
  List<String> _pages = const <String>[];
  String _chapterTitle = '';
  MangaChapter get _chapter => widget.chapters[_index];

  String get _url =>
      '${Net.siteBase}/read/${widget.manga.id}/${_chapter.id}.html';

  late final Future<void> _configured;
  late ReaderSession _session;
  late MangaStore _store;
  late BilimangaApi _api;
  late MangaImages _images;
  final _clock = Stopwatch();
  bool Function()? _earlyCurrent;
  bool _firstShown = false;
  bool _partial = false;
  double _confirmedRatio = 0;
  String? _earlyUrl;
  Future<Uint8List>? _earlyPage;
  bool _warmed = false;
  bool _leaving = false;

  ChapterDownload? _downloaded;
  bool _localOnly = false;
  final _localPreview = PagePreview();
  ReadingPreferences? _options;
  int _depth = 8;
  bool _cross = false;
  int _epoch = 0;
  void _preferencesChanged() {
    final options = _options!;
    if (_depth == options.depth && _cross == options.next) return;
    _depth = options.depth;
    _cross = options.next;
    _cancelAhead();
    if (_firstShown && _session.active) _scheduleAhead(_pageIndex.value);
  }

  bool _foreground = true;
  DateTime? _lowMemory;
  Timer? _idle;
  int? _planned;
  final _window = ReadingWindow();
  ReaderSession? _aheadSession;
  ChapterPages? _aheadBook;

  @override
  void didHaveMemoryPressure() {
    _aheadBook = null;
    _lowMemory = DateTime.now().add(const Duration(seconds: 30));
    _cancelAhead();
    if (_firstShown && _session.active) _scheduleAhead(_pageIndex.value);
  }

  void _cancelAhead({bool keepPreview = false}) {
    if (!keepPreview) {
      _epoch++;
      _localPreview.clear();
    }
    _idle?.cancel();
    _window.generation++;
    _planned = null;
    _aheadSession?.cancel();
    _aheadSession = null;
  }

  void _scheduleAhead(int index, {bool retry = true}) {
    if (!_foreground || _partial || _planned == index) return;
    _planned = index;
    _window.move(index);
    _idle?.cancel();
    if (index < _pages.length - 2) {
      _aheadSession?.cancel();
      _aheadSession = null;
    }
    final pause = _lowMemory?.difference(DateTime.now());
    if (pause != null && !pause.isNegative) {
      _idle = Timer(pause, () {
        if (!mounted || !_foreground || !_session.active) return;
        _planned = null;
        _scheduleAhead(_pageIndex.value);
      });
      return;
    }
    final generation = _window.generation;
    final session = _session;
    bool active() =>
        mounted &&
        _foreground &&
        session.active &&
        generation == _window.generation;
    final epoch = _epoch;
    _idle = Timer(const Duration(milliseconds: 120), () async {
      if (!mounted || !active()) return;
      final file = _downloaded;
      if (_localOnly && file != null) {
        await _localPreview.fill(
          context,
          _localPreview.targets(
            index,
            _window.direction,
            _pages.length,
            depth: _depth,
          ),
          file.readLatest,
          active,
        );
      }
      if (!mounted || !active()) return;
      var metered = await MangaImages.metered();
      if (!mounted || !active()) return;
      if (!_localOnly && _depth > 0) {
        var decoded = 0;
        int limit() => ReadingWindow.depth(
          _depth,
          metered: metered,
          slow: _images.constrained,
        );
        final depth = limit();
        final candidates = _localPreview
            .targets(index, _window.direction, _pages.length, depth: depth)
            .toList();
        _localPreview.retain(candidates);
        for (final i in candidates) {
          if (!active()) return;
          if (_localPreview.occupied(i) || !_window.contains(i, limit())) {
            continue;
          }
          final url = _pages[i];
          // A small move must not discard a transfer still inside the new window.
          bool wanted() =>
              mounted &&
              _foreground &&
              session.active &&
              epoch == _epoch &&
              _window.contains(i, limit());
          try {
            var bytes =
                _localPreview.get(i) ??
                (file == null ? _images.readyPage(url) : null);
            if (bytes == null) {
              if (!metered && (i - index).abs() > 3) {
                metered = await MangaImages.metered();
                if (!active()) return;
                if (!wanted()) continue;
              }
              bytes = await _loadPage(session, url, false, wanted);
            }
            if (!mounted || !active()) return;
            if (file != null) _localPreview.store(i, bytes);
            if (decoded++ < (limit() <= 4 ? 1 : 2)) {
              await precacheImage(
                readerImage(context, bytes),
                context,
                onError: (_, _) {},
              );
            }
          } on NetException catch (error) {
            if (error.statusCode == 404 || error.statusCode == 410) continue;
            if (retry && error.canRetry && active()) {
              void resume() async {
                if (!active()) return;
                final connected = await MangaImages.connected();
                if (!active()) return;
                if (!connected) {
                  _idle = Timer(const Duration(seconds: 4), resume);
                  return;
                }
                _planned = null;
                _scheduleAhead(index, retry: false);
              }

              _idle = Timer(const Duration(seconds: 3), resume);
            }
            return;
          } on ImageDecodeException {
            continue;
          } catch (_) {
            return;
          }
        }
      }
      final limited = metered || _images.constrained;
      if (active() &&
          !limited &&
          index >= _pages.length - 2 &&
          !_store.loggedIn &&
          _store.readingPreferences.next &&
          !_images.constrained &&
          _index + 1 < widget.chapters.length) {
        try {
          await _prepareNext(session, widget.chapters[_index + 1]);
        } catch (_) {
          /* 系統可能無法建立預讀視窗 */
        }
      }
    });
  }

  Future<void> _prepareNext(ReaderSession owner, MangaChapter next) async {
    if (_aheadBook?.chapterId == next.id || _aheadSession != null) return;
    final id = widget.manga.id;
    final other = WebViewController();
    final address = '${Net.siteBase}/read/$id/${next.id}.html';
    final session = _aheadSession = ReaderSession(other, address, (_) {});
    bool active() =>
        owner.active &&
        session.active &&
        mounted &&
        _foreground &&
        _store.readingPreferences.next;
    try {
      if ((await ChapterDownload.find(id, next.id))?.complete == true ||
          !active()) {
        return;
      }
      await other.setJavaScriptMode(JavaScriptMode.unrestricted);
      await other.setUserAgent(Net.mobileUserAgent);
      await ReaderSession.configureImages(other, worker: true);
      await other.setNavigationDelegate(
        NavigationDelegate(onPageFinished: session.onPageFinished),
      );
      if (!mounted || !active()) return;
      final doc = await session
          .extract(warmUp: false)
          .timeout(const Duration(seconds: 18));
      if (!active() ||
          doc == null ||
          doc.pending != 0 ||
          doc.urls.length > 500) {
        return;
      }
      final bytes = await _images.loadPage(
        doc.urls.first,
        referer: address,
        decode: session.decode,
        current: active,
        session: session,
        priority: () => 8,
      );
      if (!mounted || !active()) return;
      _aheadBook = ChapterPages(
        mangaId: id,
        chapterId: next.id,
        title: doc.title,
        images: doc.urls,
      );
      await precacheImage(
        readerImage(context, bytes),
        context,
        onError: (_, _) {},
      );
    } catch (_) {
      // 只在實際換話時顯示讀取失敗。
    } finally {
      session.cancel();
      if (identical(_aheadSession, session)) _aheadSession = null;
      await ReaderSession.releasePreview(other);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _web = WebViewController();
    _configured = _configureWebView();
    unawaited(
      _loadChapter(_index, restoreRatio: widget.initialRatio, initial: true),
    );
  }

  Future<void> _configureWebView() async {
    await Future.wait([
      _web.setJavaScriptMode(JavaScriptMode.unrestricted),
      _web.setUserAgent(Net.mobileUserAgent),
      ReaderSession.configureImages(_web).then<void>((_) {}),
      _web.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) => _session.onPageFinished(url),
        ),
      ),
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = MangaScope.of(context);
    _store = scope.store;
    if (_options != _store.readingPreferences) {
      _options?.removeListener(_preferencesChanged);
      _options = _store.readingPreferences;
      _depth = _options!.depth;
      _cross = _options!.next;
      _options!.addListener(_preferencesChanged);
    }
    _api = scope.api;
    _images = scope.images;
  }

  @override
  void dispose() {
    _options?.removeListener(_preferencesChanged);
    _cancelAhead();
    WidgetsBinding.instance.removeObserver(this);
    _session.cancel();
    _progress.flush();
    _pageIndex.dispose();
    _ratio.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _cancelAhead();
      _progress.flush();
    } else if (_firstShown && _session.active) {
      _scheduleAhead(_pageIndex.value);
    }
  }

  void _onPosition(ReaderSession session, double ratio, ReadingAnchor anchor) {
    if (!session.active) return;
    if (!_firstShown) {
      _firstShown = true;
      if (!_localOnly && !_partial && !_store.loggedIn) {
        unawaited(
          _images.indexGuestChapter(widget.manga.id, _chapter.id, _pages),
        );
      }
      _trace(
        'first_frame_ms=${_clock.elapsedMilliseconds} page=${anchor.index + 1}',
      );
    }
    _pageIndex.value = ratio >= 1 ? anchor.count - 1 : anchor.index;
    _scheduleAhead(_pageIndex.value);
    _ratio.value = (ratio * 1000).round() / 1000;
    // 暫時缺頁時，工具列仍可定位，但不能用短清單的比例覆蓋完整章節的進度。
    if (!_partial) _confirmedRatio = _ratio.value;
    _progress.update(
      completePageList: !_partial,
      mangaId: widget.manga.id,
      chapter: _chapter,
      title: _chapterTitle,
      ratio: ratio,
      anchor: anchor,
    );
  }

  /// 僅記錄處理階段與耗時，經由共用日誌過濾。
  void _trace(String message) {
    unawaited(
      appendProbeLog(
        '[cid=${_chapter.id} +${_clock.elapsedMilliseconds}ms] $message',
      ),
    );
  }

  Future<void> _loadChapter(
    int index, {
    double restoreRatio = 0,
    bool initial = false,
  }) async {
    if (!mounted || _leaving || index < 0 || index >= widget.chapters.length) {
      return;
    }
    if (!initial) {
      _session.cancel();
      _progress.flush();
    }
    _cancelAhead();
    _localPreview.resetTiles();
    final cachedNext = _aheadBook;
    _aheadBook = null;
    _downloaded = null;
    _localOnly = false;
    _window.page = 0;
    _window.direction = 1;
    _clock
      ..reset()
      ..start();
    setState(() {
      _initialLoad = initial;
      _index = index;
      _stripKey = GlobalKey<_ReaderPageStripState>();
      _pageIndex.value = 0;
      _magnified.clear();
      _extracting = true;
      _error = null;
      _pages = const [];
      _earlyCurrent = null;
      _firstShown = false;
      _partial = false;
      _earlyUrl = null;
      _earlyPage = null;
      _confirmedRatio = restoreRatio.clamp(0.0, 1.0);
      _ratio.value = _confirmedRatio;
      _chapterTitle = '';
    });
    final session = _session = ReaderSession(_web, _url, _trace);
    try {
      ChapterDownload? file;
      try {
        file = await ChapterDownload.find(widget.manga.id, _chapter.id);
      } catch (_) {}
      if (!session.active) return;
      final saved = _store.progressOf(widget.manga.id);
      ReadingAnchor locate(int count) => resolveReadingAnchor(
        chapterId: _chapter.id,
        pageCount: count,
        ratio: restoreRatio,
        progress: saved,
      );
      if (file != null && file.complete) {
        session.useConfirmedOrder();
        _localOnly = true;
        _downloaded = file;
        setState(() {
          _pages = List.generate(file!.total, (i) => 'local:$i');
          _anchor = locate(_pages.length);
          _window.page = _pageIndex.value = _anchor.index;
          _extracting = false;
        });
        return;
      }
      await _configured.timeout(const Duration(seconds: 15));
      if (!session.active) return;
      final book = _api.bookMemo(widget.manga.id);
      if (_store.readingPreferences.next &&
          cachedNext != null &&
          cachedNext.chapterId == _chapter.id &&
          !_store.loggedIn) {
        session.useConfirmedOrder();
        book.lastChapter = cachedNext;
        setState(() {
          _pages = cachedNext.images;
          _anchor = locate(_pages.length);
          _window.page = _pageIndex.value = _anchor.index;
          _chapterTitle = cachedNext.title;
          _extracting = false;
        });
        _primePage(session, _pages[_anchor.index]);
        return;
      }
      final previous = initial ? book.resume(_chapter.id, saved) : null;
      if (previous != null) {
        final anchor = locate(previous.images.length);
        final url = previous.images[anchor.index];
        final bytes = await _images.cachedPage(url);
        if (!session.active) return;
        if (bytes != null && identical(book, _api.bookMemo(widget.manga.id))) {
          session.useConfirmedOrder();
          _earlyUrl = url;
          _earlyPage = Future.value(bytes);
          setState(() {
            _pages = previous.images;
            _anchor = anchor;
            _window.page = _pageIndex.value = anchor.index;
            _chapterTitle = previous.title;
            _extracting = false;
          });
          _trace('resume from local page');
          return;
        }
      }
      book.lastChapter = null;
      ReaderPageLookup? local;
      final result = await session
          .extract(
            warmUp: !_warmed,
            onFirstCandidate: (urls) {
              final url = urls[locate(urls.length).index];
              if (restoreRatio > 0) {
                local = ReaderPageLookup(url, _images.cachedPage);
              } else {
                _primePage(session, url);
              }
            },
          )
          .timeout(const Duration(seconds: 40));
      if (!session.active) return;
      if (result == null) {
        _fail(session, '這一話暫時沒有可讀的圖片，請重試或改用網頁模式。');
        return;
      }
      _trace('t_extract_ms=${_clock.elapsedMilliseconds}');
      _warmed = true;
      if (file != null && file.matches(result.urls)) _downloaded = file;
      if (result.pending == 0 && result.urls.length <= 500) {
        book.lastChapter = ChapterPages(
          mangaId: widget.manga.id,
          chapterId: _chapter.id,
          title: result.title,
          images: List.unmodifiable(result.urls),
        );
      }
      setState(() {
        _pages = result.urls;
        _anchor = locate(_pages.length);
        _window.page = _pageIndex.value = _anchor.index;
        _partial = result.pending > 0;
        _chapterTitle = result.title;
        _extracting = false;
      });
      // 先載入續讀的目標圖片，再交給捲動列表建立前後的預取頁。
      _primePage(session, _pages[_anchor.index], local: local);
      if (_partial) {
        _toast('仍有圖片未取得，可在本話末尾重新載入');
      }
    } on TimeoutException {
      _fail(session, '章節載入逾時，請重試或改用網頁模式。');
    } catch (error) {
      if (session.active) _trace('chapter error: $error');
      _fail(session, '無法載入這一話，請檢查網路後重試。');
    }
  }

  void _primePage(
    ReaderSession session,
    String url, {
    ReaderPageLookup? local,
  }) {
    if (!session.active || _earlyUrl == url || _downloaded != null) return;
    _earlyUrl = url;
    Future<Uint8List> load() => _images.loadPage(
      url,
      referer: session.chapter,
      session: session,
      decode: session.decode,
      current: () =>
          session.active && _earlyUrl == url && (_earlyCurrent?.call() ?? true),
    );
    _earlyPage = local == null ? load() : local.resolve(url, load);
    unawaited(_earlyPage!.then<void>((_) {}, onError: (Object _) {}));
  }

  void _fail(ReaderSession session, String message) {
    if (!session.active) return;
    session.cancel();
    _warmed = false;
    _trace('reason=${session.lastReason} $message');
    setState(() {
      _error = message;
      _extracting = false;
    });
  }

  Future<Uint8List> _loadPage(
    ReaderSession session,
    String url,
    bool refresh,
    bool Function() current,
  ) {
    if (!session.active) return Future.error(StateError('已換話'));
    final index = _pages.indexOf(url);
    final file = _downloaded;
    if (_localOnly && file != null) {
      return file
          .readLatest(index)
          .then((data) => data ?? (throw StateError('下載檔案不存在')));
    }
    if (!refresh && _earlyUrl == url && _earlyPage != null) {
      final pending = _earlyPage!;
      _earlyPage = null;
      _earlyCurrent = current;
      return pending.whenComplete(() {
        if (session.active) _earlyCurrent = null;
      });
    }
    Future<Uint8List> request() => _images.loadPage(
      url,
      referer: session.chapter,
      session: session,
      decode: session.decode,
      current: () => session.active && current(),
      refresh: refresh,
      priority: () => _window.rank(index),
    );
    if (file != null && !refresh) {
      return file
          .readLatest(index)
          .then((data) async => data ?? await request());
    }
    return request();
  }

  // 只重建圖片串，沿用本話已確認的頁序和解碼器，不再請求章節文件。
  void _seekPage(int index) {
    if (!_session.active || _leaving || index < 0 || index >= _pages.length) {
      return;
    }

    _cancelAhead();
    _window.move(index);
    _progress.flush();
    setState(() {
      _magnified.clear();
      _pageIndex.value = index;
      _anchor = (index: index, count: _pages.length, offset: 0.0);
      _stripKey = GlobalKey<_ReaderPageStripState>();
    });
  }

  void _retry() => _loadChapter(_index, restoreRatio: _confirmedRatio);

  Future<void> _download() async {
    if (_localOnly) {
      _toast('本話已下載，正在從本機閱讀');
      return;
    }
    if (_partial || _pages.isEmpty || _pages.length > 500) {
      _toast('請待完整頁序載入後再下載，每話最多 500 頁。');
      return;
    }
    await enqueueDownloads(context, widget.manga, [
      _chapter,
    ], pages: _pages.length);
  }

  void _openWebMode() {
    if (_leaving) return;
    _leaving = true;
    _trace('manual web mode cid=${_chapter.id}');
    _session.cancel();
    _progress.flush();
    final ratio = _confirmedRatio;
    final reader = WebReaderPage(
      manga: widget.manga,
      chapters: widget.chapters,
      initialIndex: _index,
      initialRatio: ratio,
    );
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute<void>(builder: (_) => reader));
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: UiText(text),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return ReaderControls(
      title: widget.manga.title,
      chapterTitle: chapterLabel(
        _chapter.title.isNotEmpty ? _chapter.title : _chapterTitle,
      ),
      chapters: widget.chapters,
      index: _index,
      imageCount: _pages.length,
      progress: _ratio,
      pageIndex: _pageIndex,
      onSeekPage: _pages.length > 1 ? _seekPage : null,
      onNextPageAtEnd:
          !_partial && _index + 1 < widget.chapters.length && _pages.isNotEmpty
          ? () {
              if (!_extracting && _magnified.isEmpty) _loadChapter(_index + 1);
            }
          : null,
      onSeekRatio: _pages.length == 1
          ? (ratio) => _stripKey.currentState?.seekWithinPage(ratio)
          : null,
      canSwipe: () => _magnified.isEmpty,
      onChapter: _loadChapter,
      onSwitchMode: _openWebMode,
      onDownload: _download,
      loading: _extracting,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(child: WebViewWidget(controller: _web)),
          ColoredBox(color: const Color(0xFF0B0B0D), child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_error != null && _pages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.broken_image_outlined, color: Colors.white54),
              const SizedBox(height: 10),
              UiText(
                '$_error',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 14),
              FilledButton.tonal(onPressed: _retry, child: const UiText('重試')),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _openWebMode,
                child: const UiText('改用網頁模式'),
              ),
            ],
          ),
        ),
      );
    }
    if (_pages.isEmpty) {
      if (_initialLoad && widget.initialPlaceholder != null) {
        return widget.initialPlaceholder!;
      }
      return const Center(child: CircularProgressIndicator());
    }
    final session = _session;
    final pages = _pages;
    final key = _stripKey;
    return ReaderPageStrip(
      key: key,
      anchor: _anchor,
      onTarget: (i) {
        if (session.active && _window.page != i) {
          _cancelAhead(keepPreview: true);
          _window.move(i);
        }
      },
      onPosition: (ratio, anchor) {
        if (_stripKey == key) _onPosition(session, ratio, anchor);
      },
      pageBuilder: (index, onShown, current) {
        _localPreview.track(index, current);
        return ReaderImageTile(
          key: ValueKey(index),
          pageNumber: index + 1,
          onOpenWeb: _openWebMode,
          onShown: onShown,
          ready: () {
            if (_downloaded != null) return _localPreview.get(index);
            final url = pages[index];
            final hit = _images.readyPage(url);
            if (hit != null && _earlyUrl == url && session.active) {
              _earlyPage = null;
            }
            return hit;
          },
          onZoom: (tile, zoomed) {
            if (zoomed) {
              _magnified.add(tile);
            } else {
              _magnified.remove(tile);
            }
          },
          fetch: (refresh) =>
              _loadPage(session, pages[index], refresh, current),
        );
      },
      onNextChapter: !_partial && _index + 1 < widget.chapters.length
          ? () {
              if (session.active &&
                  !_extracting &&
                  _magnified.isEmpty &&
                  _stripKey == key) {
                _loadChapter(_index + 1);
              }
            }
          : null,
      footer: !_partial
          ? ReaderChapterEnd(
              onNext: _index + 1 < widget.chapters.length
                  ? () => _loadChapter(_index + 1)
                  : null,
            )
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              child: Column(
                children: [
                  const UiText(
                    '部分圖片尚未取得，暫不更新閱讀進度',
                    style: TextStyle(color: Colors.white70),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      TextButton(
                        onPressed: _retry,
                        child: const UiText('重新載入本話'),
                      ),
                      TextButton(
                        onPressed: _openWebMode,
                        child: const UiText('網頁模式'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// 跟著最後一頁捲入畫面，避免懸浮按鈕遮住漫畫下緣。
class ReaderChapterEnd extends StatelessWidget {
  const ReaderChapterEnd({super.key, required this.onNext});
  final VoidCallback? onNext;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 24, 12, 30),
      child: Center(
        child: onNext == null
            ? const UiText('已到最後一話', style: TextStyle(color: Colors.white70))
            : FilledButton.icon(
                onPressed: onNext,
                icon: const Icon(Icons.arrow_forward, size: 18),
                label: const UiText('繼續閱讀下一話'),
              ),
      ),
    );
  }
}

/// 由上次讀到的頁面向前後延伸。前面圖片尚未解碼時，尺寸變化不會把
/// 目前這頁往下推，也不必先建立前面數十頁才能定位。
class ReaderPageStrip extends StatefulWidget {
  const ReaderPageStrip({
    super.key,
    this.onTarget,
    this.onNextChapter,
    required this.anchor,
    required this.pageBuilder,
    required this.onPosition,
    this.footer,
  });
  final ValueChanged<int>? onTarget;
  final VoidCallback? onNextChapter;
  final ReadingAnchor anchor;
  final Widget Function(
    int index,
    VoidCallback onShown,
    bool Function() current,
  )
  pageBuilder;
  final void Function(double ratio, ReadingAnchor anchor) onPosition;
  final Widget? footer;

  @override
  State<ReaderPageStrip> createState() => _ReaderPageStripState();
}

class _ReaderPageStripState extends State<ReaderPageStrip> {
  final _strip = GlobalKey<_VerticalStripState>();
  late ReadingAnchor _latest = widget.anchor;
  late ReadingAnchor _start = widget.anchor;
  TurnMode? _mode;
  var _paged = GlobalKey<_PagedStripState>();
  void seekWithinPage(double ratio) =>
      _strip.currentState?.seekWithinPage(ratio);
  void _report(double ratio, ReadingAnchor at) {
    _latest = at;
    widget.onPosition(ratio, at);
  }

  @override
  Widget build(BuildContext context) {
    final options = context
        .dependOnInheritedWidgetOfExactType<MangaScope>()
        ?.store
        .readingPreferences;
    Widget layout() {
      final mode = widget.anchor.count == 1 && widget.onNextChapter == null
          ? TurnMode.scroll
          : options?.mode ?? TurnMode.scroll;
      if (_mode != mode) {
        _start = _latest;
        _mode = mode;
        _paged = GlobalKey<_PagedStripState>();
      }
      if (mode == TurnMode.scroll) {
        return _VerticalStrip(
          key: _strip,
          centerPage: options != null && options.mode != TurnMode.scroll,
          anchor: _start,
          gap: options?.gap.toDouble() ?? 0,
          allowPull: widget.onNextChapter != null,
          pageBuilder: widget.pageBuilder,
          onPosition: _report,
          footer: widget.footer,
        );
      }
      return _PagedStrip(
        key: _paged,
        anchor: _start,
        reverse: mode == TurnMode.reverse,
        source: widget,
        onPosition: _report,
      );
    }

    Widget interactive() {
      final child = layout();
      if (widget.onNextChapter == null) return child;
      return _ChapterEdge(
        mode: _mode!,
        ready: () => _mode == TurnMode.scroll
            ? _strip.currentState?.atEnd == true
            : _paged.currentState?.atEnd == true,
        onNext: widget.onNextChapter!,
        child: child,
      );
    }

    if (options == null) return interactive();
    return ListenableBuilder(
      listenable: options,
      builder: (_, _) => VolumePaging(
        enabled: options.volume,
        reverse: options.reverseVolume,
        turn: (next) {
          if (_mode == TurnMode.scroll) {
            final strip = _strip.currentState;
            if (next && strip?.atEnd == true && widget.onNextChapter != null) {
              widget.onNextChapter!();
            } else {
              strip?.step(next);
            }
          } else {
            _paged.currentState?.turn(next);
          }
        },
        child: interactive(),
      ),
    );
  }
}

// Only a deliberate new drag starting at the chapter boundary may advance.
// Ignore inertial overscroll, drags inside a zoomed image and multi-touch.
class _ChapterEdge extends StatefulWidget {
  const _ChapterEdge({
    required this.child,
    required this.mode,
    required this.ready,
    required this.onNext,
  });
  final Widget child;
  final TurnMode mode;
  final bool Function() ready;
  final VoidCallback onNext;
  @override
  State<_ChapterEdge> createState() => _ChapterEdgeState();
}

class _ChapterEdgeState extends State<_ChapterEdge> {
  final _pointers = <int>{};
  Offset? _start;
  bool _over = false;
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      _pointers.add(event.pointer);
      _over = false;
      _start = _pointers.length == 1 && widget.ready() ? event.position : null;
    },
    onPointerCancel: (event) {
      _pointers.remove(event.pointer);
      _start = null;
    },
    onPointerUp: (event) {
      _pointers.remove(event.pointer);
      final start = _start;
      _start = null;
      if (start == null || !_over || !widget.ready()) return;
      final delta = event.position - start;
      final forward = switch (widget.mode) {
        TurnMode.scroll => -delta.dy,
        TurnMode.forward => -delta.dx,
        TurnMode.reverse => delta.dx,
      };
      final side = widget.mode == TurnMode.scroll ? delta.dx : delta.dy;
      if (forward >= 60 && forward > side.abs() * 1.4) widget.onNext();
    },
    child: NotificationListener<OverscrollNotification>(
      onNotification: (event) {
        if (event.depth == 0 &&
            event.dragDetails != null &&
            event.overscroll > 0) {
          _over = true;
        }
        return false;
      },
      child: widget.child,
    ),
  );
}

class _PagedStrip extends StatefulWidget {
  const _PagedStrip({
    super.key,
    required this.source,
    required this.anchor,
    required this.reverse,
    required this.onPosition,
  });
  final ReaderPageStrip source;
  final ReadingAnchor anchor;
  final bool reverse;
  final void Function(double, ReadingAnchor) onPosition;
  @override
  State<_PagedStrip> createState() => _PagedStripState();
}

class _PagedStripState extends State<_PagedStrip> {
  late int _selected = widget.anchor.index;
  late final _controller = PageController(
    initialPage: _selected,
    keepPage: false,
  );
  final _seen = <int, double>{};
  final _keys = <int, GlobalKey<_VerticalStripState>>{};
  bool get atEnd =>
      _selected == widget.anchor.count - 1 &&
      _controller.hasClients &&
      _controller.position.hasContentDimensions &&
      _controller.position.extentAfter <= .5 &&
      _keys[_selected]?.currentState?.lastReady == true;

  void turn(bool next) {
    if (!_controller.hasClients ||
        _controller.position.isScrollingNotifier.value) {
      return;
    }
    final vertical = _keys[_selected]?.currentState;
    if (next &&
        atEnd &&
        vertical?.contentRead == true &&
        widget.source.onNextChapter != null) {
      widget.source.onNextChapter!();
      return;
    }
    if (vertical?.step(next) == true) return;
    final target = _selected + (next ? 1 : -1);
    if (target < 0 || target >= widget.anchor.count) return;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 190),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _commit(int index) {
    final offset = _seen[index];
    if (!mounted || index != _selected || offset == null) return;
    final count = widget.anchor.count;
    widget.onPosition(index == count - 1 ? 1 : (index + offset) / count, (
      index: index,
      count: count,
      offset: offset,
    ));
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    reverse: widget.reverse,
    allowImplicitScrolling: true,
    physics: widget.source.onNextChapter == null
        ? null
        : const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
    itemCount: widget.anchor.count,
    onPageChanged: (i) {
      _selected = i;
      widget.source.onTarget?.call(i);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _commit(i);
      });
    },
    itemBuilder: (context, i) => _VerticalStrip(
      key: _keys.putIfAbsent(i, () => GlobalKey<_VerticalStripState>()),
      centerPage: true,
      anchor: (
        index: 0,
        count: 1,
        offset:
            _seen[i] ?? (i == widget.anchor.index ? widget.anchor.offset : 0.0),
      ),
      pageBuilder: (_, shown, current) =>
          widget.source.pageBuilder(i, shown, current),
      onPosition: (_, pos) {
        _seen[i] = pos.offset;
        _commit(i);
      },
      footer: i == widget.anchor.count - 1 ? widget.source.footer : null,
    ),
  );
}

class _VerticalStrip extends StatefulWidget {
  const _VerticalStrip({
    this.allowPull = false,
    super.key,
    required this.anchor,
    required this.pageBuilder,
    required this.onPosition,
    this.footer,
    this.gap = 0,
    this.centerPage = false,
  });
  final ReadingAnchor anchor;
  final double gap;
  final bool centerPage;
  final Widget Function(
    int index,
    VoidCallback onShown,
    bool Function() current,
  )
  pageBuilder;
  final void Function(double ratio, ReadingAnchor anchor) onPosition;
  final Widget? footer;

  @override
  State<_VerticalStrip> createState() => _VerticalStripState();
  final bool allowPull;
}

class _VerticalStripState extends State<_VerticalStrip> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _center = UniqueKey();
  final _decoded = <int, BuildContext>{};
  bool _restoring = true;
  bool _queued = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get lastReady =>
      !_restoring && _decoded[widget.anchor.count - 1]?.mounted == true;
  bool get atEnd =>
      lastReady &&
      _scroll.hasClients &&
      _scroll.position.hasContentDimensions &&
      _scroll.position.extentAfter <= .5;
  bool get contentRead {
    if (atEnd) return true;
    if (!lastReady || !_scroll.hasClients) return false;
    final box =
        _decoded[widget.anchor.count - 1]?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return false;
    return box
            .localToGlobal(
              Offset(0, box.size.height),
              ancestor: context.findRenderObject(),
            )
            .dy <=
        _scroll.position.viewportDimension + .5;
  }

  bool step(bool next) {
    if (!_scroll.hasClients) return true;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions || pos.isScrollingNotifier.value) return true;
    final y = (pos.pixels + (next ? 1 : -1) * pos.viewportDimension * .9).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((y - pos.pixels).abs() < .5) return false;
    _scroll.animateTo(
      y,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
    return true;
  }

  void seekWithinPage(double ratio) {
    if (!_scroll.hasClients || _restoring || !_decoded.containsKey(0)) return;
    final position = _scroll.position;
    _scroll.jumpTo(position.maxScrollExtent * ratio.clamp(0.0, 1.0));
    _schedulePosition();
  }

  void _schedulePosition() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _reportPosition();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _reportPosition() {
    _decoded.removeWhere((_, context) => !context.mounted);
    if (_restoring || !_scroll.hasClients) return;
    final viewport = context.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return;
    final scroll = _scroll.position;
    final range = scroll.extentBefore + scroll.extentAfter;
    final end = _decoded[widget.anchor.count - 1];
    final complete = end != null && scroll.extentAfter <= .5;
    final ratio = complete
        ? 1.0
        : range > 0
        ? scroll.extentBefore / range
        : 0.0;
    for (final entry in _decoded.entries) {
      final box = entry.value.findRenderObject() as RenderBox?;
      if (box == null ||
          !box.attached ||
          !box.hasSize ||
          box.size.height <= 0) {
        continue;
      }
      final y = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (y > 0.01 || y + box.size.height <= 0.01) continue;
      widget.onPosition(ratio, (
        index: entry.key,
        count: widget.anchor.count,
        offset: (-y / box.size.height).clamp(0.0, 1.0),
      ));
      return;
    }
  }

  void _onShown(int index, BuildContext tile) {
    if (!mounted || !tile.mounted) return;
    _decoded[index] = tile;
    if (_restoring && widget.anchor.index == index && _scroll.hasClients) {
      final box = tile.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      _restoring = false;
      final target = (box.size.height * widget.anchor.offset).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (target > 0) {
        _scroll.jumpTo(target);
        _schedulePosition();
        return;
      }
    }
    if (!_queued) _reportPosition();
  }

  Widget _page(int index, Size size) => Builder(
    key: ValueKey(index),
    builder: (tile) => Padding(
      padding: EdgeInsets.only(
        bottom: index + 1 < widget.anchor.count ? widget.gap : 0,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: widget.centerPage ? size.height : 0,
        ),
        child: Builder(
          builder: (context) {
            final page = widget.pageBuilder(
              index,
              () => _onShown(index, tile),
              () => mounted && tile.mounted,
            );
            if (!widget.centerPage) return page;
            final prefs = context
                .dependOnInheritedWidgetOfExactType<MangaScope>()
                ?.store
                .readingPreferences;
            return PageBounds(
              size: size,
              fill: prefs?.fill ?? false,
              soft: prefs?.soft ?? false,
              child: Align(heightFactor: 1, child: page),
            );
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final start = widget.anchor.index;
    return NotificationListener<ScrollNotification>(
      onNotification: (event) {
        if (event.depth != 0) return false;
        if (event is ScrollStartNotification && event.dragDetails != null ||
            event is UserScrollNotification) {
          _restoring = false;
        }
        if (event is ScrollUpdateNotification ||
            event is ScrollEndNotification) {
          _schedulePosition();
        }
        return false;
      },
      child: LayoutBuilder(
        builder: (context, bounds) => CustomScrollView(
          controller: _scroll,
          physics: widget.allowPull
              ? const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                )
              : null,
          center: _center,
          // 只保留視窗附近的頁面，移出範圍就能取消尚在排隊的下載。
          scrollCacheExtent: const ScrollCacheExtent.viewport(1.35),
          slivers: [
            if (start > 0)
              SliverList.builder(
                itemCount: start,
                addAutomaticKeepAlives: false,
                itemBuilder: (context, i) =>
                    _page(start - i - 1, bounds.biggest),
              ),
            SliverList.builder(
              key: _center,
              itemCount: widget.anchor.count - start,
              addAutomaticKeepAlives: false,
              itemBuilder: (context, i) => _page(start + i, bounds.biggest),
            ),
            if (widget.footer != null) SliverToBoxAdapter(child: widget.footer),
          ],
        ),
      ),
    );
  }
}

/// 預覽和正式閱讀使用相同解碼尺寸，限制高解析原圖的記憶體需求。
ImageProvider readerImage(BuildContext context, Uint8List bytes) {
  final width =
      (MediaQuery.sizeOf(context).width *
              MediaQuery.devicePixelRatioOf(context) *
              1.25)
          .round()
          .clamp(1024, 2048);
  return ResizeImage(
    MemoryImage(bytes),
    width: width,
    height: 8192,
    policy: ResizeImagePolicy.fit,
  );
}

/// Keep compressed local pages within one chapter and a fixed memory budget.
class PagePreview {
  // PageView and slivers can already be loading neighbours off screen.
  final _tiles = <int, bool Function()>{};
  void track(int index, bool Function() current) {
    _tiles.removeWhere((_, alive) => !alive());
    _tiles[index] = current;
  }

  void resetTiles() => _tiles.clear();
  bool occupied(int index) => _tiles[index]?.call() ?? false;
  Iterable<int> targets(
    int page,
    int direction,
    int count, {
    required int depth,
  }) => ReadingWindow.targets(
    page,
    direction,
    count,
    depth: depth,
    occupied: occupied,
  );

  final _buffers = <int, Uint8List>{};
  Uint8List? get(int index) => _buffers[index];
  void clear() => _buffers.clear();
  void retain(Iterable<int> indices) {
    final keep = indices.toSet();
    _buffers.removeWhere((i, _) => !keep.contains(i));
  }

  void store(int index, Uint8List bytes) {
    if (bytes.length > 8 << 20) return;
    _buffers.remove(index);
    _buffers[index] = bytes;
    var size = _buffers.values.fold<int>(0, (n, b) => n + b.length);
    while (size > 16 << 20) {
      size -= _buffers.remove(_buffers.keys.first)!.length;
    }
  }

  Future<void> fill(
    BuildContext context,
    Iterable<int> candidates,
    Future<Uint8List?> Function(int) read,
    bool Function() current, {
    int Function(int)? number,
  }) async {
    final order = candidates.toList();
    int key(int i) => number?.call(i) ?? i;
    retain(order.map(key));
    var budget = 16 << 20;
    var decoded = 0;
    for (final i in order) {
      if (!context.mounted || !current()) return;
      if (occupied(i)) continue;
      final index = key(i);
      try {
        final bytes = get(index) ?? await read(index);
        if (!context.mounted || !current()) return;
        if (bytes == null || bytes.length > 8 << 20) continue;
        budget -= bytes.length;
        if (budget < 0) break;
        store(index, bytes);
        if (decoded++ < 2) {
          await precacheImage(
            readerImage(context, bytes),
            context,
            onError: (_, _) {},
          );
        }
      } catch (_) {
        // The actual tile handles unreadable files when opened.
      }
    }
  }
}

/// Future 只在初次建立和使用者點重試時更換。解碼錯誤和下載錯誤共用重試入口。
class ReaderImageTile extends StatefulWidget {
  const ReaderImageTile({
    super.key,
    required this.pageNumber,
    this.onOpenWeb,
    this.onShown,
    this.ready,
    required this.fetch,
    this.onDoubleTap,
    this.onZoom,
  });
  final int pageNumber;
  final VoidCallback? onOpenWeb;
  final VoidCallback? onShown;
  final Uint8List? Function()? ready;
  final Future<Uint8List> Function(bool refresh) fetch;
  final VoidCallback? onDoubleTap;
  final void Function(Object tile, bool zoomed)? onZoom;

  @override
  State<ReaderImageTile> createState() => _ReaderImageTileState();
}

/// 原尺寸時，單指移動完全交給外層的直向列表。雙指或已放大的圖片才參與縮放競爭。
class _PageScale extends ScaleGestureRecognizer {
  late bool Function() zoomed;
  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && pointerCount == 1 && !zoomed()) return;
    super.handleEvent(event);
  }
}

class _ReaderImageTileState extends State<ReaderImageTile> {
  late final Uint8List? _initial = widget.ready?.call();
  late Future<Uint8List>? _future = _initial == null ? _request(false) : null;
  int _attempt = 0;
  Future<Uint8List> _request(bool refresh) async {
    final attempt = ++_attempt;
    try {
      return await widget.fetch(refresh);
    } on NetException catch (error) {
      if (error.transient && !error.blocked && error.statusCode == null) {
        unawaited(_watchConnection(attempt));
      }
      rethrow;
    }
  }

  Future<Uint8List> _retry(bool refresh) {
    // A cached failure can arrive before FutureBuilder subscribes next frame.
    final pending = _request(refresh);
    pending.ignore();
    return pending;
  }

  Future<void> _watchConnection(int attempt) async {
    if (await MangaImages.connected()) return;
    while (mounted && _attempt == attempt) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted || _attempt != attempt) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        continue;
      }
      if (!await MangaImages.connected()) continue;
      if (!mounted || _attempt != attempt) return;
      setState(() {
        _reported = false;
        _future = _retry(false);
      });
      return;
    }
  }

  bool _reported = false;
  late final _transform = TransformationController()..addListener(_checkZoom);
  bool _zoomed = false;
  Offset _tap = Offset.zero;
  double _startScale = 1;
  Offset _origin = Offset.zero;

  final _portal = OverlayPortalController();
  final _picture = GlobalKey();
  Rect _page = Rect.zero;
  Size _viewport = Size.zero;

  // Measure the actual image, including centering, fill mode and scroll offset.
  // Both gesture targets use the same screen coordinates during a pinch.
  void _measure() {
    final box = _picture.currentContext!.findRenderObject()! as RenderBox;
    _page = box.localToGlobal(Offset.zero) & box.size;
    _viewport = MediaQuery.sizeOf(context);
  }

  void _beginZoom(ScaleStartDetails details) {
    if (!_zoomed) _measure();
    _startScale = _transform.value.getMaxScaleOnAxis();
    _origin = _zoomed
        ? _transform.toScene(details.focalPoint)
        : details.focalPoint - _page.topLeft;
  }

  void _updateZoom(ScaleUpdateDetails details) {
    final scale = (_startScale * details.scale).clamp(1.0, 4.0);
    _place(scale, details.focalPoint - _origin * scale);
  }

  void _place(double scale, Offset offset) {
    if (scale <= 1.01) {
      _transform.value = Matrix4.identity();
      return;
    }
    double axis(double value, double start, double length, double viewport) {
      final extent = length * scale;
      if (extent >= viewport) return value.clamp(viewport - extent, 0.0);
      // A short page must still cover its original visible area.
      return value.clamp(start - (extent - length), start);
    }

    final x = axis(offset.dx, _page.left, _page.width, _viewport.width);
    final y = axis(offset.dy, _page.top, _page.height, _viewport.height);
    _transform.value = Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _checkZoom() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    if (zoomed) {
      _portal.show();
    } else {
      _portal.hide();
    }
    widget.onZoom?.call(this, zoomed);
  }

  void _toggleZoom() {
    if (_zoomed) {
      _transform.value = Matrix4.identity();
    } else {
      _measure();
      _place(2, _page.topLeft - _tap);
    }
  }

  // Paint the already decoded frame above the scroll view and its page clips.
  // Keep the original tile mounted to preserve its gesture and reading anchor.
  Widget _zoomView(BuildContext context, Widget frame) {
    final options = context
        .dependOnInheritedWidgetOfExactType<MangaScope>()
        ?.store
        .readingPreferences;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: _toggleZoom,
        onScaleStart: _beginZoom,
        onScaleUpdate: _updateZoom,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: _page.width,
                height: _page.height,
                child: ValueListenableBuilder<Matrix4>(
                  valueListenable: _transform,
                  builder: (_, matrix, image) => Transform(
                    key: const ValueKey('reader-zoom'),
                    transform: matrix,
                    child: image,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      frame,
                      if (options != null) ReadingShade(options),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (_zoomed) widget.onZoom?.call(this, false);
    _transform.dispose();
    super.dispose();
  }

  void _recordFrame() {
    if (_reported || widget.onShown == null) return;
    _reported = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onShown?.call();
    });
  }

  Widget _failure([Object? error]) => Container(
    constraints: const BoxConstraints(minHeight: 260),
    padding: const EdgeInsets.all(20),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          UiText(
            error is NetException
                ? '第 ${widget.pageNumber} 頁 · ${error.message}'
                : '第 ${widget.pageNumber} 頁載入失敗',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.refresh),
                label: const UiText('重試'),
                onPressed: () {
                  final retry = _retry(true);
                  setState(() {
                    _reported = false;
                    _future = retry;
                  });
                },
              ),
              if (widget.onOpenWeb != null)
                TextButton.icon(
                  onPressed: widget.onOpenWeb,
                  icon: const Icon(Icons.public),
                  label: const UiText('網頁模式'),
                ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _loading() => AspectRatio(
    aspectRatio: 2 / 3,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(
              semanticsLabel: ui(context, '載入第 ${widget.pageNumber} 頁'),
              strokeWidth: 2,
            ),
          ),
          const SizedBox(height: 12),
          UiText(
            '載入第 ${widget.pageNumber} 頁',
            style: const TextStyle(fontSize: 14, color: Colors.white70),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      initialData: _initial,
      builder: (context, snapshot) {
        if (_future != null &&
            snapshot.connectionState != ConnectionState.done) {
          return _loading();
        }
        if (!snapshot.hasData) return _failure(snapshot.error);
        return Image(
          image: readerImage(context, snapshot.data!),
          width: double.infinity,
          fit: BoxFit.fitWidth,
          semanticLabel: '第 ${widget.pageNumber} 頁',
          // 只有成功顯示的影像才接收雙擊，避免攔下錯誤卡片的單擊重試。
          frameBuilder: (context, child, frame, synchronous) {
            if (frame == null) return _loading();
            _recordFrame();
            Widget interactive(VoidCallback? toggleFit) => GestureDetector(
              onDoubleTapDown: (event) => _tap = event.localPosition,
              onDoubleTap: widget.onDoubleTap ?? toggleFit ?? _toggleZoom,
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  _PageScale: GestureRecognizerFactoryWithHandlers<_PageScale>(
                    _PageScale.new,
                    (recognizer) {
                      recognizer
                        ..gestureSettings = const DeviceGestureSettings(
                          touchSlop: 3,
                        )
                        ..zoomed = (() => _zoomed)
                        ..onStart = _beginZoom
                        ..onUpdate = _updateZoom;
                    },
                  ),
                },
                child: KeyedSubtree(
                  key: _picture,
                  child: KeyedSubtree(
                    key: const ValueKey('reader-picture'),
                    child: child,
                  ),
                ),
              ),
            );
            final bounds = PageBounds.of(context);
            return OverlayPortal(
              controller: _portal,
              overlayChildBuilder: (context) => _zoomView(context, child),
              child: bounds != null && (bounds.fill || bounds.soft)
                  ? PageBackdrop(
                      bytes: snapshot.data!,
                      bounds: bounds,
                      builder: interactive,
                    )
                  : interactive(null),
            );
          },
          errorBuilder: (context, error, stack) => _failure(),
        );
      },
    );
  }
}
