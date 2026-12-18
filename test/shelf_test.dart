import 'dart:convert';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/shelf_page.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Manga book(int id) => Manga(
  id: id,
  title: '星$id',
  authors: '風',
  alias: 'Moon$id',
  tags: const ['日常'],
);
ReadingProgress read(int id, [int stamp = 99]) => ReadingProgress(
  mangaId: id,
  chapterId: 44,
  chapterTitle: '第二話',
  page: 450,
  pageCount: 1000,
  updatedAt: stamp,
);

class _Catalog extends BilimangaApi {
  final calls = <int>[];
  @override
  Future<List<MangaChapter>> catalogChapters(int mangaId) async {
    calls.add(mangaId);
    throw StateError('offline');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MangaStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await MangaStore.load();
  });
  tearDown(() => store.dispose());

  Future<void> show(
    WidgetTester tester, {
    double scale = 1,
    double width = 360,
    _Catalog? api,
  }) async {
    final source = api ?? _Catalog();
    addTearDown(source.net.close);
    tester.view.physicalSize = Size(width, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MangaScope(
        api: source,
        store: store,
        images: MangaImages(source.net),
        child: MaterialApp(
          theme: mangaTheme(Brightness.dark),
          home: const ShelfPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('同時閱讀的收藏排序穩定，置頂持久化且不重排最近紀錄', () async {
    for (final id in [1, 2, 3]) {
      await store.addToShelf(book(id));
      await store.saveProgress(read(id));
    }
    await store.setPinned(1, true);
    await store.setPinned(8, true);
    final reload = await MangaStore.load();
    addTearDown(reload.dispose);
    expect(reload.isPinned(8), isFalse);
    expect(reload.sortedShelf().map((e) => e.id), [1, 3, 2]);
    expect(reload.recentManga.map((e) => e.id), [3, 2, 1]);
    await reload.setShelfSort('added');
    expect(reload.sortedShelf().map((e) => e.id), [1, 3, 2]);
    await reload.toggleShelf(book(1));
    await reload.addToShelf(book(1));
    expect(reload.isPinned(1), isFalse);
    expect(reload.progressOf(1)?.chapterId, 44);
    await reload.setPinned(3, true);
    await reload.setShelfSort('title');
    expect(reload.sortedShelf().map((e) => e.id), [3, 1, 2]);
  });

  test('無效置頂資料不影響舊版收藏', () async {
    SharedPreferences.setMockInitialValues({
      'manga.shelf.v1': jsonEncode([book(1), book(2)]),
      'manga.shelf.pins.v1': '[2,"bogus",3,null]',
    });
    final reload = await MangaStore.load();
    addTearDown(reload.dispose);
    expect(reload.sortedShelf().map((e) => e.id), [2, 1]);
    expect(reload.isPinned(3), isFalse);
  });

  test('復原單筆最近紀錄不覆蓋新閱讀，清空後不再回填', () async {
    for (final id in [1, 2, 3]) {
      await store.saveProgress(read(id), manga: book(id));
    }
    final undo = await store.removeRecent(2);
    final reload = await MangaStore.load();
    addTearDown(reload.dispose);
    expect(reload.recentManga.map((e) => e.id), [3, 1]);
    expect(reload.progressOf(2)?.page, 450);
    await store.saveProgress(read(1, 101), manga: book(1));
    await undo!();
    await undo();
    expect(store.recentManga.map((e) => e.id), [1, 3, 2]);
    final lateUndo = await store.removeRecent(2);
    await store.forgetReadingHistory();
    await lateUndo!();
    expect(store.recentManga, isEmpty);
  });

  testWidgets('未讀、合併查詢、長按置頂和從最近移除後復原', (tester) async {
    await store.addToShelf(book(1));
    await store.addToShelf(book(2));
    await store.saveProgress(read(2));
    await show(tester);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('未讀 1');
    expect(find.text('星2'), findsNothing);
    await tester.longPress(find.text('星1'));
    await tester.pumpAndSettle();
    await tap('置頂到書架');
    expect(store.isPinned(1), isTrue);
    await tap('收藏 2');
    await tester.tap(find.byTooltip('搜尋書架'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '風 ＭＯＯＮ２ 日常');
    await tester.pumpAndSettle();
    expect(find.text('星1'), findsNothing);
    expect(find.text('星2'), findsOneWidget);
    await tester.tap(find.byTooltip('關閉書架搜尋'));
    await tester.pumpAndSettle();
    await tap('最近 1');
    await tester.longPress(find.text('星2'));
    await tester.pumpAndSettle();
    await tap('從最近移除');
    expect(store.inShelf(2), isTrue);
    expect(store.progressOf(2)?.page, 450);
    expect(store.recentManga, isEmpty);
    await tap('復原');
    expect(store.recentManga.single.id, 2);
  });

  testWidgets('窄螢幕大字模式下可透過最近紀錄加入、續讀並在目錄失敗時重試', (tester) async {
    final api = _Catalog();
    await store.saveProgress(read(1), manga: book(1));
    await show(tester, width: 320, scale: 1.6, api: api);
    await tester.tap(find.text('最近 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切換列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入書架'));
    await tester.pumpAndSettle();
    expect(store.inShelf(1), isTrue);
    await tester.tap(find.byTooltip('續讀《星1》'));
    await tester.pumpAndSettle();
    expect(api.calls, [1]);
    expect(find.text('重試'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
