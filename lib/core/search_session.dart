import 'dart:async';
import 'dart:ui' show Color;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'models.dart';
import 'net.dart';
import 'search.dart';
import 'search_site.dart';

/// 已完成的結果頁可沿用站內搜尋表單。驗證、未知頁面及仍在載入中的請求
/// 不跨關鍵字重用，以免舊頁的非同步回呼改寫新搜尋。
class SearchSession extends ChangeNotifier {
  SearchSession(this.openDetail);

  final Future<void> Function(Manga) openDetail;
  WebViewController? _controller;
  WebViewController? get controller => _controller;

  SearchSnapshot? _snapshot;
  SearchSnapshot? get snapshot => _snapshot;
  String _query = '';
  String get query => _query;
  String? _error;
  String? get error => _error;
  Timer? _watchdog;
  Timer? _countdown;
  bool _limited = false;
  bool get limited => _limited;
  Timer? _waiting;
  bool get loading => _watchdog != null || _waiting != null;
  bool get queued => _waiting != null;
  bool _cached = false;
  bool get cached => _cached;
  bool _firstResult = true;
  final _recent = <String, ({int at, SearchSnapshot page})>{};
  static const _interval = 5500;
  int _until = 0;
  int get waitSeconds => ((_until - _now) / 1000).ceil().clamp(0, 6);
  late final _clock = clock.stopwatch()..start();
  int get _now => _clock.elapsedMilliseconds;
  Timer? _probe;
  LibrarySearch? _recentIndex;
  int _expires = 0;
  void forget(String term) {
    _recent.remove(searchCacheKey(term));
    _recentIndex = null;
  }

  void forgetResults() {
    _recent.clear();
    _recentIndex = null;
  }

  Iterable<Manga> suggestions(String input, {Set<int>? exact}) {
    final now = _now;
    if (_recentIndex == null || now >= _expires) {
      _recent.removeWhere(
        (_, entry) => now - entry.at >= _reuseFor.inMilliseconds,
      );
      _expires =
          (_recent.values.firstOrNull?.at ?? now) + _reuseFor.inMilliseconds;
      _recentIndex = LibrarySearch(
        _recent.values.toList().reversed.expand((entry) => entry.page.items),
        const [],
      );
    }
    return _recentIndex!.find(input, exact: exact);
  }

  void _remember(SearchSnapshot page) {
    if (page.view != SearchView.results || !_firstResult || _cached) return;
    _recentIndex = null;
    final key = searchCacheKey(_query);
    _recent.remove(key);
    _recent[key] = (at: _now, page: page);
    if (_recent.length > 12) _recent.remove(_recent.keys.first);
  }

  int _navigation = 0;
  int? _processing;
  bool _submitted = false;
  bool _dark = false;
  bool _opening = false;

  int? _resultAt;

  static const _timeout = Duration(seconds: 15);
  static const _reuseFor = Duration(minutes: 10);

  void _release() {
    _countdown?.cancel();
    _limited = false;
    _waiting?.cancel();
    _waiting = null;
    _cached = false;
    _firstResult = true;
    _probe?.cancel();
    _watchdog?.cancel();
    _watchdog = null;
    _navigation++;
    _processing = null;
    _submitted = false;
    _controller = null;
    _snapshot = null;
    _resultAt = null;
    _error = null;
  }

  /// 唯一命中會直接跳詳情。沿用詳情頁已抓取的資料，避免再發一次請求。
  void updateResult(Manga source, Manga detail) {
    final snapshot = _snapshot;
    if (snapshot == null ||
        snapshot.view != SearchView.results ||
        source.id != detail.id) {
      return;
    }
    final index = snapshot.items.indexWhere((item) => identical(item, source));
    if (index < 0) return;
    final updated = List<Manga>.of(snapshot.items);
    updated[index] = detail.copyWith(
      title: detail.title.isEmpty ? source.title : detail.title,
      authors: detail.authors.isEmpty ? source.authors : detail.authors,
      status: detail.status.isEmpty ? source.status : detail.status,
      cover: detail.cover.isEmpty ? source.cover : detail.cover,
      intro: detail.intro.isEmpty ? source.intro : detail.intro,
      volumes: const [],
    );
    _snapshot = SearchSnapshot(SearchView.results, updated);
    _remember(_snapshot!);
    notifyListeners();
  }

  void clear() {
    _release();
    _query = '';
    notifyListeners();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _fail(String text) {
    _release();
    _error = text;
    notifyListeners();
  }

  // Android can wait for third-party assets after the DOM becomes usable.
  // Only inspect a fully parsed, same-origin search document. Never submit from the probe.
  void _checkReady(WebViewController web) {
    _probe?.cancel();
    final page = _navigation;
    bool probing = false;
    _probe = Timer.periodic(const Duration(milliseconds: 150), (timer) async {
      if (timer.tick >= 24 ||
          _processing == page ||
          page != _navigation ||
          web != _controller) {
        timer.cancel();
        return;
      }
      if (probing || (timer.tick > 3 && timer.tick % 3 != 0)) return;
      probing = true;
      try {
        final ready = await web.runJavaScriptReturningResult(
          SearchAssets.ready(submitted: _submitted),
        );
        if (page == _navigation &&
            web == _controller &&
            (ready == true || ready == 'true')) {
          timer.cancel();
          await _readPage(web);
        }
      } catch (_) {
        // onPageFinished still handles unsupported and delayed documents.
      } finally {
        probing = false;
      }
    });
  }

  void _beginPage() {
    _navigation++;
    _watchdog ??= Timer(_timeout, () => _fail('搜尋逾時，請檢查網路後再試。'));
    notifyListeners();
  }

  void _finish(SearchSnapshot snapshot) {
    if (snapshot.view == SearchView.limited) {
      _until = _now + _interval;
      _release();
      _limited = true;
      _error = '站點要求兩次搜尋至少間隔 5 秒。';
      _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (waitSeconds == 0) timer.cancel();
        notifyListeners();
      });
      notifyListeners();
      return;
    }
    if (snapshot.view == SearchView.problem) {
      _fail('站點暫時無法提供結果，請修改關鍵字或稍後再試。');
      return;
    }
    _remember(snapshot);
    _probe?.cancel();
    _watchdog?.cancel();
    _watchdog = null;
    _snapshot = snapshot;
    _resultAt =
        snapshot.view == SearchView.results || snapshot.view == SearchView.empty
        ? _now
        : null;
    notifyListeners();
  }

  void setDark(bool value) {
    if (value == _dark) return;
    _dark = value;
    final web = _controller;
    if (web != null) unawaited(_restyle(web));
  }

  Future<void> _restyle(WebViewController web) async {
    try {
      final assets = await SearchAssets.load();
      if (web != _controller) return;
      await web.setBackgroundColor(_background);
      if (web == _controller && !loading) {
        await web.runJavaScript(assets.appearance(_dark));
      }
    } catch (_) {
      // 換頁或關閉 WebView 時可能已無法套用外觀。
    }
  }

  Color get _background => Color(_dark ? 0xff0e0f12 : 0xfff7f5f2);

  bool submit(String keyword, {bool refresh = false}) {
    final term = normalizeSearch(keyword);
    if (term.isEmpty) return false;
    final recent =
        !loading &&
        _resultAt != null &&
        _now - _resultAt! < _reuseFor.inMilliseconds;
    if (_query == term &&
        _error == null &&
        (loading ||
            (!refresh && recent) ||
            _snapshot?.view == SearchView.verify)) {
      return false;
    }
    if (refresh) forget(term);
    final hit = _recent[searchCacheKey(term)];
    final reusable = (recent || queued) && !refresh ? _controller : null;
    _release();
    _query = term;
    if (!refresh && hit != null && _now - hit.at < _reuseFor.inMilliseconds) {
      _cached = true;
      _finish(hit.page);
      _resultAt = hit.at;
      return true;
    }
    _controller = reusable;
    if (_now < _until) {
      _processing = _navigation;
      _waiting = Timer.periodic(const Duration(milliseconds: 250), (timer) {
        if (_now >= _until) {
          timer.cancel();
          _waiting = null;
          _start(reusable);
        } else if (timer.tick % 4 == 0) {
          notifyListeners();
        }
      });
      notifyListeners();
      return true;
    }
    return _start(reusable);
  }

  bool _start(WebViewController? reusable) {
    try {
      final web = reusable ?? WebViewController();
      _controller = web;
      _beginPage();
      if (reusable == null) {
        unawaited(_configure(web));
      } else {
        unawaited(_reuseForm(web));
      }
      return true;
    } catch (_) {
      _fail('無法開啟搜尋頁，請檢查系統 WebView。');
      return false;
    }
  }

  Future<bool> _post(WebViewController web) async {
    final assets = await SearchAssets.load();
    if (web != _controller || queued) return false;
    final before = _until;
    final deadline = _until = _now + _interval;
    final sent = await web.runJavaScriptReturningResult(assets.submit(_query));
    if (sent == true || sent == 'true') return true;
    if (web == _controller && _until == deadline) _until = before;
    return false;
  }

  Future<void> _reuseForm(WebViewController web) async {
    final page = _navigation;
    bool current() => web == _controller && _navigation == page;
    // 在下一次 onPageStarted 之前，忽略前一頁可能重複送來的完成通知。
    _processing = page;
    try {
      _submitted = true;
      if (await _post(web) || !current()) return;
      // 有些結果頁只有書單，缺少搜尋表單時仍回到原站入口。
      _submitted = false;
      await web.loadRequest(SearchSite.entry);
    } catch (_) {
      if (current()) _fail('搜尋頁載入失敗，請稍後再試。');
    }
  }

  Future<void> _configure(WebViewController web) async {
    try {
      await Future.wait([
        web.setJavaScriptMode(JavaScriptMode.unrestricted),
        web.setBackgroundColor(_background),
        web.setUserAgent(Net.mobileUserAgent),
      ]);
      if (web != _controller) return;
      await web.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            if (web == _controller &&
                !queued &&
                SearchSite.isSearchPage(Uri.tryParse(url))) {
              if (_snapshot?.view == SearchView.verify) {
                _until = _now + _interval;
              }
              if (_snapshot?.view == SearchView.results ||
                  _snapshot?.view == SearchView.empty) {
                _firstResult = false;
                _until = _now + _interval;
              }
              _beginPage();
              _checkReady(web);
            }
          },
          onPageFinished: (url) {
            if (web == _controller &&
                !queued &&
                SearchSite.isSearchPage(Uri.tryParse(url))) {
              unawaited(_readPage(web));
            }
          },
          onWebResourceError: (error) {
            if (web != _controller || queued || error.isForMainFrame != true) {
              return;
            }
            _fail(
              error.errorType == WebResourceErrorType.timeout
                  ? '搜尋逾時，請稍後重試。'
                  : '無法連線到漫畫站，請檢查網路後再試。',
            );
          },
          onNavigationRequest: (request) => _navigate(web, request),
        ),
      );
      if (web == _controller) await web.loadRequest(SearchSite.entry);
    } catch (_) {
      if (web == _controller) _fail('搜尋頁載入失敗，請稍後再試。');
    }
  }

  NavigationDecision _navigate(
    WebViewController web,
    NavigationRequest request,
  ) {
    if (web != _controller || queued) return NavigationDecision.prevent;
    final uri = Uri.tryParse(request.url);
    if (!request.isMainFrame) {
      return uri?.scheme == 'https' || request.url == 'about:blank'
          ? NavigationDecision.navigate
          : NavigationDecision.prevent;
    }
    if (SearchSite.isSearchPage(uri)) return NavigationDecision.navigate;
    final id = SearchSite.detailId(uri);
    if (id != null && !_opening) {
      final list = _snapshot?.items ?? const <Manga>[];
      final manga = list.firstWhere(
        (entry) => entry.id == id,
        orElse: () => Manga(id: id, title: _query),
      );
      // 唯一命中有時會直接轉至詳情，返回時仍要能看到這本書。
      if (list.isEmpty) {
        _release();
        _finish(SearchSnapshot(SearchView.results, [manga]));
      }
      _opening = true;
      unawaited(openDetail(manga).whenComplete(() => _opening = false));
    }
    return NavigationDecision.prevent;
  }

  Future<void> _readPage(WebViewController web) async {
    final page = _navigation;
    bool current() => web == _controller && _navigation == page;
    if (_processing == page) return;
    _processing = page;
    try {
      final assets = await SearchAssets.load();
      if (!current()) return;
      final url = await web.currentUrl();
      if (!current() || !SearchSite.isSearchPage(Uri.tryParse(url ?? ''))) {
        return;
      }
      if (!_submitted) {
        _submitted = true;
        if (await _post(web) || !current()) return;
      }
      // 在同一次 JS 執行中套用外觀並讀取剛標記的頁面，減少平台來回。
      final result = await web.runJavaScriptReturningResult(
        assets.readPage(_dark, waitMs: (_until - _now).clamp(0, _interval)),
      );
      if (!current()) return;
      _finish(SearchSnapshot.decode(result, _query));
    } catch (_) {
      // 結構改版時保留可操作的網頁，不能把解析失敗當成零筆結果。
      if (current()) _finish(const SearchSnapshot(SearchView.web));
    }
  }
}
