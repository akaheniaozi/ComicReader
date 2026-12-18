import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:bilimanga_reader/ui/local_chapters.dart';

import 'package:bilimanga_reader/ui/local_books.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('舊版書庫和不完整目錄仍可連續閱讀', () {
    expect(localChapters(null, 50), [(title: '正文', start: 0)]);
    final chapters = localChapters([
      {'title': '第一回', 'start': 1},
      {'title': '第二回', 'start': 12},
      {'title': 'bad', 'start': 12},
      {'title': 'bad', 'start': 80},
    ], 20);
    expect(chapters.map((it) => it.start), [0, 1, 12]);
    expect(localChapterIndex(chapters, 11), 1);
    expect(localChapterIndex(chapters, 12), 2);
  });
  testWidgets('長篇目錄定位和選章', (t) async {
    final chapters = List.generate(
      150,
      (i) => (title: '第${i + 1}章', start: i * 5),
    );
    int? start;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                start = await chooseLocalChapter(context, chapters, 505, 750);
              },
              child: const Text('目錄'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('目錄'));
    await t.pumpAndSettle();
    expect(find.text('第102章'), findsOneWidget);
    await t.tap(find.text('第103章'));
    await t.pumpAndSettle();
    expect(start, 510);
  });

  test('本地漫畫按匯入時間排序，忽略未完成及損壞書目，進度互相獨立', () async {
    final root = await Directory.systemTemp.createTemp('comic-import-test-');
    addTearDown(() => root.delete(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    for (final id in ['a' * 36, 'b' * 36, '.stage', 'c' * 36]) {
      final dir = await Directory('${root.path}/$id').create();
      await File('${dir.path}/book.json').writeAsString(
        id.startsWith('c')
            ? '{'
            : '{"title":"test","count":5,"created":${id.startsWith('b') ? 2 : 1}}',
      );
    }
    final list = await LocalBook.scan(root);
    expect(list.map((book) => book.created), [2, 1]);
    await prefs.setInt(list.first.key, 3);
    expect(list.first.saved(prefs).anchor!.index, 3);
    expect(list.last.saved(prefs).anchor!.index, 0);
    expect(list.first.page(2).path, endsWith('2.img'));
  });
}
