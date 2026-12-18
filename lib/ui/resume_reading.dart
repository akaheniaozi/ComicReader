import 'ui_language.dart';

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';
import 'detail_page.dart';
import 'image_reader_page.dart';
import 'reading_preferences_sheet.dart';
import 'web_reader_page.dart';
import 'widgets.dart';

/// 直接回到上次的章節。只以章節 ID 對照，不用舊清單的下標猜測。
Future<void> resumeReading(BuildContext context, Manga manga) async {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  final saved = MangaScope.of(context).store.progressOf(manga.id);
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => saved == null
          ? MangaDetailPage(manga: manga)
          : _ResumePage(manga: manga, saved: saved),
    ),
  );
}

typedef ReadingTarget = ({List<MangaChapter> list, int index});

Future<ReadingTarget?> resolveChapter(
  BilimangaApi api,
  Manga manga,
  int chapterId, {
  required bool Function() cancelled,
}) async {
  final quick = await api.catalogChapters(manga.id);
  if (cancelled()) return null;
  final index = quick.indexWhere((item) => item.id == chapterId);
  if (index >= 0) return (list: quick, index: index);
  // 只有快速目錄缺話時才讀取分卷。請求被拒絕時交由前端提示。
  final detail = await api.detail(manga.id);
  if (cancelled() || detail.volumes.isEmpty) return null;
  final complete = await api.allChapters(
    detail,
    catalog: quick,
    cancelled: cancelled,
  );
  final fullIndex = complete.indexWhere((item) => item.id == chapterId);
  return fullIndex < 0 ? null : (list: complete, index: fullIndex);
}

class _ResumePage extends StatefulWidget {
  const _ResumePage({required this.manga, required this.saved});
  final Manga manga;
  final ReadingProgress saved;
  @override
  State<_ResumePage> createState() => _ResumePageState();
}

class _ResumePageState extends State<_ResumePage> {
  bool _started = false;
  String? _error;
  Widget? _reader;
  final _previewKey = GlobalKey();

  Widget _preview() => _ResumePreview(key: _previewKey, saved: widget.saved);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _open();
    }
  }

  Future<void> _open() async {
    final scope = MangaScope.of(context);
    final account = scope.store.account;
    final saved = widget.saved;
    final manga = widget.manga;
    bool cancelled() => !mounted || scope.store.account != account;
    try {
      final chapter = await resolveChapter(
        scope.api,
        manga,
        saved.chapterId,
        cancelled: cancelled,
      );
      if (!mounted) return;
      if (chapter == null || cancelled()) {
        setState(() => _error = '未能確認上次的章節，請重新整理或從目錄選擇。');
        return;
      }
      final ratio = saved.pageCount == 1000
          ? saved.ratio
          : (saved.pageCount <= 0
                ? 0.0
                : (saved.page / saved.pageCount).clamp(0.0, 1.0));
      setState(() {
        _reader = scope.store.readerMode == 'web'
            ? WebReaderPage(
                manga: manga,
                chapters: chapter.list,
                initialIndex: chapter.index,
                initialRatio: ratio,
              )
            : ImageReaderPage(
                manga: manga,
                chapters: chapter.list,
                initialIndex: chapter.index,
                initialRatio: ratio,
                initialPlaceholder: _preview(),
              );
      });
    } catch (_) {
      if (mounted) setState(() => _error = '暫時無法載入目錄，請檢查網路或登入狀態。');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_reader case final reader?) return reader;
    final scope = MangaScope.of(context);
    if (_error == null && scope.store.readerMode != 'web') {
      return Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _preview(),
              ReadingShade(scope.store.readingPreferences),
              const Align(
                alignment: Alignment.topLeft,
                child: BackButton(color: Colors.white),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: UiText(
          widget.manga.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_error == null)
                  const CircularProgressIndicator()
                else
                  Icon(
                    Icons.menu_book_outlined,
                    color: Theme.of(context).colorScheme.primary,
                    size: 36,
                  ),
                const SizedBox(height: 16),
                UiText(
                  _error ?? '正在開啟 ${widget.saved.chapterTitle}',
                  textAlign: TextAlign.center,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      FilledButton.tonal(
                        onPressed: () {
                          MangaScope.of(context).api
                              .refreshBook(widget.manga.id);
                          setState(() => _error = null);
                          _open();
                        },
                        child: const UiText('重試'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pushReplacement(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                MangaDetailPage(manga: widget.manga),
                          ),
                        ),
                        child: const UiText('查看目錄'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 目錄和章節載入期間共用同一張預覽。只讀取已儲存的位置，不寫入進度。
class _ResumePreview extends StatefulWidget {
  const _ResumePreview({required super.key, required this.saved});
  final ReadingProgress saved;
  @override
  State<_ResumePreview> createState() => _ResumePreviewState();
}

class _ResumePreviewState extends State<_ResumePreview> {
  Future<Uint8List?>? _page;

  @override
  Widget build(BuildContext context) {
    final scope = MangaScope.of(context);
    final saved = widget.saved;
    final anchor = saved.anchor;
    const pending = Center(child: CircularProgressIndicator());
    if (anchor == null) return pending;
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        if (scope.store.loggedIn ||
            !scope.store.recentManga.any((m) => m.id == saved.mangaId) ||
            scope.store.progressOf(saved.mangaId)?.updatedAt !=
                saved.updatedAt) {
          return pending;
        }
        _page ??= scope.images.previewGuestPage(
          saved.mangaId,
          saved.chapterId,
          anchor.count,
          anchor.index,
        );
        return FutureBuilder<Uint8List?>(
          future: _page,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes == null) return pending;
            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  child: CustomSingleChildLayout(
                    delegate: _PreviewOffset(anchor.offset),
                    child: Image(
                      image: readerImage(context, bytes),
                      fit: BoxFit.fitWidth,
                      errorBuilder: (_, _, _) => pending,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: UiText(
                      '第 ${anchor.index + 1} 頁快取預覽 · 正在載入本話',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PreviewOffset extends SingleChildLayoutDelegate {
  const _PreviewOffset(this.fraction);
  final double fraction;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final extent = childSize.height - size.height;
    if (extent <= 0) return Offset.zero;
    return Offset(0, -(childSize.height * fraction).clamp(0.0, extent));
  }

  @override
  bool shouldRelayout(_PreviewOffset oldDelegate) =>
      oldDelegate.fraction != fraction;
}
