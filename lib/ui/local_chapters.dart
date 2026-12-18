import 'package:material_ui/material_ui.dart';

import 'ui_language.dart';

typedef LocalChapter = ({String title, int start});
List<LocalChapter> localChapters(Object? raw, int count) {
  final result = <LocalChapter>[];
  if (raw is List) {
    for (final item in raw) {
      if (item case {'start': int start, 'title': String title}
          when start >= 0 && start < count && title.trim().isNotEmpty) {
        if (result.isEmpty && start != 0) result.add((title: '卷首', start: 0));
        if (result.isEmpty || start > result.last.start) {
          result.add((title: title, start: start));
        }
      }
    }
  }
  return result.isEmpty ? const [(title: '正文', start: 0)] : result;
}

int localChapterIndex(List<LocalChapter> chapters, int page) {
  int lo = 0, hi = chapters.length;
  while (lo + 1 < hi) {
    final mid = (lo + hi) ~/ 2;
    if (chapters[mid].start <= page) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

Future<int?> chooseLocalChapter(
  BuildContext context,
  List<LocalChapter> chapters,
  int page,
  int total,
) async {
  final current = localChapterIndex(chapters, page);
  final extent = MediaQuery.textScalerOf(context).scale(17) * 3 + 28;
  return await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(ctx).height * .65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: UiText(
                '章節目錄 · ${chapters.length}',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: _ChapterList(
                initial: (current > 1 ? current - 1 : 0) * extent,
                buildList: (controller) => ListView.builder(
                  controller: controller,
                  itemExtent: extent,
                  itemCount: chapters.length,
                  itemBuilder: (ctx, i) {
                    final chapter = chapters[i];
                    final end = i + 1 < chapters.length
                        ? chapters[i + 1].start
                        : total;
                    return ListTile(
                      selected: i == current,
                      selectedTileColor: Theme.of(ctx)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: .4),
                      title: UiText(
                        chapter.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: UiText(
                        '第 ${chapter.start + 1} – $end 頁',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        i == current
                            ? Icons.menu_book_rounded
                            : Icons.chevron_right_rounded,
                      ),
                      onTap: () => Navigator.pop(ctx, chapter.start),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ChapterList extends StatefulWidget {
  const _ChapterList({required this.initial, required this.buildList});
  final double initial;
  final Widget Function(ScrollController) buildList;
  @override
  State<_ChapterList> createState() => _ChapterListState();
}

class _ChapterListState extends State<_ChapterList> {
  late final controller = ScrollController(initialScrollOffset: widget.initial);
  @override
  Widget build(BuildContext context) => widget.buildList(controller);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}
