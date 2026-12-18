import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 目前安裝的正式版本。與 pubspec.yaml 的 version（去掉 +build 號）一致。
const String appVersion = '1.0.0';

/// 發佈更新所用的 GitHub 倉庫。
const String appUpdateRepo = 'akaheniaozi/ComicReader';
const String appSiteBase = 'https://github.com';
const String appReleasesPage =
    'https://github.com/akaheniaozi/ComicReader/releases';
const String appReleasesApi =
    'https://api.github.com/repos/akaheniaozi/ComicReader/releases/latest';

/// 更新下載只認 GitHub 的位址。
bool isTrustedUpdateUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'github.com' ||
      host == 'objects.githubusercontent.com' ||
      host == 'release-assets.githubusercontent.com' ||
      host == 'github-releases.githubusercontent.com';
}

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  final String name;
  final String downloadUrl;
  final int size;
}

class AppRelease {
  const AppRelease({
    required this.tag,
    required this.name,
    required this.body,
    required this.htmlUrl,
    required this.publishedAt,
    required this.assets,
  });

  final String tag;
  final String name;
  final String body;
  final String htmlUrl;
  final DateTime? publishedAt;
  final List<AppReleaseAsset> assets;

  /// `v1.0.1` → `1.0.1`
  String get version => tag.trim().replaceFirst(RegExp(r'^[vV]'), '');

  /// 優先 arm64 的 APK，沒有就任取一個 .apk。
  AppReleaseAsset? get androidAsset {
    final apks =
        assets.where((a) => a.name.toLowerCase().endsWith('.apk')).toList();
    if (apks.isEmpty) return null;
    for (final a in apks) {
      if (a.name.toLowerCase().contains('arm64')) return a;
    }
    return apks.first;
  }
}

/// 比較兩組版本號（忽略前綴 v 與 +build）。a 較新回傳 > 0。
int compareVersions(String a, String b) {
  List<int> parts(String value) {
    final clean = value
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first;
    return clean
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList(growable: false);
  }

  final pa = parts(a);
  final pb = parts(b);
  final length = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < length; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// [latest] 是否比 [current] 新。
bool isNewerVersion(String latest, String current) =>
    compareVersions(latest, current) > 0;

AppRelease parseGithubRelease(Map<String, dynamic> json) {
  final assets = <AppReleaseAsset>[];
  final rawAssets = json['assets'];
  if (rawAssets is List) {
    for (final item in rawAssets) {
      if (item is! Map) continue;
      final name = '${item['name'] ?? ''}';
      final url = '${item['browser_download_url'] ?? ''}';
      if (name.isEmpty || url.isEmpty) continue;
      assets.add(
        AppReleaseAsset(
          name: name,
          downloadUrl: url,
          size: (item['size'] as num?)?.toInt() ?? 0,
        ),
      );
    }
  }
  DateTime? published;
  final rawDate = json['published_at'] ?? json['created_at'];
  if (rawDate is String) published = DateTime.tryParse(rawDate);
  return AppRelease(
    tag: '${json['tag_name'] ?? ''}',
    name: '${json['name'] ?? ''}',
    body: '${json['body'] ?? ''}',
    htmlUrl: '${json['html_url'] ?? appReleasesPage}',
    publishedAt: published,
    assets: assets,
  );
}

/// 讀取 GitHub REST API 的最新 Release。
/// 匿名 API 每個 IP 每小時只有 60 次，而且共用出口 IP 時很容易直接 403，
/// 所以只當作網頁方式的後備。
Future<AppRelease> fetchLatestReleaseApi({
  String apiUrl = appReleasesApi,
  HttpClient? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final own = client == null;
  final c = client ?? HttpClient();
  if (own) c.connectionTimeout = const Duration(seconds: 12);
  try {
    final request = await c.getUrl(Uri.parse(apiUrl));
    request.headers.set('Accept', 'application/vnd.github+json');
    request.headers.set('User-Agent', 'ComicReader/$appVersion (Android)');
    final response = await request.close().timeout(timeout);
    final text = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != 200) {
      throw HttpException('GitHub 回應 ${response.statusCode}',
          uri: Uri.parse(apiUrl));
    }
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('更新資訊格式不正確');
    }
    final release = parseGithubRelease(decoded);
    if (release.version.isEmpty) {
      throw const FormatException('更新資訊缺少版本號');
    }
    return release;
  } finally {
    if (own) c.close(force: true);
  }
}

// ───────────────────── 網頁方式（不受 API 速率限制） ─────────────────────

/// 把 Release 敘述的 HTML 轉成可讀純文字：保留段落、標題、清單符號。
String releaseBodyTextFromHtml(dom.Document doc) {
  final body = doc.querySelector('.markdown-body');
  if (body == null) return '';
  final buffer = StringBuffer();

  void walk(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.text);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName ?? '';
    if (tag == 'br') {
      buffer.write('\n');
      return;
    }
    if (tag == 'li') buffer.write('\n• ');
    if (tag == 'p' || tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4') {
      buffer.write('\n');
    }
    for (final child in node.nodes) {
      walk(child);
    }
    if (tag == 'p' ||
        tag == 'h1' ||
        tag == 'h2' ||
        tag == 'h3' ||
        tag == 'h4' ||
        tag == 'li' ||
        tag == 'div' ||
        tag == 'blockquote') {
      buffer.write('\n');
    }
  }

  walk(body);
  return buffer
      .toString()
      .replaceAll('\u00a0', ' ')
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

int _parseSize(String? html) {
  if (html == null) return 0;
  final match = RegExp(r'([\d.]+)\s*(Bytes|KB|MB|GB)').firstMatch(html);
  if (match == null) return 0;
  final value = double.tryParse(match.group(1)!) ?? 0;
  const factors = <String, double>{
    'Bytes': 1,
    'KB': 1024,
    'MB': 1024 * 1024,
    'GB': 1024 * 1024 * 1024,
  };
  return (value * (factors[match.group(2)] ?? 1)).round();
}

/// 解析 `/releases/expanded_assets/<tag>` 的 HTML 片段，取得附件名稱、大小與連結。
List<AppReleaseAsset> parseReleaseAssetsHtml(String html) {
  final doc = html_parser.parse(html);
  final result = <AppReleaseAsset>[];
  final seen = <String>{};
  for (final anchor in doc.querySelectorAll('a[href*="/releases/download/"]')) {
    final href = anchor.attributes['href'] ?? '';
    final name = anchor.text.trim();
    if (href.isEmpty || name.isEmpty || !seen.add(href)) continue;
    final url = Uri.parse(appSiteBase).resolve(href).toString();
    // 大小在附件列的另一個 span 裡：往上找第一個「只含一個大小值」的祖先。
    var size = 0;
    for (var el = anchor.parent; el != null; el = el.parent) {
      final matches = RegExp(r'[\d.]+\s*(?:Bytes|KB|MB|GB)').allMatches(el.text).toList();
      if (matches.length == 1) {
        size = _parseSize(matches.first.group(0));
        break;
      }
      if (matches.length > 1) break;
    }
    result.add(AppReleaseAsset(name: name, downloadUrl: url, size: size));
  }
  return result;
}

/// 從 Release 頁面 HTML 解析版本、名稱、日期與更新說明。
AppRelease parseReleasePageHtml(
  String html, {
  required String tag,
  List<AppReleaseAsset> assets = const <AppReleaseAsset>[],
}) {
  final doc = html_parser.parse(html);
  final heading = doc.querySelector('h1')?.text.trim() ?? '';
  DateTime? published;
  final time = doc.querySelector('relative-time');
  final raw = time?.attributes['datetime'];
  if (raw != null) published = DateTime.tryParse(raw);
  return AppRelease(
    tag: tag,
    name: heading.isEmpty ? tag : heading,
    body: releaseBodyTextFromHtml(doc),
    htmlUrl: '$appSiteBase/$appUpdateRepo/releases/tag/$tag',
    publishedAt: published,
    assets: assets,
  );
}

String _tagFromPath(Uri uri) {
  final segments = uri.pathSegments;
  for (var i = 0; i < segments.length - 1; i++) {
    if (segments[i] == 'tag') return segments[i + 1];
  }
  return '';
}

/// 先開 `releases/latest`（GitHub 會 302 到實際的 tag 頁），再取附件清單。
/// 這條路走的是 github.com 的一般網頁，不是受限的 api.github.com。
Future<AppRelease> fetchLatestReleaseFromSite({
  String site = appSiteBase,
  String repo = appUpdateRepo,
  HttpClient? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final own = client == null;
  final c = client ?? HttpClient();
  if (own) c.connectionTimeout = const Duration(seconds: 12);
  try {
    final latestUri = Uri.parse('$site/$repo/releases/latest');
    final request = await c.getUrl(latestUri);
    request.headers.set('Accept', 'text/html,application/xhtml+xml');
    request.headers.set('User-Agent', 'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36');
    final response = await request.close().timeout(timeout);
    final html = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != 200) {
      throw HttpException('GitHub 網頁回應 ${response.statusCode}', uri: latestUri);
    }

    var finalUri = latestUri;
    if (response.redirects.isNotEmpty) {
      finalUri = latestUri.resolve(response.redirects.last.location.toString());
    }
    var tag = _tagFromPath(finalUri);
    if (tag.isEmpty) {
      final match = RegExp(r'/releases/tag/([^"?#\s]+)').firstMatch(html);
      if (match != null) tag = Uri.decodeComponent(match.group(1)!);
    }
    if (tag.isEmpty) {
      throw const FormatException('尚未發佈任何正式版');
    }

    var assets = const <AppReleaseAsset>[];
    try {
      final assetsUri =
          Uri.parse('$site/$repo/releases/expanded_assets/${Uri.encodeComponent(tag)}');
      final aReq = await c.getUrl(assetsUri);
      aReq.headers.set('Accept', 'text/html');
      aReq.headers.set('User-Agent', request.headers.value('user-agent') ?? '');
      final aResp = await aReq.close().timeout(timeout);
      if (aResp.statusCode == 200) {
        assets = parseReleaseAssetsHtml(
          await aResp.transform(utf8.decoder).join().timeout(timeout),
        );
      } else {
        await aResp.drain<void>();
      }
    } catch (_) {
      // 附件清單拿不到不影響「已是最新」的判斷；下載按鈕會引導到 Release 頁。
    }

    return parseReleasePageHtml(html, tag: tag, assets: assets);
  } finally {
    if (own) c.close(force: true);
  }
}

/// 對外的「檢查更新」：網頁方式優先，失敗才退回 GitHub API。
Future<AppRelease> fetchLatestRelease({
  HttpClient? client,
  Duration timeout = const Duration(seconds: 15),
  String site = appSiteBase,
  String apiUrl = appReleasesApi,
}) async {
  Object? firstError;
  try {
    return await fetchLatestReleaseFromSite(
        client: client, timeout: timeout, site: site);
  } catch (error) {
    firstError = error;
  }
  try {
    return await fetchLatestReleaseApi(
        client: client, timeout: timeout, apiUrl: apiUrl);
  } catch (error) {
    throw HttpException('無法取得更新資訊（${_brief(firstError)} / ${_brief(error)}）');
  }
}

String _brief(Object error) {
  if (error is HttpException) return error.message;
  if (error is FormatException) return error.message;
  if (error is TimeoutException) return '逾時';
  if (error is SocketException) return '連線失敗';
  return '$error';
}
