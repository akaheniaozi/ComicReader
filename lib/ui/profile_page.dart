import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_update.dart';
import '../core/net.dart';
import '../core/probe_log.dart';
import '../core/store.dart';
import '../core/reading_preferences.dart';
import 'profile_header.dart';
import 'resume_reading.dart';
import 'login_page.dart';
import 'offline_reading.dart';
import 'download_page.dart';
import 'reading_preferences_sheet.dart';
import 'update_page.dart';
import 'widgets.dart';

/// 「我的」：帳號 + 設置（閱讀器默認模式、主題、快取、關於）。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  int? _cacheBytes;
  bool _busy = false;

  bool _visible = false;
  int _cacheRequest = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible && !_visible) _refreshCacheSize();
    _visible = visible;
  }

  Future<void> _refreshCacheSize() async {
    final request = ++_cacheRequest;
    final size = await MangaScope.of(context).images.cacheSize();
    if (mounted && request == _cacheRequest) setState(() => _cacheBytes = size);
  }

  String _human(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Future<void> _openLogin() async {
    final ok = await Navigator.of(context)
        .push<bool>(MaterialPageRoute<bool>(builder: (_) => const LoginPage()));
    if (ok == true && mounted) setState(() {});
  }

  Future<void> _clearCache() async {
    final scope = MangaScope.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('清空圖片快取？'),
        content: const UiText('已快取的頁面將無法離線重讀。保留下載、書架及閱讀進度。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const UiText('確認清空'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await scope.images.clearCache();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: UiText('快取未完全清除，請稍後重試')));
      return;
    }
    if (!mounted) return;
    await _refreshCacheSize();
    if (mounted) setState(() => _busy = false);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: UiText(_cacheBytes == 0 ? '圖片快取已清空' : '快取已更新，仍有圖片在使用中'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _copyRegister() async {
    await Clipboard.setData(
      const ClipboardData(text: 'https://www.bilimanga.net/register.php'),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: UiText('註冊連結已複製'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _clearHistory(MangaStore store) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('清除最近閱讀？'),
        content: const UiText('將移除「最近」與「離線重讀」清單，保留收藏與續讀位置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const UiText('清除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final images = MangaScope.of(context).images;
      await store.forgetReadingHistory();
      await images.forgetChapterIndex();
    }
  }

  Future<void> _choose(MangaStore store, {required bool theme}) async {
    final selected = theme ? store.themeMode : store.readerMode;
    final choices = theme
        ? const [
            ('system', Icons.brightness_auto_outlined, '跟隨系統', ''),
            ('light', Icons.light_mode_outlined, '淺色', ''),
            ('dark', Icons.dark_mode_outlined, '深色', ''),
          ]
        : const [
            ('native', Icons.auto_stories_outlined, '原生閱讀器', '支援翻頁設定與離線下載'),
            ('web', Icons.public_rounded, '網頁閱讀器', '使用站點的閱讀介面'),
          ];
    final value = await profileSheet<String>(
      context,
      theme ? '外觀主題' : '預設閱讀器',
      [
        for (final option in choices)
          ListTile(
            leading: Icon(option.$2),
            title: UiText(option.$3),
            subtitle: option.$4.isEmpty ? null : UiText(option.$4),
            selected: option.$1 == selected,
            trailing: option.$1 == selected
                ? const Icon(Icons.check_rounded)
                : null,
            onTap: () => Navigator.pop(context, option.$1),
          ),
      ],
    );
    if (!mounted || value == null || value == selected) return;
    if (theme) {
      await store.setThemeMode(value);
    } else {
      await store.setReaderMode(value);
    }
  }

  Future<void> _about() async {
    final action = await profileSheet<String>(context, '關於漫畫庫', [
      const ListTile(
        leading: Icon(Icons.menu_book_rounded),
        title: UiText('漫畫庫 v$appVersion'),
        subtitle: UiText('bilimanga.net 第三方客戶端'),
      ),
      ListTile(
        leading: const Icon(Icons.system_update_alt_rounded),
        title: const UiText('軟體更新'),
        subtitle: const UiText('檢查 GitHub 上的最新正式版'),
        onTap: () => Navigator.pop(context, 'update'),
      ),
      ListTile(
        leading: const Icon(Icons.link),
        title: const UiText('複製站點註冊連結'),
        onTap: () => Navigator.pop(context, 'register'),
      ),
      ListTile(
        leading: const Icon(Icons.build_outlined),
        title: const UiText('圖片診斷'),
        subtitle: const UiText('連線測試、日誌與快取匯出'),
        onTap: () => Navigator.pop(context, 'diagnostics'),
      ),
    ]);
    if (!mounted) return;
    if (action == 'update') await _openUpdate();
    if (action == 'register') await _copyRegister();
    if (action == 'diagnostics' && mounted) await _showDiagnostics();
  }

  Future<void> _openUpdate() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const UpdatePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = MangaScope.of(context);
    final store = scope.store;
    final options = store.readingPreferences;
    final limit = scope.images.diskLimitBytes;
    final bytes = _cacheBytes;
    return Scaffold(
      appBar: AppBar(
        title: const UiText('我的'),
        actions: [
          IconButton(
            tooltip: ui(context, '關於漫畫庫'),
            onPressed: _about,
            icon: const Icon(Icons.info_outline_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                children: [
                  ProfileHeader(
                    store: store,
                    onAccount: _openLogin,
                    onRecent: () => showRecent(context, store),
                    onDownloads: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DownloadPage(),
                      ),
                    ),
                    onOffline: store.loggedIn
                        ? null
                        : () => showCachedReading(context),
                  ),
                  _section(theme, '閱讀與外觀'),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        ListenableBuilder(
                          listenable: options,
                          builder: (_, _) => _row(
                            Icons.tune_rounded,
                            '閱讀設定',
                            switch (options.mode) {
                              TurnMode.scroll => '上下捲動',
                              TurnMode.forward => '向左翻頁',
                              TurnMode.reverse => '向右翻頁',
                            },
                            () => showReadingOptions(context, options),
                          ),
                        ),
                        _divider,
                        _row(
                          Icons.auto_stories_outlined,
                          '預設閱讀器',
                          store.readerMode == 'web' ? '網頁' : '原生',
                          () => _choose(store, theme: false),
                        ),
                        _divider,
                        _row(
                          Icons.contrast_rounded,
                          '外觀主題',
                          switch (store.themeMode) {
                            'dark' => '深色',
                            'light' => '淺色',
                            _ => '跟隨系統',
                          },
                          () => _choose(store, theme: true),
                        ),
                        _divider,
                        _row(
                          Icons.translate_rounded,
                          '介面語言',
                          store.simplified.value ? '简体中文' : '繁體中文',
                          () => chooseLanguage(context, store),
                        ),
                      ],
                    ),
                  ),
                  _section(theme, '儲存與紀錄'),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _row(
                          Icons.photo_library_outlined,
                          '圖片快取',
                          bytes == null ? '統計中…' : _human(bytes),
                          _busy ? null : _clearCache,
                          action: '清空',
                          bottom: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              LinearProgressIndicator(
                                value: bytes == null || limit <= 0
                                    ? 0
                                    : (bytes / limit).clamp(0, 1).toDouble(),
                                borderRadius: BorderRadius.circular(6),
                                minHeight: 5,
                              ),
                              const SizedBox(height: 6),
                              UiText(
                                '上限 ${_human(limit)} · 不含已下載章節',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _divider,
                        _row(
                          Icons.history_rounded,
                          '清除最近閱讀',
                          '${store.recentManga.length} 筆',
                          _busy || store.recentManga.isEmpty
                              ? null
                              : () => _clearHistory(store),
                        ),
                      ],
                    ),
                  ),
                  _section(theme, '軟體更新'),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        _row(
                          Icons.system_update_alt_rounded,
                          '檢查更新',
                          '目前 v$appVersion',
                          _openUpdate,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _divider = Divider(
    height: 1,
    indent: 54,
    endIndent: 16,
    thickness: .4,
  );

  Widget _section(ThemeData theme, String name) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 22, 4, 10),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 15,
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 9),
        UiText(
          name,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  Widget _row(
    IconData icon,
    String title,
    String value,
    VoidCallback? onTap, {
    Widget? bottom,
    String? action,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Column(
          children: [
            Row(
              children: [
                Icon(icon, size: 22, color: colors.onSurfaceVariant),
                const SizedBox(width: 14),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final name = UiText(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      );
                      final detail = UiText(
                        value,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      );
                      if (box.maxWidth <
                          MediaQuery.textScalerOf(context).scale(16) * 12) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [name, detail],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: name),
                          detail,
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(width: 6),
                if (action != null)
                  UiText(
                    action,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.primary,
                    ),
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: onTap == null
                        ? colors.outlineVariant
                        : colors.outline,
                  ),
              ],
            ),
            if (bottom != null)
              Padding(
                padding: const EdgeInsets.only(top: 10, left: 36),
                child: bottom,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showDiagnostics() async {
    final images = MangaScope.of(context).images;
    final net = MangaScope.of(context).api.net;
    final tail = await readProbeLog(limit: 40);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const UiText('圖片診斷'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const UiText(
                  '最近一次載入',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  images.lastDiagnostic,
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 10),
                UiText(
                  net.cookieSnapshot.isEmpty ? '尚無會話' : '已建立會話',
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 12),
                const UiText(
                  '圖片日誌（最近 40 行）',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                SelectableText(tail, style: const TextStyle(fontSize: 14)),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () async {
              final scope = MangaScope.of(context);
              final out = await scope.images.exportCache();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: UiText(out.isEmpty ? '匯出失敗（沒有快取）' : '已匯出到 $out'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            },
            child: const UiText('匯出快取'),
          ),
          TextButton(
            onPressed: () async {
              final scope = MangaScope.of(context);
              try {
                final html = await scope.api.net.get('${Net.siteBase}/');
                await appendProbeLog('[home] ${html.length} chars');
              } catch (error) {
                await appendProbeLog('[home] ${error.runtimeType}');
              }
              if (!context.mounted) return;
              final messenger = ScaffoldMessenger.of(context);
              Navigator.of(context).pop();
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: UiText('已記錄首頁連線狀態'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            },
            child: const UiText('測試首頁連線'),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(
                  text: sanitizeProbeLog(
                    '$tail\n---\n${images.lastDiagnostic}',
                  ),
                ),
              );
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const UiText('複製日誌'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const UiText('關閉'),
          ),
        ],
      ),
    );
  }
}

Future<T?> profileSheet<T>(
  BuildContext context,
  String title,
  List<Widget> children,
) {
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * .76,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: UiText(
                title,
                style: Theme.of(ctx).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

Future<void> showRecent(BuildContext context, MangaStore store) async {
  final books = store.recentManga;
  final selected = await profileSheet<int>(context, '最近閱讀', [
    if (books.isEmpty)
      const Padding(
        padding: EdgeInsets.all(24),
        child: UiText('還沒有閱讀紀錄', textAlign: TextAlign.center),
      ),
    for (var i = 0; i < books.length; i++)
      MangaTile(
        manga: books[i],
        progress: store.progressOf(books[i].id),
        subtitle: store.progressOf(books[i].id)?.summary,
        onTap: () => Navigator.pop(context, i),
      ),
  ]);
  if (context.mounted && selected != null) {
    await resumeReading(context, books[selected]);
  }
}

Future<void> chooseLanguage(BuildContext context, MangaStore store) async {
  final result = await profileSheet<bool>(context, '介面語言', [
    for (final simple in [true, false])
      ListTile(
        title: Text(simple ? '简体中文' : '繁體中文'),
        trailing: simple == store.simplified.value
            ? Icon(
                Icons.check_rounded,
                color: Theme.of(context).colorScheme.primary,
              )
            : null,
        onTap: () => Navigator.pop(context, simple),
      ),
  ]);
  if (result != null) await store.setSimplified(result);
}
