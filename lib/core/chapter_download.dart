import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// 下載與可淘汰的圖片快取分開。索引不含來源網址、登入憑證或外部路徑。
class ChapterDownload {
  ChapterDownload._(
    this._folder,
    this.book,
    this.chapter,
    this.title,
    this.label,
    this.total,
    this._digest,
  );
  final Directory _folder;
  final int book, chapter, total;
  final String title, label, _digest;
  final _sizes = <int, int>{};
  int get bytes => _sizes.values.fold(0, (a, b) => a + b);
  List<int> get available => _sizes.keys.toList()..sort();
  int get count => _sizes.length;
  bool get complete => count == total;
  bool matches(List<String> pages) =>
      pages.length == total &&
      _digest == sha256.convert(utf8.encode(jsonEncode(pages))).toString();
  Future<Uint8List?> readLatest(int i) async {
    if (i < 0 || i >= total) return null;
    final file = File('${_folder.path}/$i.img');
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  static Future<Directory> _base(Directory? root) async {
    final dir = root ?? await getApplicationSupportDirectory();
    return Directory('${dir.path}/download-v1').create(recursive: true);
  }

  static Future<ChapterDownload?> _read(Directory dir) async {
    final manifest = File('${dir.path}/info.json');
    if (!await manifest.exists() || await manifest.length() > 32768) {
      return null;
    }
    final data = jsonDecode(await manifest.readAsString());
    if (data case {
      'book': int b,
      'chapter': int c,
      'title': String t,
      'label': String l,
      'total': int n,
      'digest': String hash,
    }) {
      if (b <= 0 ||
          c <= 0 ||
          n < 1 ||
          n > 500 ||
          dir.uri.pathSegments.where((e) => e.isNotEmpty).last != '$b-$c') {
        return null;
      }
      final item = ChapterDownload._(dir, b, c, t, l, n, hash);
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File) continue;
        final index = int.tryParse(file.uri.pathSegments.last.split('.').first);
        if (index == null ||
            index < 0 ||
            index >= n ||
            file.uri.pathSegments.last != '$index.img') {
          continue;
        }
        final size = await file.length();
        if (size > 0) item._sizes[index] = size;
      }
      return item;
    }
    return null;
  }

  static Future<ChapterDownload?> find(
    int book,
    int chapter, {
    Directory? root,
  }) async {
    final base = await _base(root);
    return _read(Directory('${base.path}/$book-$chapter'));
  }

  static Future<List<ChapterDownload>> list({
    Directory? root,
    int? book,
    Iterable<ChapterDownload> knownComplete = const [],
  }) async {
    // 整本下載時只重新讀取新增或未完成的章節，避免每話完成都掃描整本圖片。
    final known = {
      for (final item in knownComplete)
        if (item.complete) item._folder.path: item,
    };
    final dir = await _base(root);
    final result = <ChapterDownload>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      if (book != null &&
          !entity.uri.pathSegments
              .where((p) => p.isNotEmpty)
              .last
              .startsWith('$book-')) {
        continue;
      }
      try {
        final item = known[entity.path] ?? await _read(entity);
        if (item != null) result.add(item);
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    result.sort(
      (a, b) => a.book == b.book
          ? a.chapter.compareTo(b.chapter)
          : a.title.compareTo(b.title),
    );
    return result;
  }

  static Future<ChapterDownload> prepare(
    Manga manga,
    MangaChapter chapter,
    List<String> urls, {
    Directory? root,
  }) async {
    if (manga.id <= 0 || chapter.id <= 0 || urls.isEmpty || urls.length > 500) {
      throw const FormatException('無法確認本話頁數');
    }
    final base = await _base(root);
    final dir = await Directory('${base.path}/${manga.id}-${chapter.id}')
        .create();
    final digest = sha256.convert(utf8.encode(jsonEncode(urls))).toString();
    final existing = await _read(dir);
    if (existing != null) {
      if (existing._digest != digest || existing.total != urls.length) {
        throw const FormatException('章節已更新，請先在下載管理移除舊版。');
      }
      return existing;
    }
    final temp = File('${dir.path}/info.tmp');
    await temp.writeAsString(
      jsonEncode({
        'book': manga.id,
        'chapter': chapter.id,
        'title': manga.title,
        'label': chapter.title,
        'total': urls.length,
        'digest': digest,
      }),
      flush: true,
    );
    await temp.rename('${dir.path}/info.json');
    return ChapterDownload._(
      dir,
      manga.id,
      chapter.id,
      manga.title,
      chapter.title,
      urls.length,
      digest,
    );
  }

  Future<void> save({
    required Future<Uint8List> Function(int) load,
    required bool Function() active,
    required void Function(int) progress,
  }) async {
    progress(count);
    for (var i = 0; i < total; i++) {
      if (!active()) return;
      if (_sizes.containsKey(i)) continue;
      final data = await load(i);
      if (!active()) return;
      if (data.isEmpty) throw const FormatException('空白圖片');
      final tmp = File('${_folder.path}/partial.tmp');
      try {
        await tmp.writeAsBytes(data, flush: true);
        if (!active()) return;
        await tmp.rename('${_folder.path}/$i.img');
        _sizes[i] = data.length;
        progress(count);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    }
  }

  Future<Uint8List?> read(int i) async {
    if (!_sizes.containsKey(i)) return null;
    return File('${_folder.path}/$i.img').readAsBytes();
  }

  Future<void> remove() async {
    if (await _folder.exists()) await _folder.delete(recursive: true);
  }
}
