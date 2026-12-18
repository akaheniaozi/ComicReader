import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'models.dart';
import 'search_characters.dart';

final _wideLetters = RegExp(r'[Ａ-Ｚａ-ｚ０-９]');
final _invisible = RegExp(r'[\u200B\uFEFF]');
final _spaces = RegExp(r'\s+');
final _authorPrefix = RegExp(r'^作者[:：]?');

/// 保留書名裡的特殊符號，只整理全形英數、不可見空格及多餘空白。
String normalizeSearch(String raw) => raw
    .replaceAllMapped(
      _wideLetters,
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .replaceAll(_invisible, '')
    .replaceAll(_spaces, ' ')
    .trim();

final _separators = RegExp(r"""[\s·・「」『』《》【】（）()，。！？、：~～!?,.:—–-]""");
String searchCacheKey(String input) =>
    simplifyForSearch(normalizeSearch(input).toLowerCase())
        .replaceAll('於', '于')
        .replaceAll('裏', '里')
        .replaceAll('裡', '里')
        .replaceAll('臺', '台');

String _fold(String text) {
  if (text.isEmpty) return '';
  final folded = searchCacheKey(text);
  final compact = folded.replaceAll(_separators, '');
  return compact.isEmpty ? folded : compact;
}

typedef _LibraryEntry = ({
  Manga book,
  String title,
  String alias,
  String author,
  List<String> tags,
});

_LibraryEntry _indexBook(Manga book) => (
  book: book,
  title: _fold(book.title),
  alias: _fold(book.alias),
  author: _fold(book.authors).replaceFirst(_authorPrefix, ''),
  tags: book.tags.map(_fold).toList(growable: false),
);

/// 只索引本機已有的資料。每次書架改變後重建一次，不隨每次輸入重整書名。
class LibrarySearch {
  LibrarySearch(Iterable<Manga> recent, Iterable<Manga> shelf)
    : _entries = recent
          .followedBy(shelf)
          .where((book) => book.id > 0 && book.title.isNotEmpty)
          .map(_indexBook)
          .toList(growable: false);
  LibrarySearch._indexed(this._entries);
  final Iterable<_LibraryEntry> _entries;

  int _score(_LibraryEntry row, String query, List<String> words) {
    if (row.title == query) return 0;
    if (row.alias == query || row.author == query) return 1;
    if (row.title.startsWith(query)) return 2;
    if (row.title.contains(query)) return 3;
    if (row.alias.contains(query)) return 4;
    if (row.author.contains(query)) return 5;
    for (final word in words) {
      if (!row.title.contains(word) &&
          !row.alias.contains(word) &&
          !row.author.contains(word) &&
          !row.tags.any((tag) => tag.contains(word))) {
        return -1;
      }
    }
    return 6;
  }

  List<Manga> find(String term, {Set<int>? exact}) {
    final query = _fold(term);
    if (query.isEmpty) return const [];
    final words = normalizeSearch(term)
        .split(' ')
        .map(_fold)
        .toList(growable: false);
    final groups = List.generate(7, (_) => <Manga>[]);
    for (final row in _entries) {
      if (row.title == query || row.alias == query) exact?.add(row.book.id);
      final score = _score(row, query, words);
      if (score >= 0) groups[score].add(row.book);
    }
    // 最近閱讀和收藏可能分別保留了新書名與舊別名，先比對再依 ID 合併。
    final seen = <int>{};
    return groups
        .expand((g) => g)
        .where((m) => seen.add(m.id))
        .toList(growable: false);
  }
}

/// 同分保留站點順序。搜尋結果不丟棄別名或簡繁轉換命中。
List<Manga> rankSearch(Iterable<Manga> items, String term) {
  final query = _fold(term);
  final groups = List.generate(6, (_) => <Manga>[]);
  for (final item in items) {
    final title = _fold(item.title);
    final author = _fold(item.authors).replaceFirst(_authorPrefix, '');
    final score = title == query
        ? 0
        : author == query
        ? 1
        : title.startsWith(query)
        ? 2
        : title.contains(query)
        ? 3
        : author.contains(query)
        ? 4
        : 5;
    groups[score].add(item);
  }
  return groups.expand((group) => group).toList(growable: false);
}

enum SearchFilter {
  all('全部'),
  ongoing('連載中'),
  finished('已完結'),
  saved('已收藏'),
  unsaved('未收藏'),
  reading('在讀');

  const SearchFilter(this.label);
  final String label;

  bool matches(Manga manga, {required bool saved, required bool reading}) =>
      switch (this) {
        SearchFilter.all => true,
        SearchFilter.ongoing =>
          manga.status.contains('連載') || manga.status.contains('连载'),
        SearchFilter.finished =>
          manga.status.contains('完結') || manga.status.contains('完结'),
        SearchFilter.saved => saved,
        SearchFilter.unsaved => !saved,
        SearchFilter.reading => reading,
      };
}

/// 聯想只使用本機資料。先列前綴相同的候選，其餘保留最近搜尋順序。
List<String> searchSuggestions(
  String input,
  Iterable<String> candidates, {
  Iterable<String> exclude = const [],
}) {
  final query = _fold(input);
  if (query.isEmpty) return const [];
  final prefixes = <String>[], contains = <String>[];
  final seen = <String>{query, ...exclude.map(_fold)};
  for (final candidate in candidates) {
    final folded = _fold(candidate);
    if (!folded.contains(query) || !seen.add(folded)) continue;
    if (folded.startsWith(query)) {
      prefixes.add(candidate);
      if (prefixes.length >= 6) break;
    } else if (contains.length < 6) {
      contains.add(candidate);
    }
  }
  return prefixes.followedBy(contains).take(6).toList(growable: false);
}

/// 只存已提交的關鍵字。輸入中的草稿、驗證碼及完整搜尋結果不落盤。
class SearchHistory {
  SearchHistory._(this._prefs, this._items);

  static const _key = 'manga.search.history.v1';
  static const limit = 12;
  static const _maxLength = 200;
  final SharedPreferences? _prefs;
  final List<String> _items;
  List<String> get items => List.unmodifiable(_items);

  static Future<SearchHistory> load() async {
    SharedPreferences? prefs;
    final items = <String>[];
    try {
      prefs = await SharedPreferences.getInstance();
      final seen = <String>{};
      for (final raw in prefs.getStringList(_key) ?? const <String>[]) {
        final term = normalizeSearch(raw);
        if (term.isNotEmpty &&
            term.length <= _maxLength &&
            seen.add(_fold(term))) {
          items.add(term);
        }
        if (items.length == limit) break;
      }
    } catch (_) {
      // 儲存空間暫不可用時仍可在本次執行中搜尋。
    }
    return SearchHistory._(prefs, items);
  }

  Future<void> record(String input) async {
    final query = normalizeSearch(input);
    if (query.isEmpty || query.length > _maxLength) return;
    final key = _fold(query);
    _items.removeWhere((item) => _fold(item) == key);
    _items.insert(0, query);
    if (_items.length > limit) _items.removeLast();
    await _save();
  }

  Future<void> remove(String? item) async {
    if (item == null) {
      _items.clear();
    } else {
      _items.remove(item);
    }
    await _save();
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final ok = _items.isEmpty
        ? await prefs.remove(_key)
        : await prefs.setStringList(_key, List.of(_items));
    if (!ok) throw StateError('搜尋記錄無法儲存');
  }
}

enum SearchView { verify, empty, results, web, limited, problem }

class SearchSnapshot {
  const SearchSnapshot(this.view, [this.items = const []]);
  final SearchView view;
  final List<Manga> items;

  /// Android 返回的 JSON 字串可能再包一層字串。不存在的欄位不能被當成「零結果」。
  static SearchSnapshot decode(Object? raw, String query) {
    dynamic json = raw;
    for (var i = 0; i < 2 && json is String; i++) {
      if (json.length > 2000000) break;
      try {
        json = jsonDecode(json);
      } on FormatException {
        return const SearchSnapshot(SearchView.web);
      }
    }
    if (json is! Map) return const SearchSnapshot(SearchView.web);
    if (json['view'] == 'problem') {
      return const SearchSnapshot(SearchView.problem);
    }
    if (json['view'] == 'limited') {
      return const SearchSnapshot(SearchView.limited);
    }
    if (json['view'] == 'verify') {
      return const SearchSnapshot(SearchView.verify);
    }
    final rows = json['items'];
    final books = <int, Manga>{};
    if (rows is List) {
      for (final row in rows.take(80)) {
        if (row is! Map) continue;
        final id = row['id'];
        if (id is! int || id <= 0 || books.containsKey(id)) continue;
        String field(String name) {
          final value = row[name];
          return value is String ? value.trim() : '';
        }

        final title = field('title');
        if (title.isEmpty) continue;
        final cover = Uri.tryParse(field('cover'));
        books[id] = Manga(
          id: id,
          title: title,
          cover:
              cover != null &&
                  cover.scheme == 'https' &&
                  cover.host.isNotEmpty &&
                  cover.userInfo.isEmpty
              ? cover.toString()
              : '',
          authors: field('author'),
          intro: field('desc'),
          status: field('status'),
        );
      }
    }
    if (books.isNotEmpty) {
      final keyword = json['keyword'];
      return SearchSnapshot(
        SearchView.results,
        rankSearch(
          books.values,
          keyword is String && keyword.trim().isNotEmpty ? keyword : query,
        ),
      );
    }
    return SearchSnapshot(
      json['view'] == 'empty' ? SearchView.empty : SearchView.web,
    );
  }
}

/// Only metadata already displayed by Discovery, never URLs for reading pages.
class DiscoveryIndex extends ChangeNotifier {
  final _books = <int, _LibraryEntry>{};
  int generation = 0;
  late final _index = LibrarySearch._indexed(_books.values);
  void add(Iterable<Manga> books) {
    var changed = false;
    for (final book in books) {
      if (book.id <= 0 || book.title.trim().isEmpty) continue;
      final old = _books.remove(book.id)?.book;
      _books[book.id] = _indexBook(
        Manga(
          id: book.id,
          title: book.title,
          alias: book.alias.isNotEmpty ? book.alias : old?.alias ?? '',
          authors: book.authors.isNotEmpty ? book.authors : old?.authors ?? '',
          tags: book.tags.isNotEmpty ? book.tags : old?.tags ?? const [],
          cover: book.cover,
          status: book.status,
        ),
      );
      if (_books.length > 1200) _books.remove(_books.keys.first);
      changed = true;
    }
    if (changed) {
      notifyListeners();
    }
  }

  List<Manga> find(String query, {Set<int>? exact}) =>
      _index.find(query, exact: exact);
  void clear() {
    generation++;
    _books.clear();

    notifyListeners();
  }
}
