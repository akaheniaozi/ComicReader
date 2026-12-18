import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../core/search.dart' show normalizeSearch;
import 'detail_page.dart';
import 'resume_reading.dart';
import 'widgets.dart';
import 'account_menu.dart';
import 'local_books.dart';

enum _Collection { all, reading, unread, recent }

enum _Action { resume, pin, detail, shelf, forget }

/// 書架：網格 / 列表兩種視圖，可切排序，卡片上直接看進度。
class ShelfPage extends StatefulWidget {
  const ShelfPage({super.key});

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends State<ShelfPage>
    with AutomaticKeepAliveClientMixin {
  bool _searching = false;
  String _query = '';
  final _searchKeys = Expando<String>();
  _Collection _filter = _Collection.all;

  @override
  bool get wantKeepAlive => true;

  Future<void> _openDetail(Manga manga) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => MangaDetailPage(manga: manga)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _remove(Manga manga) async {
    final store = MangaScope.of(context).store;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('移出書架'),
        content: UiText('把《${manga.title}》移出書架？閱讀進度會保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const UiText('移除'),
          ),
        ],
      ),
    );
    if (ok == true) await store.removeFromShelf(manga.id);
  }

  Future<void> _actions(Manga manga) async {
    FocusScope.of(context).unfocus();
    final store = MangaScope.of(context).store;
    final inShelf = store.inShelf(manga.id);
    final pinned = store.isPinned(manga.id);
    final progress = store.progressOf(manga.id);
    final action = await showModalBottomSheet<_Action>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) {
        Widget item(_Action value, IconData icon, String label) => ListTile(
          leading: Icon(icon),
          title: UiText(label),
          onTap: () => Navigator.pop(context, value),
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: UiText(
                    manga.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  subtitle: progress == null
                      ? null
                      : UiText(
                          progress.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
                const Divider(),
                if (progress != null)
                  item(_Action.resume, Icons.play_arrow_rounded, '繼續閱讀'),
                item(_Action.detail, Icons.menu_book_outlined, '查看詳情'),
                if (inShelf)
                  item(
                    _Action.pin,
                    pinned ? Icons.push_pin : Icons.push_pin_outlined,
                    pinned ? '取消置頂' : '置頂到書架',
                  ),
                item(
                  _Action.shelf,
                  inShelf
                      ? Icons.bookmark_remove_outlined
                      : Icons.bookmark_add_outlined,
                  inShelf ? '移出書架' : '加入書架',
                ),
                if (_filter == _Collection.recent)
                  item(_Action.forget, Icons.history_rounded, '從最近移除'),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _Action.resume:
        await resumeReading(context, manga);
      case _Action.detail:
        await _openDetail(manga);
      case _Action.pin:
        await store.setPinned(manga.id, !pinned);
      case _Action.shelf:
        if (inShelf) {
          await _remove(manga);
        } else {
          await store.addToShelf(manga);
          if (mounted) _message('已加入書架');
        }
      case _Action.forget:
        final undo = await store.removeRecent(manga.id);
        if (mounted && undo != null) {
          _message(
            '已從最近移除，進度保留',
            action: SnackBarAction(label: '復原', onPressed: undo),
          );
        }
    }
  }

  void _message(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: UiText(message),
          action: action,
          persist: false,
          duration: Duration(seconds: action == null ? 2 : 6),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final store = MangaScope.of(context).store;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: InputDecoration(
                  hintText: ui(context, '書名、別名、作者或標籤'),
                  hintMaxLines: 1,
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(
                  () => _query = normalizeSearch(value).toLowerCase(),
                ),
              )
            : const UiText('書架'),
        actions: <Widget>[
          IconButton(
            tooltip: ui(context, _searching ? '關閉書架搜尋' : '搜尋書架'),
            onPressed: () => setState(() {
              _searching = !_searching;
              _query = '';
            }),
            icon: Icon(_searching ? Icons.close : Icons.search),
          ),
          if (!_searching && _filter != _Collection.recent)
            AnimatedBuilder(
              animation: store,
              builder: (context, _) => PopupMenuButton<String>(
                tooltip: ui(context, '排序'),
                initialValue: store.shelfSort,
                icon: const Icon(Icons.sort),
                onSelected: store.setShelfSort,
                itemBuilder: (context) => const <PopupMenuEntry<String>>[
                  PopupMenuItem(value: 'recent', child: UiText('最近閱讀')),
                  PopupMenuItem(value: 'title', child: UiText('書名')),
                  PopupMenuItem(value: 'added', child: UiText('加入時間')),
                ],
              ),
            ),
          AnimatedBuilder(
            animation: store,
            builder: (context, _) => IconButton(
              tooltip: ui(context, store.shelfView == 'grid' ? '切換列表' : '切換網格'),
              onPressed: () => store.setShelfView(
                store.shelfView == 'grid' ? 'list' : 'grid',
              ),
              icon: Icon(
                store.shelfView == 'grid'
                    ? Icons.view_agenda_outlined
                    : Icons.grid_view_outlined,
              ),
            ),
          ),
          if (!_searching) ...[
            const AccountButton(),
            const SizedBox(width: 10),
          ],
        ],
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final recent = store.recentManga;
          if (store.shelfCount == 0 && recent.isEmpty) {
            return const Column(
              children: [
                LocalLibraryEntry(),
                Expanded(
                  child: MessageView(
                    title: '書架還空著',
                    message: '從上方匯入本地漫畫，或到「發現」收藏作品。',
                    icon: Icons.bookmark_border,
                  ),
                ),
              ],
            );
          }
          final words = _query.split(' ');
          final shelf =
              (_filter == _Collection.recent ? recent : store.sortedShelf())
                  .where((book) {
                    final started = store.progressOf(book.id) != null;
                    if (_filter == _Collection.reading && !started) {
                      return false;
                    }
                    if (_filter == _Collection.unread && started) return false;
                    if (_query.isEmpty) return true;
                    final key = _searchKeys[book] ??= normalizeSearch(
                      '${book.title} ${book.alias} ${book.authors} ${book.tags.join(' ')}',
                    ).toLowerCase();
                    return words.every(key.contains);
                  })
                  .toList(growable: false);
          final width = MediaQuery.sizeOf(context).width;
          final scaler = MediaQuery.textScalerOf(context);
          final titleSize = scaler.scale(
            Theme.of(context).textTheme.bodyMedium!.fontSize!,
          );
          final columns = (width - 20) / (6.2 * titleSize + 12) < 3
              ? 2
              : (width / (145 * titleSize / 15)).floor().clamp(3, 8);
          final coverWidth = (width - 32 - 12 * (columns - 1)) / columns;
          return CustomScrollView(
            key: ValueKey((_filter, _query)),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: <Widget>[
              if (!_searching)
                const SliverToBoxAdapter(child: LocalLibraryEntry()),
              SliverToBoxAdapter(
                child: _summary(store, store.shelfCount, recent.length),
              ),
              if (shelf.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MessageView(
                    title: _query.isNotEmpty
                        ? '沒有相符的漫畫'
                        : switch (_filter) {
                            _Collection.all => '書架還空著',
                            _Collection.reading => '還沒有在讀的收藏',
                            _Collection.unread => '沒有未讀的收藏',
                            _Collection.recent => '還沒有閱讀記錄',
                          },
                    message: _query.isNotEmpty
                        ? '試試其他書名或作者'
                        : _filter == _Collection.all && recent.isNotEmpty
                        ? '可在「最近」長按漫畫，加入書架。'
                        : null,
                    icon: Icons.bookmark_border,
                  ),
                )
              else if (store.shelfView == 'grid')
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 12,
                      mainAxisExtent:
                          coverWidth * 1.35 + 6 + BookCaption.extent(context),
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final manga = shelf[index];
                      return _ShelfCard(
                        pinned: store.isPinned(manga.id),
                        manga: manga,
                        progress: store.progressOf(manga.id),
                        onTap: () => _openDetail(manga),
                        onLongPress: () => _actions(manga),
                      );
                    }, childCount: shelf.length),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: shelf.length,
                  itemBuilder: (context, index) {
                    final manga = shelf[index];
                    final progress = store.progressOf(manga.id);
                    return MangaTile(
                      manga: manga,
                      progress: progress,
                      subtitle: store.isPinned(manga.id)
                          ? [
                              '已置頂',
                              if (manga.subtitle.isNotEmpty) manga.subtitle,
                            ].join(' · ')
                          : null,
                      onTap: () => _openDetail(manga),
                      onLongPress: () => _actions(manga),
                      trailing: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: ui(context, '更多操作'),
                            icon: const Icon(Icons.more_vert, size: 18),
                            onPressed: () => _actions(manga),
                          ),
                          if (progress != null) _ResumeButton(manga: manga),
                        ],
                      ),
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _summary(MangaStore store, int total, int recent) {
    final reading = store.readingCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final item in [
            (_Collection.all, '收藏 $total'),
            (_Collection.reading, '在讀 $reading'),
            (_Collection.unread, '未讀 ${total - reading}'),
            (_Collection.recent, '最近 $recent'),
          ])
            ChoiceChip(
              labelPadding: const EdgeInsets.symmetric(horizontal: 3),
              showCheckmark: false,
              selected: _filter == item.$1,
              label: UiText(item.$2),
              onSelected: (_) => setState(() => _filter = item.$1),
            ),
        ],
      ),
    );
  }
}

/// 網格卡片：封面 + 標題 + 進度。
class _ShelfCard extends StatelessWidget {
  const _ShelfCard({
    required this.manga,
    required this.pinned,
    required this.progress,
    required this.onTap,
    required this.onLongPress,
  });

  final Manga manga;
  final bool pinned;
  final ReadingProgress? progress;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                MangaCover(manga: manga, radius: 12),
                if (pinned)
                  Positioned(
                    top: 0,
                    left: 0,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(12),
                          bottomRight: Radius.circular(10),
                        ),
                      ),
                      child: Icon(
                        Icons.push_pin,
                        semanticLabel: '已置頂',
                        size: 15,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                if (progress != null)
                  Positioned(
                    right: 0,
                    bottom: 2,
                    child: _ResumeButton(manga: manga),
                  ),
                if (progress != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(
                        bottomLeft: Radius.circular(12),
                        bottomRight: Radius.circular(12),
                      ),
                      child: LinearProgressIndicator(
                        value: progress!.ratio,
                        minHeight: 4,
                        backgroundColor: Colors.black45,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          BookCaption(
            manga.title,
            progress == null
                ? '還沒開始'
                : '${(progress!.ratio * 100).round()}% · ${progress!.chapterTitle}',
          ),
        ],
      ),
    );
  }
}

class _ResumeButton extends StatelessWidget {
  const _ResumeButton({required this.manga});

  final Manga manga;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: ui(context, '續讀《${manga.title}》'),
    style: IconButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      minimumSize: const Size.square(32),
      padding: const EdgeInsets.all(6),
    ),
    icon: const Icon(Icons.play_arrow_rounded, size: 20),
    onPressed: () => resumeReading(context, manga),
  );
}
