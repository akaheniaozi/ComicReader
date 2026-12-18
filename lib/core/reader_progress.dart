import 'dart:async';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// 原生閱讀器以已讀頁為列表中心。舊版紀錄只有比例，故先估算圖片位置。
ReadingAnchor resolveReadingAnchor({
  required int chapterId,
  required int pageCount,
  required double ratio,
  ReadingProgress? progress,
}) {
  assert(pageCount > 0);
  final target = ratio.isFinite ? ratio.clamp(0.0, 1.0) : 0.0;
  final saved = progress?.anchor;
  if (progress != null &&
      progress.chapterId == chapterId &&
      (progress.ratio - target).abs() <= 0.0005 &&
      saved != null &&
      saved.count == pageCount) {
    return saved;
  }
  final position = target * pageCount;
  final index = position.floor().clamp(0, pageCount - 1);
  return (index: index, count: pageCount, offset: position - index);
}

/// 連續捲動時合併寫入。停止、換話和切到背景時都會保留最後一筆。
class ReaderProgressWriter {
  ReaderProgressWriter(this._save);

  final Future<void> Function(ReadingProgress) _save;
  ReadingProgress? _latest;
  Timer? _idle;
  Timer? _limit;

  void update({
    required int mangaId,
    required MangaChapter chapter,
    required double ratio,
    String? title,
    ReadingAnchor? anchor,
    bool completePageList = true,
  }) {
    if (!completePageList || !ratio.isFinite) return;
    final page = (ratio.clamp(0.0, 1.0) * 1000).round();
    final label = title == null || title.isEmpty ? chapter.title : title;
    final previous = _latest;
    if (previous != null &&
        previous.mangaId == mangaId &&
        previous.chapterId == chapter.id &&
        previous.chapterTitle == label &&
        previous.page == page &&
        previous.anchor == anchor) {
      return;
    }
    if (previous?.chapterId != chapter.id || previous?.mangaId != mangaId) {
      flush();
    }
    _latest = ReadingProgress(
      mangaId: mangaId,
      chapterId: chapter.id,
      chapterTitle: label,
      page: page,
      pageCount: 1000,
      anchor: anchor,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 450), flush);
    _limit ??= Timer(const Duration(seconds: 5), flush);
  }

  void flush() {
    final progress = _latest;
    if (progress == null || _idle == null) return;
    _idle?.cancel();
    _limit?.cancel();
    _idle = null;
    _limit = null;
    unawaited(_persist(progress));
  }

  Future<void> _persist(ReadingProgress progress) async {
    try {
      await _save(progress);
    } catch (error) {
      if (_latest == progress) _latest = null;
      debugPrint('無法寫入閱讀進度：$error');
    }
  }
}
