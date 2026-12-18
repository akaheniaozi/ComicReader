import 'dart:io';

import 'package:bilimanga_reader/core/api.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureNet extends Net {
  final pages = <String, String>{};
  final calls = <String>[];
  final fields = <Map<String, String>>[];
  final blocked = <String>{};

  @override
  Future<String> get(
    String path, {
    Map<String, String>? query,
    String? referer,
    bool mobile = true,
    int retries = 2,
    String? userAgent,
    Map<String, String>? extraHeaders,
  }) async {
    calls.add(path);
    if (blocked.contains(path)) {
      throw NetException('blocked', blocked: true, statusCode: 403);
    }
    return pages[path] ?? (throw NetException('missing', statusCode: 404));
  }

  @override
  Future<String> post(
    String path,
    Map<String, String> fields, {
    String? referer,
  }) {
    this.fields.add(fields);
    return get(path);
  }
}

Manga _book(int volumes) => Manga(
  id: 1,
  title: '測試',
  volumes: [
    for (var i = 1; i <= volumes; i++)
      MangaVolume(index: i, label: '第$i卷', path: '/detail/1/vol_$i.html'),
  ],
);
MangaChapter _chapter(int id) => MangaChapter(id: id, title: '$id');
String _links(List<int> ids) =>
    ids.map((id) => '<a href="/read/1/$id.html">第$id話</a>').join();

void main() {
  late _FixtureNet net;
  late BilimangaApi api;
  setUp(() {
    net = _FixtureNet();
    api = BilimangaApi(net: net);
  });
  tearDown(() => net.close());

  test('隨附首頁、詳情和分卷樣本相容', () async {
    Future<String> sample(String name) =>
        File('tool/fixtures/$name.html').readAsString();
    net.pages['/'] = await sample('home');
    net.pages['/detail/1.html'] = await sample('detail');
    net.pages['/detail/1/vol_15.html'] = await sample('volume');
    final sections = await api.home();
    expect(sections.first.title, '勇者新推');
    expect(sections.first.items.first.cover, contains('/files/cartoon/image/'));
    final book = await api.detail(1);
    expect(book.title, '葬送的芙莉蓮');
    expect(book.status, '連載中');
    expect(book.volumes.length, 15);
    final chapters = await api.chaptersOfVolume(book.volumes.last);
    expect(chapters.first.title, '第138話 逆賊');
    expect(chapters.first.volume, book.volumes.last.label);
  });

  test('空白、錯誤與驗證畫面不會被判斷為已登入', () async {
    net.restoreCookies({'session': 'pending'});
    for (final page in [
      '',
      '<h1>伺服器異常</h1>',
      "<input name='password'><p>會員中心</p>",
      '<input name="captcha"><p>個人中心</p>',
      '<h1>會員中心</h1>請完成人工驗證',
    ]) {
      net.pages['/user.php'] = page;
      expect(await api.checkSession(), isFalse);
    }
    net.pages['/user.php'] = '<a href="/login.php?do=logout">登出</a>';
    expect(await api.checkSession(), isTrue);
    net.clearCookies();
    expect(await api.checkSession(), isFalse);
  });

  test('搜尋只提交一次，遇到網站驗證就返回可辨識提示', () async {
    net.pages['/search.html'] = '<input name="checkcode">';
    await expectLater(
      api.search('  樣本  '),
      throwsA(isA<NetException>().having((e) => e.blocked, 'blocked', true)),
    );
    expect(net.calls, ['/search.html']);
    expect(net.fields.single, {'searchkey': '樣本'});
    net.pages['/search.html'] = '<div>沒有搜尋結果</div>';
    expect(await api.search('空'), isEmpty);
    expect(net.calls.length, 2);
  });

  test('解析延遲載入的封面、重複連結與相對分頁', () async {
    net.pages['/list?page=1'] = '''
      <a href="/detail/1.html"></a>
      <a href="/detail/1.html"><img src="/themes/mobile/book-cover-no.svg" data-lazy-src="//cdn.example/a.jpg" alt="甲"></a>
      <a href="/detail/1.html">甲</a>
      <a href="/detail/2.html">乙</a>
      <a href="https://other.invalid/detail/3.html">丙</a>
      <a href="javascript:void(0)" rel="next">下一頁</a>
      <a href="//other.invalid/list?page=2">下一页</a>
      <a href="/list?page=1#anchor">下一頁</a>
      <a href="?page=2">下 一 页</a>''';
    final result = await api.listPage('/list?page=1');
    expect(result.items.map((item) => item.title), ['甲', '乙']);
    expect(result.items.first.cover, 'https://cdn.example/a.jpg');
    expect(result.nextPath, '/list?page=2');
  });

  test('目錄快照保留分卷缺項，合併時補齊卷名並避免重複下載', () async {
    net.pages['/detail/1/vol_1.html'] = _links([1, 2, 2]);
    net.pages['/detail/1/vol_3.html'] = _links([4, 5]);
    final catalog = [1, 3, 4, 6].map(_chapter).toList();
    final result = await api.allChapters(_book(3), catalog: catalog);
    expect(result.map((e) => e.id), [1, 2, 3, 4, 5, 6]);
    expect(result.first.volume, '第1卷');
    expect(result[3].volume, '第3卷');
    expect(net.calls.length, 3);
    expect(
      (await api.allChapters(_book(0), catalog: catalog)).map((e) => e.id),
      [1, 3, 4, 6],
    );
    expect(net.calls.length, 3);
  });

  test('分卷失敗時由快照補齊；排除其他漫畫及站外網址', () async {
    net.pages['/detail/1/vol_1.html'] = _links([1, 2]);
    net.pages['/read/1/catalog'] =
        '${_links([1, 3])}'
        '<a href="/read/2/4.html">其他</a>'
        '<a href="https://other.invalid/read/1/5.html">站外</a>'
        '<a class="book-status" href="/read/1/6.html">最新話</a>';
    var incomplete = false;
    final result = await api.allChapters(
      _book(2),
      onIncomplete: () => incomplete = true,
    );
    expect(incomplete, isTrue);
    expect(result.map((e) => e.id), [1, 2, 3]);
  });

  test('離開詳情或受到存取限制就停止後續批次', () async {
    await api.allChapters(_book(8), cancelled: () => net.calls.isNotEmpty);
    expect(net.calls.length, 3);
    net.calls.clear();
    net.blocked.add('/detail/1/vol_1.html');
    await expectLater(api.allChapters(_book(8)), throwsA(isA<NetException>()));
    expect(net.calls.length, 3);
  });

  test('同話分頁只跟進相同章節，最後一頁才決定下一話', () async {
    net.pages['/read/1/12.html'] = '''
      <script>var ReadParams={chaptername:'第一話',url_previous:'/read/1/11.html',url_next:'/read/1/12_2.html'}</script>
      <div id="acontentz"><img data-src="/a.jpg"><img src="/a.jpg"></div>''';
    net.pages['/read/1/12_2.html'] = '''
      <script>const ReadParams={"url_next":"/read/1/123.html"};</script>
      <div id="acontentz"><img data-original="//cdn.example/b.webp"></div>''';
    final result = await api.chapter(1, 12);
    expect(result.title, '第一話');
    expect(result.previousId, 11);
    expect(result.nextId, 123);
    expect(result.images, [
      '${Net.siteBase}/a.jpg',
      'https://cdn.example/b.webp',
    ]);
    expect(net.calls.length, 2);
  });
}
