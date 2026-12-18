import 'dart:convert';

import 'package:flutter/services.dart';

import 'net.dart';

/// 頁面及表單只允許原站 HTTPS，不把使用者輸入拼到 URL 或 JS 語法中。
class SearchSite {
  static final origin = Uri.parse(Net.siteBase);
  static final entry = origin.resolve('/search.html');
  static final _detail = RegExp(r'^/detail/(\d+)\.html$');

  static bool _sameSite(Uri uri) =>
      uri.scheme == origin.scheme &&
      uri.host == origin.host &&
      uri.port == origin.port &&
      uri.userInfo.isEmpty;

  static bool isSearchPage(Uri? uri) =>
      uri != null && _sameSite(uri) && uri.path == entry.path;

  static int? detailId(Uri? uri) {
    if (uri == null || !_sameSite(uri)) return null;
    final id = int.tryParse(_detail.firstMatch(uri.path)?.group(1) ?? '');
    return id != null && id > 0 ? id : null;
  }
}

class SearchAssets {
  const SearchAssets._(this._appearance, this.collect, this._submit);
  final String _appearance;
  final String collect;
  final String _submit;
  static SearchAssets? _cached;

  static Future<SearchAssets> load() async => _cached ??= await _read();

  static Future<SearchAssets> _read() async {
    final assets = await Future.wait([
      rootBundle.loadString('assets/search/appearance.js'),
      rootBundle.loadString('assets/search/search.css'),
      rootBundle.loadString('assets/search/collect.js'),
      rootBundle.loadString('assets/search/submit.js'),
    ]);
    return SearchAssets._(
      assets[0].replaceFirst('__SEARCH_CSS__', jsonEncode(assets[1])),
      assets[2],
      assets[3],
    );
  }

  String appearance(bool dark) => "$_appearance('${dark ? 'dark' : 'light'}')";
  static String ready({required bool submitted}) {
    final selector = submitted
        ? 'main form .captcha #search_code,.module-header .module-title .hot,.no-results,.search-empty'
        : '#searchForm #searchkey,form[action*="search"] input[name="searchkey"],#search_code';
    return """(function readerSearchReady(){
      return location.origin==='https://www.bilimanga.net' && location.pathname==='/search.html' &&
        document.readyState==='interactive' && !window.readerSearchSent &&
        !!document.querySelector('$selector');
    })()""";
  }

  String readPage(bool dark, {int waitMs = 0}) =>
      'window.readerSearchDelay=$waitMs;\n${appearance(dark)};\n$collect';
  String submit(String term) => '$_submit(${jsonEncode(term)})';
}
