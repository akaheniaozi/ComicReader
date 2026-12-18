import 'dart:convert';

import 'package:bilimanga_reader/core/models.dart';
import 'package:bilimanga_reader/core/search.dart';
import 'package:bilimanga_reader/core/search_site.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalization keeps punctuation and emoji in titles', () {
    expect(normalizeSearch('  ＥＶＡ　 ２０２６\n ＡＺａｚ '), 'EVA 2026 AZaz');
    expect(normalizeSearch(' \u200b\uFEFF\t \n'), isEmpty);
    expect(normalizeSearch("  漫畫 ＋＃ ' & 😊"), "漫畫 ＋＃ ' & 😊");
  });

  test('簡繁、標點與作者混合匹配，保留送出的原詞', () {
    final index = LibrarySearch([
      Manga(id: 7, title: '葬送的芙莉蓮！', authors: '山田鐘人', tags: ['冒險']),
    ], const []);
    expect(index.find('芙莉莲 山田 冒险').single.id, 7);
    expect(index.find('《葬送的芙莉莲》').single.id, 7);
    expect(searchCacheKey('Ａ漫畫'), searchCacheKey('a漫画'));
    expect(searchCacheKey('C++'), isNot(searchCacheKey('C')));
    expect(normalizeSearch('《葬送的芙莉莲》'), '《葬送的芙莉莲》');
  });

  test('rank by exact title, author, prefix, partial title and author', () {
    final books = [
      Manga(id: 1, title: '別名'),
      Manga(id: 2, title: '書名', authors: 'ABC eva'),
      Manga(id: 3, title: 'neo EVA'),
      Manga(id: 4, title: 'Eva 20'),
      Manga(id: 5, title: 'Eva 21'),
      Manga(id: 6, title: '作者命中', authors: '作者： E V A'),
      Manga(id: 7, title: 'ＥＶＡ'),
    ];
    expect(rankSearch(books, ' eva ').map((m) => m.id), [7, 6, 4, 5, 3, 2, 1]);
  });

  test('suggestions prefer prefixes and omit duplicates and the draft', () {
    expect(searchSuggestions(' 空 ', ['天空', '空', '空島', '空 島', '空中', '蒼空']), [
      '空島',
      '空中',
      '天空',
      '蒼空',
    ]);
    expect(searchSuggestions('A', ['a', 'Ａ', 'ab', 'ＡＢ']), ['ab']);
    expect(searchSuggestions('書', List.generate(30, (n) => '書$n')).length, 6);
    expect(searchSuggestions('\u200b', ['書']), isEmpty);
  });

  test('status and shelf filters use independent metadata', () {
    final book = Manga(id: 1, title: '漫畫', status: '连载中');
    bool matches(SearchFilter f) =>
        f.matches(book, saved: false, reading: true);
    expect(matches(SearchFilter.all), isTrue);
    expect(matches(SearchFilter.ongoing), isTrue);
    expect(matches(SearchFilter.finished), isFalse);
    expect(matches(SearchFilter.saved), isFalse);
    expect(matches(SearchFilter.unsaved), isTrue);
    expect(matches(SearchFilter.reading), isTrue);
    expect(
      SearchFilter.finished.matches(
        book.copyWith(status: '已完結'),
        saved: true,
        reading: false,
      ),
      isTrue,
    );
    expect(
      SearchFilter.ongoing.matches(
        book.copyWith(status: ''),
        saved: false,
        reading: false,
      ),
      isFalse,
    );
  });

  test('history is bounded, deduplicated, removable and persistent', () async {
    SharedPreferences.setMockInitialValues({});
    final history = await SearchHistory.load();
    await history.record(' \t ');
    await history.record('a' * 201);
    expect(history.items, isEmpty);
    await history.record('ｅｖａ');
    await history.record('  天 空 ');
    await history.record('E V A');
    expect(history.items, ['E V A', '天 空']);
    for (var n = 0; n < SearchHistory.limit; n++) {
      await history.record('書$n');
    }
    final loaded = await SearchHistory.load();
    expect(loaded.items.length, SearchHistory.limit);
    expect(loaded.items.first, '書${SearchHistory.limit - 1}');
    expect(loaded.items.last, '書0');
    await loaded.remove('書0');
    expect((await SearchHistory.load()).items, isNot(contains('書0')));
    await loaded.remove(null);
    expect((await SearchHistory.load()).items, isEmpty);
  });

  test(
    'malformed stored history does not prevent searching or saving',
    () async {
      SharedPreferences.setMockInitialValues({'manga.search.history.v1': 42});
      final history = await SearchHistory.load();
      expect(history.items, isEmpty);
      await history.record('測試');
      expect((await SearchHistory.load()).items, ['測試']);
    },
  );

  test('decode either WebView result envelope and ignore malformed rows', () {
    final payload = jsonEncode({
      'view': 'results',
      'keyword': '主角',
      'items': [
        null,
        {'id': 0, 'title': '無效 ID'},
        {'id': 1, 'title': '  '},
        {'id': 2, 'title': ' 配角 ', 'cover': 'javascript:void(0)', 'author': 22},
        {'id': 2, 'title': '重複'},
        {
          'id': 3,
          'title': '主角',
          'author': '作者',
          'status': '連載中',
          'cover': 'https://example.org/a.jpg',
          'desc': '內容',
        },
      ],
    });
    for (final raw in [payload, jsonEncode(payload)]) {
      final result = SearchSnapshot.decode(raw, '配角');
      expect(result.view, SearchView.results);
      expect(result.items.map((m) => m.title), ['主角', '配角']);
      expect(result.items.first.cover, 'https://example.org/a.jpg');
      expect(result.items.first.subtitle, '作者 · 連載中');
      expect(result.items.first.intro, '內容');
      expect(result.items.last.cover, isEmpty);
      expect(result.items.last.authors, isEmpty);
    }
  });

  test('only confirmed empty results are presented as empty', () {
    for (final invalid in [
      null,
      123,
      '{',
      '[]',
      '{}',
      '{"view":"results","items":[]}',
    ]) {
      expect(SearchSnapshot.decode(invalid, 'query').view, SearchView.web);
    }
    expect(
      SearchSnapshot.decode('{"view":"empty"}', 'q').view,
      SearchView.empty,
    );
    final verify = SearchSnapshot.decode(
      '{"view":"verify","items":[{"id":1,"title":"其他漫畫"}]}',
      'q',
    );
    expect(verify.view, SearchView.verify);
    expect(verify.items, isEmpty);
  });

  test(
    'navigation is limited to original HTTPS search and exact detail paths',
    () {
      const origin = 'https://www.bilimanga.net';
      expect(SearchSite.isSearchPage(SearchSite.entry), isTrue);
      expect(
        SearchSite.isSearchPage(Uri.parse('$origin/search.html?page=2')),
        isTrue,
      );
      expect(
        SearchSite.detailId(Uri.parse('$origin/detail/123.html?q=2')),
        123,
      );
      for (final domain in [
        'http://www.bilimanga.net',
        'https://www.bilimanga.net:8443',
        'https://www.bilimanga.net.example.org',
        'https://other@www.bilimanga.net',
        '//www.bilimanga.net',
      ]) {
        expect(
          SearchSite.isSearchPage(Uri.parse('$domain/search.html')),
          isFalse,
        );
        expect(
          SearchSite.detailId(Uri.parse('$domain/detail/123.html')),
          isNull,
        );
      }
      expect(SearchSite.isSearchPage(null), isFalse);
      expect(SearchSite.detailId(Uri.parse('$origin/detail/0.html')), isNull);
      expect(
        SearchSite.detailId(Uri.parse('$origin/detail/1.html.evil')),
        isNull,
      );
      expect(
        SearchSite.detailId(Uri.parse('$origin/path/detail/1.html')),
        isNull,
      );
    },
  );

  test(
    'special characters are passed to the search form as one JSON value',
    () async {
      final assets = await SearchAssets.load();
      const value = "a')\\\"\nb +&?#";
      expect(assets.submit(value).trim(), endsWith('(${jsonEncode(value)})'));
    },
  );

  test(
    'bundled search styles include both themes and scoped form controls',
    () async {
      final assets = await SearchAssets.load();
      expect(assets.appearance(true), isNot(contains('__SEARCH_CSS__')));
      expect(assets.appearance(true), contains('reader-feedback'));
      expect(assets.appearance(true), contains('#refresh-code'));
      expect(assets.appearance(true), endsWith("('dark')"));
      expect(assets.appearance(false), endsWith("('light')"));
      expect(assets.collect, contains('JSON.stringify'));
    },
  );
}
