import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';

class _ImagesNet extends Net {
  final calls = <String>[];
  int active = 0, peak = 0;
  Future<void> Function(String)? onRequest;

  @override
  Future<NetImage> fetchImage(String url, {String? referer}) async {
    calls.add(url);
    final counter = calls.length;
    active++;
    if (active > peak) peak = active;
    try {
      await onRequest?.call(url);
      return NetImage(
        bytes: Uint8List.fromList([0xff, 0xd8, 0xff, counter, 0xff, 0xd9]),
        contentType: 'image/jpeg',
      );
    } finally {
      active--;
    }
  }
}

class _PausedDirectory implements Directory {
  _PausedDirectory(this.inner);
  final Directory inner;
  final scanning = Completer<void>();
  final resume = Completer<void>();

  @override
  String get path => inner.path;

  @override
  Future<Directory> create({bool recursive = false}) =>
      inner.create(recursive: recursive);

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    scanning.complete();
    await resume.future;
    yield* inner.list(recursive: recursive, followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory directory;
  late _ImagesNet net;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('comic-cache-');
    net = _ImagesNet();
  });
  tearDown(() async {
    net.close();
    await directory.delete(recursive: true);
  });
  MangaImages images({int disk = 1024, int memory = 1024}) {
    final cache = MangaImages(
      net,
      cacheDirectory: directory,
      diskLimitBytes: disk,
      memoryLimitBytes: memory,
    );
    // 排空異步寫入後再移除本次測試的臨時目錄。
    addTearDown(() async {
      await cache.cacheSize();
    });
    return cache;
  }

  test('限制只影響原圖片站，等待時仍能開啟快取與其他來源', () async {
    final cache = images();
    const url = 'https://a.example/ok';
    await cache.load(url);
    net.onRequest = (target) async {
      if (target.contains('a.example')) {
        throw NetException('slow', statusCode: 429, blocked: true);
      }
    };
    for (final target in ['https://a.example/1', 'https://a.example/2']) {
      await expectLater(
        cache.load(target),
        throwsA(isA<NetException>().having((e) => e.statusCode, 'code', 429)),
      );
    }
    await cache.load(url);
    await cache.load('https://b.example/1');
    expect(net.calls, [url, 'https://a.example/1', 'https://b.example/1']);
    expect(Net.parseRetryAfter('45'), const Duration(seconds: 45));
    expect(Net.parseRetryAfter('invalid'), const Duration(minutes: 1));
  });

  test('索引暫停不影響定位、合併或預讀頁面，清理後不可再讀取', () async {
    final paused = _PausedDirectory(directory);
    final cache = MangaImages(net, cacheDirectory: paused);
    const url = 'https://example.org/page.jpg';
    final digest = sha256.convert(utf8.encode('page:$url'));
    final file = File('${directory.path}/v4_$digest.img');
    await file.writeAsBytes([0xff, 0xd8, 0xff, 0x01, 0xff, 0xd9]);
    unawaited(cache.init());
    await paused.scanning.future.timeout(const Duration(seconds: 2));
    try {
      final hits = await Future.wait([
        cache.cachedPage(url),
        cache.cachedPage(url),
      ]).timeout(const Duration(seconds: 2));
      expect(hits.first, isNotNull);
      expect(hits.first, same(hits.last));
      expect(cache.readyPage(url), same(hits.first));
      expect(cache.readyPage("missing"), isNull);
      expect(await cache.cachedPage('missing'), isNull);
      expect(
        await cache.loadPage(
          url,
          referer: '/',
          decode: (bytes) async => bytes,
          current: () => true,
        ),
        same(hits.first),
      );
    } finally {
      paused.resume.complete();
    }
    expect(await cache.cacheSize(), 6);
    cache.clear();
    expect(cache.readyPage(url), isNull);
    final prior = cache.cachedPage(url);
    final clearing = cache.clearCache();
    final after = cache.cachedPage(url);
    await clearing;
    expect(await prior, isNull);
    expect(await after, isNull);
    expect(await file.exists(), isFalse);
    expect(net.calls, isEmpty);
  });

  test('冷啟動首次命中 1200 個檔案中的指定封面', () async {
    const count = 1200;
    for (var i = 0; i < count; i++) {
      final digest = sha256.convert(utf8.encode('cover:cover$i'));
      File('${directory.path}/v4_$digest.img')
          .writeAsBytesSync([0xff, 0xd8, 0xff, i % 256, 0xff, 0xd9]);
    }
    final timings = <int>[];
    for (var run = 0; run < 3; run++) {
      final cache = images(disk: count * 6);
      final timer = Stopwatch()..start();
      unawaited(cache.init());
      final first = await cache.load('cover876');
      timings.add(timer.elapsedMilliseconds);
      expect(first[3], 876 % 256);
      expect(await cache.cacheSize(), count * 6);
    }
    expect(net.calls, isEmpty);
    debugPrint(
      'cache first hit ($count files) ${timings}ms, network=${net.calls.length}',
    );
  });

  test('初始化、並行相同網址、查詢參數與重啟快取', () async {
    final cache = images();
    unawaited(cache.init());
    const a = 'https://example.org/image.jpg?q=secret';
    const b = 'https://example.org/image.jpg?q=2';
    final copies = await Future.wait(List.generate(12, (_) => cache.load(a)));
    final other = await cache.load(b);
    expect(net.calls, [a, b]);
    expect(other, isNot(orderedEquals(copies.first)));
    expect(await cache.cacheSize(), 12);
    expect(await directory.list().length, 2);
    await for (final file in directory.list()) {
      expect(file.uri.pathSegments.last, matches(r'^v4_[a-f0-9]{64}\.img$'));
    }
    final restarted = images();
    await restarted.init();
    expect(await restarted.load(a), orderedEquals(copies.first));
    expect(await restarted.load(b), orderedEquals(other));
    expect(net.calls, [a, b]);
  });

  test('只清理自動產生的舊檔，保留手動匯出及不相關檔案', () async {
    final legacy = File(
      '${directory.path}/page3_https___example_org_1_jpg.png',
    );
    final keep = File('${directory.path}/photo.png');
    final exported = File('${directory.path}/export/https___example_org.jpg');
    await legacy.writeAsString('old');
    await keep.writeAsString('manual');
    await exported.create(recursive: true);
    final cache = images();
    await cache.init();
    expect(await cache.cacheSize(), 0);
    expect(await legacy.exists(), isFalse);
    await cache.load('one');
    await cache.clearCache();
    expect(await cache.cacheSize(), 0);
    expect(await keep.readAsString(), 'manual');
    expect(await exported.exists(), isTrue);
  });

  test('磁碟達上限時先淘汰最久未讀取的檔案', () async {
    final cache = images(disk: 12, memory: 0);
    await cache.init();
    await cache.load('a');
    await cache.load('b');
    await cache.load('a');
    await cache.load('c');
    expect(await cache.cacheSize(), 12);
    await cache.load('a');
    expect(net.calls, ['a', 'b', 'c']);
    await cache.load('b');
    expect(net.calls, ['a', 'b', 'c', 'b']);
    expect(await cache.cacheSize(), 12);
  });

  test('記憶體達上限時保留較常使用的封面', () async {
    final cache = images(disk: 0, memory: 12);
    for (final key in ['a', 'b', 'a', 'c', 'a', 'b']) {
      await cache.load(key);
    }
    expect(net.calls, ['a', 'b', 'c', 'b']);
  });

  test('強制重試替換快取，磁碟損壞自動回源', () async {
    final cache = images();
    await cache.init();
    final first = await cache.load('cover');
    final second = await cache.load('cover', refresh: true);
    expect(first, isNot(orderedEquals(second)));
    cache.clear();
    expect(await cache.load('cover'), orderedEquals(second));
    final file = await directory.list().single as File;
    await file.writeAsBytes([0, 1, 2, 3, 4, 5]);
    cache.clear();
    expect(await cache.load('cover'), isNot(orderedEquals(second)));
    expect(net.calls.length, 3);
    expect(await cache.cacheSize(), 6);
  });

  test('清除快取後，先前進行中的下載不會重新寫入', () async {
    final cache = images();
    await cache.init();
    final reached = Completer<void>(), release = Completer<void>();
    net.onRequest = (_) async {
      reached.complete();
      await release.future;
    };
    final pending = cache.load('one');
    await reached.future;
    await cache.clearCache();
    release.complete();
    await pending;
    net.onRequest = null;
    expect(await cache.cacheSize(), 0);
    await cache.load('one');
    expect(net.calls.length, 2);
    expect(await cache.cacheSize(), 6);
  });

  test('站點限制不重試，下一次手動請求可以恢復', () async {
    final cache = images();
    net.onRequest = (_) async =>
        throw NetException('blocked', blocked: true, statusCode: 403);
    await expectLater(cache.load('one'), throwsA(isA<NetException>()));
    expect(net.calls.length, 1);
    net.onRequest = null;
    await cache.load('one');
    expect(net.calls.length, 2);
  });

  test('排隊期間切換章節會略過已取消的請求，之後同網址可再發送', () async {
    final cache = images();
    var active = true;
    final started = Completer<void>(), release = Completer<void>();
    net.onRequest = (_) async {
      started.complete();
      await release.future;
    };
    final first = cache.load('first');
    await started.future;
    final queued = cache.loadPage(
      'old',
      referer: '/',
      decode: (bytes) async => bytes,
      current: () => active,
    );
    final check = expectLater(queued, throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    active = false;
    release.complete();
    await first;
    await check;
    expect(net.calls, ['first']);
    net.onRequest = null;
    await cache.load('old');
    expect(net.calls, ['first', 'old']);
  });

  test('多個請求同時排隊也不超過兩個並行連線', () async {
    final cache = images();
    net.onRequest = (_) =>
        Future<void>.delayed(const Duration(milliseconds: 430));
    await Future.wait(List.generate(6, (i) => cache.load('item$i')));
    expect(net.peak, lessThanOrEqualTo(2));
    expect(net.calls.length, 6);
  });

  test('共用封面只要仍有一處可見就繼續，已捲走的封面不再發送', () async {
    final cache = images();
    var visible = true;
    final shared = cache.load('shared', current: () => visible);
    final second = cache.load('shared', current: () => true);
    final stale = cache.load('stale', current: () => visible);
    visible = false;
    await expectLater(stale, throwsStateError);
    expect(await shared, same(await second));
    expect(net.calls, ['shared']);
  });
}
