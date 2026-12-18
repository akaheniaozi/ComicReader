import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/search.dart' show normalizeSearch;
import 'theme.dart';

/// 僅整理站點明示的話號，不以列表位置替標題補號。
String chapterLabel(String raw) {
  final title = raw.trim().replaceFirstMapped(
    RegExp(r'^第\s*([0-9０-９]+)\s*[話话]'),
    (m) => '第${normalizeSearch(m[1]!)}話',
  );
  final match = RegExp(r'^[#＃]\s*([0-9０-９]+)(?:[話话])?(?:\s+|$)')
      .firstMatch(title);
  if (match == null) return title;
  final number = normalizeSearch(match[1]!);
  final tail = title.substring(match.end).trim();
  return tail.isEmpty ? '第$number話' : '第$number話  $tail';
}

/// 目錄保留原始索引，篩選後選取的仍是原順序中的那一話。
class ReaderCatalog extends StatefulWidget {
  const ReaderCatalog({
    super.key,
    required this.chapters,
    required this.currentIndex,
  });
  final List<MangaChapter> chapters;
  final int currentIndex;
  @override
  State<ReaderCatalog> createState() => _ReaderCatalogState();
}

class _ReaderCatalogState extends State<ReaderCatalog> {
  static final _theme = mangaTheme(Brightness.dark);
  final _text = TextEditingController();
  final _scroll = ScrollController(keepScrollOffset: false);
  late final _keys = [
    for (final c in widget.chapters)
      _fold('${c.volume} ${c.title} ${chapterLabel(c.title)}'),
  ];
  late final _all = List<int>.generate(widget.chapters.length, (i) => i);
  late List<int> _matches = _all;
  late final _volumes = {
    for (final chapter in widget.chapters)
      if (chapter.volume.isNotEmpty) chapter.volume,
  };
  String? _volume;

  double _height = 52;
  String _fold(String text) =>
      normalizeSearch(text).toLowerCase().replaceAll(' ', '');

  @override
  void initState() {
    super.initState();
    _centerCurrent();
  }

  void _centerCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _matches != _all) return;
      final pos = _scroll.position;
      final y =
          (widget.currentIndex + .5) * _height - pos.viewportDimension / 2;
      _scroll.jumpTo(y.clamp(0.0, pos.maxScrollExtent));
    });
  }

  void _filter(String text) {
    final key = _fold(text);
    final number = int.tryParse(key);
    setState(() {
      _matches = key.isEmpty && _volume == null
          ? _all
          : [
              for (final i in _all)
                if ((_volume == null || widget.chapters[i].volume == _volume) &&
                    (_keys[i].contains(key) || number == i + 1))
                  i,
            ];
    });
    if (_matches == _all) {
      _centerCurrent();
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final theme = _theme;
    final accent = theme.colorScheme.primary;
    final scaler = MediaQuery.textScalerOf(context);
    _height = 14 + 2.7 * scaler.scale(theme.textTheme.bodyMedium!.fontSize!);
    return Theme(
      data: theme,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: SafeArea(
          top: false,
          child: FractionallySizedBox(
            heightFactor: keyboard > 0 ? 1 : .78,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Column(
                  children: [
                    if (constraints.maxHeight > 85)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 6, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _text,
                                textInputAction: TextInputAction.search,
                                onChanged: _filter,
                                onSubmitted: (_) =>
                                    FocusScope.of(context).unfocus(),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: ui(context, '搜尋話名、卷名或序號'),
                                  hintStyle: theme.textTheme.bodyMedium
                                      ?.copyWith(color: Colors.white70),
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: _text.text.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: ui(context, '清除搜尋'),
                                          onPressed: () {
                                            _text.clear();
                                            _filter('');
                                          },
                                          icon: const Icon(Icons.close),
                                        ),
                                  filled: true,
                                  fillColor: Colors.white.withValues(
                                    alpha: .075,
                                  ),
                                  border: OutlineInputBorder(
                                    borderSide: BorderSide.none,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: ui(context, '定位目前章節'),
                              icon: Icon(
                                Icons.my_location_outlined,
                                color: accent,
                              ),
                              onPressed: () {
                                FocusScope.of(context).unfocus();
                                _text.clear();
                                _volume = null;
                                _filter('');
                              },
                            ),
                          ],
                        ),
                      ),
                    if (_volumes.length > 1 &&
                        keyboard == 0 &&
                        constraints.maxHeight > 220)
                      SizedBox(
                        height: 32 + scaler.scale(16),
                        child: ListView(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final vol in <String?>[null, ..._volumes])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: UiText(vol ?? '全部卷'),
                                  selected: _volume == vol,
                                  showCheckmark: false,
                                  onSelected: (_) {
                                    _volume = vol;
                                    _filter(_text.text);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: _matches.isEmpty
                          ? const Center(child: UiText('沒有相符的章節'))
                          : ListView.builder(
                              controller: _scroll,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: _matches.length,
                              itemExtent: _height,
                              itemBuilder: (_, row) {
                                final index = _matches[row];
                                final chapter = widget.chapters[index];
                                final active = index == widget.currentIndex;
                                final color = active ? accent : Colors.white;
                                return Material(
                                  color: active
                                      ? accent.withValues(alpha: .12)
                                      : Colors.transparent,
                                  child: InkWell(
                                    onTap: () =>
                                        Navigator.of(context).pop(index),
                                    child: Row(
                                      children: [
                                        const SizedBox(width: 20),
                                        Expanded(
                                          child: UiText(
                                            chapterLabel(chapter.title),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  height: 1.35,
                                                  color: color,
                                                  fontWeight: active
                                                      ? FontWeight.w700
                                                      : null,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          active
                                              ? Icons.bookmark_rounded
                                              : Icons.chevron_right_rounded,
                                          size: 19,
                                          color: active
                                              ? accent
                                              : Colors.white38,
                                        ),
                                        const SizedBox(width: 16),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
