import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// 一個會話內的短期書目資料。書目和已確認的頁序只在記憶體中短期留存。
class BookMemo {
  Future<Manga>? detail;
  Future<List<MangaChapter>>? catalog;
  List<MangaChapter>? complete;
  // 同一會話只保留此書最後打開、已核對頁序的章節。到期、登出及手動刷新都會清除。
  ChapterPages? lastChapter;

  ChapterPages? resume(int chapter, ReadingProgress? saved) {
    final pages = lastChapter;
    if (pages == null ||
        saved == null ||
        chapter != saved.chapterId ||
        pages.chapterId != chapter ||
        pages.mangaId != saved.mangaId ||
        saved.anchor?.count != pages.images.length) {
      return null;
    }
    return pages;
  }
}

class BookCache {
  BookCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final _books = <int, ({DateTime until, BookMemo book})>{};

  BookMemo forBook(int id) {
    final now = _now();
    final entry = _books.remove(id);
    if (entry != null && entry.until.isAfter(now)) {
      _books[id] = entry;
      return entry.book;
    }
    final book = BookMemo();
    _books[id] = (until: now.add(const Duration(minutes: 3)), book: book);
    if (_books.length > 12) _books.remove(_books.keys.first);
    return book;
  }

  void forget(int id) => _books.remove(id);
  void clear() => _books.clear();
}

typedef HomeSnapshot = ({List<MangaSection> sections, bool fresh});

/// 匿名首頁只存公開書目欄位。短時間重開直接使用，過期可先顯示並在背景更新。
class HomePreview {
  HomePreview({this.directory, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Directory? directory;
  static const _limit = 384 * 1024;
  Future<File> _file() async {
    final dir = directory ?? await getTemporaryDirectory();
    return File('${dir.path}/public-home-v1.json');
  }

  Future<HomeSnapshot?> read() async {
    try {
      final file = await _file();
      if (!await file.exists() || await file.length() > _limit) return null;
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final age = _now().millisecondsSinceEpoch - (json['at'] as int);
      if (age < 0 || age > const Duration(hours: 12).inMilliseconds) {
        return null;
      }
      final sections = <MangaSection>[];
      for (final group in (json['sections'] as List).take(24)) {
        final title = group['title'] as String;
        final path = group['path'] as String?;
        if (path != null &&
            (!path.startsWith('/') ||
                path.startsWith('//') ||
                Uri.parse(path).hasAuthority)) {
          return null;
        }
        final items = <Manga>[];
        for (final data in (group['items'] as List).take(30)) {
          final book = Manga.fromJson(data as Map<String, dynamic>);
          if (book.id > 0 && book.title.isNotEmpty) items.add(book);
        }
        if (items.isNotEmpty && title.isNotEmpty) {
          sections.add(
            MangaSection(
              title: title,
              items: items,
              morePath: path,
              slides: group['slides'] == true,
            ),
          );
        }
      }
      if (sections.isEmpty) return null;
      return (
        sections: sections,
        fresh: age < const Duration(minutes: 2).inMilliseconds,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(List<MangaSection> sections) async {
    if (sections.isEmpty || sections.length > 24) return;
    try {
      final data = utf8.encode(
        jsonEncode({
          'at': _now().millisecondsSinceEpoch,
          'sections': [
            for (final section in sections)
              {
                'title': section.title,
                'slides': section.slides,
                'path': section.morePath,
                'items': [
                  for (final m in section.items.take(30))
                    {
                      'id': m.id,
                      'title': m.title,
                      'authors': m.authors,
                      'intro': m.intro,
                      'cover': _publicCover(m.cover),
                    },
                ],
              },
          ],
        }),
      );
      if (data.length > _limit) return;
      final file = await _file();
      final temp = File('${file.path}.tmp');
      await temp.writeAsBytes(data);
      await temp.rename(file.path);
    } catch (_) {
      // 快取目錄可能在任何時刻被系統清除。
    }
  }

  static String _publicCover(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return '';
    }
    if (uri.hasQuery && !RegExp(r'^(?:v=)?[0-9]{1,16}$').hasMatch(uri.query)) {
      return '';
    }
    return uri.removeFragment().toString();
  }
}
