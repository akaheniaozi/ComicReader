import 'ui_language.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/catalog_index.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/image_loader.dart';
import '../core/search.dart';
import '../core/search_session.dart';
import '../core/store.dart';
import 'detail_page.dart';
import 'widgets.dart';

class WebSearchPage extends StatefulWidget {
  const WebSearchPage({super.key, this.onClose});
  final VoidCallback? onClose;

  @override
  State<WebSearchPage> createState() => WebSearchPageState();
}

class WebSearchPageState extends State<WebSearchPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  late final SearchSession _session;
  late final Future<SearchHistory> _historyReady;
  SearchHistory? _history;
  MangaStore? _store;
  String? _account;
  LibrarySearch? _library;
  DiscoveryIndex? _discovery;
  CatalogIndex? _catalog;
  void _catalogChanged() {
    if (mounted) _refresh();
  }

  void _discoveryChanged() {
    if (_active && _input.text.isNotEmpty) _refresh();
  }

  ({List<Manga> items, Manga? direct}) _find(String term) {
    if (term.isEmpty) return (items: const <Manga>[], direct: null);
    final exact = <int>{};
    final store = _store!;
    final personal = (_library ??= LibrarySearch(
      store.recentManga,
      store.shelf,
    )).find(term, exact: exact);
    final books = <int, Manga>{};
    for (final list in [
      personal,
      _session.suggestions(term, exact: exact),
      _discovery!.find(term, exact: exact),
      if (_catalog?.data != null)
        _catalog!.data!.index.find(term, exact: exact),
    ]) {
      for (final book in list) {
        books.putIfAbsent(book.id, () => book);
      }
    }
    return (
      items: exact.isEmpty
          ? books.values.toList(growable: false)
          : [
              for (final id in exact) books[id]!,
              for (final book in books.values)
                if (!exact.contains(book.id)) book,
            ],
      direct: exact.length == 1 ? books[exact.single] : null,
    );
  }

  bool _active = true;
  bool _opening = false;
  bool _showWeb = false;
  SearchFilter _filter = SearchFilter.all;

  static const _hot = <String>[
    '葬送的芙莉蓮',
    '孤獨搖滾',
    '藥師少女的獨語',
    '迷宮飯',
    '關於我在無意間被隔壁的天使',
  ];

  @override
  void initState() {
    super.initState();
    _session = SearchSession(_openDetail)..addListener(_refresh);
    _historyReady = SearchHistory.load().then((history) {
      _history = history;
      _refresh();
      return history;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.valuesOf(context).enabled;
    final scope = MangaScope.of(context);
    final store = scope.store;
    if (scope.api.catalog != _catalog) {
      _catalog?.removeListener(_catalogChanged);
      _catalog = scope.api.catalog;
      _catalog?.addListener(_catalogChanged);
    }
    if (scope.api.discovery != _discovery) {
      _discovery?.removeListener(_discoveryChanged);
      _discovery = scope.api.discovery..addListener(_discoveryChanged);
    }
    if (store != _store) {
      _store?.removeListener(_libraryChanged);
      _store = store..addListener(_libraryChanged);
      _account = store.account;
      _library = null;
    }
    _session.setDark(Theme.of(context).brightness == Brightness.dark);
  }

  void _libraryChanged() {
    _library = null;
    if (_store?.account != _account) {
      _account = _store?.account;
      _session.forgetResults();
      _session.clear();
    } else if (_active && _input.text.isNotEmpty) {
      _refresh();
    }
  }

  @override
  void dispose() {
    _store?.removeListener(_libraryChanged);
    _discovery?.removeListener(_discoveryChanged);
    _catalog?.removeListener(_catalogChanged);
    _session.removeListener(_refresh);
    _session.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void focusInput() => _focus.requestFocus();

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _openDetail(Manga manga) async {
    // 單筆命中有可能是站點自動轉址，切到其他分頁時不應突然跳轉。
    if (!mounted ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) != true ||
        normalizeSearch(_input.text) != _session.query) {
      return;
    }
    await _showBook(manga, online: true);
  }

  Future<void> _showBook(Manga manga, {bool online = false}) async {
    if (!mounted || _opening) return;
    _opening = true;
    _focus.unfocus();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => MangaDetailPage(
            manga: manga,
            onLoaded: !online
                ? null
                : (detail) {
                    if (mounted) _session.updateResult(manga, detail);
                  },
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  Future<void> _editHistory(Future<void> Function(SearchHistory) change) async {
    final history = await _historyReady;
    try {
      await change(history);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: UiText('搜尋記錄暫時無法儲存')));
    }
    _refresh();
  }

  Future<void> _clearHistory() async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('清空搜尋記錄？'),
        content: const UiText('這會移除此裝置上所有最近搜尋的關鍵字。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const UiText('清空'),
          ),
        ],
      ),
    );
    if (clear == true) {
      _session.forgetResults();
      await _editHistory((history) => history.remove(null));
    }
  }

  void _fill(String term) {
    if (_session.queued && normalizeSearch(term) != _session.query) {
      _session.clear();
    }
    _input.value = TextEditingValue(
      text: term,
      selection: TextSelection.collapsed(offset: term.length),
    );
    _refresh();
  }

  void _clear({bool focus = true}) {
    _input.clear();
    _session.clear();
    if (focus) focusInput();
  }

  void _restoreQuery() {
    _focus.unfocus();
    _fill(_session.query);
  }

  void _submit(String keyword, {bool refresh = false, bool online = false}) {
    final query = normalizeSearch(keyword);
    if (query.isEmpty) return;
    _fill(query);
    FocusScope.of(context).unfocus();
    if (!online && !refresh && query != _session.query) {
      final found = _find(query);
      final direct = found.direct;
      if (direct != null) {
        unawaited(_editHistory((history) => history.record(query)));
        unawaited(_showBook(direct));
        return;
      }
      if (_catalog != null) {
        if (found.items.isNotEmpty) {
          unawaited(_editHistory((history) => history.record(query)));
          unawaited(_allMatches(found.items));
        } else {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: UiText(
                  _catalog?.data == null ? '書目正在載入，請稍候。' : '本機查無結果，可選擇全站搜尋。',
                ),
              ),
            );
        }
        return;
      }
    }
    if (_session.submit(query, refresh: refresh)) {
      _showWeb = false;
      _filter = SearchFilter.all;
      unawaited(_editHistory((history) => history.record(query)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = normalizeSearch(_input.text);
    final editing = draft.isEmpty || draft != _session.query;
    final restore = editing && _session.query.isNotEmpty;
    final found = _find(draft);
    final matches = found.items;
    final snapshot = _session.snapshot;
    final web = _session.controller;
    final loading = _session.loading;
    final showWeb =
        !editing &&
        !loading &&
        web != null &&
        (_showWeb ||
            snapshot?.view == SearchView.verify ||
            snapshot?.view == SearchView.web);
    final results =
        !editing &&
        !loading &&
        (snapshot?.view == SearchView.results ||
            snapshot?.view == SearchView.empty);
    final canGoBack = _active && (restore || _input.text.isNotEmpty);
    return PopScope<void>(
      canPop: !canGoBack && (!_active || widget.onClose == null),
      onPopInvokedWithResult: (popped, _) {
        if (popped || !_active) return;
        if (!canGoBack) {
          widget.onClose?.call();
          return;
        }
        _focus.unfocus();
        if (restore) {
          _restoreQuery();
        } else if (results && showWeb) {
          setState(() => _showWeb = false);
        } else {
          _clear(focus: false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: widget.onClose == null
              ? null
              : BackButton(onPressed: widget.onClose),
          title: const UiText(
            '搜尋',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (_catalog != null && !restore && editing)
              IconButton(
                icon: const Icon(Icons.manage_search_rounded),
                tooltip: ui(context, '書目更新'),
                onPressed: () => _indexOptions(_catalog!),
              ),
            if (restore)
              IconButton(
                tooltip: ui(context, '返回上次搜尋'),
                icon: const Icon(Icons.undo),
                onPressed: _restoreQuery,
              ),
            if (!editing && matches.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.bookmarks_outlined, size: 17),
                label: UiText('本機 ${matches.length}'),
                onPressed: () => _allMatches(matches),
              ),
            if (results)
              IconButton(
                tooltip: ui(context, '重新搜尋'),
                icon: const Icon(Icons.refresh),
                onPressed: () => _submit(draft, refresh: true),
              ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: TextField(
                controller: _input,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                onSubmitted: _submit,
                onChanged: (value) {
                  if (_session.queued &&
                      normalizeSearch(value) != _session.query) {
                    _session.clear();
                  }
                  _refresh();
                },
                decoration: InputDecoration(
                  hintText: ui(context, '漫畫名 / 作者，簡繁都行'),
                  hintMaxLines: 1,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_input.text.isNotEmpty)
                        IconButton(
                          tooltip: ui(context, '清除搜尋'),
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: _clear,
                        ),
                      IconButton(
                        tooltip: ui(context, '搜尋'),
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: draft.isEmpty || (!editing && loading)
                            ? null
                            : () => _submit(draft),
                      ),
                    ],
                  ),
                  filled: true,
                  fillColor: theme.colorScheme.primary.withValues(alpha: 0.06),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (loading && !editing)
              const LinearProgressIndicator(minHeight: 2),
            if (results) _toolbar(theme, snapshot!.items, showWeb),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // 同一個網頁保留表單、人工驗證和捲動位置，切回卡片時也不重載。
                  if (web != null)
                    Offstage(
                      offstage: !showWeb,
                      child: WebViewWidget(
                        key: ObjectKey(web),
                        controller: web,
                      ),
                    ),
                  if (editing)
                    draft.isEmpty
                        ? _emptyState(theme)
                        : _suggestions(draft, matches, found.direct)
                  else if (loading)
                    _feedback(
                      MessageView(
                        title: _session.queued
                            ? '${_session.waitSeconds} 秒後搜尋'
                            : '正在搜尋…',
                        message: _session.queued
                            ? '站點要求間隔 5 秒，時間到會自動送出。'
                            : null,
                        icon: _session.queued
                            ? Icons.schedule
                            : Icons.travel_explore,
                        actionLabel: '取消搜尋',
                        onAction: _session.clear,
                      ),
                      matches,
                    )
                  else if (_session.error != null)
                    _searchError(theme, matches)
                  else if (results)
                    Offstage(
                      offstage: showWeb,
                      child: _resultList(snapshot!.items, matches),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchError(ThemeData theme, List<Manga> matches) {
    final colors = theme.colorScheme;
    final limited = _session.limited;
    final seconds = limited ? _session.waitSeconds : 0;
    final waiting = seconds > 0;
    final title = waiting
        ? '請稍候再搜尋'
        : limited
        ? '可以重新搜尋了'
        : '搜尋暫時中斷';
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 16, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Card(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 14),
                  child: Column(
                    children: [
                      SizedBox.square(
                        dimension: 72,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colors.primary.withValues(alpha: .09),
                                ),
                              ),
                            ),
                            if (waiting) ...[
                              Positioned.fill(
                                child: CircularProgressIndicator(
                                  value: seconds / 6,
                                  strokeWidth: 3,
                                  strokeCap: StrokeCap.round,
                                  backgroundColor: colors.primary.withValues(
                                    alpha: .10,
                                  ),
                                ),
                              ),
                              Text(
                                '$seconds',
                                semanticsLabel: ui(context, '還有 $seconds 秒'),
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ] else
                              Icon(
                                limited
                                    ? Icons.search_rounded
                                    : Icons.cloud_off_rounded,
                                size: 34,
                                color: colors.primary,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      UiText(
                        title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      UiText(
                        limited && !waiting ? '已保留搜尋關鍵字。' : _session.error!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          icon: Icon(
                            waiting
                                ? Icons.schedule_rounded
                                : Icons.refresh_rounded,
                          ),
                          label: UiText(
                            waiting ? '預約重試（$seconds 秒後）' : '重新搜尋',
                            textAlign: TextAlign.center,
                          ),
                          onPressed: () =>
                              _submit(_session.query, refresh: true),
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () {
                          _session.clear();
                          _input.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: _input.text.length,
                          );
                          focusInput();
                        },
                        child: const UiText('修改關鍵字'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (matches.isNotEmpty) ..._localPreview(matches),
        ],
      ),
    );
  }

  Widget _message(MessageView message) =>
      Center(child: SingleChildScrollView(child: message));

  Widget _feedback(MessageView message, List<Manga> items) {
    if (items.isEmpty) return _message(message);
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [message, ..._localPreview(items)],
    );
  }

  Widget _localTile(Manga book, VoidCallback onTap) {
    final theme = Theme.of(context);
    final store = MangaScope.of(context).store;
    final saved = store.inShelf(book.id);
    final progress = store.progressOf(book.id);
    final info = book.authors.isNotEmpty ? book.authors : book.alias;
    final source = saved
        ? '已收藏'
        : progress != null
        ? '最近閱讀'
        : '本機匹配';
    return ListTile(
      leading: _SearchCover(key: ValueKey((book.id, book.cover)), book: book),
      title: UiText(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: UiText(
        progress?.summary ?? (info.isNotEmpty ? info : source),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      trailing: saved || progress != null
          ? Icon(
              saved ? Icons.bookmark_rounded : Icons.history_rounded,
              semanticLabel: source,
              size: 20,
              color: theme.colorScheme.primary,
            )
          : const Icon(Icons.chevron_right, size: 20),
      onTap: onTap,
    );
  }

  List<Widget> _localPreview(List<Manga> matches) => [
    SectionHeader(
      title: _catalog == null ? '本機書目' : '本機書目 · ${matches.length} 部',
      onMore: matches.length > 3 ? () => _allMatches(matches) : null,
    ),
    Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        children: [
          for (final book in matches.take(3))
            _localTile(book, () => _showBook(book)),
        ],
      ),
    ),
  ];

  Future<void> _allMatches(List<Manga> matches) async {
    FocusScope.of(context).unfocus();
    final book = await showModalBottomSheet<Manga>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: matches.length + 1,
          itemBuilder: (_, i) => i == 0
              ? const SectionHeader(title: '本機書目')
              : _localTile(
                  matches[i - 1],
                  () => Navigator.pop(sheet, matches[i - 1]),
                ),
        ),
      ),
    );
    if (mounted && book != null) await _showBook(book);
  }

  Widget _toolbar(ThemeData theme, List<Manga> items, bool web) {
    final hasStatus = items.any((book) => book.status.isNotEmpty);
    final compact =
        MediaQuery.sizeOf(context).width <
        60 + 17 * MediaQuery.textScalerOf(context).scale(15);
    void toggleWeb() {
      FocusScope.of(context).unfocus();
      setState(() => _showWeb = !web);
    }

    final webLabel = web ? '回列表' : '看網頁結果';
    final webIcon = web ? Icons.view_list : Icons.public;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: UiText(
              items.isEmpty
                  ? '沒有結果'
                  : _session.cached
                  ? '快取 ${items.length} 部'
                  : '本頁 ${items.length} 部',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (!web && items.isNotEmpty)
            PopupMenuButton<SearchFilter>(
              tooltip: ui(context, '篩選本頁'),
              initialValue: _filter,
              onSelected: (value) => setState(() => _filter = value),
              itemBuilder: (_) => [
                for (final value in SearchFilter.values)
                  if (hasStatus ||
                      (value != SearchFilter.ongoing &&
                          value != SearchFilter.finished))
                    CheckedPopupMenuItem(
                      value: value,
                      checked: _filter == value,
                      child: UiText(value.label),
                    ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.filter_list,
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                    UiText(
                      _filter.label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_session.controller != null)
            if (compact)
              IconButton(
                tooltip: ui(context, webLabel),
                onPressed: toggleWeb,
                icon: Icon(webIcon),
              )
            else
              TextButton.icon(
                onPressed: toggleWeb,
                icon: Icon(webIcon, size: 16),
                label: UiText(webLabel),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
        ],
      ),
    );
  }

  Widget _resultList(List<Manga> items, List<Manga> local) {
    if (items.isEmpty) {
      return _feedback(
        MessageView(
          title: '沒有找到相關漫畫',
          message: '試試縮短書名，或改用作者名搜尋。',
          icon: Icons.search_off,
          actionLabel: '修改關鍵字',
          onAction: focusInput,
        ),
        local,
      );
    }
    final store = MangaScope.of(context).store;
    final matches = items
        .where(
          (item) => _filter.matches(
            item,
            saved: store.inShelf(item.id),
            reading: store.progressOf(item.id) != null,
          ),
        )
        .toList(growable: false);
    if (matches.isEmpty) {
      return _message(
        MessageView(
          title: '本頁沒有符合條件的漫畫',
          icon: Icons.filter_list_off,
          actionLabel: '顯示全部',
          onAction: () => setState(() => _filter = SearchFilter.all),
        ),
      );
    }
    return ListView.builder(
      key: ValueKey((_session.query, _filter)),
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: matches.length,
      itemBuilder: (_, index) {
        final manga = matches[index];
        return MangaTile(
          manga: manga,
          progress: store.progressOf(manga.id),
          onTap: () => _openDetail(manga),
          trailing: store.inShelf(manga.id)
              ? Icon(
                  Icons.bookmark_rounded,
                  size: 19,
                  color: Theme.of(context).colorScheme.primary,
                  semanticLabel: '已收藏',
                )
              : null,
        );
      },
    );
  }

  Iterable<String> _candidates() sync* {
    yield* _history?.items ?? const <String>[];
    for (final manga in _session.snapshot?.items ?? const <Manga>[]) {
      yield manga.title;
      if (manga.authors.isNotEmpty) yield manga.authors;
    }
    yield* _hot;
  }

  Widget _suggestions(String draft, List<Manga> local, Manga? direct) {
    final others = direct == null
        ? local
        : local.where((b) => b.id != direct.id).toList();
    final suggestions = searchSuggestions(
      draft,
      _candidates(),
      exclude: local.take(3).expand((m) => [m.title, m.authors]),
    );
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (direct != null)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: UiText(
                    '書名符合 · 直接開啟',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                _localTile(direct, () => _showBook(direct)),
              ],
            ),
          ),
        if (_catalog != null && others.isNotEmpty) ..._localPreview(others),
        ListTile(
          leading: const Icon(Icons.search),
          title: UiText(
            direct != null || _catalog != null ? '全站搜尋「$draft」' : '搜尋「$draft」',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          onTap: () => _submit(draft, online: true),
        ),
        if (_catalog == null && others.isNotEmpty) ..._localPreview(others),
        for (final term in suggestions)
          ListTile(
            leading: Icon(
              _history?.items.contains(term) == true
                  ? Icons.history
                  : Icons.auto_stories_outlined,
            ),
            title: UiText(term, overflow: TextOverflow.ellipsis, maxLines: 1),
            trailing: IconButton(
              tooltip: ui(context, '填入關鍵字'),
              icon: const Icon(Icons.north_west, size: 19),
              onPressed: () {
                _fill(term);
                focusInput();
              },
            ),
            onTap: () => _submit(term),
          ),
      ],
    );
  }

  Future<void> _indexOptions(
    CatalogIndex catalog,
  ) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => SafeArea(
      child: ListenableBuilder(
        listenable: catalog,
        builder: (context, _) {
          final data = catalog.data;
          final updated = data?.updated ?? 0;
          final status = catalog.error ?? data?.problem ?? '';
          final blocked =
              (data?.cooldown ?? 0) > DateTime.now().millisecondsSinceEpoch;
          String time(int stamp) =>
              DateTime.fromMillisecondsSinceEpoch(stamp)
                  .toString()
                  .substring(0, 16);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                UiText('本機漫畫書目', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                UiText('已收錄 ${data?.books.length ?? 0} 部 · 封面按需載入'),
                const SizedBox(height: 6),
                UiText(
                  updated == 0
                      ? '使用內建公開書目'
                      : '上次更新 ${time(updated)} · ${data!.changes} 部異動',
                ),
                const Divider(height: 32),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const UiText('自動更新'),
                  subtitle: const UiText('由系統約每 12 小時在非計量網路下排程，實際時間依省電設定而定。'),
                  value: catalog.automatic,
                  onChanged: catalog.schedule,
                ),
                const SizedBox(height: 12),
                const UiText('優先同步新書和最近更新，再分批核對舊書。搜尋不需要連線，開啟詳情與全站搜尋可能需要網路。'),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: UiText(status),
                  ),
                if (blocked) UiText('可於 ${time(data!.cooldown)} 後重試'),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: catalog.busy || blocked ? null : catalog.sync,
                  icon: catalog.busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: UiText(catalog.busy ? '正在更新，可關閉此面板' : '立即更新'),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _emptyState(ThemeData theme) {
    final history = _history?.items ?? const <String>[];
    final label = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final accent = theme.colorScheme.primary;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        if (_catalog case final catalog?)
          Card(
            margin: const EdgeInsets.only(bottom: 18),
            child: ListTile(
              leading: Icon(Icons.library_books_outlined, color: accent),
              title: UiText(
                catalog.data == null
                    ? '本機書目'
                    : '本機書目 · ${catalog.data!.books.length} 部',
              ),
              subtitle: UiText(
                catalog.busy
                    ? '更新中，可繼續搜尋'
                    : catalog.data == null
                    ? catalog.error ?? '載入中…'
                    : '輸入書名或作者即可離線搜尋',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _indexOptions(catalog),
            ),
          ),
        if (history.isEmpty) ...[
          const SizedBox(height: 8),
          Icon(
            Icons.travel_explore,
            size: 44,
            color: accent.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 12),
          UiText(
            '找一部漫畫',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          UiText(
            '支援書名、作者、主題；簡體也能命中。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else ...[
          Row(
            children: [
              Expanded(child: UiText('最近搜尋', style: label)),
              TextButton(onPressed: _clearHistory, child: const UiText('清空')),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final term in history)
                InputChip(
                  label: UiText(
                    term,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  labelStyle: theme.textTheme.labelMedium,
                  onPressed: () => _submit(term),
                  deleteIcon: const Icon(Icons.close, size: 16),
                  deleteButtonTooltipMessage: '刪除「$term」',
                  onDeleted: () {
                    _session.forget(term);
                    _editHistory((history) => history.remove(term));
                  },
                ),
            ],
          ),
        ],
        const SizedBox(height: 26),
        UiText('熱門', style: label),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final item in _hot)
              ActionChip(
                label: UiText(item),
                onPressed: () => _submit(item),
                side: BorderSide(color: accent.withValues(alpha: 0.25)),
                backgroundColor: accent.withValues(alpha: 0.05),
                labelStyle: theme.textTheme.labelMedium?.copyWith(
                  color: accent,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// Keep typing local. Only request a thumbnail once a result stays on screen.
class _SearchCover extends StatefulWidget {
  const _SearchCover({required super.key, required this.book});
  final Manga book;
  @override
  State<_SearchCover> createState() => _SearchCoverState();
}

class _SearchCoverState extends State<_SearchCover> {
  late final Timer _timer;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 240), () {
      setState(() => _ready = true);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final id = book.id;
    final color = Theme.of(context).colorScheme.primary;
    final fallback = ColoredBox(
      color: color.withValues(alpha: .09),
      child: Center(
        child: Icon(Icons.menu_book_rounded, size: 20, color: color),
      ),
    );
    return SizedBox(
      width: 42,
      height: 56,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: !_ready
            ? fallback
            : MangaImage(
                images: MangaScope.of(context).images,
                url: book.cover.isNotEmpty
                    ? book.cover
                    : '${Net.siteBase}/files/cartoon/image/${id ~/ 1000}/$id/${id}s.jpg',
                referer: '${Net.siteBase}/',
                width: 42,
                height: 56,
                placeholder: fallback,
                failure: ColoredBox(
                  color: color.withValues(alpha: .09),
                  child: Center(
                    child: Icon(
                      Icons.refresh,
                      size: 20,
                      color: color,
                      semanticLabel: '重試封面',
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
