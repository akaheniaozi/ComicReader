import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/chapter_download.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/reading_preferences.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/image_reader_page.dart';
import 'package:bilimanga_reader/ui/reader_catalog.dart';
import 'package:bilimanga_reader/ui/reading_preferences_sheet.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('話號只出現一次，保留番外與原來話名', () {
    expect(chapterLabel('#１ 聽友暱稱'), '第1話  聽友暱稱');
    expect(chapterLabel('＃ 23  特別篇'), '第23話  特別篇');
    expect(chapterLabel('番外篇'), '番外篇');
    expect(chapterLabel('第16話'), '第16話');
  });

  test('舊設定不丟失，新設定重啟後保留', () async {
    SharedPreferences.setMockInitialValues({
      'manga.view.v1': <String>['17', '5', 'false'],
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = ReadingPreferences(prefs);
    expect(settings.mode, TurnMode.scroll);
    settings.preview(mode: TurnMode.reverse, gap: 8, counter: true);
    expect(settings.depth, 8);
    settings.preview(volume: true, reverseVolume: true, depth: 12);
    await settings.save();
    final saved = ReadingPreferences(prefs);
    expect(saved.volume && saved.reverseVolume, isTrue);
    expect(saved.depth, 12);
    expect(
      [
        saved.dim,
        saved.warm,
        saved.swipe,
        saved.mode,
        saved.gap,
        saved.counter,
      ],
      [17, 5, false, TurnMode.reverse, 8, true],
    );
  });

  for (final mode in TurnMode.values) {
    testWidgets('末頁再次翻頁直達下一話，短拖和雙指不觸發 $mode', (t) async {
      SharedPreferences.setMockInitialValues({});
      final store = await MangaStore.load();
      final api = BilimangaApi();
      addTearDown(api.net.close);
      addTearDown(store.dispose);
      store.readingPreferences.preview(mode: mode);
      int calls = 0;
      final axis = switch (mode) {
        TurnMode.forward => const Offset(-1, 0),
        TurnMode.reverse => const Offset(1, 0),
        TurnMode.scroll => const Offset(0, -1),
      };
      Future<void> mount(int count) async {
        await t.pumpWidget(
          MangaScope(
            api: api,
            store: store,
            images: MangaImages(api.net),
            child: MaterialApp(
              home: Scaffold(
                body: ReaderPageStrip(
                  key: ValueKey(count),
                  anchor: (index: 0, count: count, offset: 0),
                  pageBuilder: (i, shown, current) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (current()) shown();
                    });
                    return SizedBox(height: 600, child: Text('page$i'));
                  },
                  onPosition: (_, _) {},
                  onNextChapter: () => calls++,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> drag(double distance) async {
        await t.dragFrom(const Offset(400, 300), axis * distance);
        await t.pumpAndSettle();
      }

      await mount(2);
      await drag(660);
      expect(calls, 0);
      await drag(45);
      expect(calls, 0);
      final a = await t.startGesture(const Offset(400, 300), pointer: 3);
      final b = await t.startGesture(const Offset(410, 310), pointer: 4);
      await a.moveBy(axis * 160);
      await b.up();
      await a.up();
      await t.pumpAndSettle();
      expect(calls, 0);
      await drag(220);
      expect(calls, 1);
      await mount(1);
      await drag(220);
      expect(calls, 2);
    });
  }
  for (final direction in [TurnMode.forward, TurnMode.reverse]) {
    testWidgets('音量按鍵、反轉與短頁居中 $direction', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await MangaStore.load();
      final api = BilimangaApi();
      addTearDown(api.net.close);
      addTearDown(store.dispose);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final prefs = store.readingPreferences;
      expect(prefs.volume, isFalse);
      prefs.preview(volume: true, mode: direction);
      const channel = MethodChannel('bilimanga/volume');
      final messenger = tester.binding.defaultBinaryMessenger;
      final enabled = <bool>[];
      messenger.setMockMethodCallHandler(channel, (c) async {
        enabled.add(c.arguments as bool);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> press(bool down) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('turn', down)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      int chapters = 0;
      int page = -1;
      await tester.pumpWidget(
        MangaScope(
          api: api,
          store: store,
          images: MangaImages(api.net),
          child: MaterialApp(
            home: Scaffold(
              body: ReaderPageStrip(
                onNextChapter: () => chapters++,
                anchor: (index: 0, count: 3, offset: 0),
                onPosition: (_, at) => page = at.index,
                pageBuilder: (i, shown, current) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (current()) shown();
                  });
                  return SizedBox(
                    height: i == 1 ? 980 : 300,
                    width: 300,
                    key: ValueKey('test$i'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(enabled.last, isTrue);
      expect(tester.getCenter(find.byKey(const ValueKey('test0'))).dy, 300);
      await press(true);
      expect(page, 1);
      await press(true);
      expect(page, 1);
      await press(true);
      expect(page, 2);
      expect(chapters, 0);
      await press(true);
      expect(chapters, 1);
      prefs.preview(reverseVolume: true);
      await tester.pumpAndSettle();
      await press(true);
      expect(page, 1);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      expect(enabled.last, isFalse);
      nav.pop();
      await tester.pumpAndSettle();
      expect(enabled.last, isTrue);
      prefs.preview(volume: false);
      await tester.pumpAndSettle();
      expect(enabled.last, isFalse);
    });
    testWidgets('首張開始滑到最後一頁，切換 $direction 後可來回翻頁', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await MangaStore.load();
      final api = BilimangaApi();
      addTearDown(api.net.close);
      addTearDown(store.dispose);
      final positions = <ReadingAnchor>[];
      await tester.pumpWidget(
        MangaScope(
          api: api,
          store: store,
          images: MangaImages(api.net),
          child: MaterialApp(
            home: ReaderPageStrip(
              anchor: (index: 0, count: 60, offset: 0.0),
              pageBuilder: (i, ready, active) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (active()) ready();
                });
                return SizedBox(height: 900, child: Text('image-$i'));
              },
              onPosition: (_, pos) => positions.add(pos),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(positions.last.index, 0);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -980));
      await tester.pumpAndSettle();
      expect(positions.last.index, 1);
      store.readingPreferences.preview(mode: direction);
      await tester.pumpAndSettle();
      expect(positions.last.index, 1);
      final dx = direction == TurnMode.forward ? -560.0 : 560.0;
      await tester.drag(find.byType(PageView), Offset(dx, 0));
      await tester.pumpAndSettle();
      expect(positions.last.index, 2);
      await tester.drag(find.byType(PageView), Offset(-dx, 0));
      await tester.pumpAndSettle();
      expect(positions.last.index, 1);
      store.readingPreferences.preview(mode: TurnMode.scroll, gap: 8);
      await tester.pumpAndSettle();
      expect(positions.last.index, 1);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      for (var i = 2; i < 60; i++) {
        scroll.jumpTo((i - 1) * 908.0);
        await tester.pumpAndSettle();
        expect(positions.last.index, i);
      }
      expect(tester.takeException(), isNull);
    });
  }
  test('預讀跳過視窗已建立的相鄰頁並在卸載後重新選取', () {
    final preview = PagePreview();
    var alive = true;
    preview.track(1, () => alive);
    expect(preview.targets(0, 1, 5, depth: 8).firstOrNull, 2);
    expect(preview.targets(0, 1, 5, depth: 0).firstOrNull, isNull);
    preview.track(2, () => alive);
    preview.track(3, () => alive);
    expect(preview.targets(0, 1, 6, depth: 8), [4, 5]);
    expect(preview.targets(4, -1, 6, depth: 8), [5, 0]);
    expect(preview.targets(0, 1, 4, depth: 8), isEmpty);
    alive = false;
    expect(preview.targets(0, 1, 5, depth: 8).firstOrNull, 1);
    final data = Uint8List(10);
    preview.store(1, data);
    expect(preview.get(2), isNull);
    expect(preview.get(1), same(data));
    preview.clear();
    expect(preview.get(1), isNull);
  });

  testWidgets('連續預讀選項可以即時調整與儲存', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final options = ReadingPreferences(prefs);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = t.element(find.byType(Scaffold));
    final modal = showReadingOptions(context, options);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('12 頁'));
    await t.pumpAndSettle();
    await t.tap(find.text('12 頁'));
    await t.pumpAndSettle();
    expect(options.depth, 12);
    Navigator.of(context).pop();
    await t.pumpAndSettle();
    await modal;
    expect(ReadingPreferences(prefs).depth, 12);
  });
  testWidgets('離線預讀沿用重疊範圍、映射缺頁、丟棄已取消的讀取', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = t.element(find.byType(Scaffold));
    final data = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final preview = PagePreview();
    final reads = <int>[];
    var active = true;
    Future<void> fill(int page) => preview.fill(
      context,
      preview.targets(page, 1, 40, depth: 8),
      (n) async {
        reads.add(n);
        if (n == 60) active = false;
        return data;
      },
      () => active,
      number: (i) => i * 2,
    );
    await t.runAsync(() => fill(0));
    expect(reads, [2, 4, 6, 8, 10, 12, 14, 16]);
    reads.clear();
    await t.runAsync(() => fill(1));
    expect(reads, [0, 18]);
    expect(preview.get(1), isNull);
    expect(preview.get(18), same(data));
    await t.runAsync(() => fill(29));
    expect(preview.get(60), isNull);
    expect(preview.get(18), isNull);
    await t.pump();
  });

  testWidgets('已解碼的頁面首幀直接展示，不再請求', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = t.element(find.byType(Scaffold));
    final data = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final preview = PagePreview();
    await t.runAsync(
      () => preview.fill(context, [3], (_) async => data, () => true),
    );
    await t.pump();
    int shown = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderImageTile(
            pageNumber: 4,
            ready: () => preview.get(3),
            fetch: (_) async => fail('unexpected fetch'),
            onShown: () => shown++,
          ),
        ),
      ),
    );
    expect(shown, 1);
    expect(find.byKey(const ValueKey('reader-picture')), findsOneWidget);
  });

  testWidgets('離線頁面等到網路恢復才自動重試一次', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    const channel = MethodChannel('bilimanga/traffic');
    final messenger = tester.binding.defaultBinaryMessenger;
    var online = false;
    messenger.setMockMethodCallHandler(channel, (c) async => online);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    int calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderImageTile(
            pageNumber: 1,
            fetch: (_) async {
              calls++;
              throw NetException('離線', transient: true);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 1);
    online = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 2);
  });
  group('下載', () {
    late Directory root;
    final manga = Manga(id: 10, title: '測試');
    const chapter = MangaChapter(id: 99, title: '第1話');
    final urls = List.generate(5, (i) => 'https://example.org/$i.jpg?token=x');
    Future<ChapterDownload> prepare() =>
        ChapterDownload.prepare(manga, chapter, urls, root: root);
    setUp(() async {
      root = await Directory.systemTemp.createTemp('comic-download-');
    });
    tearDown(() async => root.delete(recursive: true));
    test('中斷後只讀缺頁，重開、刪除及雜湊索引', () async {
      final item = await prepare();
      var stop = false;
      final calls = <int>[];
      Future<Uint8List> load(int i) async {
        calls.add(i);
        return Uint8List.fromList([1, 2, i]);
      }

      await item.save(
        load: load,
        active: () => !stop,
        progress: (n) {
          if (n == 2) stop = true;
        },
      );
      expect(item.complete, isFalse);
      expect(item.available, [0, 1]);
      final index = await File('${root.path}/download-v1/10-99/info.json')
          .readAsString();
      expect(index, isNot(contains('token')));
      expect(index, isNot(contains('example.org')));
      final next = await prepare();
      await next.save(load: load, active: () => true, progress: (_) {});
      expect(calls, [0, 1, 2, 3, 4]);
      final saved = (await ChapterDownload.list(root: root)).single;
      expect(saved.complete, isTrue);
      expect(await ChapterDownload.list(root: root, book: 1), isEmpty);
      expect(
        (await ChapterDownload.list(
          root: root,
          book: 10,
          knownComplete: [saved],
        )).single,
        same(saved),
      );
      expect((await ChapterDownload.find(10, 99, root: root))?.count, 5);
      expect(await saved.read(4), [1, 2, 4]);
      expect(await saved.read(-1), isNull);
      await saved.remove();
      expect(await ChapterDownload.list(root: root), isEmpty);
    });
    test('檔案缺失時能續傳，頁序改變不拼錯章節', () async {
      final item = await prepare();
      await item.save(
        load: (i) async => Uint8List.fromList([i]),
        active: () => true,
        progress: (_) {},
      );
      await File('${root.path}/download-v1/10-99/2.img').delete();
      final next = await prepare();
      final calls = <int>[];
      await next.save(
        load: (i) async {
          calls.add(i);
          return Uint8List.fromList([i]);
        },
        active: () => true,
        progress: (_) {},
      );
      expect(calls, [2]);
      await expectLater(
        ChapterDownload.prepare(
          manga,
          chapter,
          urls.reversed.toList(),
          root: root,
        ),
        throwsFormatException,
      );
    });
  });
}
