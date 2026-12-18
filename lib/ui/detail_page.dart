import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/image_loader.dart';
import '../core/models.dart';
import '../core/search.dart' show normalizeSearch;
import 'reader_catalog.dart';
import 'download_page.dart';
import '../core/store.dart';
import 'image_reader_page.dart';
import 'web_reader_page.dart';
import 'widgets.dart';

class MangaDetailPage extends StatefulWidget {
  const MangaDetailPage({super.key, required this.manga, this.onLoaded});

  final Manga manga;
  final ValueChanged<Manga>? onLoaded;

  @override
  State<MangaDetailPage> createState() => _MangaDetailPageState();
}

class _MangaDetailPageState extends State<MangaDetailPage> {
  late Manga _manga = widget.manga;
  List<MangaChapter>? _chapters;
  Object? _detailError;
  Object? _chapterError;
  bool _descExpanded = false;
  bool _descending = false;
  bool _loadingChapters = false;
  bool _incomplete = false;
  bool _started = false;
  bool _filtering = false;
  String _query = '';
  final _collapsed = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (_loadingChapters) return;
    final api = MangaScope.of(context).api;
    final detail = _fetchDetail(api);
    await _loadChapters(waitForDetail: detail);
  }

  Future<void> _fetchDetail(BilimangaApi api) async {
    try {
      final detail = await api.detail(widget.manga.id);
      if (!mounted) return;
      setState(() {
        _manga = detail;
        _detailError = null;
      });
      widget.onLoaded?.call(detail);
    } catch (error) {
      if (!mounted) return;
      setState(() => _detailError = error);
    }
  }

  Future<void> _refreshBook() {
    if (_loadingChapters) return Future.value();
    MangaScope.of(context).api.refreshBook(_manga.id);
    return _load();
  }

  Future<void> _loadChapters({Future<void>? waitForDetail}) async {
    if (_loadingChapters || !mounted) return;
    final api = MangaScope.of(context).api;
    setState(() {
      _chapterError = null;
      _incomplete = false;
      _loadingChapters = true;
    });
    try {
      final quick = await api.catalogChapters(_manga.id);
      if (!mounted) return;
      if (quick.isNotEmpty && (_chapters == null || _chapters!.isEmpty)) {
        setState(() => _chapters = quick);
      }
      // 先開放快速目錄，只有分卷補全才依賴詳情的卷資料。
      if (waitForDetail != null) {
        await waitForDetail;
        waitForDetail = null;
      }
      if (!mounted) return;
      final complete = _manga.volumes.isEmpty
          ? quick
          : await api.allChapters(
              _manga,
              catalog: quick,
              onIncomplete: () => _incomplete = true,
              cancelled: () => !mounted,
            );
      if (!mounted) return;
      if (complete.isNotEmpty && !identical(complete, _chapters)) {
        setState(() => _chapters = complete);
      } else if (_chapters == null) {
        setState(() => _chapterError = '沒有取得可讀章節，請稍後重試');
      }
    } catch (error) {
      if (mounted) setState(() => _chapterError = error);
    } finally {
      if (waitForDetail != null) await waitForDetail;
      if (mounted) setState(() => _loadingChapters = false);
    }
  }

  Future<void> _openReader(int index) async {
    final chapters = _chapters;
    if (chapters == null || index < 0 || index >= chapters.length) return;
    final scope = MangaScope.of(context);
    final chapter = chapters[index];
    final progress = scope.store.progressOf(_manga.id);
    final sameChapter = progress != null && progress.chapterId == chapter.id;
    final ratio = sameChapter && progress.pageCount > 0
        ? (progress.page / progress.pageCount).clamp(0.0, 1.0)
        : 0.0;
    final useWeb = scope.store.readerMode == 'web';
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => useWeb
            ? WebReaderPage(
                manga: _manga,
                chapters: chapters,
                initialIndex: index,
                initialRatio: ratio,
              )
            : ImageReaderPage(
                manga: _manga,
                chapters: chapters,
                initialIndex: index,
                initialRatio: ratio,
              ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _chooseChapter(
    List<MangaChapter> chapters,
    ReadingProgress? progress,
  ) async {
    final current = chapters.indexWhere((c) => c.id == progress?.chapterId);
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF15161A),
      builder: (_) => ReaderCatalog(chapters: chapters, currentIndex: current),
    );
    // 選取期間分卷可能剛好載完，必須重新對照 ID。
    if (!mounted ||
        selected == null ||
        selected < 0 ||
        selected >= chapters.length) {
      return;
    }
    final target =
        _chapters?.indexWhere((c) => c.id == chapters[selected].id) ?? -1;
    if (target >= 0) {
      await _openReader(target);
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: UiText('目錄已更新，請重新選擇章節。')));
    }
  }

  void _continueReading() {
    final chapters = _chapters;
    final store = MangaScope.of(context).store;
    if (chapters == null || chapters.isEmpty) {
      _refreshBook();
      return;
    }
    final progress = store.progressOf(_manga.id);
    if (progress == null) {
      _openReader(0);
      return;
    }
    final index = chapters.indexWhere((c) => c.id == progress.chapterId);
    if (index >= 0) {
      _openReader(index);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: UiText(
            _loadingChapters ? '正在補全目錄，請稍後再續讀' : '找不到上次閱讀的章節，請從目錄選擇',
          ),
          action: _loadingChapters
              ? null
              : SnackBarAction(label: '重試', onPressed: _refreshBook),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final store = MangaScope.of(context).store;
    final chapters = _chapters;
    final progress = store.progressOf(_manga.id);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refreshBook,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: <Widget>[
            SliverAppBar(
              pinned: true,
              expandedHeight: 260,
              actions: [
                if (chapters != null && chapters.isNotEmpty)
                  IconButton.filledTonal(
                    tooltip: ui(context, '批次下載'),
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () {
                      if (_loadingChapters) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: UiText('正在補全分卷目錄，請稍候')),
                        );
                        return;
                      }
                      openDownloadPicker(
                        context,
                        _manga,
                        chapters,
                        complete:
                            !_incomplete &&
                            _detailError == null &&
                            _chapterError == null,
                      );
                    },
                  ),
                if (chapters != null && chapters.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: IconButton.filledTonal(
                      tooltip: ui(context, '快速選話'),
                      icon: const Icon(Icons.list_alt_rounded),
                      onPressed: () => _chooseChapter(chapters, progress),
                    ),
                  ),
              ],
              backgroundColor: theme.scaffoldBackgroundColor,
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (_manga.cover.isNotEmpty)
                      MangaImage(
                        url: _manga.cover,
                        images: MangaScope.of(context).images,
                        fit: BoxFit.cover,
                        referer: 'https://www.bilimanga.net/',
                        placeholder: Container(
                          color: theme.colorScheme.primary.withValues(
                            alpha: 0.1,
                          ),
                        ),
                      ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            theme.scaffoldBackgroundColor.withValues(
                              alpha: 0.55,
                            ),
                            theme.scaffoldBackgroundColor,
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(child: _infoCard(theme, store, progress)),
            if (_detailError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: UiText(
                    '暫時無法更新書籍資料，已保留原有內容。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(child: _introCard(theme)),
            SliverToBoxAdapter(
              child: SectionHeader(
                title: '目錄',
                subtitle: chapters == null
                    ? (_chapterError == null ? '載入中…' : '尚未取得')
                    : '共 ${chapters.length} 話',
                action: chapters == null
                    ? null
                    : IconButton(
                        tooltip: ui(context, _filtering ? '關閉章節搜尋' : '搜尋章節'),
                        icon: Icon(
                          _filtering ? Icons.close : Icons.search,
                          size: 20,
                        ),
                        onPressed: () => setState(() {
                          _filtering = !_filtering;
                          _query = '';
                        }),
                      ),
                moreLabel: _descending ? '倒序' : '正序',
                onMore: chapters == null
                    ? null
                    : () => setState(() => _descending = !_descending),
              ),
            ),
            if (_filtering)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: ui(context, '輸入話數、章節名稱或卷名'),
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(16)),
                      ),
                    ),
                    onChanged: (value) => setState(
                      () =>
                          _query = normalizeSearch(value)
                              .toLowerCase()
                              .replaceAll(' ', ''),
                    ),
                  ),
                ),
              ),
            _chapterSliver(theme, chapters),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }

  Widget _infoCard(
    ThemeData theme,
    MangaStore store,
    ReadingProgress? progress,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          UiText(
            _manga.title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          if (_manga.alias.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            UiText(
              _manga.alias,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (_manga.authors.isNotEmpty)
                UiText(_manga.authors, style: theme.textTheme.bodyMedium),
              if (_manga.status.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: UiText(
                    _manga.status,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
            ],
          ),
          if (_manga.serializedAt.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            UiText(
              _manga.serializedAt,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 10),
          TagRow(tags: _manga.tags),
          if (_manga.latest.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Icon(
                  Icons.update,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: UiText(
                    '最近：${_manga.latest}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  onPressed: _chapters == null && _chapterError == null
                      ? null
                      : _continueReading,
                  icon: Icon(
                    progress == null ? Icons.menu_book : Icons.play_arrow,
                  ),
                  label: UiText(
                    _chapters == null
                        ? (_chapterError == null ? '載入目錄…' : '重試目錄')
                        : progress == null
                        ? '開始閱讀'
                        : '續讀 · ${progress.chapterTitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton.outlined(
                tooltip: ui(
                  context,
                  store.inShelf(_manga.id) ? '移出書架' : '加入書架',
                ),
                onPressed: () async {
                  await store.toggleShelf(_manga);
                  if (!mounted) return;
                  setState(() {});
                },
                icon: Icon(
                  store.inShelf(_manga.id)
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _introCard(ThemeData theme) {
    if (_manga.intro.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  UiText(
                    '簡介',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  if (_manga.updated.isNotEmpty)
                    UiText(
                      _manga.updated,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              GestureDetector(
                onTap: () => setState(() => _descExpanded = !_descExpanded),
                child: UiText(
                  _manga.intro,
                  maxLines: _descExpanded ? null : 4,
                  overflow: _descExpanded
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chapterSliver(ThemeData theme, List<MangaChapter>? chapters) {
    if (chapters == null) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: _chapterError == null
                ? const CircularProgressIndicator()
                : Column(
                    children: <Widget>[
                      UiText(
                        '暫時無法取得目錄，請檢查網路或登入狀態。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonal(
                        onPressed: _refreshBook,
                        child: const UiText('重試'),
                      ),
                    ],
                  ),
          ),
        ),
      );
    }
    if (chapters.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: UiText('這本還沒有可讀章節')),
        ),
      );
    }
    final store = MangaScope.of(context).store;
    final progress = store.progressOf(_manga.id);

    // 按卷分組：同一卷只顯示一次卷名，話行不再重複右側那串卷名。
    final rows = <_ChapterRow>[];
    String? currentVolume;
    var volumeCount = 0;
    var headerIndex = -1;
    for (var j = 0; j < chapters.length; j++) {
      final i = _descending ? chapters.length - 1 - j : j;
      final chapter = chapters[i];
      if (_query.isNotEmpty &&
          !normalizeSearch(
            '${chapter.title} ${chapter.volume} ${chapterLabel(chapter.title)}',
          ).toLowerCase().replaceAll(' ', '').contains(_query) &&
          _query != '${i + 1}') {
        continue;
      }
      final label = chapter.volume.isEmpty ? '正文' : chapter.volume;
      if (label != currentVolume) {
        if (headerIndex >= 0) rows[headerIndex].count = volumeCount;
        currentVolume = label;
        volumeCount = 0;
        rows.add(_ChapterRow.header(label));
        headerIndex = rows.length - 1;
      }
      volumeCount++;
      if (_query.isNotEmpty || !_collapsed.contains(label)) {
        rows.add(_ChapterRow.chapter(chapter, i));
      }
    }
    if (headerIndex >= 0) rows[headerIndex].count = volumeCount;
    if (rows.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: UiText('找不到相符章節')),
        ),
      );
    }

    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        final colors = theme.colorScheme;
        if (row.isHeader) {
          final closed = _query.isEmpty && _collapsed.contains(row.label);
          return InkWell(
            onTap: _query.isNotEmpty
                ? null
                : () => setState(() {
                    if (!_collapsed.remove(row.label)) {
                      _collapsed.add(row.label);
                    }
                  }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 19, 14, 11),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 16,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: UiText(
                      row.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  UiText(
                    '${row.count} 話',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (_query.isEmpty)
                    Icon(
                      closed ? Icons.expand_more : Icons.expand_less,
                      semanticLabel: closed ? '展開卷' : '收起卷',
                      color: colors.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          );
        }
        final chapter = row.chapter!;
        final reading = progress?.chapterId == chapter.id;
        final first = index == 0 || rows[index - 1].isHeader;
        final last = index + 1 == rows.length || rows[index + 1].isHeader;
        const radius = Radius.circular(16);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            color: reading
                ? colors.primary.withValues(alpha: .14)
                : theme.cardTheme.color,
            borderRadius: BorderRadius.vertical(
              top: first ? radius : Radius.zero,
              bottom: last ? radius : Radius.zero,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _openReader(row.index!),
              child: Container(
                constraints: const BoxConstraints(minHeight: 52),
                margin: const EdgeInsets.symmetric(horizontal: 14),
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: last
                    ? null
                    : BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: colors.outlineVariant.withValues(alpha: .36),
                            width: .6,
                          ),
                        ),
                      ),
                child: Row(
                  children: [
                    Expanded(
                      child: UiText(
                        chapterLabel(chapter.title),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: reading
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: reading ? colors.primary : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      reading
                          ? Icons.bookmark_rounded
                          : Icons.chevron_right_rounded,
                      color: reading
                          ? colors.primary
                          : colors.onSurfaceVariant.withValues(alpha: .55),
                      semanticLabel: reading ? '上次閱讀' : null,
                      size: 19,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 目錄裡的一行：卷頭 或 章節。
class _ChapterRow {
  _ChapterRow.header(this.label)
    : chapter = null,
      index = null,
      isHeader = true;

  _ChapterRow.chapter(MangaChapter this.chapter, int this.index)
    : label = '',
      isHeader = false;

  final String label;
  final MangaChapter? chapter;
  final int? index;
  final bool isHeader;
  int count = 0;
}
