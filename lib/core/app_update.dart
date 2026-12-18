import 'dart:convert';
import 'dart:io';

/// 目前安裝的正式版本。與 pubspec.yaml 的 version（去掉 +build 號）一致。
const String appVersion = '1.0.0';

/// 發佈更新所用的 GitHub 倉庫。
const String appUpdateRepo = 'akaheniaozi/ComicReader';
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
    final apks = assets
        .where((a) => a.name.toLowerCase().endsWith('.apk'))
        .toList(growable: false);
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

/// 讀取 GitHub 上最新一個正式 Release。失敗會拋出例外，由介面顯示原因。
Future<AppRelease> fetchLatestRelease({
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
      throw HttpException('GitHub 回應 ${response.statusCode}', uri: Uri.parse(apiUrl));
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
