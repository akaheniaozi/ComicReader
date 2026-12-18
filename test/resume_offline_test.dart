import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/home_page.dart';
import 'package:bilimanga_reader/ui/reader_controls.dart';
import 'package:bilimanga_reader/ui/resume_reading.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final book = Manga(id: 10, title: '星河與月亮');
const position = ReadingProgress(
  mangaId: 10,
  chapterId: 8,
  chapterTitle: '舊雨',
  page: 500,
  pageCount: 1000,
  updatedAt: 100,
  anchor: (index: 1, count: 3, offset: .3),
);

class _Api extends BilimangaApi {
  late final loading = Completer<List<MangaSection>>();
  int details = 0;
  int volumes = 0;
  bool blocked = false;
  Completer<void>? waitCatalog;

  @override
  Future<List<MangaSection>> home() => loading.future;

  @override
  Future<List<MangaChapter>> catalogChapters(int mangaId) async {
    await waitCatalog?.future;
    if (blocked) throw NetException('驗證', blocked: true);
    return const [MangaChapter(id: 3, title: '三')];
  }

  @override
  Future<Manga> detail(int id) async {
    details++;
    return book.copyWith(
      volumes: const [MangaVolume(index: 1, label: '一', path: '/1')],
    );
  }

  @override
  Future<List<MangaChapter>> allChapters(
    Manga manga, {
    List<MangaChapter>? catalog,
    bool Function()? cancelled,
    void Function()? onIncomplete,
  }) async {
    volumes++;
    return const [
      MangaChapter(id: 3, title: '三'),
      MangaChapter(id: 8, title: '八'),
    ];
  }
}

class _PreviewImages extends MangaImages {
  _PreviewImages(super.net);
  int reads = 0;

  @override
  Future<Uint8List?> previewGuestPage(
    int book,
    int chapter,
    int count,
    int index,
  ) async {
    expect([book, chapter, count, index], [10, 8, 3, 1]);
    reads++;
    return base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
  }
}

void main() {
  late _Api api;
  late MangaStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    store = await MangaStore.load();
  });
  tearDown(() {
    api.net.close();
    store.dispose();
  });

  test('快取清單只存雜湊，不下載缺頁，冷啟動與清理後狀態正確', () async {
    final dir = await Directory.systemTemp.createTemp('comic-book-');
    addTearDown(() async => dir.delete(recursive: true));
    const urls = [
      'https://example.org/a?token=x',
      'https://example.org/b',
      'https://example.org/c',
    ];
    final name = sha256.convert(utf8.encode('page:${urls.last}'));
    await File('${dir.path}/v4_$name.img')
        .writeAsBytes([255, 216, 255, 5, 255, 217]);
    final cache = MangaImages(api.net, cacheDirectory: dir);
    await cache.init();
    await cache.indexGuestChapter(10, 8, urls);
    final json = File('${dir.path}/guest-chapters.json');
    final raw = await json.readAsString();
    expect(raw, isNot(contains('example.org')));
    expect(raw, isNot(contains('token')));
    final second = MangaImages(api.net, cacheDirectory: dir);
    await second.init();
    final chapter = (await second.cachedChapters()).single;
    expect(chapter.available, [2]);
    expect(chapter.total, 3);
    expect(await second.previewGuestPage(11, 8, 3, 2), isNull);
    expect(await second.previewGuestPage(10, 9, 3, 2), isNull);
    expect(await second.previewGuestPage(10, 8, 4, 2), isNull);
    expect(await second.previewGuestPage(10, 8, 3, 0), isNull);
    final bytes = await second.previewGuestPage(10, 8, 3, 2);
    expect(bytes, isNotNull);
    expect(await second.cachedPage(urls.last), same(bytes));
    expect(await second.readOffline(chapter, 0), isNull);
    expect(await second.readOffline(chapter, 2), isNotNull);
    await second.clearCache();
    expect(await second.cachedChapters(), isEmpty);
    expect(await second.readOffline(chapter, 2), isNull);
    expect(await json.exists(), isFalse);
    await json.writeAsString('[[1,2,["../file"]]]');
    expect(await second.cachedChapters(), isEmpty);
    await json.writeAsString('not valid');
    expect(await second.cachedChapters(), isEmpty);
    await second.forgetChapterIndex();
    expect(await json.exists(), isFalse);
  });

  test('快速目錄有對應章節就直接打開，缺話再補分卷，不誤跳', () async {
    Future<ReadingTarget?> findChapter(int id) =>
        resolveChapter(api, book, id, cancelled: () => false);
    expect((await findChapter(3))?.index, 0);
    expect(api.details, 0);
    expect((await findChapter(8))?.index, 1);
    expect(api.volumes, 1);
    expect(await findChapter(90), isNull);
    expect(await resolveChapter(api, book, 8, cancelled: () => true), isNull);
    expect(api.details, 2);
    api.blocked = true;
    await expectLater(findChapter(3), throwsA(isA<NetException>()));
    expect(api.details, 2);
  });

  Widget app(Widget home) => MangaScope(
    api: api,
    store: store,
    images: MangaImages(api.net),
    child: MaterialApp(theme: mangaTheme(Brightness.dark), home: home),
  );

  for (final switchAccount in [true, false]) {
    testWidgets('先顯示本機頁面，${switchAccount ? '切換帳號' : '目錄出錯'}時收起，不改寫進度', (
      tester,
    ) async {
      final images = _PreviewImages(api.net);
      api.waitCatalog = Completer<void>();
      await store.saveProgress(position, manga: book);
      await tester.pumpWidget(
        MangaScope(
          api: api,
          store: store,
          images: images,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => resumeReading(context, book),
                  child: const Text('繼續'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('繼續'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      final label = find.textContaining('第 2 頁快取預覽');
      expect(label, findsOneWidget);
      expect(images.reads, 1);
      if (switchAccount) {
        await store.rememberAccount('test');
        await tester.pump();
        expect(label, findsNothing);
      }
      api.blocked = !switchAccount;
      api.waitCatalog!.complete();
      await tester.pumpAndSettle();
      expect(label, findsNothing);
      expect(find.text('重試'), findsOneWidget);
      expect(store.progressOf(book.id), same(position));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('慢網路仍顯示上次閱讀，無快取可返回，清除最近後隱藏', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await store.saveProgress(position, manga: book);
    await tester.pumpWidget(app(const HomePage()));
    await tester.pump();
    expect(find.text(book.title), findsOneWidget);
    expect(find.text('2/3 頁'), findsOneWidget);
    api.loading.complete([]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('離線重讀'));
    await tester.pumpAndSettle();
    expect(find.textContaining('還沒有可重讀'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await store.forgetReadingHistory();
    await tester.pumpAndSettle();
    expect(find.text(book.title), findsNothing);
    expect(store.progressOf(book.id)?.chapterId, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets('閱讀設定即時預覽，關閉後保留，禁止橫滑但不影響工具列', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final switched = <int>[];
    final progress = ValueNotifier(.35);
    addTearDown(progress.dispose);
    await tester.pumpWidget(
      app(
        ReaderControls(
          title: '書名',
          chapterTitle: '第一話',
          chapters: const [
            MangaChapter(id: 1, title: '一'),
            MangaChapter(id: 2, title: '二'),
          ],
          index: 0,
          imageCount: 5,
          progress: progress,
          onChapter: switched.add,
          onSwitchMode: () {},
          child: const ColoredBox(color: Colors.white),
        ),
      ),
    );
    await tester.tapAt(const Offset(130, 180));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('閱讀設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Slider).first);
    await tester.tap(find.text('左右滑動換話'));
    await tester.pumpAndSettle();
    expect(store.readingPreferences.swipe, isFalse);
    expect(store.readingPreferences.dim, greaterThan(0));
    await tester.tapAt(const Offset(120, 42));
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(280, 200), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(switched, isEmpty);
    final reloaded = await MangaStore.load();
    expect(reloaded.readingPreferences.dim, store.readingPreferences.dim);
    expect(reloaded.readingPreferences.swipe, isFalse);
    reloaded.dispose();
    expect(tester.takeException(), isNull);
  });
}
