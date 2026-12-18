import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bilimanga_reader/core/download_queue.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/ui/download_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final book = Manga(id: 9, title: '測試漫畫');
  const list = [
    MangaChapter(id: 8, title: '第1話', volume: '上卷'),
    MangaChapter(id: 3, title: '第2話', volume: '上卷'),
    MangaChapter(id: 11, title: '番外', volume: '下卷'),
    MangaChapter(id: 17, title: '第4話', volume: '下卷'),
  ];
  testWidgets('登入後可開啟單話及整本下載確認，保留登入狀態', (t) async {
    SharedPreferences.setMockInitialValues({});
    final store = await MangaStore.load();
    await store.rememberAccount('tester');
    final net = Net();
    addTearDown(net.close);
    addTearDown(store.dispose);
    await t.pumpWidget(
      MangaScope(
        api: BilimangaApi(net: net),
        images: MangaImages(net),
        store: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  TextButton(
                    onPressed: () =>
                        enqueueDownloads(ctx, book, [list.first], pages: 12),
                    child: const Text('單話'),
                  ),
                  TextButton(
                    onPressed: () => enqueueDownloads(ctx, book, list),
                    child: const Text('整本'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    for (final label in ['單話', '整本']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.text('開始下載'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(store.loggedIn, isTrue);
    }
  });
  test('整本依目錄順序排隊，跳過重複項、無效項和本機已完成項', () {
    final result = planDownloads(
      book,
      [...list, ...list, const MangaChapter(id: 0, title: '無效')],
      {'9-11', '7-8'},
    );
    expect(result.map((t) => t.key), ['9-8', '9-3', '9-17']);
    expect(DownloadTask.fromJson(result.first.toJson()).label, '第1話');
  });
  test('59 話可整本入列且重複提交無新增任務', () {
    final rows = List.generate(
      59,
      (i) => MangaChapter(id: i + 1, title: '第${i + 1}話'),
    );
    final tasks = planDownloads(book, rows, {});
    expect(tasks.length, 59);
    expect(planDownloads(book, rows, tasks.map((t) => t.key).toSet()), isEmpty);
  });
  test('進度更新沿用原任務清單，中斷與失敗分開顯示', () {
    final data = <String, dynamic>{
      'revision': 1,
      'running': true,
      'active': '9-8',
      'count': 3,
      'total': 12,
      'message': '',
      'phase': '',
      'tasks': [
        ...planDownloads(book, list, {}).map((t) => t.toJson()),
        {'book': 1, 'chapter': 2, 'title': '測試', 'label': '番外', 'error': '失敗'},
      ],
    };
    final current = QueueSnapshot(data, null);
    data.remove('tasks');
    final stopped = QueueSnapshot({...data, 'running': false}, current);
    expect(stopped.stopping, isTrue);
    expect(stopped.failed, 1);
    expect(stopped.tasks, same(current.tasks));
    expect(stopped.count, 3);
  });
  testWidgets('多選、分卷與整本切換，已下載與佇列內的項目不可再選', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadPicker(
          book: book,
          chapters: list,
          complete: true,
          saved: const {3},
          queued: const {17},
        ),
      ),
    );
    expect(find.text('共 4 話 · 可選 2 話'), findsOneWidget);
    await tester.tap(find.text('第1話'));
    await tester.pumpAndSettle();
    expect(find.text('背景下載 · 1 話'), findsOneWidget);
    await tester.tap(find.text('全選本卷'));
    await tester.pumpAndSettle();
    expect(find.text('背景下載 · 2 話'), findsOneWidget);
    await tester.tap(find.text('取消全選'));
    await tester.pumpAndSettle();
    expect(find.text('請選擇章節'), findsOneWidget);
    await tester.tap(find.text('整本全選'));
    await tester.pumpAndSettle();
    expect(find.text('背景下載 · 2 話'), findsOneWidget);
  });
  testWidgets('分卷不完整時不承諾整本，窄屏大字仍可操作', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: DownloadPicker(
            book: book,
            chapters: list,
            complete: false,
            saved: const {},
            queued: const {},
          ),
        ),
      ),
    );
    expect(find.text('整本全選'), findsNothing);
    expect(find.text('全選目前目錄'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
