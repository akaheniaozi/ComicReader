import 'ui_language.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/chapter_download.dart';
import '../core/download_queue.dart';
import '../core/models.dart';
import 'offline_reading.dart';
import 'reader_catalog.dart';
import 'widgets.dart';

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: UiText(message)));
}

String _key(ChapterDownload item) => '${item.book}-${item.chapter}';

Future<void> openDownloadPicker(
  BuildContext context,
  Manga book,
  List<MangaChapter> chapters, {
  required bool complete,
}) async {
  try {
    final files = await ChapterDownload.list(book: book.id);
    final queue = await DownloadQueue.status();
    if (!context.mounted) return;
    final selected = await Navigator.push<List<MangaChapter>>(
      context,
      MaterialPageRoute(
        builder: (_) => DownloadPicker(
          book: book,
          chapters: chapters,
          complete: complete,
          saved: {
            for (final file in files)
              if (file.book == book.id && file.complete) file.chapter,
          },
          queued: {
            for (final job in queue.tasks)
              if (job.book == book.id) job.chapter,
          },
        ),
      ),
    );
    if (!context.mounted || selected == null || selected.isEmpty) return;
    await _showDownloads(context);
  } catch (_) {
    if (context.mounted) _notice(context, '無法讀取下載清單');
  }
}

Future<void> _showDownloads(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const DownloadPage()),
);

Future<bool> enqueueDownloads(
  BuildContext context,
  Manga book,
  List<MangaChapter> chapters, {
  int? pages,
}) async {
  final single = pages != null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.download_outlined),
      title: UiText(single ? '下載本話' : '下載 ${chapters.length} 話？'),
      content: UiText(
        '《${book.title}》${single ? "\n${chapterLabel(chapters.first.title)} · $pages 頁" : ""}\n\n將在背景依序下載公開章節，使用目前網路與本機空間。建議連接 Wi-Fi，可在底部「下載」分頁暫停。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const UiText('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const UiText('開始下載'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    final files = await ChapterDownload.list(book: book.id);
    final jobs = planDownloads(
      book,
      [
        for (final c in chapters)
          MangaChapter(id: c.id, title: chapterLabel(c.title)),
      ],
      {
        for (final f in files)
          if (f.complete) _key(f),
      },
    );
    if (!context.mounted) return false;
    final n = jobs.isEmpty ? 0 : await DownloadQueue.enqueue(jobs);
    if (single && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: UiText(n == 0 ? '本話已下載或已在佇列中' : '已加入背景下載'),
          action: SnackBarAction(
            label: '查看',
            onPressed: () {
              if (context.mounted) _showDownloads(context);
            },
          ),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      _notice(
        context,
        e is PlatformException ? e.message ?? '無法加入下載' : '無法讀取下載清單',
      );
    }
    return false;
  }
}

class DownloadPicker extends StatefulWidget {
  const DownloadPicker({
    super.key,
    required this.book,
    required this.chapters,
    required this.complete,
    required this.saved,
    required this.queued,
  });
  final Manga book;
  final List<MangaChapter> chapters;
  final bool complete;
  final Set<int> saved, queued;
  @override
  State<DownloadPicker> createState() => _DownloadPickerState();
}

class _DownloadPickerState extends State<DownloadPicker> {
  final _selected = <int>{};
  bool _busy = false;
  late Set<int> _saved = widget.saved;
  late Set<int> _queued = widget.queued;
  Set<int> _available = {};
  Set<int> _choices() => {
    for (final c in widget.chapters)
      if (c.id > 0 && !_saved.contains(c.id) && !_queued.contains(c.id)) c.id,
  };
  final _rows = <Object>[];
  final _groups = <String, Set<int>>{};
  @override
  void initState() {
    super.initState();
    _rebuildGroups();
  }

  void _rebuildGroups() {
    _available = _choices();
    _rows.clear();
    _groups.clear();
    final seen = <int>{};
    String? last;
    for (final c in widget.chapters) {
      if (!c.isValid || !seen.add(c.id)) continue;
      final label = c.volume.isEmpty ? '正文' : c.volume;
      if (label != last) _rows.add(label);
      last = label;
      final group = _groups.putIfAbsent(label, () => {});
      if (_available.contains(c.id)) group.add(c.id);
      _rows.add(c);
    }
  }

  void _toggle(Set<int> ids) => setState(() {
    if (_selected.containsAll(ids)) {
      _selected.removeAll(ids);
    } else {
      _selected.addAll(ids);
    }
  });
  Future<void> _submit() async {
    setState(() => _busy = true);
    final selected = widget.chapters
        .where((c) => _selected.contains(c.id))
        .toList();
    final ok = await enqueueDownloads(context, widget.book, selected);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, selected);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = _available.isNotEmpty && _selected.containsAll(_available);
    return Scaffold(
      appBar: AppBar(
        title: const UiText('選擇下載章節'),
        actions: [
          IconButton(
            tooltip: ui(context, '下載管理'),
            onPressed: () async {
              await _showDownloads(context);
              if (!mounted) return;
              try {
                final files = await ChapterDownload.list(book: widget.book.id);
                final queue = await DownloadQueue.status();
                if (!mounted) return;
                setState(() {
                  _saved = {
                    for (final f in files)
                      if (f.complete) f.chapter,
                  };
                  _queued = {
                    for (final task in queue.tasks)
                      if (task.book == widget.book.id) task.chapter,
                  };
                  _rebuildGroups();
                  _selected.retainAll(_available);
                });
              } catch (_) {
                if (context.mounted) _notice(context, '請重新開啟選話頁更新下載狀態');
              }
            },
            icon: const Icon(Icons.downloading_outlined),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: FilledButton.icon(
            onPressed: _selected.isEmpty || _busy ? null : _submit,
            icon: const Icon(Icons.download_rounded),
            label: UiText(
              _available.isEmpty
                  ? '已全部下載或加入佇列'
                  : _selected.isEmpty
                  ? '請選擇章節'
                  : '背景下載 · ${_selected.length} 話',
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
          itemCount: _rows.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      UiText(
                        widget.book.title,
                        style: theme.textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      UiText(
                        '共 ${widget.chapters.length} 話 · 可選 ${_available.length} 話',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (!widget.complete)
                        const UiText('部分分卷未載入，請回詳情頁下拉刷新後再下載整本。'),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: _available.isEmpty
                            ? null
                            : () => _toggle(_available),
                        icon: Icon(all ? Icons.deselect : Icons.select_all),
                        label: UiText(
                          all
                              ? '取消全選'
                              : widget.complete
                              ? '整本全選'
                              : '全選目前目錄',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final row = _rows[index - 1];
            if (row is String) {
              final ids = _groups[row]!;
              return Row(
                children: [
                  const SizedBox(width: 8),
                  Expanded(
                    child: UiText(
                      row,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: ids.isEmpty ? null : () => _toggle(ids),
                    child: UiText(
                      ids.isEmpty
                          ? '已加入'
                          : _selected.containsAll(ids)
                          ? '取消本卷'
                          : '全選本卷',
                    ),
                  ),
                ],
              );
            }
            final c = row as MangaChapter;
            final can = _available.contains(c.id);
            final chosen = _selected.contains(c.id);
            return Material(
              color: chosen
                  ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              child: CheckboxListTile(
                value: chosen,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                onChanged: can ? (_) => _toggle({c.id}) : null,
                title: UiText(
                  chapterLabel(c.title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: can
                    ? null
                    : UiText(_saved.contains(c.id) ? '已下載' : '已在下載管理'),
              ),
            );
          },
        ),
      ),
    );
  }
}

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key, this.account, this.active = true});
  final Widget? account;
  final bool active;
  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  Timer? _timer;
  QueueSnapshot? _state;
  List<ChapterDownload> _files = [];
  final _openBooks = <(bool, int)>{};
  bool _loading = false, _failed = false, _busy = false;
  bool? _showQueue;
  bool _reload = false;
  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.active &&
          ModalRoute.of(context)?.isCurrent == true &&
          (_state?.running != false || _state?.stopping == true)) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(DownloadPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _refresh(force: true);
  }

  Future<void> _refresh({bool force = false}) async {
    if (force) _reload = true;
    if (_loading) return;
    _loading = true;
    try {
      final last = _state;
      final next = await DownloadQueue.status(last);
      final read =
          _reload ||
          next.revision != last?.revision ||
          (last?.active != next.active && next.active.isEmpty);
      _reload = false;
      final files = read
          ? await ChapterDownload.list(knownComplete: _files)
          : _files;
      if (!mounted) return;
      setState(() {
        _files = files;
        _state = next;
        _showQueue ??= next.tasks.isNotEmpty;
        if (next.tasks.isEmpty) _showQueue = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _loading = false;
      if (_reload && mounted && !_failed) unawaited(_refresh());
    }
  }

  Future<void> _command(String action, [String? key]) async {
    if (_busy) return;
    _busy = true;
    try {
      await DownloadQueue.control(action, key);
      await _refresh(force: true);
    } catch (e) {
      if (mounted) {
        _notice(
          context,
          e is PlatformException ? e.message ?? '請稍後重試' : '無法更新佇列',
        );
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _cancel([DownloadTask? task]) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: UiText(task == null ? '清空佇列？' : '取消本話下載？'),
        content: const UiText('保留已下載的頁面，可從「本機」繼續下載或刪除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const UiText('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const UiText('確認'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _command(task == null ? 'clear' : 'remove', task?.key);
    }
  }

  Future<void> _continue(ChapterDownload f) async {
    try {
      await DownloadQueue.enqueue([
        DownloadTask(f.book, f.chapter, f.title, chapterLabel(f.label)),
      ]);
      if (!mounted) return;
      _showQueue = true;
      await _refresh(force: true);
    } catch (_) {
      if (mounted) _notice(context, '暫時無法續傳，請稍後再試');
    }
  }

  Future<void> _delete(ChapterDownload item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('移除下載？'),
        content: UiText('只移除《${item.title}》${item.label} 的下載檔案，保留書架和閱讀進度。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const UiText('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await item.remove();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: UiText('未能移除，請稍後再試。')));
      }
    }
    if (mounted) await _refresh(force: true);
  }

  void _open(ChapterDownload item) {
    final saved = MangaScope.of(context).store.progressOf(item.book);
    final progress = saved != null && saved.chapterId == item.chapter
        ? saved
        : ReadingProgress(
            mangaId: item.book,
            chapterId: item.chapter,
            chapterTitle: item.label,
            page: 0,
            pageCount: 1000,
            updatedAt: 0,
          );
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OfflineReader(
          title: '${item.title} · ${chapterLabel(item.label)}',
          available: item.available,
          total: item.total,
          read: item.read,
          saved: progress,
          downloaded: true,
        ),
      ),
    );
  }

  Widget _summary(QueueSnapshot state) {
    final theme = Theme.of(context);
    final failed = state.failed;
    final pending = state.tasks.length - failed;
    final current = state.active;
    final active = state.tasks.where((t) => t.key == current).firstOrNull;
    final locked = state.stopping;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UiText(
              locked
                  ? '正在暫停…'
                  : state.running
                  ? '背景下載中'
                  : pending == 0
                  ? '有章節需要重試'
                  : '已暫停',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            UiText('剩餘 $pending 話 · 失敗 $failed 話'),
            if (active != null) ...[
              const SizedBox(height: 10),
              UiText(
                '${active.title} · ${chapterLabel(active.label)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: state.total > 0 ? state.count / state.total : null,
              ),
              const SizedBox(height: 6),
              UiText(
                [
                  if (state.total > 0) '${state.count} / ${state.total} 頁',
                  if (state.phase.isNotEmpty) state.phase,
                ].join(' · '),
              ),
            ],
            if (!state.running && state.message.isNotEmpty && !locked)
              UiText(state.message),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (pending > 0)
                  FilledButton.tonalIcon(
                    onPressed: locked
                        ? null
                        : () => _command(state.running ? 'pause' : 'resume'),
                    icon: Icon(state.running ? Icons.pause : Icons.play_arrow),
                    label: UiText(state.running ? '全部暫停' : '繼續下載'),
                  ),
                if (failed > 0)
                  TextButton(
                    onPressed: locked ? null : () => _command('retry'),
                    child: const UiText('重試失敗'),
                  ),
                if (!state.running && !locked)
                  TextButton(
                    onPressed: () => _cancel(),
                    child: const UiText('清空佇列'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _task(DownloadTask job, QueueSnapshot state, ChapterDownload? file) {
    final active = state.active == job.key;
    final subtitle =
        job.error ??
        (active
            ? '正在下載'
            : state.running
            ? '等待下載'
            : '已暫停');
    return Card(
      child: ListTile(
        title: UiText(
          chapterLabel(job.label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: UiText(
          '$subtitle${active && state.total > 0
              ? " · ${state.count}/${state.total} 頁"
              : file != null
              ? " · ${file.count}/${file.total} 頁"
              : ""}',
        ),
        trailing: active
            ? const Icon(Icons.downloading)
            : PopupMenuButton<String>(
                tooltip: ui(context, '管理本話'),
                onSelected: (choice) => choice == 'retry'
                    ? _command('retry', job.key)
                    : _cancel(job),
                itemBuilder: (_) => [
                  if (job.error != null)
                    const PopupMenuItem(value: 'retry', child: UiText('重試')),
                  const PopupMenuItem(value: 'cancel', child: UiText('取消下載')),
                ],
              ),
      ),
    );
  }

  Widget _file(ChapterDownload item) => Card(
    child: ListTile(
      onTap: item.count == 0 ? null : () => _open(item),
      title: UiText(
        chapterLabel(item.label),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: UiText(
        '${item.complete ? "已完成" : "未完成"} · ${item.count}/${item.total} 頁 · ${(item.bytes / 1048576).toStringAsFixed(1)} MB',
      ),
      trailing: item.complete
          ? IconButton(
              tooltip: ui(context, '移除下載'),
              onPressed: () => _delete(item),
              icon: const Icon(Icons.delete_outline),
            )
          : PopupMenuButton<String>(
              onSelected: (choice) =>
                  choice == 'delete' ? _delete(item) : _continue(item),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'resume', child: UiText('繼續下載')),
                PopupMenuItem(value: 'delete', child: UiText('移除下載')),
              ],
            ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final queued = _showQueue == true;
    final files = {for (final item in _files) _key(item): item};
    final tasks = state?.tasks ?? [];
    final local = {...files};
    for (final job in tasks) {
      local.remove(job.key);
    }
    final items = local.values.toList();
    final queueBooks = downloadGroups(tasks, (job) => job.book);
    final localBooks = downloadGroups(items, (item) => item.book);
    final groups = queued ? queueBooks : localBooks;
    final rows = <Widget Function()>[];
    for (final entry in groups.entries) {
      final key = (queued, entry.key);
      final expanded = _openBooks.contains(key);
      final group = entry.value;
      rows.add(() {
        final pending = group.whereType<DownloadTask>();
        final saved = group.whereType<ChapterDownload>();
        final active = pending
            .where((job) => job.key == state?.active)
            .firstOrNull;
        final failed = pending.where((job) => job.error != null).length;
        final done = saved.where((item) => item.complete).length;
        final bytes = saved.fold<int>(0, (sum, item) => sum + item.bytes);
        final caption = [
          '${group.length} 話',
          if (queued) ...[
            if (active != null)
              '下載中 · ${chapterLabel(active.label)}'
            else if (failed < group.length)
              state!.running ? '等待下載' : '已暫停',
            if (failed > 0) '失敗 $failed 話',
          ] else ...[
            '已完成 $done 話',
            '${(bytes / 1048576).toStringAsFixed(1)} MB',
          ],
        ].join(' · ');
        return Card(
          key: ValueKey(key),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 6,
            ),
            leading: Icon(
              failed > 0
                  ? Icons.error_outline_rounded
                  : active != null
                  ? Icons.downloading_rounded
                  : Icons.menu_book_rounded,
              color: failed > 0
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).colorScheme.primary,
            ),
            title: UiText(
              queued ? pending.first.title : saved.first.title,
              style: const TextStyle(fontWeight: FontWeight.w700),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: UiText(caption),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() {
              if (expanded) {
                _openBooks.remove(key);
              } else {
                _openBooks.add(key);
              }
            }),
          ),
        );
      });
      if (expanded) {
        for (final row in group) {
          rows.add(
            () => Padding(
              padding: const EdgeInsets.only(left: 16),
              child: row is DownloadTask
                  ? _task(row, state!, files[row.key])
                  : _file(row as ChapterDownload),
            ),
          );
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const UiText('下載管理'),
        actions: [?widget.account, const SizedBox(width: 10)],
      ),
      body: _failed
          ? Center(
              child: TextButton(
                onPressed: () => _refresh(force: true),
                child: const UiText('讀取失敗，點此重試'),
              ),
            )
          : state == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<bool>(
                        segments: [
                          ButtonSegment(
                            value: true,
                            label: UiText('佇列 ${queueBooks.length} 部'),
                          ),
                          ButtonSegment(
                            value: false,
                            label: UiText('本機 ${localBooks.length} 部'),
                          ),
                        ],
                        showSelectedIcon: false,
                        selected: {queued},
                        onSelectionChanged: (s) =>
                            setState(() => _showQueue = s.first),
                      ),
                    ),
                  ),
                  Expanded(
                    child: queued && tasks.isEmpty
                        ? const MessageView(
                            title: '目前沒有任務',
                            message: '從漫畫詳情頁右上角選擇下載章節。',
                            icon: Icons.download_outlined,
                          )
                        : !queued && items.isEmpty
                        ? const MessageView(
                            title: '尚無本機章節',
                            message: '下載完成後可在這裡離線閱讀。',
                            icon: Icons.offline_pin_outlined,
                          )
                        : ListView.builder(
                            key: ValueKey(queued),
                            padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                            itemCount: rows.length + 1,
                            itemBuilder: (ctx, i) {
                              if (i == 0) {
                                return queued
                                    ? _summary(state)
                                    : Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: UiText(
                                          '已完成 ${items.where((f) => f.complete).length} 話 · ${(items.fold<int>(0, (sum, item) => sum + item.bytes) / 1048576).toStringAsFixed(1)} MB\n點選章節即可離線閱讀',
                                        ),
                                      );
                              }
                              return rows[i - 1]();
                            },
                          ),
                  ),
                ],
              ),
            ),
    );
  }
}

Map<int, List<T>> downloadGroups<T>(Iterable<T> items, int Function(T) book) {
  final result = <int, List<T>>{};
  for (final item in items) {
    (result[book(item)] ??= <T>[]).add(item);
  }
  return result;
}
