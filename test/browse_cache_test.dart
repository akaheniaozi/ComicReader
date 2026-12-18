import 'dart:async';
import 'dart:io';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/browse_cache.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/detail_page.dart';
import 'package:bilimanga_reader/ui/home_page.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Net extends Net {
  final calls = <String>[];
  late final detail = Completer<String>();
  Completer<String>? homepage;
  bool failHome = false;
  bool failCatalog = false;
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
    calls.add(path);
    if (path == '/detail/1.html') return detail.future;
    if (path == '/read/1/catalog' && failCatalog) {
      throw NetException('blocked', blocked: true);
    }
    if (path == '/') {
      if (failHome) throw NetException('暫時無法連線');
      if (homepage != null) return homepage!.future;
      return '<div class="module"><div class="module-title">最新</div><a href="/detail/1.html">更新</a></div>';
    }
    return '<a href="/read/1/9.html">第一話</a>';
  }
}

const detailHtml =
    '<h1 class="book-title">第一本</h1><a href="/detail/1/vol_1.html">上卷</a>';

void main() {
  late _Net net;
  final list = [
    MangaSection(
      title: '上次首頁',
      morePath: '/list',
      items: [Manga(id: 1, title: '樣本')],
    ),
  ];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    net = _Net();
  });
  tearDown(() => net.close());

  Future<void> show(WidgetTester tester, BilimangaApi api, Widget child) async {
    final store = await MangaStore.load();
    await tester.pumpWidget(
      MangaScope(
        api: api,
        store: store,
        images: MangaImages(net),
        child: MaterialApp(home: child),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  test('匿名首頁快取可過期，不存帶憑證的封面，損毀時退回網路', () async {
    final dir = await Directory.systemTemp.createTemp('home-preview-');
    addTearDown(() => dir.delete(recursive: true));
    var clock = DateTime.utc(2026);
    final cache = HomePreview(directory: dir, now: () => clock);
    expect(await cache.read(), isNull);
    await cache.save(list);
    expect((await cache.read())!.fresh, isTrue);
    clock = clock.add(const Duration(minutes: 3));
    expect((await cache.read())!.fresh, isFalse);
    clock = clock.add(const Duration(hours: 12));
    expect(await cache.read(), isNull);
    await cache.save([
      MangaSection(
        title: '測試',
        items: [
          Manga(
            id: 1,
            title: '書',
            cover: 'https://example.org/a?token=example',
          ),
        ],
      ),
    ]);
    expect((await cache.read())!.sections.single.items.single.cover, isEmpty);
    final file = (await dir.list().toList()).single as File;
    await file.writeAsString('{');
    expect(await cache.read(), isNull);
  });

  testWidgets('新鮮首頁直接顯示，手動刷新仍會請求', (tester) async {
    final api = BilimangaApi(net: net)
      ..prepareHome(
        Future.value((sections: list, fresh: true)),
        loggedIn: false,
      );
    await show(tester, api, const HomePage());
    await tester.pumpAndSettle();
    expect(find.text('上次首頁'), findsOneWidget);
    expect(net.calls, isEmpty);
    final refresh = tester.state<RefreshIndicatorState>(
      find.byType(RefreshIndicator),
    );
    unawaited(refresh.show());
    await tester.pumpAndSettle();
    expect(net.calls, ['/']);
    expect(find.text('最新'), findsOneWidget);
  });

  testWidgets('首頁掛載前已開始更新，慢網路不阻塞舊快照', (tester) async {
    final response = net.homepage = Completer<String>();
    final api = BilimangaApi(net: net)
      ..prepareHome(
        Future.value((sections: list, fresh: false)),
        loggedIn: false,
      );
    await tester.pump();
    expect(net.calls, ['/']);
    await show(tester, api, const HomePage());
    expect(find.text('上次首頁'), findsOneWidget);
    response.complete(
      '<div class="module"><div class="module-title">最新</div><a href="/detail/1.html">更新</a></div>',
    );
    await tester.pumpAndSettle();
    expect(net.calls, ['/']);
    expect(find.text('最新'), findsOneWidget);
  });

  testWidgets('冷啟動無快照只發一次請求，首頁掛載前失敗仍可重試', (tester) async {
    net.failHome = true;
    final api = BilimangaApi(net: net)
      ..prepareHome(Future.value(null), loggedIn: false);
    await tester.pump();
    expect(net.calls, ['/']);
    await show(tester, api, const HomePage());
    expect(find.text('重試'), findsOneWidget);
    expect(net.calls, ['/']);
    net.failHome = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(net.calls, ['/', '/']);
    expect(find.text('最新'), findsOneWidget);
  });

  testWidgets('已登入啟動不等待或採用匿名快照', (tester) async {
    SharedPreferences.setMockInitialValues({'manga.account.v1': 'reader'});
    final preview = Completer<HomeSnapshot?>();
    final api = BilimangaApi(net: net)
      ..prepareHome(preview.future, loggedIn: true);
    expect(net.calls, ['/']);
    await show(tester, api, const HomePage());
    preview.complete((sections: list, fresh: true));
    await tester.pumpAndSettle();
    expect(find.text('上次首頁'), findsNothing);
    expect(find.text('最新'), findsOneWidget);
    expect(net.calls, ['/']);
  });

  testWidgets('載入時切換會話會捨棄舊回應，使用新身分刷新一次', (tester) async {
    final response = net.homepage = Completer<String>();
    final api = BilimangaApi(net: net)
      ..prepareHome(Future.value(null), loggedIn: false);
    await show(tester, api, const HomePage());
    final scope = tester.widget<MangaScope>(find.byType(MangaScope));
    await scope.store.rememberAccount('reader');
    net.homepage = null;
    response.complete(
      '<div class="module"><div class="module-title">舊回應</div><a href="/detail/1.html">舊</a></div>',
    );
    await tester.pumpAndSettle();
    expect(net.calls, ['/', '/']);
    expect(find.text('舊回應'), findsNothing);
    expect(find.text('最新'), findsOneWidget);
  });

  testWidgets('詳情沒有回來前目錄已可使用', (tester) async {
    final api = BilimangaApi(net: net);
    late List<String> firstFrame;
    tester.binding.addPostFrameCallback((_) => firstFrame = [...net.calls]);
    await show(tester, api, MangaDetailPage(manga: Manga(id: 1, title: '標題')));
    expect(firstFrame, ['/detail/1.html', '/read/1/catalog']);
    expect(net.calls, ['/detail/1.html', '/read/1/catalog']);
    expect(net.detail.isCompleted, isFalse);
    expect(find.text('開始閱讀'), findsOneWidget);
    net.detail.complete(detailHtml);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('第一本'), findsOneWidget);
    expect(net.calls.last, '/detail/1/vol_1.html');
  });

  test('同書重開不重發詳情、快速目錄及分卷請求，刷新和登出失效', () async {
    final api = BilimangaApi(net: net);
    final first = api.detail(1);
    final second = api.detail(1);
    net.detail.complete(detailHtml);
    expect(identical(await first, await second), isTrue);
    for (var i = 0; i < 2; i++) {
      final quick = await api.catalogChapters(1);
      final chapters = await api.allChapters(
        await api.detail(1),
        catalog: quick,
      );
      expect(chapters.single.volume, '上卷');
    }
    expect(net.calls.length, 3);
    api.refreshBook(1);
    await api.catalogChapters(1);
    expect(net.calls.length, 4);
    await api.logout();
    await api.detail(1);
    expect(net.calls.length, 6);
  });

  test('請求失敗不會阻止下一次目錄重試', () async {
    final api = BilimangaApi(net: net);
    net.failCatalog = true;
    await expectLater(api.catalogChapters(1), throwsA(isA<NetException>()));
    net.failCatalog = false;
    expect((await api.catalogChapters(1)).single.id, 9);
    expect(net.calls.length, 2);
  });

  test('續讀限同書同話且頁數一致，過期後不可重用', () {
    var now = DateTime.utc(2026);
    final cache = BookCache(now: () => now);
    final book = cache.forBook(1);
    book.lastChapter = const ChapterPages(
      mangaId: 1,
      chapterId: 2,
      title: '首話',
      images: ['a', 'b'],
    );
    ReadingProgress position(int id, int count) => ReadingProgress(
      mangaId: id,
      chapterId: 2,
      chapterTitle: '首話',
      page: 0,
      pageCount: 1000,
      updatedAt: 1,
      anchor: (index: 0, offset: 0.0, count: count),
    );
    expect(book.resume(2, position(1, 2)), isNotNull);
    expect(book.resume(1, position(1, 2)), isNull);
    expect(book.resume(2, position(3, 2)), isNull);
    expect(book.resume(2, position(1, 3)), isNull);
    expect(book.resume(2, null), isNull);
    now = now.add(const Duration(minutes: 3));
    expect(cache.forBook(1).lastChapter, isNull);
  });
}
