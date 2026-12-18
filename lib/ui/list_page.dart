import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';
import 'home_page.dart';
import 'widgets.dart';

/// 通用「更多」頁：分類、排行榜、完本，全都靠一個 URL 驅動。
Future<void> openMangaList(
  BuildContext context,
  BilimangaApi api,
  String path,
  String title,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MangaListPageView(api: api, path: path, title: title),
    ),
  );
}

class MangaListPageView extends StatefulWidget {
  const MangaListPageView({
    super.key,
    required this.api,
    required this.path,
    required this.title,
  });

  final BilimangaApi api;
  final String path;
  final String title;

  @override
  State<MangaListPageView> createState() => _MangaListPageViewState();
}

class _MangaListPageViewState extends State<MangaListPageView> {
  final List<Manga> _items = <Manga>[];
  final Set<int> _seen = <int>{};
  final ScrollController _scroll = ScrollController();
  String? _nextPath;
  final _visited = <String>{};
  String _pageKey(String path) =>
      Uri.parse('https://www.bilimanga.net/')
          .resolve(path)
          .removeFragment()
          .toString();

  void _advance(String current, String? next) {
    _visited.add(_pageKey(current));
    _nextPath =
        next == null || next.isEmpty || _visited.contains(_pageKey(next))
        ? null
        : next;
  }

  bool _loading = false;
  bool _firstLoaded = false;
  bool _showBackToTop = false;
  Object? _error;
  Object? _pageError;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadFirst();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final show = _scroll.hasClients && _scroll.offset > 600;
    if (show != _showBackToTop) setState(() => _showBackToTop = show);
    if (!_loading &&
        _nextPath != null &&
        _pageError == null &&
        _scroll.position.extentAfter < 700) {
      _loadMore();
    }
  }

  /// 首次載入會清空；下拉刷新保留舊列表，避免中途出現空白 + 兩個轉圈。
  Future<void> _loadFirst({bool clear = true}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _pageError = null;
      if (clear) {
        _items.clear();
        _seen.clear();
        _nextPath = null;
      }
    });
    try {
      final page = await widget.api.listPage(widget.path);
      if (!mounted) return;
      setState(() {
        if (!clear) {
          _items.clear();
          _seen.clear();
        }
        for (final manga in page.items) {
          if (_seen.add(manga.id)) _items.add(manga);
        }
        _visited.clear();
        _advance(widget.path, page.nextPath);
        _firstLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
      if (_items.isNotEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: UiText('刷新失敗，已保留上次內容')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final path = _nextPath;
    if (path == null || _loading) return;
    setState(() {
      _loading = true;
      _pageError = null;
    });
    try {
      final page = await widget.api.listPage(path);
      if (!mounted) return;
      setState(() {
        for (final manga in page.items) {
          if (_seen.add(manga.id)) _items.add(manga);
        }
        _advance(path, page.nextPath);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _pageError = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _backToTop() {
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: _items.isEmpty
            ? null
            : (8 +
                      MediaQuery.textScalerOf(context).scale(22) * 1.35 +
                      MediaQuery.textScalerOf(context).scale(14) * 1.35)
                  .clamp(60.0, 144.0),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            UiText(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_items.isNotEmpty)
              UiText(
                '已載入 ${_items.length} 部',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: _showBackToTop
          ? FloatingActionButton.small(
              onPressed: _backToTop,
              tooltip: ui(context, '回到頂部'),
              child: const Icon(Icons.vertical_align_top),
            )
          : null,
      body: _body(theme),
    );
  }

  Widget _body(ThemeData theme) {
    if (!_firstLoaded && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return MessageView(
        title: '這一頁沒打開',
        message: '$_error',
        actionLabel: '重試',
        onAction: _loadFirst,
      );
    }
    if (_items.isEmpty) {
      if (_nextPath != null) return Center(child: _footer(theme));
      return MessageView(
        title: '這裡還沒有內容',
        icon: Icons.inbox_outlined,
        actionLabel: '刷新',
        onAction: _loadFirst,
      );
    }
    return RefreshIndicator(
      onRefresh: () => _loadFirst(clear: false),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 4, bottom: 90),
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == _items.length) return _footer(theme);
          final manga = _items[index];
          return MangaTile(
            manga: manga,
            progress: MangaScope.of(context).store.progressOf(manga.id),
            onTap: () async {
              await openMangaDetail(context, manga);
              if (mounted) setState(() {});
            },
          );
        },
      ),
    );
  }

  Widget _footer(ThemeData theme) {
    if (_pageError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 24),
        child: Column(
          children: <Widget>[
            UiText(
              '加載下一頁失敗：$_pageError',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(onPressed: _loadMore, child: const UiText('重試')),
          ],
        ),
      );
    }
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_nextPath == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: UiText(
            '—— 到底了 ——',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    return Center(
      child: TextButton(onPressed: _loadMore, child: const UiText('載入下一頁')),
    );
  }
}
