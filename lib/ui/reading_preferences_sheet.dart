import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/reading_preferences.dart';
import '../core/reading_window.dart';
import 'theme.dart';

class ReadingShade extends StatelessWidget {
  const ReadingShade(this.options, {super.key});
  final ReadingPreferences options;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: options,
        builder: (context, _) {
          if (options.dim == 0 && options.warm == 0) {
            return const SizedBox.shrink();
          }
          final warm = const Color(0xffffab45)
              .withValues(alpha: options.warm / 100);
          final dim = Colors.black.withValues(alpha: options.dim / 100);
          return ColoredBox(color: Color.alphaBlend(dim, warm));
        },
      ),
    );
  }
}

Future<void> showReadingOptions(
  BuildContext context,
  ReadingPreferences options, {
  bool web = false,
  bool offline = false,
}) async {
  final theme = mangaTheme(Brightness.dark);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF16181D),
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    barrierColor: Colors.transparent,
    builder: (context) => Theme(
      data: theme,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 16),
            child: ListenableBuilder(
              listenable: options,
              builder: (context, _) {
                Widget slider(
                  String name,
                  IconData icon,
                  int amount,
                  int limit,
                  ValueChanged<int> adjust,
                ) {
                  return Row(
                    children: [
                      Icon(icon, size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      UiText(name),
                      Expanded(
                        child: Slider(
                          value: amount.toDouble(),
                          max: limit.toDouble(),
                          label: '$amount%',
                          onChanged: (v) => adjust(v.round()),
                        ),
                      ),
                      UiText('$amount%', style: theme.textTheme.labelMedium),
                    ],
                  );
                }

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: UiText(
                            '閱讀設定',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => options.preview(
                            immersive: true,
                            dim: 0,
                            warm: 0,
                            swipe: true,
                            mode: TurnMode.scroll,
                            gap: 0,
                            counter: false,
                            volume: false,
                            reverseVolume: false,
                            soft: false,
                            fill: false,
                            next: false,
                            depth: 8,
                          ),
                          child: const UiText('還原預設'),
                        ),
                      ],
                    ),
                    slider(
                      '調暗',
                      Icons.brightness_4_outlined,
                      options.dim,
                      60,
                      (v) => options.preview(dim: v),
                    ),
                    slider(
                      '暖色',
                      Icons.wb_sunny_outlined,
                      options.warm,
                      30,
                      (v) => options.preview(warm: v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const UiText('沉浸模式'),
                      subtitle: const UiText('閱讀時隱藏狀態列與系統導覽列'),
                      value: options.immersive,
                      onChanged: (v) => options.preview(immersive: v),
                    ),
                    if (!offline && (web || options.mode == TurnMode.scroll))
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const UiText('左右滑動換話'),
                        subtitle: const UiText('關閉後仍可使用工具列與目錄換話'),
                        value: options.swipe,
                        onChanged: (v) => options.preview(swipe: v),
                      ),
                    if (!web) ...[
                      const Divider(),
                      UiText('翻頁方式', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final mode in TurnMode.values)
                            ChoiceChip(
                              showCheckmark: false,
                              label: UiText(switch (mode) {
                                TurnMode.scroll => '上下捲動',
                                TurnMode.forward => '向左翻頁',
                                TurnMode.reverse => '向右翻頁',
                              }),
                              selected: options.mode == mode,
                              onSelected: (_) => options.preview(mode: mode),
                            ),
                        ],
                      ),
                      if (options.mode == TurnMode.scroll)
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const UiText('頁間距'),
                            for (final space in [0, 8, 16])
                              ChoiceChip(
                                label: UiText(switch (space) {
                                  0 => '無',
                                  8 => '窄',
                                  _ => '寬',
                                }),
                                showCheckmark: false,
                                selected: options.gap == space,
                                onSelected: (_) => options.preview(gap: space),
                              ),
                          ],
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: UiText('橫滑翻頁，長圖可上下捲動。換話請使用工具列。'),
                        ),
                      if (options.mode != TurnMode.scroll) ...[
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const UiText('沉浸填滿'),
                          subtitle: const UiText('左右拖動看細節，雙擊回到整頁後可滑動翻頁'),
                          value: options.fill,
                          onChanged: (v) => options.preview(fill: v),
                        ),
                        if (!options.fill)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const UiText('柔和背景'),
                            subtitle: const UiText('以漫畫色調填補上下留白'),
                            value: options.soft,
                            onChanged: (v) => options.preview(soft: v),
                          ),
                      ],
                      if (!offline)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const UiText('常駐頁碼'),
                          value: options.counter,
                          onChanged: (v) => options.preview(counter: v),
                        ),
                      const SizedBox(height: 6),
                      UiText(
                        '輕觸畫面開啟工具列，雙擊放大或還原。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                      ),
                    ] else
                      const UiText('切換至原生閱讀器可調整翻頁方向、間距和頁碼。'),
                    if (!web) ...[
                      const Divider(),
                      UiText('連續預讀', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final n in ReadingPreferences.depths)
                            ChoiceChip(
                              label: UiText(n == 0 ? '關閉' : '$n 頁'),
                              selected: options.depth == n,
                              onSelected: (_) => options.preview(depth: n),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      UiText(
                        options.depth == 0
                            ? '只載入閱讀視窗所需的頁面。'
                            : '沿閱讀方向預讀 ${options.depth} 頁，往回準備 ${ReadingWindow.behind(options.depth)} 頁。'
                                  '${offline ? "" : "計量網路最多預讀 4 頁，慢速時最多 3 頁。"}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                      ),
                    ],
                    if (!web && !offline)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const UiText('預讀下一話'),
                        subtitle: const UiText('非計量網路下，讀到最後兩頁時準備下一話首頁'),
                        value: options.next,
                        onChanged: (v) => options.preview(next: v),
                      ),
                    const Divider(),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const UiText('音量鍵翻頁'),
                      subtitle: UiText(
                        options.reverseVolume
                            ? '音量＋ 下一頁　音量－ 上一頁'
                            : '音量－ 下一頁　音量＋ 上一頁',
                      ),
                      value: options.volume,
                      onChanged: (v) => options.preview(volume: v),
                    ),
                    if (options.volume)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const UiText('對調音量鍵方向'),
                        value: options.reverseVolume,
                        onChanged: (v) => options.preview(reverseVolume: v),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  bool ok;
  try {
    ok = await options.save();
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: UiText('本次設定已套用，暫時無法儲存。')));
  }
}
