import 'dart:convert';
import 'dart:io';

import 'package:bilimanga_reader/core/app_update.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _release({
  required String tag,
  String body = '修复若干问题',
  bool withArm64 = true,
}) =>
    <String, dynamic>{
      'tag_name': tag,
      'name': '1.0.0',
      'body': body,
      'html_url': 'https://github.com/akaheniaozi/ComicReader/releases/tag/$tag',
      'published_at': '2026-12-18T13:10:00Z',
      'assets': [
        if (withArm64)
          {
            'name': 'ComicReader-1.0.1-arm64.apk',
            'browser_download_url':
                'https://github.com/akaheniaozi/ComicReader/releases/download/$tag/ComicReader-1.0.1-arm64.apk',
            'size': 22928196,
          },
        {
          'name': 'SHA256SUMS.txt',
          'browser_download_url':
              'https://github.com/akaheniaozi/ComicReader/releases/download/$tag/SHA256SUMS.txt',
          'size': 95,
        },
      ],
    };

void main() {
  test('版本比較：忽略 v 前綴與 +build', () {
    expect(appVersion, '1.0.0');
    expect(compareVersions('v1.0.1', '1.0.0'), greaterThan(0));
    expect(compareVersions('1.0.0', 'v1.0.0'), 0);
    expect(compareVersions('1.0.0+1', '1.0.0'), 0);
    expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
    expect(isNewerVersion('1.0.0', appVersion), isFalse);
    expect(isNewerVersion('1.0.1', appVersion), isTrue);
    expect(isNewerVersion('0.9.9', appVersion), isFalse);
  });

  test('解析 Release：優先取 arm64 的 APK 並保留更新說明', () {
    final r = parseGithubRelease(_release(tag: 'v1.0.1'));
    expect(r.version, '1.0.1');
    expect(r.body, '修复若干问题');
    expect(r.publishedAt, isNotNull);
    expect(r.assets.length, 2);
    final asset = r.androidAsset!;
    expect(asset.name, 'ComicReader-1.0.1-arm64.apk');
    expect(asset.size, 22928196);
    expect(isTrustedUpdateUrl(asset.downloadUrl), isTrue);
    expect(isTrustedUpdateUrl(r.htmlUrl), isTrue);
  });

  test('只有普通 apk 時退而取第一個 apk；沒有 apk 回傳 null', () {
    final textOnly = parseGithubRelease(_release(tag: 'v1.0.1', withArm64: false));
    expect(textOnly.androidAsset, isNull);
    final json = _release(tag: 'v1.0.1', withArm64: true);
    (json['assets'] as List)[0] = {
      'name': 'ComicReader-1.0.1.apk',
      'browser_download_url':
          'https://github.com/akaheniaozi/ComicReader/releases/download/v1.0.1/ComicReader-1.0.1.apk',
      'size': 10,
    };
    expect(parseGithubRelease(json).androidAsset!.name, 'ComicReader-1.0.1.apk');
  });

  test('只信任 GitHub 的 https 更新連結', () {
    expect(isTrustedUpdateUrl('https://github.com/a/b/releases'), isTrue);
    expect(isTrustedUpdateUrl('https://objects.githubusercontent.com/x'), isTrue);
    expect(isTrustedUpdateUrl('http://github.com/a'), isFalse);
    expect(isTrustedUpdateUrl('https://github.com.evil.example/x'), isFalse);
    expect(isTrustedUpdateUrl('https://evil.example/github.com'), isFalse);
    expect(isTrustedUpdateUrl('file:///sdcard/a.apk'), isFalse);
    expect(isTrustedUpdateUrl('javascript:alert(1)'), isFalse);
  });

  test('從本機 HTTP 服務讀取最新 Release', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    String? seenUa;
    String? seenAccept;
    final done = server.listen((request) async {
      seenUa = request.headers.value('user-agent');
      seenAccept = request.headers.value('accept');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(_release(tag: 'v1.0.1')));
      await request.response.close();
    }).asFuture<void>();
    try {
      final release = await fetchLatestReleaseApi(
        apiUrl: 'http://127.0.0.1:${server.port}/releases/latest',
      );
      expect(release.version, '1.0.1');
      expect(isNewerVersion(release.version, appVersion), isTrue);
      expect(release.androidAsset!.downloadUrl, contains('arm64.apk'));
      expect(seenUa, contains('ComicReader/$appVersion'));
      expect(seenAccept, contains('application/vnd.github+json'));
    } finally {
      await server.close(force: true);
      await done.catchError((_) {});
    }
  });

  test('非 200 或格式錯誤時明確失敗', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/rate') {
        request.response.statusCode = 403;
        request.response.write('{"message":"API rate limit exceeded"}');
      } else {
        request.response.write('not json');
      }
      await request.response.close();
    });
    try {
      await expectLater(
        fetchLatestReleaseApi(apiUrl: 'http://127.0.0.1:${server.port}/rate'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        fetchLatestReleaseApi(apiUrl: 'http://127.0.0.1:${server.port}/bad'),
        throwsA(isA<FormatException>()),
      );
    } finally {
      await server.close(force: true);
    }
  });

  const releaseHtml = '''
<html><body>
<h1 data-view-component="true" class="tmp-mr-3 d-inline">1.0.0</h1>
<relative-time class="no-wrap" datetime="2026-12-18T13:13:51Z">18 Dec</relative-time>
<div data-test-selector="body-content" class="markdown-body tmp-my-3"><h2>漫画库 · ComicReader 1.0.0</h2>
<p>首个公开正式版。</p><h3>本版亮点</h3><ul><li><strong>发现与搜索</strong>：简繁通搜</li><li>书架</li></ul></div>
</body></html>
''';
  const assetsHtml = '''
<div class="Box-row">
  <a href="/akaheniaozi/ComicReader/releases/download/v1.2.0/ComicReader-1.2.0-arm64.apk" rel="nofollow"><span class="text-bold">ComicReader-1.2.0-arm64.apk</span></a>
  <span>22.9 MB</span>
</div>
<div class="Box-row">
  <a href="/akaheniaozi/ComicReader/releases/download/v1.2.0/SHA256SUMS.txt" rel="nofollow"><span class="text-bold">SHA256SUMS.txt</span></a>
  <span>95 Bytes</span>
</div>
''';

  test('解析 Release 網頁：名稱、日期、更新說明', () {
    final r = parseReleasePageHtml(releaseHtml, tag: 'v1.0.0');
    expect(r.version, '1.0.0');
    expect(r.name, '1.0.0');
    expect(r.publishedAt, DateTime.utc(2026, 12, 18, 13, 13, 51));
    expect(r.body, contains('漫画库 · ComicReader 1.0.0'));
    expect(r.body, contains('• 发现与搜索'));
    expect(r.body, contains('本版亮点'));
    expect(r.htmlUrl, 'https://github.com/akaheniaozi/ComicReader/releases/tag/v1.0.0');
  });

  test('解析 expanded_assets 片段：名稱、大小、絕對連結', () {
    final assets = parseReleaseAssetsHtml(assetsHtml);
    expect(assets.length, 2);
    expect(assets[0].name, 'ComicReader-1.2.0-arm64.apk');
    expect(assets[0].downloadUrl,
        'https://github.com/akaheniaozi/ComicReader/releases/download/v1.2.0/ComicReader-1.2.0-arm64.apk');
    expect(assets[0].size, (22.9 * 1024 * 1024).round());
    expect(assets[1].name, 'SHA256SUMS.txt');
    expect(assets[1].size, 95);
    expect(isTrustedUpdateUrl(assets[0].downloadUrl), isTrue);
  });

  test('網頁方式：releases/latest 302 → tag 頁 → expanded_assets', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/akaheniaozi/ComicReader/releases/latest') {
        request.response.statusCode = 302;
        request.response.headers
            .set('location', '/akaheniaozi/ComicReader/releases/tag/v1.2.0');
      } else if (path == '/akaheniaozi/ComicReader/releases/tag/v1.2.0') {
        request.response.headers.contentType = ContentType.html;
        request.response.write(releaseHtml);
      } else if (path ==
          '/akaheniaozi/ComicReader/releases/expanded_assets/v1.2.0') {
        request.response.headers.contentType = ContentType.html;
        request.response.write(assetsHtml);
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    try {
      final r = await fetchLatestReleaseFromSite(
          site: 'http://127.0.0.1:${server.port}');
      expect(r.tag, 'v1.2.0');
      expect(r.version, '1.2.0');
      expect(isNewerVersion(r.version, appVersion), isTrue);
      expect(r.assets.length, 2);
      expect(r.androidAsset!.name, 'ComicReader-1.2.0-arm64.apk');
      expect(r.androidAsset!.size, greaterThan(20 * 1024 * 1024));
    } finally {
      await server.close(force: true);
    }
  });

  test('網頁方式失敗時自動退回 API；兩者都失敗給出原因', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/api/latest') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(_release(tag: 'v1.3.0')));
      } else if (request.uri.path == '/api/rate') {
        request.response.statusCode = 403;
        request.response.write('{"message":"API rate limit exceeded"}');
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    try {
      final r = await fetchLatestRelease(
        site: 'http://127.0.0.1:${server.port}/blocked',
        apiUrl: 'http://127.0.0.1:${server.port}/api/latest',
      );
      expect(r.version, '1.3.0');
      await expectLater(
        fetchLatestRelease(
          site: 'http://127.0.0.1:${server.port}/blocked',
          apiUrl: 'http://127.0.0.1:${server.port}/api/rate',
        ),
        throwsA(isA<HttpException>().having(
            (e) => e.message, 'message', contains('403'))),
      );
    } finally {
      await server.close(force: true);
    }
  });

  test('沒有版本號的 Release 視為格式錯誤', () {
    expect(
      () => parseGithubRelease(<String, dynamic>{'tag_name': '', 'assets': []}),
      returnsNormally,
    );
    expect(parseGithubRelease(<String, dynamic>{'tag_name': 'v1.2.3'}).version, '1.2.3');
  });
}
