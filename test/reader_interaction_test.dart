import 'package:flutter/rendering.dart';

import 'dart:convert';

import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/ui/image_reader_page.dart';
import 'package:bilimanga_reader/ui/reader_controls.dart';
import 'package:bilimanga_reader/ui/reader_backdrop.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final chapters = List.generate(
    203,
    (i) => MangaChapter(
      id: i + 1,
      title: '第${i + 1}話',
      volume: i == 123 ? '霜冬' : '秋',
    ),
  );
  late ValueNotifier<int> page;
  late ValueNotifier<double> ratio;
  late List<int> jumps;
  late List<int> selected;
  late List<double> webJumps;
  bool zoomed = false;
  setUp(() {
    page = ValueNotifier(5);
    ratio = ValueNotifier(.1);
    jumps = [];
    selected = [];
    webJumps = [];
    zoomed = false;
  });
  tearDown(() {
    page.dispose();
    ratio.dispose();
  });
  final boundary = GlobalKey();
  Widget reader({bool web = false, Widget? child, double scale = 1}) =>
      MaterialApp(
        theme: mangaTheme(Brightness.light),
        builder: (context, w) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(key: boundary, child: w!),
        ),
        home: ReaderControls(
          title: '日光',
          chapterTitle: '霜雪',
          chapters: chapters,
          index: 70,
          progress: ratio,
          pageIndex: page,
          imageCount: 80,
          onChapter: selected.add,
          onSeekPage: web ? null : jumps.add,
          onSwitchMode: () {},
          web: web,
          onSeekRatio: web ? webJumps.add : null,
          canSwipe: () => !zoomed,
          child: child ?? const ColoredBox(color: Colors.black),
        ),
      );
  Future<void> reveal(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(Scaffold)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets('拖動只預覽，放開跳到最後一張。不會換話或逐頁載入', (tester) async {
    var builds = 0;
    await tester.pumpWidget(
      reader(
        child: Builder(
          builder: (_) {
            builds++;
            return const ColoredBox(color: Colors.red);
          },
        ),
      ),
    );
    await reveal(tester);
    expect(find.text('6 / 80 頁'), findsOneWidget);
    final slider = find.byType(Slider);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveTo(tester.getTopRight(slider));
    await tester.pump();
    expect(jumps, isEmpty);
    expect(find.text('80 / 80 頁'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(jumps, [79]);
    page.value = 79;
    await tester.pump();
    expect(find.text('80 / 80 頁'), findsOneWidget);
    expect(builds, 1);
    expect(selected, isEmpty);
  });

  testWidgets('末頁工具列的下一頁箭頭直接跨話', (t) async {
    page.value = 79;
    await t.pumpWidget(
      MaterialApp(
        home: ReaderControls(
          title: '日光',
          chapterTitle: '霜雪',
          chapters: chapters,
          index: 70,
          progress: ratio,
          pageIndex: page,
          imageCount: 80,
          onChapter: selected.add,
          onSeekPage: jumps.add,
          onSwitchMode: () {},
          onDownload: () {},
          onNextPageAtEnd: () => selected.add(71),
          child: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await reveal(t);
    await t.tap(find.byTooltip('翻至下一話'));
    expect(selected, [71]);
    expect(jumps, isEmpty);
  });

  testWidgets('放大時橫移不誤換話，縮回後可以換話', (tester) async {
    await tester.pumpWidget(reader());
    zoomed = true;
    await tester.dragFrom(const Offset(300, 180), const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    zoomed = false;
    await tester.dragFrom(const Offset(300, 180), const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(selected, [71]);
  });

  testWidgets('窄螢幕大字目錄能查卷、回到目前位置、保留原始索引', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(reader(scale: 1.55));
    await reveal(tester);
    await tester.tap(find.byTooltip('目錄'));
    await tester.pumpAndSettle();
    expect(find.text('第71話').hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField), '沒有');
    await tester.pumpAndSettle();
    expect(find.text('沒有相符的章節'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '霜冬');
    await tester.pumpAndSettle();
    expect(find.text('第124話'), findsOneWidget);
    await tester.tap(find.byTooltip('定位目前章節'));
    await tester.pumpAndSettle();
    expect(find.text('第71話').hitTestable(), findsOneWidget);
    await tester.enterText(find.byType(TextField), '１２４');
    await tester.pumpAndSettle();
    await tester.tap(find.text('第124話'));
    await tester.pumpAndSettle();
    expect(selected, [123]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('網頁拖曳中不隱藏工具列，放開後只定位一次', (tester) async {
    await tester.pumpWidget(reader(web: true));
    await reveal(tester);
    final slider = find.byType(Slider);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await tester.pump(const Duration(seconds: 5));
    expect(slider, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(webJumps, [.5]);
    await tester.pump(const Duration(seconds: 5));
    expect(slider, findsNothing);
  });
  testWidgets('手指落在已解碼的圖片上仍可上下捲動，放大後只移動畫面', (tester) async {
    final bytes = base64Decode(
      'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
    );
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      reader(
        child: ListView(
          controller: scroll,
          children: [
            ReaderImageTile(pageNumber: 1, fetch: (_) async => bytes),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    for (
      var i = 0;
      i < 45 && find.byKey(const ValueKey('reader-picture')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('reader-picture')), findsOneWidget);
    Future<void> drag() async {
      await tester.timedDragFrom(
        const Offset(340, 420),
        const Offset(0, -240),
        const Duration(milliseconds: 470),
      );
      await tester.pumpAndSettle();
    }

    await drag();
    expect(scroll.offset, greaterThan(100));
    scroll.jumpTo(0);
    await tester.pump();
    final quick = await tester.startGesture(const Offset(300, 450));
    await quick.moveBy(const Offset(0, -100));
    await tester.pump();
    await quick.moveBy(const Offset(0, -130));
    await quick.up();
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(100));
    scroll.jumpTo(0);
    await tester.pump();
    await tester.tapAt(const Offset(260, 280));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(260, 280));
    await tester.pumpAndSettle();
    await drag();
    expect(scroll.offset, 0);
  });

  testWidgets('雙擊放大或還原且不重載圖片', (tester) async {
    final bytes = base64Decode(
      'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
    );
    var fetches = 0;
    final tile = ReaderImageTile(
      pageNumber: 1,
      fetch: (_) async {
        fetches++;
        return bytes;
      },
      onZoom: (tile, active) => zoomed = active,
    );
    await tester.pumpWidget(reader(child: tile));
    for (
      var n = 0;
      n < 45 && find.byKey(const ValueKey('reader-picture')).evaluate().isEmpty;
      n++
    ) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('reader-picture')), findsOneWidget);
    for (final state in [true, false]) {
      await tester.tapAt(const Offset(200, 200));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(const Offset(200, 200));
      await tester.pumpAndSettle();
      expect(zoomed, state);
    }
    final first = await tester.startGesture(const Offset(230, 220), pointer: 3);
    final second = await tester.startGesture(
      const Offset(310, 220),
      pointer: 4,
    );
    await first.moveBy(const Offset(-12, 0));
    await tester.pump();
    await second.moveBy(const Offset(56, 0));
    await tester.pump();
    await second.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(zoomed, isTrue);
    expect(fetches, 1);
  });

  for (final mode in ['連續', '左右', '柔色', '滿版']) {
    testWidgets('$mode：雙指放大跨過原頁上下邊界，收起工具列並可還原', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 800);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final data = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
      );
      final tile = ReaderImageTile(
        pageNumber: 1,
        ready: () => data,
        fetch: (_) async => fail('unexpected reload'),
        onZoom: (_, active) => zoomed = active,
      );
      await t.pumpWidget(
        reader(
          child: mode == '連續'
              ? ListView(
                  children: [
                    const SizedBox(height: 200),
                    tile,
                    const SizedBox(height: 500),
                  ],
                )
              : PageView(
                  children: [
                    PageBounds(
                      size: const Size(400, 800),
                      fill: mode == '滿版',
                      soft: mode == '柔色',
                      child: Center(child: tile),
                    ),
                  ],
                ),
        ),
      );
      final picture = find.byKey(const ValueKey('reader-picture'));
      for (var n = 0; n < 50; n++) {
        await t.runAsync(
          () => Future.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 30));
        if (picture.evaluate().isNotEmpty && n >= 4) break;
      }
      final original = t.getRect(picture);
      expect(original.height, mode == '滿版' ? 800 : 400);
      await t.pumpAndSettle();
      await reveal(t);
      expect(find.byType(Slider), findsOneWidget);
      final a = await t.startGesture(const Offset(165, 400), pointer: 7);
      final b = await t.startGesture(const Offset(235, 400), pointer: 8);
      await a.moveBy(const Offset(-12, 0));
      await t.pump();
      await b.moveTo(const Offset(345, 400));
      await t.pump();
      await a.moveTo(const Offset(55, 400));
      await t.pump();
      await b.up();
      await a.up();
      await t.pumpAndSettle();
      expect(zoomed, isTrue);
      final overlay = find.byKey(const ValueKey('reader-zoom'));
      final image = find.descendant(
        of: overlay,
        matching: find.byType(RawImage),
      );
      final rect = t.getRect(image);
      expect(rect.top, lessThanOrEqualTo(0));
      expect(rect.bottom, greaterThanOrEqualTo(800));
      final capture =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final pixels = await t.runAsync(() async {
        final im = await capture.toImage();
        final data = await im.toByteData();
        im.dispose();
        return [
          for (final y in [4, 120, 400, 680, 795])
            data!.getUint32((400 * y + 200) * 4),
        ];
      });
      // The white fixture should reach both screen edges without a dark gradient.
      expect(pixels, List.filled(5, 0xffffffff));
      expect(find.byType(Slider), findsNothing);
      await t.tapAt(const Offset(180, 60));
      await t.pump(const Duration(milliseconds: 70));
      await t.tapAt(const Offset(180, 60));
      await t.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(t.getRect(picture), original);
      expect(selected, isEmpty);
    });
  }

  testWidgets('話末下一話跟隨正文捲動，最後一話不再前進', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReaderChapterEnd(onNext: () => selected.add(2))),
    );
    await tester.tap(find.text('繼續閱讀下一話'));
    expect(selected, [2]);
    await tester.pumpWidget(
      const MaterialApp(home: ReaderChapterEnd(onNext: null)),
    );
    expect(find.text('已到最後一話'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('跳到遠端頁碼只建立目標附近，末張顯示後才能完成', (tester) async {
    final created = <int>{};
    final shown = <ReadingAnchor>[];
    final ratios = <double>[];
    late VoidCallback ready;
    Widget strip(int target) => MaterialApp(
      home: ReaderPageStrip(
        key: ValueKey(target),
        anchor: (index: target, count: 200, offset: 0.0),
        pageBuilder: (index, onShown, current) {
          created.add(index);
          if (index == 199) {
            ready = onShown;
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (current()) onShown();
            });
          }
          return const SizedBox(height: 1200);
        },
        onPosition: (ratio, anchor) {
          shown.add(anchor);
          ratios.add(ratio);
        },
        footer: const ReaderChapterEnd(onNext: null),
      ),
    );
    await tester.pumpWidget(strip(0));
    await tester.pumpAndSettle();
    created.clear();
    await tester.pumpWidget(strip(199));
    await tester.pumpAndSettle();
    expect(created, contains(199));
    expect(created.every((i) => i >= 197), isTrue);
    expect(shown.last.index, 0);
    ready();
    await tester.pumpAndSettle();
    expect(shown.last.index, 199);
    expect(ratios.last, lessThan(1));
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(shown.last.index, 199);
    expect(ratios.last, 1);
  });
}
