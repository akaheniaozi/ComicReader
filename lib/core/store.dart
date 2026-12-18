import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'member_info.dart';
import 'reading_preferences.dart';

/// 書架 / 閱讀進度 / 最近閱讀。全部落在 SharedPreferences，無需帳號。
class MangaStore extends ChangeNotifier {
  MangaStore._(
    this._prefs,
    this._shelf,
    this._progress,
    this._recent,
    this._recentDetails,
    this._pins,
  ) {
    simplified = ValueNotifier(_prefs.getBool('manga.simplified') ?? false);
    _themeChanges = ValueNotifier(themeMode);
    readingPreferences = ReadingPreferences(_prefs);
  }

  static const _kShelf = 'manga.shelf.v1';
  static const _kPins = 'manga.shelf.pins.v1';
  static const _kProgress = 'manga.progress.v1';
  static const _kRecent = 'manga.recent.v1';
  static const _kRecentDetails = 'manga.recent.details.v1';
  static const _kSession = 'manga.cookies.v1';
  static const _kAccount = 'manga.account.v1';

  final SharedPreferences _prefs;
  late final ReadingPreferences readingPreferences;
  final List<Manga> _shelf;
  final Map<int, ReadingProgress> _progress;
  final List<int> _recent;
  final Map<int, Manga> _recentDetails;
  final Set<int> _pins;
  int _historyVersion = 0;
  late final ValueNotifier<String> _themeChanges;
  ValueListenable<String> get themeChanges => _themeChanges;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    simplified.dispose();
    _themeChanges.dispose();
    readingPreferences.dispose();
    super.dispose();
  }

  static Object? _readJson(SharedPreferences prefs, String key) {
    final raw = prefs.get(key);
    if (raw is! String || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  static Iterable<Manga> _readManga(Object? items) sync* {
    if (items is! List) return;
    final ids = <int>{};
    for (final item in items.whereType<Map<String, dynamic>>()) {
      try {
        final manga = Manga.fromJson(item);
        if (manga.id > 0 && ids.add(manga.id)) yield manga;
      } on TypeError {
        // 只略過損壞的紀錄，保留其餘資料。
      }
    }
  }

  static Future<MangaStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    final shelf = _readManga(_readJson(prefs, _kShelf)).toList();
    final progress = <int, ReadingProgress>{};
    final recent = <int>[];

    final progressRaw = _readJson(prefs, _kProgress);
    if (progressRaw is Map<String, dynamic>) {
      for (final entry in progressRaw.entries) {
        final id = int.tryParse(entry.key);
        final value = entry.value;
        if (id == null || id <= 0 || value is! Map<String, dynamic>) continue;
        try {
          final item = ReadingProgress.fromJson({'mangaId': id, ...value});
          if (item.mangaId == id && item.chapterId > 0) progress[id] = item;
        } on TypeError {
          // 舊版本單筆資料欄位格式錯誤。
        }
      }
    }

    final recentRaw = _readJson(prefs, _kRecent);
    if (recentRaw is List) {
      for (final item in recentRaw) {
        final id = int.tryParse('$item');
        if (id != null && id > 0 && !recent.contains(id)) recent.add(id);
        if (recent.length == 30) break;
      }
    }

    final recentDetails = {
      for (final manga in _readManga(_readJson(prefs, _kRecentDetails)))
        if (recent.contains(manga.id)) manga.id: manga,
    };
    // 舊版只存 ID。先補全書架裡已有的資料，之後取消收藏也能繼續閱讀。
    final before = recentDetails.length;
    for (final manga in shelf) {
      if (recent.contains(manga.id)) {
        recentDetails.putIfAbsent(manga.id, () => manga);
      }
    }
    final pins = _readJson(prefs, _kPins);
    final shelfIds = shelf.map((book) => book.id).toSet();
    final store = MangaStore._(
      prefs,
      shelf,
      progress,
      recent,
      recentDetails,
      pins is List
          ? pins.whereType<int>().where(shelfIds.contains).toSet()
          : <int>{},
    );
    if (before != recentDetails.length) {
      try {
        await store._saveRecentDetails();
      } catch (_) {
        // 仍可從原有資料載入，下次啟動再補寫。
      }
    }
    return store;
  }

  List<Manga> get shelf => List<Manga>.unmodifiable(_shelf);
  int get shelfCount => _shelf.length;

  String? _string(String key) {
    final value = _prefs.get(key);
    return value is String ? value : null;
  }

  // ───────────────────────────── 帳號會話 ─────────────────────────────

  /// 已登入的帳號名（未登入為 null）。
  late final ValueNotifier<bool> simplified;
  Future<void> setSimplified(bool value) async {
    if (await _prefs.setBool('manga.simplified', value) && !_disposed) {
      simplified.value = value;
      notifyListeners();
    }
  }

  MemberInfo? _member;
  MemberInfo? get member => loggedIn ? _member : null;
  String? _avatar;
  String? get avatar => loggedIn ? _avatar : null;
  String? get account => _string(_kAccount);

  bool get loggedIn => account != null && account!.isNotEmpty;

  // WebView owns the session. Only a display label is kept in preferences.
  Future<void> rememberAccount(
    String account, {
    String? avatar,
    MemberInfo? member,
  }) async {
    if (!await _prefs.setString(_kAccount, account)) {
      throw StateError('無法儲存帳號狀態');
    }
    _member = member;
    _avatar = avatar;
    notifyListeners();
  }

  Future<void> discardLegacyCookies() async {
    if (_prefs.containsKey(_kSession)) await _prefs.remove(_kSession);
  }

  Future<void> clearSession() async {
    await _prefs.remove(_kSession);
    _member = null;
    _avatar = null;
    await _prefs.remove(_kAccount);
    notifyListeners();
  }

  bool inShelf(int id) => _shelf.any((manga) => manga.id == id);

  bool isPinned(int id) => _pins.contains(id);

  Future<bool> _savePins() =>
      _prefs.setString(_kPins, jsonEncode(_pins.toList()));

  Future<void> setPinned(int id, bool pinned) async {
    if (!inShelf(id) || isPinned(id) == pinned) return;
    if (pinned) {
      _pins.add(id);
    } else {
      _pins.remove(id);
    }
    await _savePins();
    if (!_disposed) notifyListeners();
  }

  ReadingProgress? progressOf(int id) => _progress[id];

  List<Manga> get recentManga {
    return [
      for (final id in _recent)
        if (_recentDetails[id] case final manga?) manga,
    ];
  }

  Future<void> toggleShelf(Manga manga) =>
      inShelf(manga.id) ? removeFromShelf(manga.id) : addToShelf(manga);

  Future<void> addToShelf(Manga manga) async {
    if (inShelf(manga.id)) return;
    _shelf.insert(0, manga);
    await _saveShelf();
    notifyListeners();
  }

  Future<void> removeFromShelf(int id) async {
    _shelf.removeWhere((item) => item.id == id);
    await Future.wait<void>([_saveShelf(), if (_pins.remove(id)) _savePins()]);
    if (!_disposed) notifyListeners();
  }

  Future<bool> _saveRecentDetails() => _prefs.setString(
    _kRecentDetails,
    jsonEncode(_recentDetails.values.toList()),
  );

  Future<void> saveProgress(ReadingProgress progress, {Manga? manga}) async {
    _progress[progress.mangaId] = progress;
    final id = progress.mangaId;
    var updateDetails = false;
    final item =
        manga ??
        _recentDetails[id] ??
        _shelf.where((m) => m.id == id).firstOrNull;
    if (item != null && item.id == id && _recentDetails[id] != item) {
      _recentDetails[id] = item;
      updateDetails = true;
    }
    final reorder = _recent.isEmpty || _recent.first != progress.mangaId;
    if (reorder) {
      _recent.remove(progress.mangaId);
      _recent.insert(0, progress.mangaId);
      if (_recent.length > 30) {
        final removed = _recent.removeLast();
        if (_recentDetails.remove(removed) != null) updateDetails = true;
      }
    }
    // 同一輪排入寫入，避免較早的寫入在清除歷史後又覆蓋最近清單。
    await Future.wait([
      _prefs.setString(
        _kProgress,
        jsonEncode(
          _progress.map((key, value) => MapEntry('$key', value.toJson())),
        ),
      ),
      if (reorder) _prefs.setString(_kRecent, jsonEncode(_recent)),
      if (updateDetails) _saveRecentDetails(),
    ]);
    if (!_disposed) notifyListeners();
  }

  Future<void> _saveShelf() async {
    await _prefs.setString(
      _kShelf,
      jsonEncode(_shelf.map((manga) => manga.toJson()).toList()),
    );
  }

  // ───────────────────────────── 書架交互偏好 ─────────────────────────────

  static const _kShelfView = 'manga.shelf.view';
  static const _kShelfSort = 'manga.shelf.sort';
  static const _kTheme = 'manga.settings.theme';
  static const _kReaderMode = 'manga.settings.reader';

  /// 書架視圖：grid / list
  String get shelfView => _string(_kShelfView) ?? 'grid';

  /// 書架排序：recent / progress / title / added
  String get shelfSort => _string(_kShelfSort) ?? 'recent';

  /// 主題：system / light / dark
  String get themeMode => _string(_kTheme) ?? 'system';

  /// 閱讀器默認模式：native / web
  String get readerMode => _string(_kReaderMode) ?? 'native';

  Future<void> setShelfView(String value) async {
    await _prefs.setString(_kShelfView, value);
    notifyListeners();
  }

  Future<void> setShelfSort(String value) async {
    await _prefs.setString(_kShelfSort, value);
    notifyListeners();
  }

  Future<void> setThemeMode(String value) async {
    if (themeMode == value) return;
    await _prefs.setString(_kTheme, value);
    if (_disposed) return;
    _themeChanges.value = themeMode;
    notifyListeners();
  }

  Future<void> setReaderMode(String value) async {
    await _prefs.setString(_kReaderMode, value);
    notifyListeners();
  }

  Future<void> forgetReadingHistory() async {
    _historyVersion++;
    _recent.clear();
    _recentDetails.clear();
    await Future.wait([
      _prefs.remove(_kRecent),
      _prefs.remove(_kRecentDetails),
    ]);
    notifyListeners();
  }

  /// 只移除這筆最近紀錄。復原時不覆蓋之後的閱讀，也不還原整份舊清單。
  Future<Future<void> Function()?> removeRecent(int id) async {
    final index = _recent.indexOf(id);
    final book = _recentDetails[id];
    if (index < 0 || book == null) return null;
    final version = _historyVersion;
    _recent.removeAt(index);
    _recentDetails.remove(id);
    // 若尚未復原就又讀了別本，讓新閱讀的紀錄繼續排在前面。
    final older = {for (final key in _recent.skip(index)) key: _progress[key]};
    Future<void> persist() async {
      await Future.wait([
        _prefs.setString(_kRecent, jsonEncode(_recent)),
        _saveRecentDetails(),
      ]);
      if (!_disposed) notifyListeners();
    }

    await persist();
    var used = false;
    return () async {
      if (used ||
          _disposed ||
          version != _historyVersion ||
          _recent.contains(id)) {
        return;
      }
      used = true;
      final before = _recent.indexWhere(
        (key) =>
            older.containsKey(key) && identical(older[key], _progress[key]),
      );
      _recent.insert(before < 0 ? _recent.length : before, id);
      _recentDetails[id] = book;
      if (_recent.length > 30) _recentDetails.remove(_recent.removeLast());
      await persist();
    };
  }

  /// 置頂只影響收藏，排序相同時依加入順序，最近紀錄仍依實際閱讀順序。
  List<Manga> sortedShelf() {
    final list = List<Manga>.of(_shelf);
    int updated(Manga m) => _progress[m.id]?.updatedAt ?? 0;
    final sort = shelfSort;
    if (sort == 'added' && _pins.isEmpty) return list;
    mergeSort(
      list,
      compare: (a, b) {
        if (isPinned(a.id) != isPinned(b.id)) return isPinned(a.id) ? -1 : 1;
        return switch (sort) {
          'title' => a.title.compareTo(b.title),
          'added' => 0,
          _ => updated(b).compareTo(updated(a)),
        };
      },
    );
    return list;
  }

  /// 在讀（有進度）的數量。
  int get readingCount =>
      _shelf.where((m) => _progress.containsKey(m.id)).length;
}
