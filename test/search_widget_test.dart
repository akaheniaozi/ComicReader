import 'dart:io';

import 'package:bilimanga_reader/core/catalog_index.dart';
import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/search.dart';
import 'package:bilimanga_reader/core/search_site.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/web_search_page.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'search_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await SearchAssets.load();
  });

  Future<void> showSearch(
    WidgetTester tester, {
    bool dark = false,
    CatalogIndex? catalog,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final net = Net();
    final store = await MangaStore.load();
    addTearDown(net.close);
    addTearDown(store.dispose);
    await store.addToShelf(Manga(id: 1, title: '天空之城', authors: '宮崎駿'));
    final history = await SearchHistory.load();
    await history.record('天空之鏡');
    await history.record('最近的漫畫');
    await tester.pumpWidget(
      MangaScope(
        api: BilimangaApi(net: net, catalog: catalog),
        images: MangaImages(net),
        store: store,
        child: MaterialApp(
          theme: mangaTheme(dark ? Brightness.dark : Brightness.light),
          home: const WebSearchPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('公開書目查作者、同名和無命中時都不自動提交站點表單', (t) async {
    final browser = SearchTestPlatform();
    WebViewPlatform.instance = browser;
    final catalog = CatalogIndex()
      ..data = CatalogData.decode(
        File('assets/catalog.json').readAsStringSync(),
        null,
      );
    await showSearch(t, catalog: catalog);
    expect(find.text('本機書目 · 1588 部'), findsOneWidget);
    final input = find.byType(TextField);
    await t.enterText(input, '深夜心频率');
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(MangaImage), findsNothing);
    await t.pump(const Duration(milliseconds: 50));
    expect(
      t.widget<MangaImage>(find.byType(MangaImage)).url,
      'https://www.bilimanga.net/files/cartoon/image/1/1799/1799s.jpg',
    );
    await t.enterText(input, '荒木飞吕彦');
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(MangaImage),
      ),
      findsWidgets,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(input, '不存在的測試詞XYZ123');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(browser.pages, isEmpty);
    await t.tap(find.textContaining('全站搜尋「'));
    await t.pump();
    expect(browser.pages, hasLength(1));
    await t.tap(find.byTooltip('清除搜尋'));
    await t.pumpAndSettle();
  });
  for (final dark in [true, false]) {
    testWidgets('間隔提示保留輸入、倒數與取消 $dark', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 600);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final browser = SearchTestPlatform();
      WebViewPlatform.instance = browser;
      await showSearch(t, dark: dark);
      await t.enterText(find.byType(TextField), '關於我在無意間被隔壁的天使');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pump();
      final page = browser.pages.single;
      page.finish();
      await t.pump();
      page.respond('{"view":"limited"}');
      await t.pump();
      expect(find.text('請稍候再搜尋'), findsOneWidget);
      expect(find.text('站點網頁'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      if (dark) {
        await t.tap(find.textContaining('預約重試'));
        await t.pump();
        await t.tap(find.text('取消搜尋'));
      } else {
        await t.pump(const Duration(seconds: 6));
        expect(find.text('可以重新搜尋了'), findsOneWidget);
        await t.tap(find.text('修改關鍵字'));
      }
      await t.pump(const Duration(seconds: 8));
      expect(browser.pages, hasLength(1));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '關於我在無意間被隔壁的天使',
      );
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'typing, filling and clearing are local and never submit a search',
    (tester) async {
      await showSearch(tester);
      expect(find.text('最近搜尋'), findsOneWidget);
      expect(find.byType(WebViewWidget, skipOffstage: false), findsNothing);
      final input = find.byType(TextField);
      await tester.enterText(input, '天空');
      await tester.pumpAndSettle();
      expect(find.text('搜尋「天空」'), findsOneWidget);
      expect(find.text('天空之城'), findsOneWidget);
      expect(find.text('天空之鏡'), findsOneWidget);
      await tester.tap(find.byTooltip('填入關鍵字').first);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, '天空之鏡');
      await tester.tap(find.byTooltip('清除搜尋'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(input).controller!.text, isEmpty);
      await tester.enterText(input, '宮崎');
      await tester.pumpAndSettle();
      expect(find.text('宮崎駿'), findsOneWidget);
      expect(find.byType(WebViewWidget, skipOffstage: false), findsNothing);
      expect((await SearchHistory.load()).items, ['最近的漫畫', '天空之鏡']);
    },
  );

  testWidgets('delete one recent term and confirm or cancel clearing history', (
    tester,
  ) async {
    await showSearch(tester, dark: true);
    await tester.tap(find.byTooltip('刪除「天空之鏡」'));
    await tester.pumpAndSettle();
    expect((await SearchHistory.load()).items, ['最近的漫畫']);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('最近的漫畫'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('清空')),
    );
    await tester.pumpAndSettle();
    expect(find.text('找一部漫畫'), findsOneWidget);
    expect(find.text('熱門'), findsOneWidget);
    expect((await SearchHistory.load()).items, isEmpty);
  });

  testWidgets(
    'verification, shelf filter and web toggle use one search on a narrow screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final browser = SearchTestPlatform();
      WebViewPlatform.instance = browser;
      await showSearch(tester, dark: true);
      await tester.enterText(find.byType(TextField), ' 天空 ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      final page = browser.pages.single;
      page.finish();
      await tester.pump();
      page.respond('{"view":"verify"}');
      await tester.pumpAndSettle();
      expect(find.text('站點網頁'), findsOneWidget);
      expect(find.text('沒有結果'), findsNothing);
      expect(page.appearance, endsWith("('dark')"));
      page.respond(
        '{"view":"results","items":['
        '{"id":1,"title":"天空之城","status":"已完結"},'
        '{"id":2,"title":"天空之鏡","status":"連載中"}]}',
      );
      await tester.pumpAndSettle();
      expect(find.byType(MangaTile), findsNWidgets(2));
      await tester.tap(find.byTooltip('篩選本頁'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<SearchFilter>, '已收藏'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MangaTile), findsOneWidget);
      expect(find.text('天空之城'), findsOneWidget);
      await tester.tap(find.text('看網頁結果'));
      await tester.pumpAndSettle();
      expect(find.text('站點網頁'), findsOneWidget);
      await tester.tap(find.text('回列表'));
      await tester.pumpAndSettle();
      expect(find.byType(MangaTile), findsOneWidget);
      expect(browser.pages, hasLength(1));
      expect(page.submissions, 1);
      expect((await SearchHistory.load()).items.first, '天空');
      await tester.tap(find.byTooltip('重新搜尋'));
      await tester.pump();
      expect(find.text('取消搜尋'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(browser.pages, hasLength(2));
      await tester.tap(find.byTooltip('清除搜尋'));
      await tester.pumpAndSettle();
    },
  );
}
