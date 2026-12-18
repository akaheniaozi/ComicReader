import 'package:flutter/widgets.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// 模擬平台回呼及 JS 結果，不連線、不接觸任何站點憑證。
class SearchTestPlatform extends WebViewPlatform {
  final pages = <SearchTestPage>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final page = SearchTestPage(params);
    pages.add(page);
    return page;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _TestDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _TestWidget(params);
}

class _TestWidget extends PlatformWebViewWidget {
  _TestWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const Text('站點網頁');
}

class _TestDelegate extends PlatformNavigationDelegate {
  _TestDelegate(super.params) : super.implementation();
  late PageEventCallback started;
  late PageEventCallback finished;
  late WebResourceErrorCallback failed;
  late NavigationRequestCallback navigate;

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async =>
      started = callback;
  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async =>
      finished = callback;
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async =>
      failed = callback;
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async => navigate = callback;
}

class SearchTestPage extends PlatformWebViewController {
  SearchTestPage(super.params) : super.implementation();
  late _TestDelegate _events;
  late String _url;
  Object _response = '{}';
  int submissions = 0;
  int entryLoads = 0;
  int resultReads = 0;
  int separateStyles = 0;
  bool ready = false;
  bool formAvailable = true;
  String appearance = '';

  void finish() => _events.finished(_url);
  void respond(Object result) {
    _response = result;
    _events.started(_url);
    finish();
  }

  void fail({bool mainFrame = true}) => _events.failed(
    WebResourceError(
      errorCode: -2,
      description: 'Offline',
      isForMainFrame: mainFrame,
    ),
  );

  Future<NavigationDecision> navigate(String url) async =>
      _events.navigate(NavigationRequest(url: url, isMainFrame: true));

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    entryLoads++;
    formAvailable = true;
    _url = params.uri.toString();
    _events.started(_url);
  }

  @override
  Future<String?> currentUrl() async => _url;
  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    if (javaScript.contains('function readerSearchReady')) return ready;
    if (javaScript.contains('function submitKeyword')) {
      if (!formAvailable) return false;
      submissions++;
      return true;
    }
    resultReads++;
    if (javaScript.contains('reader-search-appearance')) {
      appearance = javaScript.split(';\n(function collect()').first;
    }
    return _response;
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    separateStyles++;
    appearance = javaScript;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async => _events = handler as _TestDelegate;
  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}
  @override
  Future<void> setBackgroundColor(Color color) async {}
  @override
  Future<void> setUserAgent(String? userAgent) async {}
}
