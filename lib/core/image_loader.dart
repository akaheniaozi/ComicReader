import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'net.dart';
import 'probe_log.dart';
import 'reader_validation.dart';

class ImageDecodeException implements Exception {
  ImageDecodeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 只記錄本機檔名及位置，不保留圖片網址、Cookie 或帳號。
class CachedChapter {
  CachedChapter._(this.book, this.chapter, this._files, this.available);
  final int book;
  final int chapter;
  final List<String> _files;
  final List<int> available;
  int get total => _files.length;
}

class MangaImages {
  MangaImages(
    this.net, {
    Directory? cacheDirectory,
    int diskLimitBytes = defaultDiskLimitBytes,
    this.memoryLimitBytes = 48 << 20,
  }) : _disk = _ImageDisk(cacheDirectory, diskLimitBytes);

  static const _traffic = MethodChannel('bilimanga/traffic');
  static Future<bool> connected() async {
    try {
      return await _traffic.invokeMethod<bool>('connected', {}) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> metered() async {
    try {
      return await _traffic.invokeMethod<bool>('metered', {}) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<int> _checkTraffic(String host, {bool reading = false}) async {
    List<int>? data;
    try {
      data = await _traffic.invokeListMethod<int>('check', {
        'host': host,
        'reading': reading,
      });
    } catch (_) {
      return 0;
    }
    if (data == null) return 0;
    if (data.first > 0) {
      throw NetException(
        '圖片站限流，請稍後重試。',
        statusCode: 429,
        blocked: true,
        retryAfter: Duration(milliseconds: data.first),
      );
    }
    return data.last;
  }

  static const MethodChannel _codec = MethodChannel('bilimanga/codec');
  static const defaultDiskLimitBytes = 256 << 20;
  static const _maxConcurrent = 2;
  static const _minGapMs = 180;

  final Net net;
  final int memoryLimitBytes;
  final _ImageDisk _disk;
  final _cache = <String, Uint8List>{};
  final _loading = <String, _CoverLoad>{};
  final _reading = <String, _SharedPage>{};
  int _slowUntil = 0;
  bool get constrained =>
      _watch.elapsedMilliseconds < _slowUntil || _penaltyMs > 0;
  int _bytes = 0;
  int _generation = 0;

  final _pages = Queue<_Request>();
  final _covers = Queue<_Request>();
  final _watch = Stopwatch()..start();
  Timer? _timer;
  int _active = 0;
  int _lastStart = -_minGapMs;
  int _penaltyMs = 0;
  final _limitedUntil = <String, int>{};

  String lastDiagnostic = '還沒載入過圖片';
  String lastDecodeInfo = '';
  String lastDecodeError = '';

  Future<void> init() => _disk.init();
  int get diskLimitBytes => _disk.limit;
  Future<int> cacheSize() => _disk.size();
  Future<String> exportCache() => _disk.export();

  Future<void> indexGuestChapter(int book, int chapter, List<String> urls) =>
      _disk.indexGuestChapter(book, chapter, urls);

  Future<List<CachedChapter>> cachedChapters() => _disk.cachedChapters();

  Future<void> forgetChapterIndex() => _disk.forgetChapterIndex();

  /// 本機重讀沒有網路回退，缺圖亦不會發出請求。
  Future<Uint8List?> readOffline(CachedChapter chapter, int index) async {
    if (!chapter.available.contains(index)) return null;
    return _disk.readByName(chapter._files[index]);
  }

  /// 只有書、話、總頁數及目標頁均相符時才預覽。網路確認圖片後使用相同的
  /// 快取鍵，讓 Flutter 共用已解碼的畫面，不必重新讀取磁碟或儲存圖片網址。
  Future<Uint8List?> previewGuestPage(
    int book,
    int chapter,
    int count,
    int index,
  ) async {
    final generation = _generation;
    final chapters = await cachedChapters();
    if (generation != _generation) return null;
    for (final item in chapters) {
      if (item.book == book &&
          item.chapter == chapter &&
          item.total == count &&
          item.available.contains(index)) {
        return _cachedByName(item._files[index]);
      }
    }
    return null;
  }

  Future<void> clearCache() {
    clear();
    return _disk.clear();
  }

  /// 低記憶體時釋放暫存，避免清理前的請求在完成後又塞回快取。
  void clear() {
    _generation++;
    _cache.clear();
    _loading.clear();
    _reading.clear();
    _bytes = 0;
  }

  Future<Uint8List> load(
    String url, {
    String? referer,
    bool cache = true,
    bool refresh = false,
    bool Function()? current,
  }) {
    if (!cache) return _fetch(url, referer: referer, current: current);
    final pending = _loading[url];
    final active = current ?? () => true;
    if (pending != null) {
      pending.clients.add(active);
      return pending.result;
    }
    final load = _CoverLoad()..clients.add(active);
    final result = load.result = _fetch(
      url,
      referer: referer,
      current: load.current,
      key: 'cover:$url',
      refresh: refresh,
    );
    _loading[url] = load;
    void done() {
      if (identical(load, _loading[url])) _loading.remove(url);
    }

    unawaited(result.then<void>((_) => done(), onError: (Object _) => done()));
    return result;
  }

  /// 單頁重試跳過快取讀取，成功後仍替換舊快取。
  Future<Uint8List> loadPage(
    String url, {
    required String referer,
    required Future<Uint8List> Function(Uint8List) decode,
    required bool Function() current,
    bool refresh = false,
    Object? session,
    int Function()? priority,
  }) {
    if (session == null || refresh) {
      return _fetch(
        url,
        referer: referer,
        key: 'page:$url',
        refresh: refresh,
        browserDecode: decode,
        current: current,
        priority: priority,
      );
    }
    final old = _reading[url];
    final client = (active: current, priority: priority);
    if (old != null && identical(old.session, session) && old.active()) {
      old.clients.add(client);
      return old.future;
    }
    final shared = _SharedPage(session)..clients.add(client);
    _reading[url] = shared;
    shared.future =
        _fetch(
          url,
          referer: referer,
          key: 'page:$url',
          browserDecode: decode,
          current: shared.active,
          priority: shared.rank,
        ).whenComplete(() {
          if (identical(_reading[url], shared)) _reading.remove(url);
        });
    return shared.future;
  }

  // 背景引擎只讀取原有快取，不重建索引或與閱讀器競寫同一份暫存檔。
  Future<Uint8List> downloadPage(
    String url, {
    required String referer,
    required Future<Uint8List> Function(Uint8List) decode,
    required bool Function() current,
  }) async {
    final bytes = await cachedPage(url);
    if (bytes != null) return bytes;
    await Future<void>.delayed(const Duration(milliseconds: 1250));
    while (current()) {
      final delay = await _checkTraffic(Uri.parse(url).host);
      if (delay <= 0) break;
      await Future<void>.delayed(Duration(milliseconds: delay.clamp(80, 1000)));
    }
    if (!current()) throw StateError('下載已暫停');
    final hit = await cachedPage(url);
    if (hit != null) return hit;
    return _fetch(
      url,
      referer: referer,
      browserDecode: decode,
      current: current,
    );
  }

  /// 僅查詢已驗證的閱讀頁快取。命中時與後續完整載入共用相同位元組。
  Future<Uint8List?> cachedPage(String url) => _cached('page:$url');

  Future<Uint8List?> _cached(String key) => _cachedByName(_disk._name(key));

  // Return the original buffer so MemoryImage can reuse the decoded frame.
  Uint8List? readyPage(String url) => _touch(_disk._name('page:$url'));

  Uint8List? _touch(String key) {
    final hit = _cache.remove(key);
    if (hit != null) _cache[key] = hit;
    return hit;
  }

  Future<Uint8List?> _cachedByName(String key) async {
    final hit = _touch(key);
    if (hit != null) return hit;
    final generation = _generation;
    final fromDisk = await _disk.readByName(key);
    if (fromDisk == null || generation != _generation) return null;
    _remember(key, fromDisk);
    return fromDisk;
  }

  Future<Uint8List> _fetch(
    String url, {
    String? referer,
    String? key,
    bool refresh = false,
    Future<Uint8List> Function(Uint8List)? browserDecode,
    bool Function()? current,
    int Function()? priority,
  }) async {
    void check() {
      if (current != null && !current()) throw StateError('已換話');
    }

    check();
    final generation = _generation;
    if (key != null && !refresh) {
      final hit = await _cached(key);
      check();
      if (hit != null && generation == _generation) return hit;
    }

    final watch = Stopwatch()..start();
    for (var attempt = 0; ; attempt++) {
      check();
      try {
        final request = _Request(current, () async {
          check();
          final host = Uri.tryParse(url)?.host ?? '';
          final remain =
              (_limitedUntil[host] ?? 0) - _watch.elapsedMilliseconds;
          if (remain > 0) {
            throw NetException(
              '圖片站限流，請約 ${(remain / 1000).ceil()} 秒後重試。',
              statusCode: 429,
              blocked: true,
            );
          }
          late final NetImage image;
          try {
            if (browserDecode != null) {
              await _checkTraffic(
                host,
                reading: key != null && (priority?.call() ?? 0) <= 0,
              );
            }
            check();
            image = await net.fetchImage(url, referer: referer);
          } on NetException catch (e) {
            if (e.statusCode == 429) {
              final wait = e.retryAfter ?? const Duration(seconds: 60);
              try {
                await _traffic.invokeMethod<void>('limit', {
                  'host': host,
                  'ms': wait.inMilliseconds,
                });
              } catch (_) {}
              final until = _watch.elapsedMilliseconds + wait.inMilliseconds;
              if ((_limitedUntil[host] ?? 0) < until) {
                _limitedUntil[host] = until;
              }
              throw NetException(
                '圖片站限流，請約 ${wait.inSeconds} 秒後重試。',
                statusCode: 429,
                blocked: true,
                retryAfter: wait,
              );
            }
            rethrow;
          }
          check();
          final bytes = await _decode(image, browserDecode, check);
          check();
          return bytes;
        });
        request.priority = priority;
        (browserDecode != null ? _pages : _covers).addLast(request);
        _pump();
        final bytes = await request.result.future;
        check();
        if (key != null && generation == _generation) {
          _remember(_disk._name(key), bytes);
          unawaited(_disk.write(key, bytes));
        }
        if (_penaltyMs > 0) _penaltyMs = (_penaltyMs - 120).clamp(0, 2000);
        if (watch.elapsedMilliseconds > 2500) {
          if (browserDecode != null) {
            _slowUntil = _watch.elapsedMilliseconds + 15000;
          }
          unawaited(
            appendProbeLog(
              '[img] ok ${watch.elapsedMilliseconds}ms ${bytes.length}B',
            ),
          );
        }
        return bytes;
      } on NetException catch (error) {
        check();
        unawaited(appendProbeLog('[img] HTTP ${error.statusCode ?? '連線失敗'}'));
        if ((priority?.call() ?? 0) > 0 ||
            attempt >= (browserDecode == null ? 2 : 1) ||
            !error.canRetry) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 350 + attempt * 650));
      } on ImageDecodeException {
        unawaited(appendProbeLog('[img] decode-fail'));
        rethrow;
      }
    }
  }

  // 同一處分配名額及下一個開始時間，避免大量等待中的請求同時醒來。
  // 閱讀中的頁面優先；過期任務不佔名額，也不延長後續等待。
  void _pump() {
    while (_pages.isNotEmpty || _covers.isNotEmpty) {
      final queue = _pages.isNotEmpty ? _pages : _covers;
      final item = queue.reduce(
        (a, b) =>
            (a.priority?.call() ?? 0) <= (b.priority?.call() ?? 0) ? a : b,
      );
      if (item.current?.call() == false) {
        queue.remove(item);
        item.result.completeError(StateError('已換話'));
        continue;
      }
      if (_active >= _maxConcurrent || _timer != null) return;
      final wait =
          _lastStart + _minGapMs + _penaltyMs - _watch.elapsedMilliseconds;
      if (wait > 0) {
        _timer = Timer(Duration(milliseconds: wait), () {
          _timer = null;
          _pump();
        });
        return;
      }
      queue.remove(item);
      _lastStart = _watch.elapsedMilliseconds;
      _active++;
      unawaited(_run(item));
    }
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _run(_Request item) async {
    try {
      item.result.complete(await item.task());
    } catch (error, stack) {
      if (error is NetException &&
          (error.blocked ||
              error.statusCode == 403 ||
              error.statusCode == 429)) {
        _penaltyMs = _penaltyMs == 0 ? 400 : (_penaltyMs * 2).clamp(0, 2000);
      }
      item.result.completeError(error, stack);
    } finally {
      _active--;
      _pump();
    }
  }

  Future<Uint8List> _decode(
    NetImage image,
    Future<Uint8List> Function(Uint8List)? browserDecode,
    void Function() check,
  ) async {
    var bytes = image.bytes;
    final needsNative =
        image.isAvif ||
        image.contentType.contains('avif') ||
        (!image.isJpeg && !image.isPng && !image.isWebp);
    var via = '直出';
    if (needsNative) {
      final decoded = await _decodeAvif(bytes, page: browserDecode != null);
      check();
      if (decoded != null) {
        bytes = decoded;
        via = lastDecodeInfo;
      } else if (browserDecode != null) {
        bytes = await browserDecode(bytes);
        check();
        via = '瀏覽器';
      } else {
        throw ImageDecodeException('圖片解碼失敗（$lastDecodeError）');
      }
    }
    if (browserDecode != null && (!needsNative || bytes.length < 20 * 1024)) {
      try {
        await validateReaderImage(bytes);
      } catch (_) {
        throw ImageDecodeException('圖片驗證失敗');
      }
    }
    lastDiagnostic = '格式=${image.formatName}/${bytes.length}B\n解碼=$via';
    return bytes;
  }

  Future<Uint8List?> _decodeAvif(Uint8List bytes, {required bool page}) async {
    try {
      final payload = await _codec.invokeMethod<Map<Object?, Object?>>(
        'decode',
        <String, dynamic>{
          'bytes': bytes,
          'maxSide': page ? 2400 : 1280,
          'page': page,
        },
      );
      final data = payload?['data'];
      if (data is Uint8List && data.isNotEmpty) {
        lastDecodeInfo =
            '${payload?['width']}×${payload?['height']} via=${payload?['via']}';
        lastDecodeError = '';
        return data;
      }
      lastDecodeError = '無可用圖片';
    } on PlatformException catch (error) {
      lastDecodeError = error.code;
    } on MissingPluginException {
      lastDecodeError = '原生解碼通道缺失';
    }
    return null;
  }

  void _remember(String key, Uint8List bytes) {
    _bytes -= _cache.remove(key)?.length ?? 0;
    if (bytes.length > memoryLimitBytes) return;
    _bytes += bytes.length;
    _cache[key] = bytes;
    while (_bytes > memoryLimitBytes && _cache.isNotEmpty) {
      _bytes -= _cache.remove(_cache.keys.first)!.length;
    }
  }
}

// 同一封面可能同時顯示在多個位置，最後一個使用者離開才略過請求。
class _CoverLoad {
  final clients = <bool Function()>[];
  late final Future<Uint8List> result;
  bool current() => clients.any((active) => active());
}

class _SharedPage {
  _SharedPage(this.session);
  final Object session;
  final clients = <({bool Function() active, int Function()? priority})>[];
  late final Future<Uint8List> future;
  bool active() => clients.any((c) => c.active());
  int rank() {
    var best = 999;
    for (final c in clients) {
      if (c.active()) {
        final score = c.priority?.call() ?? 0;
        if (score < best) best = score;
      }
    }
    return best;
  }
}

class _Request {
  int Function()? priority;
  _Request(this.current, this.task);
  final bool Function()? current;
  final Future<Uint8List> Function() task;
  final result = Completer<Uint8List>();
}

/// 寫入、清理和統計依序執行。首次讀取可以依檔名直接定位，不需要等目錄掃描。
class _ImageDisk {
  _ImageDisk(this._directory, this.limit);
  Directory? _directory;
  final int limit;
  final _sizes = <String, int>{};
  int _bytes = 0;
  Future<void> _tail = Future.value();
  Future<void> _ready = Future.value();
  Future<void> _cleared = Future.value();
  bool _indexed = false;
  final _reads = <String, Future<Uint8List?>>{};
  final _writes = <String, Future<void>>{};
  final _lanes = List.generate(2, (_) => Future<void>.value());
  int _nextLane = 0;

  static final _managed = RegExp(r'^v4_[a-f0-9]{64}\.img$');
  static final _legacy = RegExp(r'^(?:page\d+_)?https?___[A-Za-z0-9_]+\.png$');

  String _name(String key) => 'v4_${sha256.convert(utf8.encode(key))}.img';

  Future<T> _enqueue<T>(
    T fallback,
    Future<T> Function(Directory dir) operation,
  ) {
    final next = _tail.then((_) async {
      final dir = _directory;
      if (dir == null) return fallback;
      try {
        return await operation(dir);
      } on FileSystemException {
        return fallback;
      }
    });
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> init() {
    _ready = _tail.then((_) => _init());
    _tail = _ready;
    unawaited(
      _enqueue<void>(null, (dir) async {
        await _index(dir);
        _indexed = true;
      }),
    );
    return _ready;
  }

  Future<void> _init() async {
    _indexed = false;
    try {
      if (_directory == null) {
        final base = await getApplicationSupportDirectory();
        _directory = Directory('${base.path}/imgcache');
        unawaited(_removeOldDumps());
      }
      await _directory!.create(recursive: true);
    } catch (_) {
      _directory = null;
    }
  }

  static Future<void> _removeOldDumps() async {
    try {
      final ext = await getExternalStorageDirectory();
      if (ext == null) return;
      final dump = Directory('${ext.path}/dump');
      if (!await dump.exists()) return;
      await for (final file in dump.list(followLinks: false)) {
        if (file is File && _legacy.hasMatch(file.uri.pathSegments.last)) {
          await file.delete();
        }
      }
    } catch (_) {
      // 沒有外部儲存權限時仍可使用內部快取。
    }
  }

  Future<void> _index(Directory dir) async {
    _sizes.clear();
    _bytes = 0;
    final files = <({String name, FileStat stat})>[];
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File) continue;
      final name = file.uri.pathSegments.last;
      try {
        if (_legacy.hasMatch(name) ||
            (name.endsWith('.tmp') &&
                _managed.hasMatch(name.substring(0, name.length - 4)))) {
          await file.delete();
        } else if (_managed.hasMatch(name)) {
          final stat = await file.stat();
          if (stat.size <= 0 || stat.size > limit) {
            await file.delete();
          } else {
            files.add((name: name, stat: stat));
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    files.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
    for (final file in files) {
      _sizes[file.name] = file.stat.size;
      _bytes += file.stat.size;
    }
    await _trim(dir);
  }

  Future<int> size() => _enqueue(0, (_) async => _bytes);

  Future<void> clear() {
    final reading = _reads.values.toList();
    _reads.clear();
    _writes.clear();
    return _cleared = _enqueue<void>(null, (dir) async {
      await Future.wait(reading);
      await _forgetChapterIndex(dir);
      for (final name in _sizes.keys.toList()) {
        await _remove(dir, name);
      }
    });
  }

  Future<void> _trim(Directory dir) async {
    while ((_bytes > limit || _sizes.length > 3000) && _sizes.isNotEmpty) {
      await _remove(dir, _sizes.keys.first);
    }
  }

  Future<void> _remove(Directory dir, String name) async {
    final file = File('${dir.path}/$name');
    if (await file.exists()) await file.delete();
    _bytes -= _sizes.remove(name) ?? 0;
  }

  Future<Uint8List?> readByName(String name) {
    if (!_managed.hasMatch(name) || name.length != 71) return Future.value();
    final pending = _reads[name];
    if (pending != null) return pending;
    // 最多兩筆讀取。只等先前的清理及同檔寫入，不排在其他圖片寫入之後。
    final lane = _nextLane++ % _lanes.length;
    final before = Future.wait([
      _ready,
      _cleared,
      _lanes[lane],
      ?_writes[name],
    ]);
    final result = before.then((_) => _readFile(name));
    _reads[name] = result;
    _lanes[lane] = result.then<void>((_) {
      if (identical(_reads[name], result)) _reads.remove(name);
    });
    return result;
  }

  Future<Uint8List?> _readFile(String name) async {
    final dir = _directory;
    if (dir == null || limit <= 0) return null;
    final size = _sizes[name];
    if (_indexed && size == null) return null;
    final file = File('${dir.path}/$name');
    try {
      // 索引完成前也要跳過連結，且先檢查長度才將檔案讀入記憶體。
      if (!_indexed &&
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        return null;
      }
      final stat = await file.stat();
      if (stat.size <= 0 ||
          stat.size > limit ||
          (size != null && stat.size != size)) {
        return null;
      }
      final bytes = await file.readAsBytes();
      final image = NetImage(bytes: bytes, contentType: '');
      if (bytes.length != stat.size ||
          (!image.isWebp && !image.isJpeg && !image.isPng)) {
        return null;
      }
      // 更新最近讀取順序，不讓修改時間的寫入拖慢顯示。
      unawaited(
        _enqueue<void>(null, (_) async {
          final length = _sizes.remove(name);
          if (length == null) return;
          _sizes[name] = length;
          await file.setLastModified(DateTime.now());
        }),
      );
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> write(String key, Uint8List bytes) {
    final name = _name(key);
    final reading = _reads.remove(name);
    final result = _enqueue<void>(null, (dir) async {
      if (reading != null) await reading;
      if (bytes.isEmpty || bytes.length > limit) {
        if (_sizes.containsKey(name)) await _remove(dir, name);
        return;
      }
      final path = '${dir.path}/$name';
      final temp = File('$path.tmp');
      try {
        await temp.writeAsBytes(bytes);
        await temp.rename(path);
      } on FileSystemException {
        if (await temp.exists()) await temp.delete();
        rethrow;
      }
      _bytes -= _sizes.remove(name) ?? 0;
      _sizes[name] = bytes.length;
      _bytes += bytes.length;
      await _trim(dir);
    });
    _writes[name] = result;
    return result.whenComplete(() {
      if (identical(_writes[name], result)) _writes.remove(name);
    });
  }

  static const _indexFile = 'guest-chapters.json';

  Future<List<CachedChapter>> _chapters(Directory dir) async {
    final file = File('${dir.path}/$_indexFile');
    final result = <CachedChapter>[];
    try {
      if (!await file.exists() || await file.length() > 512 * 1024) {
        return result;
      }
      final records = jsonDecode(await file.readAsString());
      if (records is! List) return result;
      for (final entry in records.take(12)) {
        if (entry case [int book, int chapter, List names]) {
          if (book <= 0 ||
              chapter <= 0 ||
              names.length > 500 ||
              !names.every(
                (n) => n is String && n.length == 71 && _managed.hasMatch(n),
              )) {
            continue;
          }
          final files = List<String>.from(names);
          final available = [
            for (int i = 0; i < files.length; i++)
              if (_sizes.containsKey(files[i])) i,
          ];
          if (available.isNotEmpty) {
            result.add(
              CachedChapter._(
                book,
                chapter,
                files,
                List.unmodifiable(available),
              ),
            );
          }
        }
      }
    } on FormatException {
      return const [];
    }
    return result;
  }

  Future<List<CachedChapter>> cachedChapters() =>
      _enqueue<List<CachedChapter>>(const [], _chapters);

  Future<void> indexGuestChapter(int book, int chapter, List<String> urls) {
    if (book <= 0 ||
        chapter <= 0 ||
        urls.isEmpty ||
        urls.length > 500 ||
        limit <= 0) {
      return Future.value();
    }
    return _enqueue<void>(null, (dir) async {
      final old = await _chapters(dir);
      final entries = [
        [
          book,
          chapter,
          [for (final url in urls) _name('page:$url')],
        ],
        for (final prior in old.where((item) => item.book != book).take(11))
          [prior.book, prior.chapter, prior._files],
      ];
      final path = '${dir.path}/$_indexFile';
      final temp = File('$path.tmp');
      try {
        await temp.writeAsString(jsonEncode(entries));
        await temp.rename(path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
  }

  Future<void> _forgetChapterIndex(Directory dir) async {
    final file = File('${dir.path}/$_indexFile');
    if (await file.exists()) await file.delete();
  }

  Future<void> forgetChapterIndex() =>
      _enqueue<void>(null, _forgetChapterIndex);

  Future<String> export() => _enqueue('', (dir) async {
    try {
      final ext = await getExternalStorageDirectory();
      if (ext == null) return '';
      final out = await Directory('${ext.path}/export').create(recursive: true);
      for (final name in _sizes.keys) {
        await File('${dir.path}/$name').copy('${out.path}/$name');
      }
      return out.path;
    } catch (_) {
      return '';
    }
  });
}

/// 統一的網路圖片控制項：載入中顯示佔位，失敗給重試按鈕。
class MangaImage extends StatefulWidget {
  const MangaImage({
    super.key,
    required this.url,
    required this.images,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.failure,
    this.cache = true,
    this.referer,
    this.onError,
  });

  final String url;
  final MangaImages images;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;

  /// 失敗時顯示的內容；預設是「重試」方塊。封面用它才不會把錯誤偽裝成佔位圖。
  final Widget? failure;
  final bool cache;
  final String? referer;

  /// 加載失敗時的通知（閱讀器用它切到「瀏覽器內編碼」的兜底路徑）。
  final VoidCallback? onError;

  @override
  State<MangaImage> createState() => _MangaImageState();
}

class _MangaImageState extends State<MangaImage> {
  Future<Uint8List>? _future;
  int _attempt = 0;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(MangaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.referer != widget.referer ||
        oldWidget.images != widget.images ||
        oldWidget.cache != widget.cache) {
      _start();
    }
  }

  void _start({bool refresh = false}) {
    _reported = false;
    final url = widget.url;
    final images = widget.images;
    _future = widget.images.load(
      url,
      referer: widget.referer,
      cache: widget.cache,
      refresh: refresh,
      current: () => mounted && widget.url == url && widget.images == images,
    );
  }

  void _retry() {
    setState(() {
      _attempt++;
      _start(refresh: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return SizedBox(
            width: widget.width,
            height: widget.height,
            child:
                widget.placeholder ??
                const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
          );
        }
        if (snapshot.hasError || snapshot.data == null) {
          return SizedBox(
            width: widget.width,
            height: widget.height,
            child: _failure(context),
          );
        }
        return Image.memory(
          snapshot.data!,
          key: ValueKey<int>(_attempt),
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth:
              widget.width != null &&
                  widget.width!.isFinite &&
                  widget.width! > 0
              ? (widget.width! * MediaQuery.devicePixelRatioOf(context))
                    .ceil()
                    .clamp(1, 1600)
              : null,
          gaplessPlayback: true,
          errorBuilder: (context, error, stack) => _failure(context),
        );
      },
    );
  }

  Widget _failure(BuildContext context) {
    if (!_reported && widget.onError != null) {
      _reported = true;
      final failed = _future;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && failed == _future) widget.onError?.call();
      });
    }
    final theme = Theme.of(context);
    return InkWell(
      onTap: _retry,
      child:
          widget.failure ??
          Container(
            color: theme.colorScheme.primary.withValues(alpha: 0.06),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  Icons.refresh,
                  size: 16,
                  color: theme.colorScheme.primary.withValues(alpha: 0.7),
                ),
                const SizedBox(height: 2),
                Text(
                  '重試',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
    );
  }
}
