import 'dart:io';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/main.dart';
import 'package:bilimanga_reader/ui/detail_page.dart';
import 'package:bilimanga_reader/ui/list_page.dart';
import 'package:bilimanga_reader/ui/profile_page.dart';
import 'package:bilimanga_reader/ui/shelf_page.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:bilimanga_reader/ui/web_search_page.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final book = Manga(id: 7, title: '星之旅', alias: 'Star Route', authors: '小林');
final other = Manga(id: 8, title: '樹下', authors: '林一');
const saved = ReadingProgress(
  mangaId: 7,
  chapterId: 99,
  chapterTitle: '舊版',
  page: 400,
  pageCount: 1000,
  updatedAt: 10,
);

class TestApi extends BilimangaApi {
  int pageCalls = 0;
  int catalogCalls = 0;
  bool empty = false;
  @override
  Future<List<MangaSection>> home() async => [
    MangaSection(title: '新作', slides: true, items: [book, other]),
    MangaSection(
      title: '更新',
      items: List.generate(120, (i) => Manga(id: i + 1, title: '漫畫 $i')),
    ),
  ];

  @override
  Future<Manga> detail(int id) async => book;

  @override
  Future<List<MangaChapter>> catalogChapters(int mangaId) async {
    catalogCalls++;
    return empty
        ? []
        : const [
            MangaChapter(id: 1, title: '第1話', volume: '上卷'),
            MangaChapter(id: 2, title: '第2話', volume: '上卷'),
            MangaChapter(id: 3, title: '第3話', volume: '下卷'),
          ];
  }

  @override
  Future<MangaListPage> listPage(String path) async {
    pageCalls++;
    if (path == '/a') return MangaListPage(items: [book], nextPath: '/b');
    return MangaListPage(
      items: [book, other],
      nextPath: 'https://www.bilimanga.net/a#top',
    );
  }
}

void main() {
  late MangaStore store;
  late TestApi api;
  late MangaImages images;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await MangaStore.load();
    api = TestApi();
    images = MangaImages(api.net);
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MangaScope(
        api: api,
        store: store,
        images: images,
        child: MaterialApp(theme: mangaTheme(Brightness.light), home: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [320.0, 360.0]) {
    testWidgets('手機 ${width.toInt()} 的書名、說明與導覽字級可讀，系統字級放大後不溢出', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 740);
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await store.setThemeMode(width == 320 ? 'light' : 'dark');
      await store.addToShelf(book);
      await store.saveProgress(saved, manga: book);
      await tester.pumpWidget(MangaApp(api: api, store: store, images: images));
      await tester.pumpAndSettle();
      final theme = Theme.of(tester.element(find.byType(NavigationBar)));
      expect(
        theme.navigationBarTheme.labelTextStyle?.resolve({})?.fontSize,
        greaterThanOrEqualTo(14),
      );
      for (final scale in [1.0, 1.6, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        final caption = find.byType(BookCaption).first;
        final title = find.descendant(
          of: caption,
          matching: find.text(book.title),
        );
        final author = find.descendant(
          of: caption,
          matching: find.text(book.authors),
        );
        expect(
          tester.widget<Text>(title).style!.fontSize,
          greaterThanOrEqualTo(15),
        );
        expect(
          tester.widget<Text>(author).style!.fontSize,
          greaterThanOrEqualTo(14),
        );
        expect(
          tester.getRect(author).top,
          greaterThan(tester.getRect(title).bottom),
        );
        expect(
          tester.getRect(author).bottom,
          lessThanOrEqualTo(tester.getRect(caption).bottom),
        );
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.text('書架').last);
      await tester.pumpAndSettle();
      expect(find.text(book.title), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('我的：常用入口、偏好設定與清理確認', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(384, 840);
    addTearDown(t.view.reset);
    await store.addToShelf(book);
    await store.saveProgress(saved, manga: book);
    await show(t, const ProfilePage());
    expect(find.textContaining('書架 1 部'), findsOneWidget);
    expect(find.text('下載管理').hitTestable(), findsOneWidget);
    expect(find.text('離線重讀'), findsOneWidget);
    Future<void> tap(String text) async {
      await t.ensureVisible(find.text(text).last);
      await t.pumpAndSettle();
      await t.tap(find.text(text).last);
      await t.pumpAndSettle();
    }

    await tap('最近閱讀');
    expect(find.text(book.title), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap('外觀主題');
    await tap('深色');
    expect(store.themeMode, 'dark');
    await tap('預設閱讀器');
    await tap('網頁閱讀器');
    expect(store.readerMode, 'web');
    await tap('清空');
    expect(find.text('清空圖片快取？'), findsOneWidget);
    await tap('取消');
    await tap('清除最近閱讀');
    await tap('取消');
    expect(store.recentManga.single.id, book.id);
    await t.tap(find.byTooltip('關於漫畫庫'));
    await t.pumpAndSettle();
    final version = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((s) => s.startsWith('version:'))
        .split(' ')
        .last
        .split('+')
        .first;
    expect(find.text('漫畫庫 v$version'), findsOneWidget);
    expect(find.text('圖片診斷'), findsOneWidget);
  });

  testWidgets('我的：窄屏大字能瀏覽所有群組，登入後可管理帳號', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    await store.rememberAccount('網站會員');
    await show(t, const ProfilePage());
    expect(find.text('管理帳號'), findsOneWidget);
    expect(find.text('離線重讀'), findsNothing);
    await t.scrollUntilVisible(find.text('清除最近閱讀'), 240);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('頂部搜尋、帳號面板及簡繁偏好', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    await store.rememberAccount('小貓');
    await t.pumpWidget(MangaApp(api: api, store: store, images: images));
    await t.pumpAndSettle();
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    expect(
      t.getCenter(find.byTooltip('帳號')).dx,
      greaterThan(t.getCenter(find.byTooltip('搜尋')).dx),
    );
    await t.tap(find.byTooltip('帳號'));
    await t.pumpAndSettle();
    expect(find.text('小貓'), findsOneWidget);
    expect(find.text('登出'), findsOneWidget);
    await t.tap(find.text('介面語言'));
    await t.pumpAndSettle();
    await t.tap(find.text('简体中文'));
    await t.pumpAndSettle();
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('搜索漫画或作者'), findsOneWidget);
    expect((await MangaStore.load()).simplified.value, isTrue);
    await t.tap(find.byTooltip('搜索'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '貓');
    await t.pump();
    expect(find.text('貓'), findsWidgets);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('账号'));
    await t.pumpAndSettle();
    expect(find.text('小貓'), findsOneWidget);
    await t.tap(find.text('界面语言'));
    await t.pumpAndSettle();
    await t.tap(find.text('繁體中文'));
    await t.pumpAndSettle();
    expect(find.text('下載'), findsOneWidget);
  });
  testWidgets('首頁按需建構，分頁延後建立並保留搜尋字串', (tester) async {
    await tester.pumpWidget(MangaApp(api: api, store: store, images: images));
    await tester.pumpAndSettle();
    for (final type in [ShelfPage, WebSearchPage, ProfilePage]) {
      expect(find.byType(type, skipOffstage: false), findsNothing);
    }
    expect(
      find.byType(MangaTile, skipOffstage: false).evaluate().length,
      lessThan(25),
    );
    await tester.tap(find.byTooltip('搜尋').first);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '星');
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜尋').first);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '星',
    );
  });

  testWidgets('詳情瀏覽不收藏，倒序時卷名仍在話前，可篩選章節', (tester) async {
    tester.view.physicalSize = const Size(420, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, MangaDetailPage(manga: book));
    expect(store.shelf, isEmpty);
    expect(api.catalogCalls, 1);
    await tester.tap(find.byTooltip('加入書架'));
    await tester.pumpAndSettle();
    expect(store.inShelf(7), isTrue);
    await tester.tap(find.byTooltip('移出書架'));
    await tester.pumpAndSettle();
    expect(store.shelf, isEmpty);
    await tester.tap(find.text('正序'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('下卷')).dy,
      lessThan(tester.getTopLeft(find.text('第3話')).dy),
    );
    expect(
      tester.getTopLeft(find.text('第3話')).dy,
      lessThan(tester.getTopLeft(find.text('上卷')).dy),
    );
    await tester.tap(find.byTooltip('搜尋章節'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2');
    await tester.pumpAndSettle();
    expect(find.text('第2話'), findsOneWidget);
    expect(find.text('第3話'), findsNothing);
  });

  testWidgets('目錄為空可重試，舊章節缺失不誤跳至第一話', (tester) async {
    await store.saveProgress(saved, manga: book);
    api.empty = true;
    await show(tester, MangaDetailPage(manga: book));
    expect(find.text('重試目錄'), findsOneWidget);
    api.empty = false;
    await tester.tap(find.text('重試目錄'));
    await tester.pumpAndSettle();
    expect(api.catalogCalls, 2);
    await tester.tap(find.text('續讀 · 舊版'));
    await tester.pumpAndSettle();
    expect(find.textContaining('找不到上次'), findsOneWidget);
    expect(store.progressOf(7)?.chapterId, 99);
  });

  testWidgets('書架可按作者與別名篩選，移除收藏後可從最近找到', (tester) async {
    await store.addToShelf(book);
    await store.addToShelf(other);
    await store.saveProgress(saved, manga: book);
    await show(tester, const ShelfPage());
    await tester.tap(find.byTooltip('搜尋書架'));
    await tester.pumpAndSettle();
    for (final term in ['star', '小林']) {
      await tester.enterText(find.byType(TextField), term);
      await tester.pumpAndSettle();
      expect(find.text(book.title), findsOneWidget);
      expect(find.text(other.title), findsNothing);
    }
    await tester.tap(find.byTooltip('關閉書架搜尋'));
    await tester.pumpAndSettle();
    await store.removeFromShelf(7);
    await tester.pumpAndSettle();
    expect(find.text(book.title), findsNothing);
    await tester.tap(find.text('最近 1'));
    await tester.pumpAndSettle();
    expect(find.text(book.title), findsOneWidget);
  });

  testWidgets('短分頁可以手動繼續，去重並截斷循環網址', (tester) async {
    await show(tester, MangaListPageView(api: api, path: '/a', title: '測試'));
    await tester.tap(find.text('載入下一頁'));
    await tester.pumpAndSettle();
    expect(find.text(book.title), findsOneWidget);
    expect(find.text(other.title), findsOneWidget);
    expect(find.text('載入下一頁'), findsNothing);
    expect(api.pageCalls, 2);
  });

  testWidgets('窄螢幕、大字體與深色下的書架、設定和最近閱讀清除', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await store.setThemeMode('dark');
    await store.addToShelf(book);
    await store.saveProgress(saved, manga: book);
    await tester.pumpWidget(MangaApp(api: api, store: store, images: images));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('書架').last);
    await tester.pumpAndSettle();
    expect(find.text('星之旅'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.byType(ShelfPage))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.byTooltip('帳號'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    final clear = find.text('清除最近閱讀');
    await tester.scrollUntilVisible(
      clear,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.recentManga, isNotEmpty);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(store.recentManga, isEmpty);
    expect(store.inShelf(7), isTrue);
    expect(store.progressOf(7)?.chapterId, 99);
  });
}
