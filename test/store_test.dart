import 'dart:convert';

import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Manga _book(int id) => Manga(id: id, title: '書$id', cover: 'cover$id');
ReadingProgress _progress(int id, [int page = 321]) => ReadingProgress(
  mangaId: id,
  chapterId: id * 2,
  chapterTitle: '第 $id 話',
  page: page,
  pageCount: 1000,
  updatedAt: page,
  anchor: (index: 3, count: 10, offset: 0.12),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('an unfavorited title survives restart and clearing recent preserves continuation', () async {
    final store = await MangaStore.load();
    await store.saveProgress(_progress(7), manga: _book(7));
    expect(store.shelf, isEmpty);
    final restarted = await MangaStore.load();
    expect(restarted.recentManga.single.title, '書7');
    expect(restarted.recentManga.single.cover, 'cover7');
    expect(restarted.progressOf(7)?.anchor, _progress(7).anchor);
    await restarted.forgetReadingHistory();
    final reloaded = await MangaStore.load();
    expect(reloaded.recentManga, isEmpty);
    expect(reloaded.progressOf(7)?.page, 321);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('manga.recent.details.v1'), isFalse);
    expect(prefs.containsKey('manga.recent.v1'), isFalse);
  });

  test(
    'v1 recent IDs migrate even if the book is later removed from shelf',
    () async {
      SharedPreferences.setMockInitialValues({
        'manga.shelf.v1': jsonEncode([_book(5), _book(9)]),
        'manga.recent.v1': '[9,5,9]',
        'manga.progress.v1': jsonEncode({
          '9': _progress(9).toJson()..remove('anchor'),
        }),
      });
      final store = await MangaStore.load();
      await store.removeFromShelf(9);
      final reloaded = await MangaStore.load();
      expect(reloaded.shelf.single.id, 5);
      expect(reloaded.recentManga.map((m) => m.id), [9, 5]);
      expect(reloaded.progressOf(9)?.anchor, isNull);
      expect(reloaded.progressOf(9)?.chapterId, 18);
    },
  );

  test(
    'malformed entries do not hide later titles or their progress',
    () async {
      SharedPreferences.setMockInitialValues({
        'manga.shelf.v1': jsonEncode([
          _book(3),
          null,
          {'id': 'bad'},
          _book(7),
          _book(7),
        ]),
        'manga.recent.v1': '[7,3]',
        'manga.progress.v1': jsonEncode({
          '3': {'chapterId': 'bad'},
          '7': _progress(7).toJson()..remove('mangaId'),
        }),
        'manga.recent.details.v1': 'invalid',
      });
      final store = await MangaStore.load();
      expect(store.shelf.map((m) => m.id), [3, 7]);
      expect(store.progressOf(3), isNull);
      expect(store.progressOf(7)?.chapterId, 14);
      expect(store.recentManga.map((m) => m.id), [7, 3]);
    },
  );

  test(
    'recent metadata is capped, ordered, and not resaved on every page',
    () async {
      final store = await MangaStore.load();
      for (var id = 1; id <= 32; id++) {
        await store.saveProgress(_progress(id), manga: _book(id));
      }
      await store.saveProgress(_progress(4, 500), manga: _book(4));
      await store.saveProgress(_progress(4, 600));
      final reloaded = await MangaStore.load();
      expect(reloaded.recentManga.length, 30);
      expect(reloaded.recentManga.first.id, 4);
      expect(reloaded.recentManga[1].id, 32);
      expect(reloaded.recentManga.last.id, 3);
      expect(reloaded.progressOf(4)?.page, 600);
      expect(reloaded.progressOf(2)?.page, 321);
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('manga.recent.details.v1')!),
        hasLength(30),
      );
    },
  );

  test(
    'a pending write does not repopulate the recent list after clearing',
    () async {
      final store = await MangaStore.load();
      await Future.wait([
        store.saveProgress(_progress(8), manga: _book(8)),
        store.forgetReadingHistory(),
      ]);
      final reloaded = await MangaStore.load();
      expect(reloaded.recentManga, isEmpty);
      expect(reloaded.progressOf(8)?.page, 321);
    },
  );

  test(
    'the app theme listener ignores progress changes and repeated theme writes',
    () async {
      SharedPreferences.setMockInitialValues({'manga.settings.theme': 'dark'});
      final store = await MangaStore.load();
      final changes = <String>[];
      var notifications = 0;
      store.themeChanges.addListener(
        () => changes.add(store.themeChanges.value),
      );
      store.addListener(() => notifications++);
      expect(store.themeChanges.value, 'dark');
      await store.saveProgress(_progress(2));
      await store.setThemeMode('dark');
      await store.setThemeMode('light');
      await store.setThemeMode('light');
      expect(changes, ['light']);
      expect(notifications, 2);
      expect(store.themeMode, 'light');
      store.dispose();
    },
  );
}
