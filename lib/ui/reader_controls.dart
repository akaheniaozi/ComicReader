import 'immersive_reader.dart';
import 'ui_language.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/reading_preferences.dart';
import 'reader_catalog.dart';
import 'widgets.dart';
import 'reading_preferences_sheet.dart';

/// 共用閱讀工具列。正文手勢與按鈕分層，捏合縮放不會觸發換話。
class ReaderControls extends StatefulWidget {
  const ReaderControls({
    super.key,
    required this.title,
    required this.chapterTitle,
    required this.chapters,
    required this.index,
    required this.imageCount,
    required this.progress,
    required this.onChapter,
    required this.onSwitchMode,
    required this.child,
    this.pageIndex,
    this.onSeekPage,
    this.onNextPageAtEnd,
    this.onSeekRatio,
    this.canSwipe,
    this.onPullNext,
    this.onDownload,
    this.loading = false,
    this.web = false,
    this.atBottom = false,
  });

  final String title;
  final String chapterTitle;
  final List<MangaChapter> chapters;
  final int index;
  final int imageCount;
  final ValueListenable<double> progress;
  final ValueChanged<int> onChapter;
  final VoidCallback onSwitchMode;
  final Widget child;
  final ValueListenable<int>? pageIndex;
  final ValueChanged<int>? onSeekPage;
  final VoidCallback? onNextPageAtEnd;
  final ValueChanged<double>? onSeekRatio;
  final bool Function()? canSwipe;
  final VoidCallback? onPullNext;
  final bool loading;
  final bool web;
  final VoidCallback? onDownload;
  final bool atBottom;

  @override
  State<ReaderControls> createState() => _ReaderControlsState();
}

class _ReaderControlsState extends State<ReaderControls> {
  bool _chrome = false;
  bool _hint = true;
  Timer? _hintTimer;
  void _startHint() {
    if (!_hint || widget.loading || widget.web || widget.onDownload == null) {
      return;
    }
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  @override
  void initState() {
    super.initState();
    _startHint();
  }

  @override
  void didUpdateWidget(ReaderControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading && !widget.loading) _startHint();
  }

  Timer? _hideTimer;
  final _pointers = <int>{};
  PointerDownEvent? _down;
  bool _swipeBlocked = false;
  bool _startedAtEnd = false;

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hintTimer?.cancel();
    super.dispose();
  }

  void _toggleChrome() {
    _hint = false;
    setState(() => _chrome = !_chrome);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_chrome && widget.web) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _chrome = false);
      });
    }
  }

  void _swipe(int delta) {
    final target = widget.index + delta;
    if (target >= 0 && target < widget.chapters.length) {
      widget.onChapter(target);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: UiText(target < 0 ? '已經是第一話了' : '已經是最後一話了'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _onPointerUp(PointerUpEvent event) {
    final down = _down;
    _pointers.remove(event.pointer);
    _down = null;
    if (down == null || down.pointer != event.pointer) return;
    final delta = event.position - down.position;
    if (_swipeBlocked || !(widget.canSwipe?.call() ?? true)) return;
    if (widget.web &&
        _startedAtEnd &&
        widget.atBottom &&
        delta.dy <= -65 &&
        -delta.dy > delta.dx.abs() * 1.5) {
      widget.onPullNext?.call();
      return;
    }
    if (delta.dx.abs() > 90 && delta.dx.abs() > delta.dy.abs() * 1.6) {
      final scope = context.getInheritedWidgetOfExactType<MangaScope>();
      final prefs = scope?.store.readingPreferences;
      if (!widget.web && prefs != null && prefs.mode != TurnMode.scroll) return;
      if (prefs?.swipe ?? true) {
        _swipe(delta.dx < 0 ? 1 : -1);
      }
    } else if (widget.web &&
        delta.distance < 14 &&
        (event.timeStamp - down.timeStamp).inMilliseconds < 420) {
      _toggleChrome();
    }
  }

  Future<void> _openCatalog() async {
    _hideTimer?.cancel();
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF15161A),
      builder: (context) =>
          ReaderCatalog(chapters: widget.chapters, currentIndex: widget.index),
    );
    if (mounted) _scheduleHide();
    if (mounted && selected != null && selected != widget.index) {
      widget.onChapter(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = context
        .dependOnInheritedWidgetOfExactType<MangaScope>()
        ?.store
        .readingPreferences;
    final canNext = widget.index < widget.chapters.length - 1;
    return ImmersiveReader(
      options: options,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    if (_pointers.isEmpty) {
                      _startedAtEnd = widget.atBottom;
                      _swipeBlocked = !(widget.canSwipe?.call() ?? true);
                    }
                    _pointers.add(event.pointer);
                    if (_pointers.length == 2 && (_chrome || _hint)) {
                      _hideTimer?.cancel();
                      _hintTimer?.cancel();
                      setState(() {
                        _chrome = false;
                        _hint = false;
                      });
                    }
                    _down = _pointers.length == 1 ? event : null;
                  },
                  onPointerUp: _onPointerUp,
                  onPointerCancel: (event) {
                    _pointers.remove(event.pointer);
                    _down = null;
                  },
                  // WebView 自己處理點擊，原生頁讓重試等按鈕優先接收手勢。
                  child: widget.web
                      ? widget.child
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggleChrome,
                          onDoubleTap: _toggleChrome,

                          child: widget.child,
                        ),
                ),
              ),
              if (options != null)
                Positioned.fill(child: ReadingShade(options)),
              if (!widget.loading &&
                  !_chrome &&
                  !widget.web &&
                  options != null &&
                  widget.pageIndex != null &&
                  widget.imageCount > 0)
                Positioned(
                  right: 12,
                  bottom: 18,
                  child: ListenableBuilder(
                    listenable: options,
                    builder: (_, _) {
                      if (!options.counter &&
                          (!_hint || widget.onDownload == null)) {
                        return const SizedBox.shrink();
                      }
                      return Material(
                        color: Colors.black.withValues(alpha: .7),
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: _toggleChrome,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 9,
                            ),
                            child: ValueListenableBuilder<int>(
                              valueListenable: widget.pageIndex!,
                              builder: (_, page, _) => UiText(
                                _hint &&
                                        MediaQuery.textScalerOf(context)
                                                    .scale(14) *
                                                16 <
                                            MediaQuery.sizeOf(context).width
                                    ? '輕觸開啟閱讀工具  ·  ${page + 1}/${widget.imageCount}'
                                    : '${page + 1} / ${widget.imageCount}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (widget.loading)
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (widget.atBottom && !widget.loading && !_chrome)
                Positioned(
                  right: 16,
                  bottom: 24,
                  child: FilledButton.icon(
                    onPressed: canNext
                        ? () => widget.onChapter(widget.index + 1)
                        : _openCatalog,
                    icon: Icon(
                      canNext ? Icons.arrow_forward : Icons.done,
                      size: 18,
                    ),
                    label: UiText(canNext ? '下一話' : '已到最後一話'),
                  ),
                ),
              _bar(top: true, child: _topBar(theme)),
              _bar(top: false, child: _bottomBar(theme)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bar({required bool top, required Widget child}) {
    return Positioned(
      left: 0,
      right: 0,
      top: top ? 0 : null,
      bottom: top ? null : 0,
      child: IgnorePointer(
        ignoring: !_chrome,
        child: AnimatedOpacity(
          opacity: _chrome ? 1 : 0,
          duration: _pointers.length > 1
              ? Duration.zero
              : const Duration(milliseconds: 160),
          child: Container(
            padding: top
                ? const EdgeInsets.fromLTRB(4, 4, 4, 16)
                : const EdgeInsets.fromLTRB(8, 18, 8, 8),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: const [
                  Color(0xEE000000),
                  Color(0xBC000000),
                  Colors.transparent,
                ],
                stops: const [0, .77, 1],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _topBar(ThemeData theme) {
    final options = context
        .dependOnInheritedWidgetOfExactType<MangaScope>()
        ?.store
        .readingPreferences;
    return Row(
      children: [
        IconButton(
          tooltip: ui(context, '返回'),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back, color: Colors.white),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              UiText(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: Colors.white,
                ),
              ),
              UiText(
                widget.chapterTitle,
                maxLines: MediaQuery.sizeOf(context).height > 450 ? 2 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFE3E3E3),
                ),
              ),
            ],
          ),
        ),
        if (options != null)
          IconButton(
            tooltip: ui(context, '閱讀設定'),
            icon: const Icon(Icons.tune, color: Colors.white),
            onPressed: () async {
              _hideTimer?.cancel();
              await showReadingOptions(context, options, web: widget.web);
              if (mounted) _scheduleHide();
            },
          ),
        IconButton(
          tooltip: ui(context, widget.web ? '原生模式' : '網頁模式'),
          onPressed: widget.onSwitchMode,
          icon: Icon(
            widget.web ? Icons.view_agenda : Icons.public,
            color: Colors.white,
          ),
        ),
        IconButton(
          tooltip: ui(context, '目錄'),
          onPressed: _openCatalog,
          icon: const Icon(Icons.list_alt, color: Colors.white),
        ),
      ],
    );
  }

  Widget _bottomBar(ThemeData theme) {
    final style = TextButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white38,
    );
    final compact =
        MediaQuery.sizeOf(context).width < 330 ||
        MediaQuery.textScalerOf(context).scale(15) > 19;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_chrome &&
            !widget.loading &&
            widget.onDownload != null &&
            widget.pageIndex != null &&
            widget.imageCount > 0)
          Row(
            children: [
              TextButton.icon(
                onPressed: widget.onDownload,
                style: style,
                icon: const Icon(Icons.download_outlined, size: 20),
                label: const UiText('下載本話'),
              ),
              const Spacer(),
              if (widget.onSeekPage != null || widget.onNextPageAtEnd != null)
                ValueListenableBuilder<int>(
                  valueListenable: widget.pageIndex!,
                  builder: (_, page, _) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: ui(context, '上一頁'),
                        color: Colors.white,
                        disabledColor: Colors.white38,
                        onPressed: page > 0
                            ? () => widget.onSeekPage!(page - 1)
                            : null,
                        icon: const Icon(Icons.navigate_before),
                      ),
                      IconButton(
                        tooltip: ui(
                          context,
                          page + 1 >= widget.imageCount &&
                                  widget.onNextPageAtEnd != null
                              ? '翻至下一話'
                              : '下一頁',
                        ),
                        color: Colors.white,
                        disabledColor: Colors.white38,
                        onPressed: page + 1 < widget.imageCount
                            ? () => widget.onSeekPage!(page + 1)
                            : widget.onNextPageAtEnd,
                        icon: const Icon(Icons.navigate_next),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        if (_chrome &&
            !widget.loading &&
            widget.pageIndex != null &&
            widget.onSeekPage != null &&
            widget.imageCount > 0)
          ValueListenableBuilder<int>(
            valueListenable: widget.pageIndex!,
            builder: (context, index, _) => _ReaderSeekBar(
              key: ValueKey((widget.index, widget.imageCount)),
              value: index.toDouble(),
              max: widget.imageCount - 1,
              onSeek: (value) => widget.onSeekPage!(value.round()),
            ),
          )
        else if (_chrome &&
            !widget.loading &&
            widget.imageCount > 0 &&
            widget.onSeekRatio != null)
          ValueListenableBuilder<double>(
            valueListenable: widget.progress,
            builder: (context, ratio, _) => _ReaderSeekBar(
              key: ValueKey(widget.index),
              value: ratio * 100,
              max: 100,
              percent: true,
              onStart: () => _hideTimer?.cancel(),
              onSeek: (value) {
                _scheduleHide();
                widget.onSeekRatio!(value / 100);
              },
            ),
          )
        else
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: !_chrome
                ? const SizedBox(height: 3)
                : ValueListenableBuilder<double>(
                    valueListenable: widget.progress,
                    builder: (context, ratio, _) => LinearProgressIndicator(
                      value: ratio,
                      semanticsLabel: ui(context, '本話閱讀進度'),
                      minHeight: 3,
                      backgroundColor: Colors.white24,
                    ),
                  ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (compact)
              IconButton(
                tooltip: ui(context, '上一話'),
                onPressed: widget.index > 0
                    ? () => widget.onChapter(widget.index - 1)
                    : null,
                icon: const Icon(Icons.skip_previous),
                color: Colors.white,
                disabledColor: Colors.white38,
              )
            else
              TextButton.icon(
                onPressed: widget.index > 0
                    ? () => widget.onChapter(widget.index - 1)
                    : null,
                icon: const Icon(Icons.skip_previous, size: 18),
                label: const UiText('上一話'),
                style: style,
              ),
            Flexible(
              child: UiText(
                '${widget.index + 1} / ${widget.chapters.length}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFE3E3E3),
                ),
              ),
            ),
            if (compact)
              IconButton(
                tooltip: ui(context, '下一話'),
                onPressed: widget.index < widget.chapters.length - 1
                    ? () => widget.onChapter(widget.index + 1)
                    : null,
                icon: const Icon(Icons.skip_next),
                color: Colors.white,
                disabledColor: Colors.white38,
              )
            else
              TextButton.icon(
                onPressed: widget.index < widget.chapters.length - 1
                    ? () => widget.onChapter(widget.index + 1)
                    : null,
                icon: const Icon(Icons.skip_next, size: 18),
                label: const UiText('下一話'),
                style: style,
              ),
          ],
        ),
      ],
    );
  }
}

/// 拖曳只預覽頁碼，放開後再改變閱讀位置，避免逐頁觸發載入。
class _ReaderSeekBar extends StatefulWidget {
  const _ReaderSeekBar({
    super.key,
    required this.value,
    required this.max,
    required this.onSeek,
    this.percent = false,
    this.onStart,
  });
  final double value;
  final int max;
  final ValueChanged<double> onSeek;
  final VoidCallback? onStart;
  final bool percent;
  @override
  State<_ReaderSeekBar> createState() => _ReaderSeekBarState();
}

class _ReaderSeekBarState extends State<_ReaderSeekBar> {
  double? _drag;
  String _label(double v) => widget.percent
      ? '${v.round()}%'
      : '${v.round() + 1} / ${widget.max + 1} 頁';

  @override
  Widget build(BuildContext context) {
    final value = (_drag ?? widget.value).clamp(0.0, widget.max.toDouble());
    return Row(
      children: [
        Expanded(
          child: Slider(
            value: value,
            max: widget.max.toDouble(),
            activeColor: const Color(0xFFFFB1C3),
            inactiveColor: Colors.white30,
            semanticFormatterCallback: _label,
            onChangeStart: (_) => widget.onStart?.call(),
            onChanged: widget.max == 0
                ? null
                : (v) => setState(() => _drag = v.roundToDouble()),
            onChangeEnd: (v) {
              setState(() => _drag = null);
              widget.onSeek(v.roundToDouble());
            },
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * .4,
          ),
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: UiText(
              _label(value),
              maxLines: 1,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
