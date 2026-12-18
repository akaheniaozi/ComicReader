import 'package:bilimanga_reader/core/member_info.dart';
import 'package:bilimanga_reader/core/download_queue.dart';
import 'package:bilimanga_reader/core/reading_preferences.dart';
import 'package:bilimanga_reader/ui/download_page.dart';
import 'package:bilimanga_reader/ui/immersive_reader.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/ui/member_center.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('會員頁可進入站內服務，右側頭像不顯示姓名首字', (t) async {
    SharedPreferences.setMockInitialValues({});
    final store = await MangaStore.load();
    final api = BilimangaApi();
    final info = MemberInfo.fromDocument(
      parse('<a href="/user.php?tab=reviews">我的書評</a>普通會員'),
    );
    await store.rememberAccount('小雲', member: info);
    Uri? selected;
    await t.pumpWidget(
      MangaScope(
        api: api,
        store: store,
        images: MangaImages(api.net),
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [MemberAvatar()]),
            body: MemberCenter(
              open: (_, url) => selected = url,
              refresh: () {},
              login: () {},
              logout: () {},
              busy: false,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('小'), findsNothing);
    expect(find.text('小雲'), findsOneWidget);
    expect(find.byIcon(Icons.person_rounded), findsNWidgets(2));
    await t.tap(find.text('我的書評'));
    expect(selected?.queryParameters['tab'], 'reviews');
  });

  test('會員中心讀取延遲頭像、會員類型、數值和站內選單', () {
    final member = MemberInfo.fromDocument(
      parse("""
 <div class="user-avatar"><img src="/images/noavatar.jpg" data-src="/files/system/avatar/10.jpg?v=2"><span>天然</span></div>
 <b class="nickname">雲</b><span>普通會員</span>
 <li>-會員經驗-<b>34</b>值</li><li>現有積分 20 分</li><li>漫嗶哩幣 0 個</li>
 <li>網站貢獻 2 值</li><li>送推薦票 10 張/日</li>
 <a href="/user.php?tab=messages">消息中心</a>
 <a href="//example.org/">幫助中心</a><a href="/user.php?do=logout">個人中心</a>
 """),
    );
    expect(member.name, '雲');
    expect(member.badge, '天然');
    expect(member.level, '普通會員');
    expect(
      member.avatar,
      'https://www.bilimanga.net/files/system/avatar/10.jpg?v=2',
    );
    expect(member.stats.values, ['34', '20', '0', '2', '10']);
    expect(member.links.keys, ['消息中心']);
    expect(
      MemberInfo.fromDocument(parse('<img src="/images/noavatar.png">')).avatar,
      isNull,
    );
  });
  test('同書按 ID 合併且不影響原佇列', () {
    const tasks = [
      DownloadTask(1, 1, '星', '第一話', error: '讀取失敗'),
      DownloadTask(2, 2, '星', '第二話'),
      DownloadTask(1, 3, '星', '第三話'),
    ];
    final groups = downloadGroups(tasks, (e) => e.book);
    expect(groups.length, 2);
    expect(groups[1]!.map((e) => e.chapter), [1, 3]);
    expect(groups[1]!.first.error, isNotNull);
    expect(tasks[1].book, 2);
  });
  testWidgets('沉浸預設、關閉重啟、切換閱讀器與退出恢復', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final opts = ReadingPreferences(prefs);
    const channel = MethodChannel('bilimanga/readingBars');
    final modes = <bool>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      modes.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Widget reader(int id) => ImmersiveReader(
      key: ValueKey(id),
      options: opts,
      child: const SizedBox(),
    );
    await t.pumpWidget(reader(1));
    opts.preview(immersive: false);
    await opts.save();
    expect(ReadingPreferences(prefs).immersive, false);
    opts.preview(immersive: true);
    await t.pumpWidget(reader(2));
    await t.pumpWidget(const SizedBox());
    expect(modes, [true, false, true, false]);
  });
}
