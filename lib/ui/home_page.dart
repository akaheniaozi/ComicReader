import 'ui_language.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import 'detail_page.dart';
import 'list_page.dart';
import 'account_menu.dart';
import 'offline_reading.dart';
import 'resume_reading.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.onOpenSearch});

  final VoidCallback? onOpenSearch;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with AutomaticKeepAliveClientMixin {
  List<MangaSection>? _sections;
  Object? _error;
  bool _loading = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sections == null && !_loading && _error == null) {
      _load(clear: true);
    }
  }

  /// 下拉刷新時**不清空舊內容**，也不顯示整頁 loading —— 只有 RefreshIndicator
  /// 自己那圈進度，避免出現兩個轉圈。
  Future<void> _reload() async {
    await _load(clear: false);
  }

  Future<void> _load({required bool clear}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (clear) _sections = null;
    });
    final scope = MangaScope.of(context);
    final api = scope.api;
    final account = scope.store.account;
    final guest = !scope.store.loggedIn;
    try {
      final startup = clear ? api.takeStartupHome() : null;
      final prepared = startup == null ? null : await startup;
      if (!mounted || account != scope.store.account) return;
      final saved = prepared?.snapshot;
      if (guest && saved != null) {
        api.discovery.add(saved.sections.expand((section) => section.items));
        setState(() {
          _sections = saved.sections;
          _loading = !saved.fresh;
        });
        if (saved.fresh) return;
      }
      final sections = await (prepared?.request ?? api.home());
      if (!mounted || account != scope.store.account) return;
      if (sections.isEmpty && _sections?.isNotEmpty == true) {
        throw StateError('暫時沒有取得新內容');
      }
      api.discovery.add(sections.expand((section) => section.items));
      if (guest) {
        unawaited(api.preview?.save(sections));
      }
      setState(() {
        _sections = sections;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || account != scope.store.account) return;
      if (_sections?.isNotEmpty == true) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: UiText('刷新失敗，已保留上次內容')));
      }
      setState(() {
        _error = error;
        _loading = false;
      });
    } finally {
      // 若登入或登出與載入重疊，捨棄舊會話的結果並補上刷新。
      if (mounted && account != scope.store.account) {
        _loading = false;
        await _load(clear: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final sections = _sections;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(theme),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _reload,
                child: sections == null
                    ? (_error == null ? _firstLoadView() : _errorView(context))
                    : sections.isEmpty
                    ? _emptyView()
                    : CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          const SliverToBoxAdapter(child: _ContinueReading()),
                          for (final section in sections)
                            ..._section(context, section),
                          const SliverToBoxAdapter(child: SizedBox(height: 28)),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 首次進入：只有一個轉圈（此時還沒內容，不需要下拉指示）。
  Widget _firstLoadView() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: const <Widget>[
        _ContinueReading(),
        SizedBox(height: 160),
        Center(child: CircularProgressIndicator()),
      ],
    );
  }

  Widget _errorView(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: <Widget>[
        const _ContinueReading(),
        const SizedBox(height: 24),
        MessageView(
          title: '暫時無法更新首頁',
          message: '請檢查網路後再試，書架與最近閱讀仍可使用。',
          actionLabel: '重試',
          onAction: () => _load(clear: true),
        ),
      ],
    );
  }

  Widget _emptyView() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: <Widget>[
        const _ContinueReading(),
        MessageView(
          title: '首頁暫時沒有內容',
          message: '站點可能改版了，下拉刷新試試。',
          actionLabel: '刷新',
          onAction: () => _load(clear: true),
        ),
      ],
    );
  }

  Widget _header(ThemeData theme) {
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          GestureDetector(
            onLongPress: () => _showImageDiagnostics(context),
            child: UiText(
              '發現',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Tooltip(
              message: ui(context, '搜尋'),
              child: Material(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(30),
                child: InkWell(
                  borderRadius: BorderRadius.circular(30),
                  onTap: widget.onOpenSearch,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Icon(
                          Icons.search_rounded,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: UiText(
                            '搜尋漫畫或作者',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          const AccountButton(),
        ],
      ),
    );
  }

  /// 長按標題：把「封面 / 章節頁 / 章節圖」三段鏈路都攤開，不用電腦也能定位問題。
  Future<void> _showImageDiagnostics(BuildContext context) async {
    final images = MangaScope.of(context).images;
    final api = MangaScope.of(context).api;
    const probe = 'https://www.bilimanga.net/files/cartoon/image/0/1/1s.jpg';
    var coverResult = '未測';
    var chapterReport = '點「探測章節」跑一次（預設漫畫 6）';
    var busy = false;
    final idInput = TextEditingController(text: '6');

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const UiText('圖片診斷'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const UiText(
                    '最近一次載入',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    images.lastDiagnostic,
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 10),
                  UiText(
                    '封面探測：$coverResult',
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      const UiText('漫畫 ID ', style: TextStyle(fontSize: 14)),
                      SizedBox(
                        width: 70,
                        child: TextField(
                          controller: idInput,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      FilledButton.tonal(
                        onPressed: busy
                            ? null
                            : () async {
                                setDialogState(() {
                                  busy = true;
                                  chapterReport = '探測中…';
                                });
                                final id = int.tryParse(idInput.text.trim());
                                final report = id == null
                                    ? '漫畫 ID 不合法'
                                    : await api.diagnoseChapter(id);
                                if (!context.mounted) return;
                                setDialogState(() {
                                  chapterReport = report;
                                  busy = false;
                                });
                              },
                        child: const UiText('探測章節'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    chapterReport,
                    style: const TextStyle(fontSize: 14, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const UiText('關閉'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setDialogState(() {
                        busy = true;
                        coverResult = '請求中…';
                      });
                      try {
                        final bytes = await images.load(probe, cache: false);
                        if (!context.mounted) return;
                        setDialogState(
                          () => coverResult = '成功 ${bytes.length} 字節',
                        );
                      } catch (error) {
                        if (context.mounted) {
                          setDialogState(() => coverResult = '失敗：$error');
                        }
                      } finally {
                        if (context.mounted) setDialogState(() => busy = false);
                      }
                    },
              child: const UiText('測封面'),
            ),
          ],
        ),
      ),
    );
    idInput.dispose();
  }

  List<Widget> _section(BuildContext context, MangaSection section) {
    final api = MangaScope.of(context).api;
    return [
      SliverToBoxAdapter(
        child: SectionHeader(
          title: section.title,
          onMore: section.morePath == null
              ? null
              : () => openMangaList(
                  context,
                  api,
                  section.morePath!,
                  section.title,
                ),
        ),
      ),
      if (section.slides)
        SliverToBoxAdapter(
          child: SizedBox(
            height: MangaPoster.extent(context),
            child: ListView.separated(
              key: PageStorageKey(section.title),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: section.items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final manga = section.items[index];
                return MangaPoster(
                  manga: manga,
                  onTap: () => openMangaDetail(context, manga),
                );
              },
            ),
          ),
        )
      else
        SliverList.builder(
          itemCount: section.items.length,
          itemBuilder: (context, index) {
            final manga = section.items[index];
            return MangaTile(
              manga: manga,
              onTap: () => openMangaDetail(context, manga),
            );
          },
        ),
    ];
  }
}

/// 首頁 / 分類頁共用的打開方式。
Future<void> openMangaDetail(BuildContext context, Manga manga) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => MangaDetailPage(manga: manga)),
  );
}

/// 不等首頁網路回應。清除最近閱讀後不再顯示書名和封面。
class _ContinueReading extends StatelessWidget {
  const _ContinueReading();

  @override
  Widget build(BuildContext context) {
    final store = MangaScope.of(context).store;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final book = store.recentManga
            .where((m) => store.progressOf(m.id) != null)
            .firstOrNull;
        if (book == null) return const SizedBox.shrink();
        final progress = store.progressOf(book.id)!;
        final percent = (progress.ratio * 100).round();
        final page = progress.anchor;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: '繼續閱讀',
              moreLabel: '離線重讀',
              onMore: store.loggedIn ? null : () => showCachedReading(context),
            ),
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              child: InkWell(
                onTap: () => resumeReading(context, book),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                  child: Row(
                    children: [
                      MangaCover(
                        manga: book,
                        width: 58,
                        height: 80,
                        radius: 10,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            UiText(
                              book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            UiText(
                              progress.chapterTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: LinearProgressIndicator(
                                      value: progress.ratio,
                                      minHeight: 4,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  flex: 2,
                                  child: UiText(
                                    page == null
                                        ? '$percent%'
                                        : '${page.index + 1}/${page.count} 頁',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(
                        tooltip: ui(context, '續讀${book.title}'),
                        icon: const Icon(Icons.play_arrow_rounded),
                        onPressed: () => resumeReading(context, book),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
