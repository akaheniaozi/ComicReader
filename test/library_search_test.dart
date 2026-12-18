import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/search.dart';
import 'package:bilimanga_reader/core/search_site.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/detail_page.dart';
import 'package:bilimanga_reader/ui/web_search_page.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'search_fake.dart';

class _Net extends Net {
  final paths = <String>[];
  @override
  Future<String> get(
    String path, {
    Map<String, String>? query,
    String? referer,
    bool mobile = true,
    int retries = 2,
    String? userAgent,
    Map<String, String>? extraHeaders,
  }) async {
    paths.add(path);
    return path.startsWith('/detail/')
        ? '<h1 class="book-title">星之歌</h1>'
        : '<a href="/read/2/13.html">序章</a>';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await SearchAssets.load();
  });
  late SearchTestPlatform browser;
  late MangaStore store;
  late _Net net;
  final input = find.byType(TextField);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await MangaStore.load();
    net = _Net();
    WebViewPlatform.instance = browser = SearchTestPlatform();
    await store.addToShelf(
      Manga(
        id: 1,
        title: '星空',
        alias: 'STARRY SKY',
        authors: '作者：小月',
        tags: ['科幻'],
      ),
    );
    await store.saveProgress(
      const ReadingProgress(
        mangaId: 2,
        chapterId: 13,
        chapterTitle: '序章',
        page: 500,
        pageCount: 1000,
        updatedAt: 1,
      ),
      manga: Manga(id: 2, title: '星之歌', alias: 'Song'),
    );
  });
  tearDown(() {
    store.dispose();
    net.close();
  });
  Future<void> show(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 595);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MangaScope(
        api: BilimangaApi(net: net),
        store: store,
        images: MangaImages(net),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(320, 595),
              textScaler: TextScaler.linear(1.65),
            ),
            child: WebSearchPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(input, '星');
    await tester.pumpAndSettle();
  }

  Future<SearchTestPage> search(WidgetTester tester) async {
    await show(tester);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    final page = browser.pages.single;
    page.finish();
    await tester.pump();
    return page;
  }

  testWidgets('發現書名簡繁精確命中直接開啟，回來仍可要求全站搜尋', (t) async {
    await show(t);
    final api = MangaScope.of(t.element(find.byType(WebSearchPage))).api;
    api.discovery.add([Manga(id: 22, title: '關於我在無意間被隔壁的天使', authors: '佐伯さん')]);
    const term = '关于我在无意间被隔壁的天使';
    await t.enterText(input, term);
    await t.pumpAndSettle();
    expect(find.text('書名符合 · 直接開啟'), findsOneWidget);
    expect(net.paths, isEmpty);
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(find.byType(MangaDetailPage), findsOneWidget);
    expect(browser.pages, isEmpty);
    expect(net.paths, contains('/detail/22.html'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.widget<TextField>(input).controller!.text, term);
    await t.tap(find.text('全站搜尋「$term」'));
    await t.pump();
    expect(browser.pages, hasLength(1));
    await t.tap(find.byTooltip('清除搜尋'));
    await t.pumpAndSettle();
  });
  testWidgets('不同作品同名不會自動跳轉', (t) async {
    await show(t);
    final api = MangaScope.of(t.element(find.byType(WebSearchPage))).api;
    api.discovery.add([Manga(id: 77, title: '星空')]);
    await t.enterText(input, '星空');
    await t.pumpAndSettle();
    expect(find.text('書名符合 · 直接開啟'), findsNothing);
    expect(find.widgetWithText(ListTile, '星空'), findsNWidgets(2));
    expect(browser.pages, isEmpty);
  });
  test('分類書目只保留最近 1200 部，清除後舊結果不可用', () {
    final catalog = DiscoveryIndex();
    catalog.add(List.generate(1201, (i) => Manga(id: i + 1, title: '書名$i')));
    expect(catalog.find('书名').length, 1200);
    expect(catalog.find('書名0'), isEmpty);
    catalog.clear();
    expect(catalog.find('书名'), isEmpty);
  });
  testWidgets('命中較多時可展開全部，從本機詳情回來仍保留原稿', (tester) async {
    for (final id in [3, 4, 5]) {
      await store.addToShelf(Manga(id: id, title: '星系$id'));
    }
    await show(tester);
    expect(find.text('星空'), findsNothing);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('星之歌'), findsNWidgets(2));
    await tester.tap(find.text('星之歌').last);
    await tester.pumpAndSettle();
    expect(find.byType(MangaDetailPage), findsOneWidget);
    expect(browser.pages, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '星');
  });

  test('書名、別名、作者、標籤混搜，重複的最近閱讀和收藏只顯示一次', () {
    final index = LibrarySearch([
      Manga(id: 1, title: '星空'),
      ...store.recentManga,
    ], store.shelf);
    expect(index.find('星').map((m) => m.id), [1, 2]);
    expect(index.find('星之歌').single.id, 2);
    expect(index.find('ｓＴａｒＲＹ　sky').single.id, 1);
    expect(index.find('星 小月 科幻').single.id, 1);
    expect(index.find('星 無關'), isEmpty);
    expect(index.find('  '), isEmpty);
  });
  testWidgets('本機聯想不載入網頁、封面或寫入歷史，點擊可直接開詳情，返回保留草稿', (tester) async {
    await show(tester);
    expect(find.text('星空'), findsOneWidget);
    expect(find.text('星之歌'), findsOneWidget);
    expect(find.byType(MangaCover), findsNothing);
    expect(net.paths, isEmpty);
    await tester.tap(find.text('星之歌'));
    await tester.pumpAndSettle();
    expect(find.byType(MangaDetailPage), findsOneWidget);
    expect(net.paths, contains('/detail/2.html'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '星');
    expect(browser.pages, isEmpty);
    expect((await SearchHistory.load()).items, isEmpty);
    await store.forgetReadingHistory();
    await tester.pumpAndSettle();
    expect(find.text('星之歌'), findsNothing);
  });
  testWidgets('驗證時查本機不打斷表單，修改關鍵字再返回不重送搜尋', (tester) async {
    final page = await search(tester);
    page.respond('{"view":"verify"}');
    await tester.pumpAndSettle();
    await tester.tap(find.text('本機 2'));
    await tester.pumpAndSettle();
    expect(find.text('星之歌'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('站點網頁'), findsOneWidget);
    page.respond('{"view":"results","items":[{"id":3,"title":"星海"}]}');
    await tester.pumpAndSettle();
    await tester.enterText(input, '其他詞');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('星海'), findsOneWidget);
    expect(page.submissions, 1);
    expect(browser.pages, hasLength(1));
    await store.rememberAccount('reader');
    await tester.pumpAndSettle();
    expect(find.text('星海'), findsNothing);
    expect(find.byType(WebViewWidget, skipOffstage: false), findsNothing);
  });
  testWidgets('載入與連線失敗時本機結果仍在，清除後可重新輸入', (tester) async {
    final page = await search(tester);
    expect(find.text('正在搜尋…'), findsOneWidget);
    expect(find.text('本機 2'), findsOneWidget);
    page.fail();
    await tester.pumpAndSettle();
    expect(find.text('搜尋暫時中斷'), findsOneWidget);
    expect(find.text('修改關鍵字'), findsOneWidget);
    expect(find.text('星之歌'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜尋'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
  });
}
