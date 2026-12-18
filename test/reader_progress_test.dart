import 'dart:convert';

import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/reader_progress.dart';
import 'package:bilimanga_reader/core/reader_web_progress.dart';
import 'package:flutter_test/flutter_test.dart';

const _a = MangaChapter(id: 1, title: '第一話');
const _b = MangaChapter(id: 2, title: '第二話');

void main() {
  testWidgets('目錄暫缺圖片時不覆蓋已知頁碼和偏移', (tester) async {
    final saved = <ReadingProgress>[];
    final writer = ReaderProgressWriter((entry) async => saved.add(entry));
    const point = (index: 19, count: 33, offset: 0.45);
    writer.update(mangaId: 2, chapter: _a, ratio: .58, anchor: point);
    writer.update(
      mangaId: 2,
      chapter: _a,
      ratio: 1,
      anchor: (index: 2, count: 3, offset: 0.0),
      completePageList: false,
    );
    writer.flush();
    await tester.pump(const Duration(seconds: 6));
    expect(saved.single.anchor, point);
    expect(saved.single.page, 580);
    expect(
      resolveReadingAnchor(
        chapterId: _a.id,
        pageCount: 33,
        ratio: saved.single.ratio,
        progress: saved.single,
      ),
      point,
    );
  });
  test(
    'thousandths and zero-based page indices have different display rules',
    () {
      ReadingProgress progress(int page, int count) => ReadingProgress(
        mangaId: 5,
        chapterId: 1,
        chapterTitle: '第一話',
        page: page,
        pageCount: count,
        updatedAt: 4,
      );
      expect(progress(0, 1000).ratio, 0);
      expect(progress(345, 1000).ratio, 0.345);
      expect(progress(345, 1000).summary, '讀到 第一話 · 35%');
      expect(progress(0, 10).ratio, 0.1);
      expect(progress(0, 10).summary, '讀到 第一話 · 第 1/10 頁');
      expect(progress(12, 0).ratio, 0);
    },
  );

  test(
    'a saved page offset is reused only for the same chapter and page list',
    () {
      const position = ReadingProgress(
        mangaId: 5,
        chapterId: 1,
        chapterTitle: '第一話',
        page: 500,
        pageCount: 1000,
        updatedAt: 4,
        anchor: (index: 3, count: 10, offset: 0.1234),
      );
      final reloaded = ReadingProgress.fromJson(position.toJson());
      ReadingAnchor anchor(int chapter, int count, double target) =>
          resolveReadingAnchor(
            chapterId: chapter,
            pageCount: count,
            ratio: target,
            progress: reloaded,
          );
      expect(anchor(1, 10, 0.5), position.anchor);
      expect(anchor(2, 10, 0.5).index, 5);
      expect(anchor(1, 12, 0.5).index, 6);
      expect(anchor(1, 10, 0).index, 0);
      expect(anchor(1, 10, 1), (index: 9, count: 10, offset: 1.0));
      expect(anchor(1, 10, 2).index, 9);
      expect(anchor(1, 10, double.nan).index, 0);
      final malformed = position.toJson()
        ..['anchor'] = {'index': 10, 'count': 10, 'offset': 1};
      expect(ReadingProgress.fromJson(malformed).anchor, isNull);
    },
  );

  testWidgets(
    'progress coalesces until idle, flushes on chapter/exit and ignores duplicates',
    (tester) async {
      final saved = <ReadingProgress>[];
      final writer = ReaderProgressWriter((entry) async => saved.add(entry));
      void update(double ratio, [MangaChapter chapter = _a]) =>
          writer.update(mangaId: 2, chapter: chapter, ratio: ratio);
      writer.flush();
      update(0);
      await tester.pump(const Duration(milliseconds: 300));
      update(0.42);
      await tester.pump(const Duration(milliseconds: 300));
      expect(saved, isEmpty);
      await tester.pump(const Duration(milliseconds: 151));
      expect(saved.single.page, 420);
      update(0.42);
      writer.flush();
      expect(saved.length, 1);
      update(0.7);
      update(0, _b);
      expect(saved.last.chapterId, 1);
      expect(saved.last.page, 700);
      writer.flush();
      writer.flush();
      expect(saved.last.chapterId, 2);
      expect(saved.last.page, 0);
      await tester.pump(const Duration(seconds: 6));
      expect(saved.length, 3);
    },
  );

  testWidgets(
    'continuous scrolling saves a checkpoint without waiting for idle',
    (tester) async {
      final saved = <ReadingProgress>[];
      final writer = ReaderProgressWriter((entry) async => saved.add(entry));
      for (var i = 0; i < 26; ++i) {
        writer.update(mangaId: 2, chapter: _a, ratio: i / 100);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(saved.single.page, 240);
      writer.flush();
      expect(saved.last.page, 250);
    },
  );

  test('web reader ignores empty, earlier and off-chapter reports', () {
    const chapter = 'https://example.test/chapter';
    WebReaderPosition? parse({
      String url = chapter,
      int generation = 2,
      int count = 40,
      double ratio = .75,
    }) => readWebReaderPosition(
      jsonEncode({
        'type': 'progress',
        'chapter': url,
        'generation': generation,
        'images': count,
        'ratio': ratio,
        'bottom': true,
      }),
      chapter: chapter,
      generation: 2,
    );
    expect(parse(), (images: 40, ratio: .75, atBottom: true));
    expect(parse(generation: 1), isNull);
    expect(parse(url: 'https://example.test/'), isNull);
    expect(parse(count: 0), isNull);
    expect(parse(ratio: 1.01)?.ratio, 1);
    expect(
      readWebReaderPosition('bad', chapter: chapter, generation: 2),
      isNull,
    );
  });
}
