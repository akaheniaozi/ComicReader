import 'immersive_reader.dart';
import 'ui_language.dart';
import 'local_chapters.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/image_loader.dart';
import '../core/models.dart';
import '../core/reading_preferences.dart';
import 'image_reader_page.dart';
import 'reading_preferences_sheet.dart';
import 'widgets.dart';

/// 僅重讀磁碟上已存在的頁面。離線列表不載入封面，不啟動 WebView。
Future<void> showCachedReading(BuildContext context) async {
  final scope = MangaScope.of(context);
  final chapters = await scope.images.cachedChapters();
  if (!context.mounted || scope.store.loggedIn) return;
  final items =
      <({Manga book, CachedChapter chapter, ReadingProgress saved})>[];
  for (final book in scope.store.recentManga) {
    final saved = scope.store.progressOf(book.id);
    final chapter = chapters
        .where(
          (item) => item.book == book.id && item.chapter == saved?.chapterId,
        )
        .firstOrNull;
    if (saved != null && chapter != null) {
      items.add((book: book, chapter: chapter, saved: saved));
    }
  }
  final result = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final theme = Theme.of(context);
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .72,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
            children: [
              UiText(
                '離線重讀',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              UiText(
                items.isEmpty
                    ? '還沒有可重讀的頁面。以訪客身分使用原生閱讀器後，可在這裡找到最近讀過的快取。'
                    : '僅顯示此裝置仍有快取的頁面。重讀不會改變原本的閱讀進度。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              for (final (i, item) in items.indexed)
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.offline_pin_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: UiText(
                      item.book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: UiText(
                      '${item.saved.chapterTitle}\n已快取 ${item.chapter.available.length} / ${item.chapter.total} 頁',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).pop(i),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (result == null || !context.mounted || scope.store.loggedIn) return;
  final item = items[result];
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => OfflineReader(
        available: item.chapter.available,
        total: item.chapter.total,
        read: (index) => scope.images.readOffline(item.chapter, index),
        title: item.book.title,
        saved: item.saved,
      ),
    ),
  );
}

class OfflineReader extends StatefulWidget {
  const OfflineReader({
    super.key,
    required this.available,
    required this.total,
    required this.read,
    this.downloaded = false,
    this.onAnchor,
    this.chapters = const [],
    required this.title,
    required this.saved,
  });
  final List<int> available;
  final int total;
  final bool downloaded;
  final List<LocalChapter> chapters;
  final ValueChanged<ReadingAnchor>? onAnchor;
  final Future<Uint8List?> Function(int) read;
  final String title;
  final ReadingProgress saved;
  @override
  State<OfflineReader> createState() => OfflineReaderState();
}

class OfflineReaderState extends State<OfflineReader>
    with WidgetsBindingObserver {
  final _preview = PagePreview();
  ReadingPreferences? _options;
  int _depth = 8;
  void _changed() {
    if (_options!.depth == _depth) return;
    _depth = _options!.depth;
    _stop();
    _schedule(_current);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final prefs = MangaScope.of(context).store.readingPreferences;
    if (prefs == _options) return;
    _options?.removeListener(_changed);
    _options = prefs;
    _depth = prefs.depth;
    prefs.addListener(_changed);
  }

  Timer? _timer;
  int? _planned;
  int _generation = 0;
  int _direction = 1;
  bool _active = true;
  DateTime? _pausedUntil;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    _timer?.cancel();
    _generation++;
    _planned = null;
    _preview.clear();
  }

  @override
  void didHaveMemoryPressure() {
    _stop();
    _pausedUntil = DateTime.now().add(const Duration(seconds: 30));
    _schedule(_current);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active) {
      _schedule(_current);
    } else {
      _stop();
    }
  }

  @override
  void dispose() {
    _options?.removeListener(_changed);
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _schedule(int index) {
    if (!_active || _planned == index || _depth == 0) return;
    _planned = index;
    _timer?.cancel();
    final version = ++_generation;
    final pause = _pausedUntil?.difference(DateTime.now());
    _timer = Timer(
      pause != null && !pause.isNegative
          ? pause
          : const Duration(milliseconds: 120),
      () {
        unawaited(
          _preview.fill(
            context,
            _preview.targets(index, _direction, pages.length, depth: _depth),
            widget.read,
            () => mounted && version == _generation,
            number: (i) => pages[i],
          ),
        );
      },
    );
  }

  late final List<int> pages = widget.available;
  late int _start = _nearest();
  late int _current = _start;

  int _nearest() {
    final anchor = widget.saved.anchor;
    final goal = anchor?.count == widget.total
        ? anchor!.index
        : (widget.saved.ratio * widget.total).floor();
    var best = 0;
    for (var i = 1; i < pages.length; i++) {
      if ((pages[i] - goal).abs() < (pages[best] - goal).abs()) best = i;
    }
    return best;
  }

  Future<void> _choose() async {
    final target = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: GridView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 96,
            mainAxisExtent: 50,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
          ),
          itemCount: pages.length,
          itemBuilder: (context, i) => FilledButton.tonal(
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              backgroundColor: i == _current
                  ? Theme.of(context).colorScheme.primaryContainer
                  : null,
            ),
            onPressed: () => Navigator.pop(context, i),
            child: UiText('${pages[i] + 1}'),
          ),
        ),
      ),
    );
    _go(target);
  }

  void _go(int? target) {
    if (mounted && target != null) {
      setState(() {
        _stop();
        _direction = 1;
        _start = _current = target;
        widget.onAnchor?.call((
          index: target,
          count: pages.length,
          offset: 0.0,
        ));
        _stripKey = UniqueKey();
        _restore = false;
      });
    }
  }

  Key _stripKey = UniqueKey();
  bool _restore = true;

  @override
  Widget build(BuildContext context) {
    final options = MangaScope.of(context).store.readingPreferences;
    final saved = widget.saved.anchor;
    final offset =
        _restore &&
            saved != null &&
            saved.count == widget.total &&
            pages[_start] == saved.index
        ? saved.offset
        : 0.0;
    return ImmersiveReader(
      options: options,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        appBar: AppBar(
          toolbarHeight: (12 + 2.9 * MediaQuery.textScalerOf(context).scale(16))
              .clamp(60.0, 140.0),
          foregroundColor: Colors.white,
          backgroundColor: const Color(0xFF15161A),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UiText(
                widget.chapters.length > 1
                    ? widget
                          .chapters[localChapterIndex(
                            widget.chapters,
                            _current,
                          )]
                          .title
                    : widget.title,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              UiText(
                '${widget.onAnchor != null
                    ? '本地漫畫'
                    : widget.downloaded
                    ? '本機下載'
                    : '離線重讀'} · 第 ${pages[_current] + 1} / ${widget.total} 頁',
                style: const TextStyle(color: Colors.white, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          actions: [
            if (widget.chapters.length > 1)
              IconButton(
                tooltip: ui(context, '章節目錄'),
                icon: const Icon(Icons.format_list_bulleted_rounded),
                onPressed: () async {
                  _go(
                    await chooseLocalChapter(
                      context,
                      widget.chapters,
                      _current,
                      widget.total,
                    ),
                  );
                },
              ),
            IconButton(
              tooltip: ui(context, '閱讀設定'),
              icon: const Icon(Icons.tune),
              onPressed: () =>
                  showReadingOptions(context, options, offline: true),
            ),
            IconButton(
              tooltip: ui(
                context,
                widget.onAnchor != null
                    ? '選擇頁面'
                    : widget.downloaded
                    ? '已下載的頁面'
                    : '已快取的頁面',
              ),
              icon: const Icon(Icons.grid_view_outlined),
              onPressed: _choose,
            ),
          ],
        ),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ReaderPageStrip(
                key: _stripKey,
                anchor: (index: _start, count: pages.length, offset: offset),
                onPosition: (_, anchor) {
                  if (mounted && _current != anchor.index) {
                    _direction = anchor.index > _current ? 1 : -1;
                    setState(() => _current = anchor.index);
                  }
                  widget.onAnchor?.call(anchor);
                  _schedule(anchor.index);
                },
                pageBuilder: (i, shown, current) {
                  _preview.track(i, current);
                  final number = pages[i];
                  final missing = number - (i == 0 ? -1 : pages[i - 1]) - 1;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (missing > 0) _note('前方有 $missing 頁尚未儲存'),
                      ReaderImageTile(
                        key: ValueKey(number),
                        pageNumber: number + 1,
                        onShown: shown,
                        ready: () => _preview.get(number),
                        fetch: (_) async {
                          final bytes = await widget.read(number);
                          if (bytes == null) throw StateError('此頁快取已失效');
                          return bytes;
                        },
                      ),
                    ],
                  );
                },
                footer: _note(
                  pages.last + 1 == widget.total ? '本話結束' : '其餘頁面尚未儲存',
                ),
              ),
              ReadingShade(options),
            ],
          ),
        ),
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.all(18),
    child: Center(
      child: UiText(text, style: const TextStyle(color: Colors.white70)),
    ),
  );
}
