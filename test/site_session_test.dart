import 'dart:async';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/site_session.dart';
import 'package:bilimanga_reader/core/store.dart';
import 'package:bilimanga_reader/ui/login_page.dart';
import 'package:bilimanga_reader/ui/login_theme.dart';
import 'package:bilimanga_reader/ui/theme.dart';
import 'package:bilimanga_reader/ui/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'search_fake.dart';

class _AccountNet extends Net {
  _AccountNet(this.page);
  final Future<String> page;
  @override
  Future<String> get(
    String path, {
    Map<String, String>? query,
    String? referer,
    bool mobile = true,
    int retries = 2,
    String? userAgent,
    Map<String, String>? extraHeaders,
  }) {
    expect(path, '/user.php');
    expect(retries, 0);
    return page;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bilimanga/siteSession');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MangaStore store;
  late BilimangaApi api;
  const success = '<a href="/login.php?do=logout">登出</a>';
  String header = '';
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await MangaStore.load();
    api = BilimangaApi();
    header = 'test=abc==; language=zh';
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'current');
      expect(call.arguments, isNull);
      return header;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    api.net.close();
    store.dispose();
  });
  Future<SessionStatus> verify(String html) => SiteSession.sync(
    api,
    store,
    createClient: () => _AccountNet(Future.value(html)),
  );
  test('帳號樣式只適用於本站表單，跟隨深淺主題且不操作欄位', () {
    for (final path in ['login.php', 'register.php', 'getpass.php']) {
      expect(isAccountForm('${Net.siteBase}/$path?do=submit'), isTrue);
    }
    expect(isAccountForm('${Net.siteBase}/user.php'), isFalse);
    expect(isAccountForm('https://example.org/login.php'), isFalse);
    for (final dark in [true, false]) {
      final script = accountStyle(
        mangaTheme(dark ? Brightness.dark : Brightness.light),
      );
      expect(script, contains(dark ? '#0e0f12' : '#f7f5f2'));
      expect(script, contains('manga-account-theme'));
      for (final forbidden in [
        '.value',
        'document.cookie',
        '.submit(',
        '.innerHTML',
        'addEventListener',
        'fetch(',
      ]) {
        expect(script, isNot(contains(forbidden)));
      }
    }
  });
  test('登入僅信任本站 HTTPS', () {
    expect(isSiteLoginUrl('${Net.siteBase}/login.php'), isTrue);
    for (final url in [
      'http://www.bilimanga.net/',
      'https://www.bilimanga.net.example.org/',
      'https://example.org@www.bilimanga.net/',
      'https://www.bilimanga.net:444/',
      'javascript:alert(1)',
      '/login.php',
    ]) {
      expect(isSiteLoginUrl(url), isFalse);
    }
  });
  test('會員名稱與站內頭像只在有效會話顯示', () async {
    expect(
      await verify(
        '$success<div class="nickname">雲朵</div><img class="avatar" src="/avatar/5.png">',
      ),
      SessionStatus.active,
    );
    expect(store.account, '雲朵');
    expect(store.avatar, endsWith('/avatar/5.png'));
    await verify(
      '$success<img class="avatar" src="https://other.invalid/1.png">',
    );
    expect(store.avatar, isNull);
    await verify('$success<img class="avatar" src="/avatar/2.png">');
    await verify('<input type="password">');
    expect(store.avatar, isNull);
    expect(store.account, isNull);
  });

  test('確認帳戶後才同步，不保存舊 Cookie 或密碼', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('manga.cookies.v1', '{"test":"legacy"}');
    await SiteSession.restore(api.net, store);
    expect(prefs.containsKey('manga.cookies.v1'), isFalse);
    expect(api.net.cookieSnapshot, isEmpty);
    expect(await verify('<input type="password">'), SessionStatus.signedOut);
    expect(store.loggedIn, isFalse);
    expect(await verify(success), SessionStatus.active);
    expect(store.loggedIn, isTrue);
    expect(api.net.cookieSnapshot['test'], 'abc==');
    expect(prefs.getKeys(), isNot(contains('manga.cookies.v1')));
    api.net.clearCookies();
    await SiteSession.restore(api.net, store);
    expect(api.net.cookieSnapshot['test'], 'abc==');
  });
  test('網路異常或驗證頁保留身分，明確過期才清除', () async {
    await verify(success);
    header = 'test=changed';
    expect(await verify('<input name="captcha">'), SessionStatus.verification);
    expect(await verify('<h1>會員中心</h1>'), SessionStatus.unavailable);
    expect(store.loggedIn, isTrue);
    expect(api.net.cookieSnapshot['test'], 'abc==');
    expect(await verify('<input type="password">'), SessionStatus.signedOut);
    expect(store.loggedIn, isFalse);
    expect(api.net.cookieSnapshot, isEmpty);
  });
  test('登出後不採用延遲到達的登入回應', () async {
    final result = Completer<String>();
    final request = SiteSession.sync(
      api,
      store,
      createClient: () => _AccountNet(result.future),
    );
    await Future<void>.delayed(Duration.zero);
    SiteSession.cancel();
    result.complete(success);
    expect(await request, SessionStatus.unavailable);
    expect(store.loggedIn, isFalse);
  });
  testWidgets('網頁登入僅開啟站點一次，載入失敗可以重試，不收集表單', (t) async {
    final browser = SearchTestPlatform();
    WebViewPlatform.instance = browser;
    await t.pumpWidget(
      MangaScope(
        api: api,
        store: store,
        images: MangaImages(api.net),
        child: const MaterialApp(home: LoginPage()),
      ),
    );
    await t.pump();
    final page = browser.pages.single;
    expect(await page.currentUrl(), '${Net.siteBase}/login.php');
    expect(
      await page.navigate('https://example.org/'),
      NavigationDecision.prevent,
    );
    page.finish();
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('已完成登入，確認狀態'), findsOneWidget);
    expect(page.submissions, 0);
    expect(page.resultReads, 0);
    expect(page.appearance, contains('manga-account-theme'));
    expect(page.entryLoads, 1);
    page.fail();
    await t.pumpAndSettle();
    await t.tap(find.text('重新載入'));
    await t.pump();
    expect(browser.pages, hasLength(2));
    browser.pages.last.finish();
    await t.pumpAndSettle();
  });
}
