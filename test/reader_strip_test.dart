import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/ui/image_reader_page.dart';
import 'package:bilimanga_reader/ui/reader_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'restore a long chapter by page and in-page fraction, with adjacent pages only',
    (tester) async {
      final created = <int>{};
      final visible = <ReadingAnchor>[];
      final active = <int, bool Function()>{};
      final priorHeight = ValueNotifier(850.0);
      addTearDown(priorHeight.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderPageStrip(
            anchor: (index: 50, count: 100, offset: .375),
            pageBuilder: (index, shown, current) {
              created.add(index);
              active[index] = current;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (current()) shown();
              });
              return ValueListenableBuilder<double>(
                valueListenable: priorHeight,
                builder: (_, height, child) => SizedBox(
                  key: ValueKey('image-$index'),
                  height: index == 49
                      ? height
                      : index.isEven
                      ? 1000.0
                      : 1250.0,
                ),
              );
            },
            onPosition: (ratio, anchor) => visible.add(anchor),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final target = find.byKey(const ValueKey('image-50'));
      expect(created, contains(50));
      expect(created.length, lessThan(6));
      expect(tester.getTopLeft(target).dy, -375);
      expect(visible.last, (index: 50, count: 100, offset: .375));
      priorHeight.value = 1400;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(target).dy, -375);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      scroll.jumpTo(-200);
      await tester.pumpAndSettle();
      expect(visible.last.index, 49);
      expect(visible.last.offset, closeTo(1200 / 1400, .0001));
      scroll.jumpTo(1200);
      await tester.pumpAndSettle();
      expect(visible.last, (index: 51, count: 100, offset: .16));
      scroll.jumpTo(4500);
      await tester.pumpAndSettle();
      expect(active[50]!(), isFalse);
      expect(visible.last.index, 54);
    },
  );

  testWidgets('a loading or failed target never writes placeholder progress', (
    tester,
  ) async {
    final visible = <ReadingAnchor>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPageStrip(
          anchor: (index: 16, count: 30, offset: .6),
          pageBuilder: (index, shown, current) {
            if (index != 16) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (current()) shown();
              });
            }
            return const SizedBox(height: 1000);
          },
          onPosition: (ratio, anchor) => visible.add(anchor),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(visible, isEmpty);
  });

  testWidgets('a late image cannot pull a user back after manual scrolling', (
    tester,
  ) async {
    final visible = <ReadingAnchor>[];
    late VoidCallback ready;
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPageStrip(
          anchor: (index: 8, count: 30, offset: .8),
          pageBuilder: (index, shown, current) {
            if (index == 8) ready = shown;
            return const SizedBox(height: 1000);
          },
          onPosition: (ratio, anchor) => visible.add(anchor),
        ),
      ),
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -250));
    await tester.pumpAndSettle();
    ready();
    await tester.pumpAndSettle();
    expect(visible.last.index, 8);
    expect(visible.last.offset, lessThan(.4));
    expect(visible.last.offset, greaterThan(.1));
  });

  testWidgets(
    'catalog focuses current chapter, progress updates leave body intact and pinch does not navigate',
    (tester) async {
      final progress = ValueNotifier(.2);
      addTearDown(progress.dispose);
      final selected = <int>[];
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderControls(
            title: '書',
            chapterTitle: '標題',
            chapters: List.generate(
              100,
              (index) => MangaChapter(id: index + 1, title: '第${index + 1}話'),
            ),
            index: 79,
            imageCount: 32,
            progress: progress,
            onChapter: selected.add,
            onSwitchMode: () {},
            child: Builder(
              builder: (_) {
                builds++;
                return const ColoredBox(color: Colors.white);
              },
            ),
          ),
        ),
      );
      final first = await tester.startGesture(
        const Offset(160, 200),
        pointer: 1,
      );
      final second = await tester.startGesture(
        const Offset(220, 200),
        pointer: 2,
      );
      await second.moveBy(const Offset(150, 0));
      await second.up();
      await first.up();
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      await tester.tapAt(const Offset(320, 240));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      progress.value = .55;
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .55,
      );
      expect(builds, 1);
      await tester.tap(find.byTooltip('目錄'));
      await tester.pumpAndSettle();
      expect(find.text('第80話').hitTestable(), findsOneWidget);
      await tester.tap(find.text('第81話'));
      await tester.pumpAndSettle();
      expect(selected, [80]);
    },
  );
}
