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
      final release = await fetchLatestRelease(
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
        fetchLatestRelease(apiUrl: 'http://127.0.0.1:${server.port}/rate'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        fetchLatestRelease(apiUrl: 'http://127.0.0.1:${server.port}/bad'),
        throwsA(isA<FormatException>()),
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
