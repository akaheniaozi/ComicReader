import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'browse_cache.dart';
import 'catalog_index.dart';
import 'models.dart';
import 'member_info.dart';
import 'net.dart';
import 'search.dart';

enum SessionStatus { active, signedOut, verification, unavailable }

typedef HomeStart = ({
  HomeSnapshot? snapshot,
  Future<List<MangaSection>>? request,
});

/// bilimanga.net 的結構化抓取層。
///
/// 站點改版時優先改這裡：所有選擇器都集中在 [_parseDetail]、[_parseChapterList]、
/// [_chapterImages] 三個方法裡，其餘是分頁與容錯邏輯。
class BilimangaApi {
  BilimangaApi({Net? net, this.preview, this.catalog}) : net = net ?? Net();

  final HomePreview? preview;
  final CatalogIndex? catalog;
  Future<HomeStart>? _startupHome;
  final _books = BookCache();
  final discovery = DiscoveryIndex();

  BookMemo bookMemo(int id) => _books.forBook(id);
  void refreshBook(int id) => _books.forget(id);
  void releaseBookCache() {
    _books.clear();
    discovery.clear();
  }

  final Net net;
  static const _verificationFields =
      'input[name="checkcode"], input[name="captcha"], input[name="verifycode"], '
      'input[name="code"], input[name="authcode"], img[src*="checkcode"], '
      'img[src*="captcha"], .cf-turnstile, .g-recaptcha';

  // ───────────────────────────── 帳號 ─────────────────────────────

  Future<bool> checkSession() async =>
      await sessionStatus() == SessionStatus.active;

  MemberInfo? member;
  Future<SessionStatus> sessionStatus() async {
    member = null;
    if (net.cookieSnapshot.isEmpty) return SessionStatus.signedOut;
    try {
      final doc = html_parser.parse(await net.get('/user.php', retries: 0));
      final body = _text(doc.body);
      if (doc.querySelector(_verificationFields) != null ||
          RegExp(r'人[工機机][驗验][證证]|[驗验][證证][碼码]').hasMatch(body)) {
        return SessionStatus.verification;
      }
      if (doc.querySelector('input[name="password"], input[type="password"]') !=
              null ||
          RegExp(r'請先登入|请先登录').hasMatch(body)) {
        return SessionStatus.signedOut;
      }
      if (doc.querySelector('a[href*="do=logout"]') != null ||
          RegExp(r'登出|退出登[錄录入陸]').hasMatch(body)) {
        member = MemberInfo.fromDocument(doc);
        return SessionStatus.active;
      }
    } on NetException catch (error) {
      if (error.blocked) return SessionStatus.verification;
    } catch (_) {
      // Unrecognised responses must not discard a saved session.
    }
    return SessionStatus.unavailable;
  }

  void adoptSession(Map<String, String> values) {
    _startupHome = null;
    releaseBookCache();
    net.restoreCookies(values);
  }

  Future<void> logout() async {
    _startupHome = null;
    try {
      await net
          .get('/login.php?do=logout', retries: 0)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 站點不一定有這個路由，忽略。
    } finally {
      releaseBookCache();
      net.clearCookies();
    }
  }

  // ───────────────────────────── 首頁 ─────────────────────────────

  /// 還原會話後即可與首幀建構並行。已登入時跳過公開快照。
  void prepareHome(Future<HomeSnapshot?> snapshot, {required bool loggedIn}) {
    _startupHome ??= _startHome(loggedIn ? null : snapshot);
  }

  Future<HomeStart> _startHome(Future<HomeSnapshot?>? snapshot) async {
    final saved = snapshot == null ? null : await snapshot;
    final request = saved?.fresh == true ? null : home();
    // 網路可能在首頁掛載前失敗；頁面稍後 await 同一個 Future 仍會取得錯誤。
    request?.ignore();
    return (snapshot: saved, request: request);
  }

  Future<HomeStart>? takeStartupHome() {
    final pending = _startupHome;
    _startupHome = null;
    return pending;
  }

  Future<List<MangaSection>> home() async {
    final html = await net.get('/');
    return _parseSections(html);
  }

  List<MangaSection> _parseSections(String html) {
    final doc = html_parser.parse(html);
    final sections = <MangaSection>[];
    for (final module in doc.querySelectorAll('div.module')) {
      final title = _text(module.querySelector('.module-title'));
      if (title.isEmpty) continue;
      final items = _parseAnchors(
        module.querySelectorAll('a[href*="/detail/"]'),
        limit: 30,
      );
      if (items.isEmpty) continue;
      final more = module.querySelector('.module-header-r a');
      sections.add(
        MangaSection(
          title: title,
          items: items,
          morePath: _sitePath(more?.attributes['href']),
          slides: module.querySelector('.module-slide-li') != null,
        ),
      );
    }
    return sections;
  }

  String _imageSource(dom.Element? img) {
    for (final key in ['data-src', 'data-original', 'data-lazy-src', 'src']) {
      final value = _attr(img, key);
      if (value == null ||
          value.contains('book-cover-no') ||
          value.contains('themes/')) {
        continue;
      }
      final url = _absolute(value);
      if (url.isNotEmpty) return url;
    }
    return '';
  }

  Manga _mangaFromAnchor(dom.Element anchor, int id) {
    final img = anchor.querySelector('img');
    final cover = _imageSource(img);
    var title = _text(anchor.querySelector('figcaption'));
    if (title.isEmpty) title = _text(anchor.querySelector('.book-title'));
    if (title.isEmpty) {
      title = _attr(img, 'alt') ?? _attr(anchor, 'title') ?? '';
    }
    if (title.isEmpty && anchor.children.isEmpty) title = _text(anchor);
    title = title.replaceAll(RegExp(r'\?\d{6,}$'), '').trim();
    var author = _text(anchor.querySelector('.module-slide-author .gray'));
    if (author.isEmpty) {
      author = _text(anchor.querySelector('.book-author'))
          .replaceFirst(RegExp(r'^作者\s*[:：]?\s*'), '');
    }
    final desc = _text(anchor.querySelector('.book-desc'));
    return Manga(
      id: id,
      title: title,
      cover: cover,
      authors: author.trim(),
      intro: desc,
    );
  }

  // ───────────────────────────── 搜尋 ─────────────────────────────

  /// 只提交站點表單一次；驗證交給使用者在搜尋頁完成。
  Future<List<Manga>> search(String keyword, {int page = 1}) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final html = await net.post('/search.html', {
      'searchkey': q,
      if (page > 1) 'page': '$page',
    }, referer: '${net.base}/search.html');
    final doc = html_parser.parse(html);
    if (doc.querySelector(_verificationFields) != null) {
      throw NetException('請在搜尋頁完成網站驗證', blocked: true);
    }
    return _parseAnchors(doc.querySelectorAll('a[href*="/detail/"]'));
  }

  List<Manga> _parseAnchors(List<dom.Element> anchors, {int? limit}) {
    final items = <int, Manga>{};
    for (final anchor in anchors) {
      final href = _sitePath(anchor.attributes['href']);
      if (href == null) continue;
      final id = _mangaId(href);
      if (id == null) continue;
      final manga = _mangaFromAnchor(anchor, id);
      if (manga.title.isEmpty) continue;
      final previous = items[id];
      if (previous == null ||
          (previous.cover.isEmpty && manga.cover.isNotEmpty)) {
        items[id] = manga;
      }
      if (limit != null && items.length >= limit) break;
    }
    return items.values.toList(growable: false);
  }

  // ───────────────────────────── 分類 / 更多 ─────────────────────────────

  Future<MangaListPage> listPage(String path) async {
    final generation = discovery.generation;
    final html = await net.get(path);
    final doc = html_parser.parse(html);
    final items = _parseAnchors(doc.querySelectorAll('a[href*="/detail/"]'));
    String? next;
    for (final anchor in doc.querySelectorAll('a')) {
      final text = _text(anchor).replaceAll(RegExp(r'\s+'), '');
      final href = _sitePath(anchor.attributes['href'], from: path);
      if (href == null ||
          net.resolve(path).removeFragment() == net.resolve(href)) {
        continue;
      }
      if (anchor.attributes['rel'] == 'next' ||
          anchor.classes.contains('next') ||
          RegExp(r'^下[一]?页[>»›]?$|^下[一]?頁[>»›]?$').hasMatch(text)) {
        next = href;
        break;
      }
    }
    if (generation == discovery.generation) discovery.add(items);
    return MangaListPage(items: items, nextPath: next);
  }

  // ───────────────────────────── 詳情 ─────────────────────────────

  Future<Manga> detail(int id) {
    final book = _books.forBook(id);
    return book.detail ??= _loadDetail(book, id);
  }

  Future<Manga> _loadDetail(BookMemo book, int id) async {
    try {
      final html = await net.get('/detail/$id.html');
      final manga = _parseDetail(html, id);
      if (manga.title == '漫畫 $id') book.detail = null;
      return manga;
    } catch (_) {
      book.detail = null;
      rethrow;
    }
  }

  Manga _parseDetail(String html, int id) {
    final doc = html_parser.parse(html);
    final cover = _imageSource(doc.querySelector('img.book-cover'));
    final title = _text(doc.querySelector('.book-title'));
    final alias = _text(doc.querySelector('.backupname'));
    final authors = <String>[
      _text(doc.querySelector('.authorname')),
      _text(doc.querySelector('.illname')),
    ].where((value) => value.isNotEmpty).toSet().join(' / ');

    final metaBits = doc
        .querySelectorAll('.book-layout-inline em')
        .map(_text)
        .where((value) => value.isNotEmpty)
        .toList(growable: false);

    final status = metaBits.firstWhere(
      (value) => RegExp(r'完[結结]|[連连][載载](?:中|$)|休[載载]').hasMatch(value),
      orElse: () => '',
    );

    final tags = doc
        .querySelectorAll('a.tag-small')
        .map(_text)
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList(growable: false);

    final summary =
        doc.querySelector('#bookSummary content') ??
        doc.querySelector('#bookSummary') ??
        doc.querySelector('.book-summary');

    final latest = _text(doc.querySelector('a.book-status .book-meta-r p'));
    final updated = _text(doc.querySelector('a.book-status .book-meta-l'));

    final volumes = <MangaVolume>[];
    final seenVolume = <String>{};
    for (final anchor in doc.querySelectorAll('a[href*="/vol_"]')) {
      final href = _sitePath(anchor.attributes['href']);
      if (href == null ||
          !href.startsWith('/detail/$id/vol_') ||
          !seenVolume.add(href)) {
        continue;
      }
      final match = RegExp(r'vol_(\d+)').firstMatch(href);
      if (match == null) continue;
      final label = _text(anchor);
      volumes.add(
        MangaVolume(
          index: int.tryParse(match.group(1)!) ?? 0,
          label: label.isEmpty ? '第 ${match.group(1)} 卷' : label,
          path: href,
        ),
      );
    }
    volumes.sort((a, b) => a.index.compareTo(b.index));

    return Manga(
      id: id,
      title: title.isEmpty ? '漫畫 $id' : title,
      alias: alias,
      cover: cover,
      authors: authors,
      status: status,
      intro: _text(summary),
      tags: tags,
      latest: latest,
      updated: updated,
      serializedAt: metaBits.join(' · '),
      volumes: volumes,
    );
  }

  // ───────────────────────────── 目錄 ─────────────────────────────

  /// 單卷章節列表（詳情頁 → 卷 → 章節）。
  Future<List<MangaChapter>> chaptersOfVolume(MangaVolume volume) async {
    final html = await net.get(volume.path, referer: '${Net.siteBase}/detail/');
    final id = RegExp(r'/detail/(\d+)/').firstMatch(volume.path)?.group(1);
    return _parseChapterList(html, volume.label, mangaId: id);
  }

  /// 一次請求取得可立即顯示的目錄快照。
  Future<List<MangaChapter>> catalogChapters(int mangaId) {
    final book = _books.forBook(mangaId);
    if (book.complete case final chapters?) return Future.value(chapters);
    return book.catalog ??= _loadCatalog(book, mangaId);
  }

  Future<List<MangaChapter>> _loadCatalog(BookMemo book, int mangaId) async {
    try {
      final html = await net.get('/read/$mangaId/catalog');
      final items = _parseChapterList(html, '', mangaId: '$mangaId');
      if (items.isEmpty) book.catalog = null;
      return items;
    } catch (error) {
      book.catalog = null;
      if (error is NetException && !error.blocked && error.statusCode != 429) {
        return const [];
      }
      rethrow;
    }
  }

  /// 分卷補齊章節。若部分失敗，保留快照中仍存在的項目。
  Future<List<MangaChapter>> allChapters(
    Manga manga, {
    List<MangaChapter>? catalog,
    bool Function()? cancelled,
    void Function()? onIncomplete,
  }) async {
    final book = _books.forBook(manga.id);
    if (book.complete != null && identical(book.complete, catalog)) {
      return book.complete!;
    }
    List<MangaChapter> remember(List<MangaChapter> result, bool valid) {
      if (valid && result.isNotEmpty && manga.volumes.isNotEmpty) {
        book.complete = List.unmodifiable(result);
        return book.complete!;
      }
      return result;
    }

    final merged = <int, MangaChapter>{};
    final volumes = manga.volumes;
    var incomplete = false;
    NetException? blocked;
    for (var i = 0; i < volumes.length; i += 3) {
      if (cancelled?.call() == true) return catalog ?? const [];
      final results = await Future.wait(
        volumes.skip(i).take(3).map((volume) async {
          try {
            return await chaptersOfVolume(volume);
          } on NetException catch (error) {
            if (error.blocked || error.statusCode == 429) blocked = error;
            return const <MangaChapter>[];
          } catch (_) {
            return const <MangaChapter>[];
          }
        }),
      );
      for (final chapters in results) {
        if (chapters.isEmpty) incomplete = true;
        for (final chapter in chapters) {
          merged.putIfAbsent(chapter.id, () => chapter);
        }
      }
      if (blocked != null || cancelled?.call() == true) break;
      if (i + 3 < volumes.length) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
    }
    if (cancelled?.call() == true) return catalog ?? const [];
    if (incomplete || blocked != null) onIncomplete?.call();
    if (blocked != null &&
        (catalog == null || catalog.isEmpty) &&
        merged.isEmpty) {
      throw blocked!;
    }
    if (catalog == null && blocked == null && (merged.isEmpty || incomplete)) {
      catalog = await catalogChapters(manga.id);
    }
    if (catalog == null || catalog.isEmpty) {
      return remember(merged.values.toList(), !incomplete && blocked == null);
    }

    // 依快照中的下一個共同章節定位缺項，保留分卷的順序與卷名。
    final before = <int, List<MangaChapter>>{};
    final seen = <int>{};
    var pending = <MangaChapter>[];
    for (final chapter in catalog) {
      if (!seen.add(chapter.id)) continue;
      if (!merged.containsKey(chapter.id)) {
        pending.add(chapter);
      } else if (pending.isNotEmpty) {
        before[chapter.id] = pending;
        pending = <MangaChapter>[];
      }
    }
    return remember([
      for (final chapter in merged.values) ...[...?before[chapter.id], chapter],
      ...pending,
    ], !incomplete && blocked == null);
  }

  List<MangaChapter> _parseChapterList(
    String html,
    String volumeLabel, {
    String? mangaId,
  }) {
    final doc = html_parser.parse(html);
    final chapters = <MangaChapter>[];
    final seen = <int>{};
    for (final anchor in doc.querySelectorAll('a[href*="/read/"]')) {
      final href = _sitePath(anchor.attributes['href']);
      if (href == null) continue;
      // 「最後更新」那條是 a.book-status，混進目錄會變成一行假章節。
      final classes = anchor.attributes['class'] ?? '';
      if (classes.contains('book-status')) continue;
      final match = RegExp(r'/read/(\d+)/(\d+)\.html').firstMatch(href);
      if (match == null || (mangaId != null && match.group(1) != mangaId)) {
        continue;
      }
      final id = int.tryParse(match.group(2)!) ?? 0;
      if (id == 0 || !seen.add(id)) continue;
      final title = _text(anchor.querySelector('.chapter-title'));
      chapters.add(
        MangaChapter(
          id: id,
          title: title.isEmpty ? _text(anchor) : title,
          volume: volumeLabel,
          path: href,
        ),
      );
    }
    return chapters;
  }

  // ───────────────────────────── 章節圖片 ─────────────────────────────

  /// 診斷僅回報狀態與數量，不輸出網址、頁面正文、使用者資訊或憑證。
  Future<String> diagnoseChapter(int mangaId) async {
    final buffer = StringBuffer();
    try {
      final catalog = await catalogChapters(mangaId);
      buffer.writeln('目錄 ${catalog.length} 話');
      if (catalog.isEmpty) return buffer.toString();
      final path = catalog.first.path;
      final html = await net.get(
        path,
        referer: '${net.base}/read/$mangaId/catalog',
      );
      final images = _chapterImages(html);
      buffer.writeln('章節頁 ${html.length} 字，解析到 ${images.length} 張圖');
      if (images.isNotEmpty) {
        final image = await net.fetchImage(
          images.first,
          referer: net.resolve(path).toString(),
        );
        buffer.writeln('首圖 ${image.bytes.length} B，格式 ${image.formatName}');
      }
    } on NetException catch (error) {
      buffer.writeln(
        error.blocked ? '站點暫時限制存取' : '請求失敗 ${error.statusCode ?? ''}',
      );
    } catch (_) {
      buffer.writeln('診斷未完成，請稍後重試。');
    }
    return buffer.toString();
  }

  Future<ChapterPages> chapter(int mangaId, int chapterId) async {
    final images = <String>[];
    final seen = <String>{};
    final visited = <String>{};
    Map<String, String> head = const <String, String>{};
    String? title;
    int? nextId;
    var cursor = '/read/$mangaId/$chapterId.html';
    var guard = 0;

    while (cursor.isNotEmpty && guard++ < 40 && visited.add(cursor)) {
      final html = await net.get(
        cursor,
        referer: '${Net.siteBase}/read/$mangaId/$chapterId.html',
      );
      final params = _readParams(html);
      if (head.isEmpty) head = params;
      final name = params['chaptername'];
      if (title == null && name != null && name.isNotEmpty) title = name;

      for (final image in _chapterImages(html)) {
        if (seen.add(image)) images.add(image);
      }

      // 少數話被拆成多個 /read 頁（url_next 仍指向本話），繼續跟進；跨話即停。
      final nextUrl = _sitePath(params['url_next'], from: cursor);
      if (nextUrl == null) break;
      final id = _idOfReadUrl(nextUrl, mangaId);
      if (id != chapterId) {
        nextId = id;
        break;
      }
      cursor = nextUrl;
    }

    if (images.isEmpty) {
      throw NetException('這一話沒解析到圖片：可能是站點改版，或該話需要登錄 / 會員。');
    }
    return ChapterPages(
      mangaId: mangaId,
      chapterId: chapterId,
      title: (title == null || title.isEmpty) ? '第 $chapterId 話' : title,
      images: images,
      previousId: _idOfReadUrl(head['url_previous'], mangaId),
      nextId: nextId,
    );
  }

  Map<String, String> _readParams(String html) {
    final match = RegExp(
      r'(?:var|let|const)\s+ReadParams\s*=\s*\{(.*?)\}\s*;?',
      dotAll: true,
    ).firstMatch(html);
    if (match == null) return <String, String>{};
    final result = <String, String>{};
    final entryPattern = RegExp(r'''["']?(\w+)["']?\s*:\s*(["'])(.*?)\2''');
    for (final entry in entryPattern.allMatches(match.group(1)!)) {
      result[entry.group(1)!] = entry.group(3)!.replaceAll(r'\/', '/');
    }
    return result;
  }

  int? _idOfReadUrl(String? url, int mangaId) {
    final path = _sitePath(url);
    if (path == null) return null;
    final match = RegExp(r'^/read/(\d+)/(\d+)(?:_\d+)?\.html$')
        .firstMatch(Uri.parse(path).path);
    if (match == null || match.group(1) != '$mangaId') return null;
    final id = int.tryParse(match.group(2)!);
    if (id == null || id <= 0) return null;
    return id;
  }

  List<String> _chapterImages(String html) {
    final doc = html_parser.parse(html);
    final scope =
        doc.querySelector('#acontentz') ?? doc.body ?? doc.documentElement!;
    final images = <String>[];
    final seen = <String>{};

    for (final img in scope.querySelectorAll('img')) {
      final url = _imageSource(img);
      if (_looksLikePage(url) && seen.add(url)) images.add(url);
    }
    return images;
  }

  static bool _looksLikePage(String url) {
    if (url.isEmpty) return false;
    final lower = url.toLowerCase();
    if (lower.contains('ok.avif')) return false; // 站點的 AVIF 能力探針
    if (lower.contains('themes/')) return false;
    if (lower.contains('book-cover-no')) return false;
    if (lower.contains('noauthor')) return false;
    if (lower.contains('/images/')) return false;
    if (lower.contains('logo')) return false;
    if (lower.contains('/ads')) return false;
    if (lower.contains('icon')) return false;
    if (lower.contains('label_')) return false;
    final path = lower.split('?').first;
    return path.endsWith('.jpg') ||
        path.endsWith('.jpeg') ||
        path.endsWith('.png') ||
        path.endsWith('.webp') ||
        path.endsWith('.avif');
  }

  // ───────────────────────────── 工具 ─────────────────────────────

  static int? _mangaId(String href) {
    final match = RegExp(r'/detail/(\d+)').firstMatch(href);
    if (match == null) return null;
    final id = int.tryParse(match.group(1)!);
    return (id == null || id <= 0) ? null : id;
  }

  static String _text(dom.Element? element) => element == null
      ? ''
      : element.text.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String? _attr(dom.Element? element, String name) {
    final value = element?.attributes[name];
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String? _sitePath(String? href, {String from = '/'}) {
    if (href == null || href.trim().isEmpty || href.trim().startsWith('#')) {
      return null;
    }
    final raw = Uri.tryParse(href.trim());
    if (raw == null) return null;
    final uri = net.resolve(from).resolveUri(raw);
    if (uri.scheme != net.resolve('/').scheme ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.origin != net.resolve('/').origin) {
      return null;
    }
    return uri.path + (uri.hasQuery ? '?${uri.query}' : '');
  }

  String _absolute(String value) {
    final raw = Uri.tryParse(value);
    if (raw == null) return '';
    final uri = net.resolve('/').resolveUri(raw);
    if (uri.scheme != net.resolve('/').scheme ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return '';
    }
    return uri.removeFragment().toString();
  }
}
