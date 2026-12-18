import 'dart:async';

import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/search.dart';
import 'package:bilimanga_reader/core/search_session.dart';
import 'package:bilimanga_reader/core/search_site.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'search_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SearchTestPlatform browser;
  late SearchSession session;
  late List<Manga> opened;

  setUpAll(() async {
    await SearchAssets.load();
  });
  setUp(() {
    browser = SearchTestPlatform();
    WebViewPlatform.instance = browser;
    opened = [];
    session = SearchSession((manga) async => opened.add(manga));
  });
  tearDown(() => session.dispose());

  testWidgets('簡繁重搜使用快取、刪除關鍵字同步清除', (t) async {
    session.submit('深夜心頻率');
    await t.pump();
    final web = browser.pages.single;
    web.finish();
    await t.pump();
    web.respond('{"view":"results","items":[{"id":7,"title":"深夜心頻率"}]}');
    await t.pump();
    session.clear();
    session.submit('深夜心频率');
    expect(session.cached, isTrue);
    expect(session.snapshot!.items.single.id, 7);
    expect(web.submissions, 1);
    session.forget('深夜心頻率');
    session.clear();
    expect(session.suggestions('深夜'), isEmpty);
  });
  testWidgets('多次提交只保留最後一次，取消不會遲送', (t) async {
    session.submit('A');
    await t.pump();
    final web = browser.pages.single;
    web.finish();
    await t.pump();
    web.respond('{"view":"empty"}');
    await t.pump();
    session.submit('B');
    session.submit('C');
    expect(session.query, 'C');
    expect(session.queued, true);
    await t.pump(const Duration(seconds: 5));
    expect(web.submissions, 1);
    await t.pump(const Duration(seconds: 1));
    expect(web.submissions, 2);
    web.respond('{"view":"empty"}');
    await t.pump();
    session.submit('D');
    session.clear();
    await t.pump(const Duration(seconds: 7));
    expect(web.submissions, 2);
  });
  testWidgets('本機命中不重送表單，時效與清除記錄', (t) async {
    session.submit('A');
    await t.pump();
    final web = browser.pages.single;
    web.finish();
    await t.pump();
    web.respond('{"view":"results","items":[{"id":1,"title":"天空A"}]}');
    await t.pump();
    session.clear();
    expect(session.suggestions('天空').single.id, 1);
    session.submit('Ａ');
    expect(session.cached, true);
    expect(session.loading, false);
    expect(session.controller, isNull);
    expect(web.submissions, 1);
    await t.pump(const Duration(minutes: 11));
    expect(session.suggestions('天空'), isEmpty);
    session.submit('A');
    await t.pump();
    expect(browser.pages, hasLength(2));
    session.clear();
  });
  testWidgets('站點間隔錯誤原生顯示，手動重試等待後才送出', (t) async {
    session.submit('A');
    await t.pump();
    final web = browser.pages.single;
    web.finish();
    await t.pump();
    web.respond('{"view":"limited"}');
    await t.pump();
    expect(session.error, contains('5 秒'));
    expect(session.controller, isNull);
    session.submit('A');
    expect(session.queued, true);
    await t.pump(const Duration(seconds: 6));
    expect(browser.pages, hasLength(2));
    session.clear();
  });
  testWidgets('DOM 已可用時不等慢速資源，重複完成不二次提交', (t) async {
    session.submit('A');
    await t.pump();
    final web = browser.pages.single..ready = true;
    await t.pump(const Duration(milliseconds: 500));
    expect(web.submissions, 1);
    web.finish();
    await t.pump();
    expect(web.submissions, 1);
    session.clear();
  });

  testWidgets('two settled searches share one entry load and two form posts', (
    tester,
  ) async {
    session.submit('A');
    await tester.pump();
    final page = browser.pages.single;
    page.finish();
    await tester.pump();
    page.respond('{"view":"results","items":[{"id":1,"title":"A"}]}');
    await tester.pump();
    expect(session.submit(' A '), isFalse);
    expect(page.submissions, 1);
    expect(session.submit('B'), isTrue);
    expect(session.queued, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(page.submissions, 1);
    await tester.pump(const Duration(milliseconds: 500));
    page.finish(); // a duplicated completion from the previous page
    await tester.pump();
    expect(session.loading, isTrue);
    expect(session.snapshot, isNull);
    page.respond('{"view":"results","items":[{"id":2,"title":"B"}]}');
    await tester.pump();
    expect(session.snapshot?.items.single.title, 'B');
    expect(browser.pages, hasLength(1));
    expect(page.entryLoads, 1);
    expect(page.submissions, 2);
    expect(page.resultReads, 2);
    expect(page.separateStyles, 0);
    expect(session.submit('B', refresh: true), isTrue);
    await tester.pump(const Duration(seconds: 6));
    expect(browser.pages, hasLength(2));
    expect(browser.pages.last.entryLoads, 1);
    session.clear();
    session.submit('B');
    await tester.pump();
    expect(session.cached, isFalse);
    expect(browser.pages, hasLength(3));
    session.clear();
  });

  testWidgets(
    'missing form reloads the entry once and never reuses a challenge',
    (tester) async {
      session.submit('A');
      await tester.pump();
      final page = browser.pages.single;
      page.finish();
      await tester.pump();
      page.respond('{"view":"empty"}');
      await tester.pump();
      page.formAvailable = false;
      session.submit('B');
      await tester.pump(const Duration(seconds: 6));
      expect(page.entryLoads, 2);
      expect(page.submissions, 1);
      page.finish();
      await tester.pump();
      page.respond('{"view":"verify"}');
      await tester.pump();
      expect(session.snapshot?.view, SearchView.verify);
      expect(session.submit('B', refresh: true), isFalse);
      session.submit('C');
      await tester.pump(const Duration(seconds: 6));
      expect(browser.pages, hasLength(2));
      expect(page.submissions, 2);
      session.clear();
    },
  );

  testWidgets('only the newest submission can deliver results or errors', (
    tester,
  ) async {
    expect(session.submit('  Ａ  '), isTrue);
    expect(session.submit('A'), isFalse);
    await tester.pump();
    final old = browser.pages.single;
    old.finish();
    old.finish();
    await tester.pump();
    expect(old.submissions, 1);
    final lateReply = Completer<Object>();
    old.respond(lateReply.future);
    await tester.pump();

    expect(session.submit('B'), isTrue);
    await tester.pump(const Duration(seconds: 6));
    final current = browser.pages.last;
    current.finish();
    await tester.pump();
    current.respond('{"view":"results","items":[{"id":1,"title":"B"}]}');
    await tester.pump();
    lateReply.complete('{"view":"empty"}');
    old.fail();
    await tester.pump();
    expect(session.error, isNull);
    expect(session.loading, isFalse);
    expect(session.snapshot?.items.single.title, 'B');
    expect(session.query, 'B');
  });

  testWidgets(
    'manual verification stays on the same page across theme changes',
    (tester) async {
      session.setDark(true);
      session.submit('漫畫');
      await tester.pump();
      final web = browser.pages.single;
      web.finish();
      await tester.pump();
      web.respond('{"view":"verify"}');
      await tester.pump();
      expect(web.appearance, endsWith("('dark')"));
      session.setDark(false);
      await tester.pump();
      expect(web.appearance, endsWith("('light')"));
      web.fail(mainFrame: false);
      await tester.pump(const Duration(seconds: 30));
      expect(session.snapshot?.view, SearchView.verify);
      expect(session.error, isNull);
      expect(session.submit('漫畫'), isFalse);
      web.respond('{"view":"empty"}');
      await tester.pump();
      expect(session.snapshot?.view, SearchView.empty);
      expect(web.submissions, 1);
      expect(browser.pages, hasLength(1));
    },
  );

  testWidgets(
    'timeout and main frame errors allow immediate retries and clear cancels work',
    (tester) async {
      session.submit('Retry');
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      expect(session.error, contains('逾時'));
      expect(session.controller, isNull);
      expect(session.submit('Retry'), isTrue);
      await tester.pump();
      browser.pages.last.fail();
      expect(session.error, contains('無法連線'));
      expect(session.submit('Retry'), isTrue);
      await tester.pump();
      final page = browser.pages.last;
      session.clear();
      page.finish();
      page.fail();
      await tester.pump(const Duration(seconds: 21));
      expect(session.error, isNull);
      expect(session.query, isEmpty);
      expect(session.loading, isFalse);
      expect(session.controller, isNull);
      expect(page.submissions, 0);
    },
  );

  testWidgets(
    'only trusted detail redirects open a native route and preserve a result',
    (tester) async {
      session.submit('漫畫');
      await tester.pump();
      final web = browser.pages.single;
      expect(
        await web.navigate('https://example.org/detail/1.html'),
        NavigationDecision.prevent,
      );
      expect(
        await web.navigate('javascript:void(0)'),
        NavigationDecision.prevent,
      );
      expect(opened, isEmpty);
      expect(
        await web.navigate('https://www.bilimanga.net/search.html?page=2'),
        NavigationDecision.navigate,
      );
      expect(
        await web.navigate('https://www.bilimanga.net/detail/4.html'),
        NavigationDecision.prevent,
      );
      expect(opened.single.id, 4);
      expect(session.snapshot?.items.single.id, 4);
      expect(session.loading, isFalse);
      expect(session.controller, isNull);
    },
  );

  testWidgets(
    'single-result card reuses detail metadata and ignores an obsolete route',
    (tester) async {
      session.submit('短名');
      await tester.pump();
      await browser.pages.single.navigate(
        'https://www.bilimanga.net/detail/4.html',
      );
      final original = opened.single;
      final book = Manga(
        id: 4,
        title: '完整標題',
        authors: '作者',
        cover: 'https://www.bilimanga.net/cover.jpg',
        status: '連載中',
      );
      session.updateResult(original, book);
      final card = session.snapshot!.items.single;
      expect(card.cover, book.cover);
      expect(card.title, book.title);
      expect(card.authors, book.authors);
      expect(card.status, book.status);
      expect(browser.pages, hasLength(1));
      session.updateResult(original, Manga(id: 4, title: '過期資料'));
      expect(session.snapshot!.items.single.title, book.title);
      session.clear();
      session.updateResult(card, book);
      expect(session.snapshot, isNull);
    },
  );
}
