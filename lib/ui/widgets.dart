import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';
import '../core/image_loader.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/site_session.dart';

/// 全局依賴注入：API + 圖片載入器 + 書架存儲，避免到處傳參。
class MangaScope extends InheritedWidget {
  const MangaScope({
    super.key,
    required this.api,
    required this.store,
    required this.images,
    required super.child,
  });

  final BilimangaApi api;
  final MangaStore store;
  final MangaImages images;

  /// 同時清理原生請求、持久化登入及內嵌網頁的會話。
  Future<String> signOut() async {
    SiteSession.cancel();
    await api.logout();
    var message = '已登出';
    try {
      await store.clearSession();
    } catch (_) {
      message = '本機登入資料清除失敗，請重試';
    }
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {
      message = '請檢查內嵌瀏覽器，網頁會話可能仍有保留';
    }
    await images.forgetChapterIndex();
    images.clear();
    return message;
  }

  static MangaScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<MangaScope>();
    assert(scope != null, 'MangaScope 未掛載');
    return scope!;
  }

  @override
  bool updateShouldNotify(MangaScope oldWidget) =>
      api != oldWidget.api ||
      store != oldWidget.store ||
      images != oldWidget.images;
}

/// 封面圖：走 [MangaImages]（帶 Cookie / Referer，AVIF 也能解）。
class MangaCover extends StatelessWidget {
  const MangaCover({
    super.key,
    required this.manga,
    this.width,
    this.height,
    this.radius = 14,
  });

  final Manga manga;
  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final placeholder = Container(
      width: width,
      height: height,
      color: theme.colorScheme.primary.withValues(alpha: 0.08),
      alignment: Alignment.center,
      child: Icon(
        Icons.auto_stories_outlined,
        color: theme.colorScheme.primary.withValues(alpha: 0.45),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: manga.cover.isEmpty
          ? placeholder
          : MangaImage(
              url: manga.cover,
              images: MangaScope.of(context).images,
              width: width,
              height: height,
              fit: BoxFit.cover,
              // 只在「載入中」用佔位圖；失敗要顯示可點的重試，不能偽裝成還沒載完。
              placeholder: placeholder,
              failure: Container(
                width: width,
                height: height,
                color: theme.colorScheme.primary.withValues(alpha: 0.06),
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      Icons.broken_image_outlined,
                      size: 16,
                      color: theme.colorScheme.primary.withValues(alpha: 0.8),
                    ),
                    const SizedBox(height: 2),
                    Flexible(
                      child: UiText(
                        '重試',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              referer: 'https://www.bilimanga.net/',
            ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.onMore,
    this.action,
    this.subtitle,
    this.moreLabel = '全部',
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onMore;
  final Widget? action;
  final String moreLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 8, 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: UiText(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (subtitle != null)
            UiText(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (action != null) action!,
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: theme.colorScheme.onSurfaceVariant,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  UiText(moreLabel),
                  const Icon(Icons.chevron_right, size: 16),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class TagRow extends StatelessWidget {
  const TagRow({super.key, required this.tags, this.max = 6});

  final List<String> tags;
  final int max;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: tags
          .take(max)
          .map(
            (tag) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: UiText(tag, style: Theme.of(context).textTheme.labelSmall),
            ),
          )
          .toList(growable: false),
    );
  }
}

class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.cloud_off_outlined,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 44, color: theme.colorScheme.primary),
            const SizedBox(height: 14),
            UiText(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (message != null && message!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              UiText(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...<Widget>[
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: onAction,
                child: UiText(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 列表頁裡的一張漫畫卡（封面 + 標題 + 副標題 + 進度）。
class MangaTile extends StatelessWidget {
  const MangaTile({
    super.key,
    required this.manga,
    this.subtitle,
    this.progress,
    this.onTap,
    this.onLongPress,
    this.trailing,
  });

  final Manga manga;
  final String? subtitle;
  final ReadingProgress? progress;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ratio = progress?.ratio ?? 0;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            MangaCover(manga: manga, width: 74, height: 100, radius: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  UiText(
                    manga.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  UiText(
                    subtitle ?? manga.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (manga.intro.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    UiText(
                      manga.intro,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant.withValues(
                          alpha: 0.8,
                        ),
                        height: 1.35,
                      ),
                    ),
                  ],
                  if (progress != null) ...<Widget>[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: ratio,
                        minHeight: 4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    UiText(
                      progress!.summary,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// 首頁與書架共用兩行書名和一行說明，外層按相同的字體與行高預留空間。
class BookCaption extends StatelessWidget {
  const BookCaption(this.title, this.subtitle, {super.key});
  final String title;
  final String subtitle;

  static double _titleHeight(BuildContext context) =>
      2 *
          1.32 *
          MediaQuery.textScalerOf(context)
              .scale(Theme.of(context).textTheme.bodyMedium!.fontSize!) +
      2;

  static double extent(BuildContext context) =>
      _titleHeight(context) +
      4 +
      1.35 *
          MediaQuery.textScalerOf(context)
              .scale(Theme.of(context).textTheme.labelSmall!.fontSize!);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _titleHeight(context),
          child: UiText(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              height: 1.32,
            ),
          ),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          UiText(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              height: 1.35,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

/// 橫向滑動的大封面卡（首頁強推）。
class MangaPoster extends StatelessWidget {
  const MangaPoster({super.key, required this.manga, this.onTap, this.rank});

  final Manga manga;
  final VoidCallback? onTap;
  final int? rank;

  static double _width(BuildContext context) =>
      (124 * MediaQuery.textScalerOf(context).scale(15) / 15).clamp(
        124.0,
        164.0,
      );

  static double extent(BuildContext context) =>
      _width(context) * 168 / 124 + 10 + BookCaption.extent(context);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: _width(context),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Stack(
              children: <Widget>[
                MangaCover(
                  manga: manga,
                  width: _width(context),
                  height: _width(context) * 168 / 124,
                  radius: 16,
                ),
                if (rank != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(16),
                          bottomRight: Radius.circular(10),
                        ),
                      ),
                      child: UiText(
                        'TOP${rank! + 1}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            BookCaption(manga.title, manga.authors),
          ],
        ),
      ),
    );
  }
}
