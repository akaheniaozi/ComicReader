import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'net.dart';
import 'search.dart';

typedef CatalogPage = ({List<Manga> items, int last});

String catalogPath(int page, {required bool newest}) =>
    '/filter/${newest ? 'postdate' : 'lastupdate'}_0_0_0_0_0_0_0_${page}_0_0_0.html';

CatalogPage parseCatalog(String data, int page, bool newest) {
  final doc = html.parse(data);
  final nav = doc.querySelector('#pagelink');
  if (nav == null ||
      int.tryParse(nav.querySelector('strong')?.text.trim() ?? '') != page) {
    throw const FormatException('目錄頁碼無法核對');
  }
  final link = nav.querySelector('a.last')?.attributes['href'] ?? '';
  final end = int.tryParse(
    RegExp(r'_(\d+)_0_0_0\.html$').firstMatch(link)?.group(1) ?? '',
  );
  if (end == null ||
      end < page ||
      end > 10000 ||
      Uri.tryParse(link)?.path != catalogPath(end, newest: newest)) {
    throw const FormatException('目錄頁數無法核對');
  }
  final rows = <Manga>[];
  for (final node in doc.querySelectorAll(
    'ol.book-ol li.book-li a.book-layout',
  )) {
    final href = node.attributes['href'] ?? '';
    final id = int.tryParse(
      RegExp(r'^/detail/(\d+)\.html$').firstMatch(href)?.group(1) ?? '',
    );
    final title = node.querySelector('.book-title')?.text.trim() ?? '';
    final author = node.querySelector('.book-author');
    for (final icon in author?.querySelectorAll('svg') ?? []) {
      icon.remove();
    }
    final by = author?.text.trim() ?? '';
    if (id == null ||
        id <= 0 ||
        title.isEmpty ||
        title.length > 500 ||
        by.length > 500) {
      throw const FormatException('書目資料異常');
    }
    rows.add(Manga(id: id, title: title, authors: by));
  }
  if (rows.isEmpty || rows.length > 100) throw const FormatException('書目資料不完整');
  return (items: rows, last: end);
}

class CatalogData {
  final books = <int, Manga>{};
  int cursor = 2;
  int updated = 0;
  int cooldown = 0;
  int changes = 0;
  String problem = '';
  List<int> head = [];
  late LibrarySearch index;
  void merge(Manga row) {
    final old = books[row.id];
    final by = row.authors.isEmpty ? old?.authors ?? '' : row.authors;
    if (old?.title == row.title && old?.authors == by) return;
    books[row.id] = Manga(id: row.id, title: row.title, authors: by);
    changes++;
  }

  void loadRows(List<dynamic> rows) {
    for (final row in rows) {
      if (row is! List ||
          row.length != 3 ||
          row[0] is! int ||
          row[0] <= 0 ||
          row[1] is! String ||
          row[1].isEmpty ||
          row[2] is! String) {
        throw const FormatException();
      }
      merge(Manga(id: row[0], title: row[1], authors: row[2]));
    }
  }

  static CatalogData decode(String seed, String? file) {
    final data = CatalogData()..loadRows(jsonDecode(seed));
    if (file != null) {
      try {
        final saved = jsonDecode(file);
        final extra = CatalogData()..loadRows(saved['rows']);
        data.cursor = (saved['cursor'] as int).clamp(2, 10000);
        data.updated = saved['updated'] as int;
        data.changes = saved['changes'] as int;
        data.problem = saved['problem'] as String;
        data.cooldown = saved['cooldown'] as int;
        data.head = List<int>.from(saved['head']);
        data.books.addAll(extra.books);
      } catch (_) {
        return decode(seed, null)..problem = '已還原內建書目，請重新更新。';
      }
    } else {
      data.changes = 0;
    }
    data.index = LibrarySearch(data.books.values, const []);
    return data;
  }

  String encode() => jsonEncode({
    'updated': updated,
    'cursor': cursor,
    'changes': changes,
    'head': head,
    'cooldown': cooldown,
    'problem': problem,
    'rows': [
      for (final b in books.values) [b.id, b.title, b.authors],
    ],
  });

  // Refresh the newest additions, follow recent changes until the previous
  // head overlaps, then reconcile older pages in bounded, resumable batches.
  Future<void> update(Future<CatalogPage> Function(int, bool) fetch) async {
    changes = 0;
    final additions = await fetch(1, true);
    for (final row in additions.items) {
      merge(row);
    }
    final seen = <int>[];
    for (var n = 1; n <= 5; n++) {
      final recent = await fetch(n, false);
      for (final row in recent.items) {
        merge(row);
        seen.add(row.id);
      }
      if (n >= recent.last ||
          head.isEmpty ||
          recent.items.where((b) => head.contains(b.id)).length >= 5) {
        break;
      }
    }
    head = seen.take(60).toList();
    if (cursor > additions.last) cursor = 2;
    for (var n = 0; n < 2 && cursor <= additions.last; n++) {
      final older = await fetch(cursor, true);
      for (final row in older.items) {
        merge(row);
      }
      cursor++;
    }
    if (cursor > additions.last) cursor = 2;
    updated = DateTime.now().millisecondsSinceEpoch;
    problem = '';
    cooldown = 0;
  }
}

Future<File> _catalogFile() async =>
    File('${(await getApplicationSupportDirectory()).path}/catalog-v1.json');

Future<CatalogData> _loadCatalog() async {
  final seed = await rootBundle.loadString('assets/catalog.json');
  String? source;
  try {
    final file = await _catalogFile();
    if (await file.exists() && await file.length() < 16000000) {
      source = await file.readAsString();
    }
  } catch (_) {
    /* The built-in index remains usable without storage. */
  }
  return Isolate.run(() => CatalogData.decode(seed, source));
}

Future<CatalogPage> _parse(String body, int n, bool newest) =>
    Isolate.run(() => parseCatalog(body, n, newest));

Future<void> _syncCatalog() async {
  final data = await _loadCatalog();
  if (data.cooldown > DateTime.now().millisecondsSinceEpoch) return;
  final net = Net(timeout: const Duration(seconds: 20));
  var first = true;
  try {
    await data.update((page, newest) async {
      if (!first) await Future<void>.delayed(const Duration(seconds: 5));
      first = false;
      final body = await net.get(catalogPath(page, newest: newest), retries: 0);
      return _parse(body, page, newest);
    });
  } on NetException catch (error) {
    data.problem = error.blocked || error.statusCode == 429
        ? '站點暫停存取，已保留本機書目。'
        : '網路連線中斷，已保留本機書目。';
    data.cooldown = DateTime.now()
        .add(error.retryAfter ?? const Duration(minutes: 5))
        .millisecondsSinceEpoch;
  } catch (_) {
    data.problem = '未能核對目錄，已保留本機書目。';
    data.cooldown = DateTime.now()
        .add(const Duration(minutes: 5))
        .millisecondsSinceEpoch;
  } finally {
    net.close();
  }
  final file = await _catalogFile();
  final staging = File('${file.path}.part');
  await staging.writeAsString(data.encode(), flush: true);
  await staging.rename(file.path);
}

class CatalogIndex extends ChangeNotifier {
  static const _bridge = MethodChannel('bilimanga/catalog');
  CatalogData? data;
  bool automatic = false;
  bool busy = false;
  String? error;
  int _version = 0;

  Future<void> start() async {
    _bridge.setMethodCallHandler((call) async {
      if (call.method == 'changed') await reload();
    });
    await reload();
    await schedule(null);
  }

  Future<void> reload() async {
    final version = ++_version;
    try {
      final loaded = await _loadCatalog();
      if (version != _version) return;
      data = loaded;
      error = null;
    } catch (_) {
      error = '暫時無法讀取書目。';
    }
    notifyListeners();
  }

  Future<void> schedule(bool? value) async {
    try {
      automatic = await _bridge.invokeMethod<bool>('schedule', value) ?? false;
      error = null;
    } catch (_) {
      error = '無法設定自動更新。';
    }
    notifyListeners();
  }

  Future<void> sync() async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    var claimed = false;
    try {
      claimed = await _bridge.invokeMethod<bool>('claim') ?? false;
      if (!claimed) {
        error = '背景正在更新，請稍候。';
        return;
      }
      await _syncCatalog();
      await reload();
    } catch (_) {
      error = '更新失敗，請檢查可用空間。';
    } finally {
      if (claimed) {
        try {
          await _bridge.invokeMethod<void>('release');
        } catch (_) {}
      }
      busy = false;
      notifyListeners();
    }
  }

  static Future<void> background() async {
    try {
      await _syncCatalog();
    } finally {
      await _bridge.invokeMethod<void>('done');
    }
  }
}
