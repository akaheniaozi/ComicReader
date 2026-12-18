import 'dart:async';
import 'dart:io';

import 'ui_language.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_update.dart';

/// 軟體更新：向 GitHub Releases 查詢最新正式版。
/// 只做「查詢 + 引導下載」：實際 APK 下載與安裝交給系統瀏覽器，不改動應用資料。
class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key});

  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  static const _channel = MethodChannel('bilimanga/update');

  AppRelease? _release;
  String? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  String _describe(Object error) {
    if (error is TimeoutException) return '連線逾時，請稍後再試。';
    if (error is SocketException) return '無法連接到 GitHub，請檢查網路後重試。';
    if (error is HttpException) {
      if (error.message.contains('403')) {
        return 'GitHub 暫時限制了請求（403），請稍後再試，或開啟 Releases 頁面查看。';
      }
      return error.message;
    }
    if (error is FormatException) return error.message;
    return '檢查更新失敗，請稍後再試。';
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final release = await fetchLatestRelease();
      if (!mounted) return;
      setState(() {
        _release = release;
        _checking = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _describe(error);
        _checking = false;
      });
    }
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: UiText(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _openUrl(String url) async {
    if (!isTrustedUpdateUrl(url)) {
      _notice('此連結不是來自官方 GitHub 倉庫，已取消開啟。');
      return;
    }
    try {
      await _channel.invokeMethod<bool>('openUrl', url);
    } on PlatformException catch (error) {
      _notice('無法開啟瀏覽器：${error.message ?? error.code}');
    } on MissingPluginException {
      _notice('此裝置無法開啟瀏覽器，請複製連結後手動下載。');
    }
  }

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    _notice('下載連結已複製');
  }

  String _date(DateTime? time) {
    if (time == null) return '';
    final local = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  String _size(int bytes) {
    if (bytes <= 0) return '';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final release = _release;
    final newer = release != null && isNewerVersion(release.version, appVersion);
    return Scaffold(
      appBar: AppBar(title: const UiText('軟體更新')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: Icon(
                      Icons.auto_stories_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    title: const UiText('漫畫庫'),
                    subtitle: const UiText('目前版本 v$appVersion'),
                    trailing: IconButton(
                      tooltip: ui(context, '重新檢查'),
                      onPressed: _checking ? null : _check,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                if (_checking)
                  _panel(
                    theme,
                    children: [
                      const Row(
                        children: [
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 12),
                          Expanded(child: UiText('正在檢查更新…')),
                        ],
                      ),
                    ],
                  )
                else if (_error != null)
                  _panel(
                    theme,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.cloud_off_rounded,
                              color: theme.colorScheme.error),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const UiText(
                                  '檢查更新失敗',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 4),
                                UiText(
                                  _error!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _check,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const UiText('重試'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _openUrl(appReleasesPage),
                            icon: const Icon(Icons.open_in_new_rounded, size: 18),
                            label: const UiText('開啟 GitHub Releases'),
                          ),
                        ],
                      ),
                    ],
                  )
                else if (release != null && !newer)
                  _panel(
                    theme,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.verified_rounded,
                              color: theme.colorScheme.primary),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: UiText(
                              '已是最新版本',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      UiText(
                        '目前版本 v$appVersion，GitHub 上最新正式版為 v${release.version}。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => _openUrl(release.htmlUrl),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const UiText('查看 GitHub Releases'),
                      ),
                    ],
                  )
                else if (release != null && newer)
                  _newVersionCard(theme, release)
                else
                  _panel(
                    theme,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _check,
                        icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                        label: const UiText('檢查更新'),
                      ),
                    ],
                  ),
                const SizedBox(height: 16),
                UiText(
                  '更新資訊來自 GitHub Releases（akaheniaozi/ComicReader），僅引導至官方倉庫下載。下載完成後請在系統的「下載」中開啟 APK 安裝。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(ThemeData theme, {required List<Widget> children}) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }

  Widget _newVersionCard(ThemeData theme, AppRelease release) {
    final asset = release.androidAsset;
    final notes = release.body.trim();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.new_releases_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: UiText(
                    '發現新版本 v${release.version}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            UiText(
              '目前版本 v$appVersion'
              '${release.publishedAt == null ? '' : ' · 發佈於 ${_date(release.publishedAt)}'}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              const UiText('更新內容', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectableText(
                  notes,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (asset != null) ...[
              FilledButton.icon(
                onPressed: () => _openUrl(asset.downloadUrl),
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  ui(
                    context,
                    '下載更新${asset.size > 0 ? '（${_size(asset.size)}）' : ''}',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                asset.name,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ] else
              UiText(
                '這個 Release 沒有附 APK，請開啟 Release 頁面查看。',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openUrl(release.htmlUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const UiText('開啟 Release 頁面'),
                ),
                if (asset != null)
                  TextButton.icon(
                    onPressed: () => _copy(asset.downloadUrl),
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: const UiText('複製下載連結'),
                  ),
                TextButton(
                  onPressed: _check,
                  child: const UiText('重新檢查'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
