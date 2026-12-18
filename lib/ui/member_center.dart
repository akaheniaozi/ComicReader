import 'package:material_ui/material_ui.dart';

import '../core/image_loader.dart';
import '../core/member_info.dart';
import 'widgets.dart';
import 'ui_language.dart';

class MemberAvatar extends StatelessWidget {
  const MemberAvatar({super.key, this.size = 36});
  final double size;
  @override
  Widget build(BuildContext context) {
    final scope = MangaScope.of(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: scope.store,
      builder: (context, _) {
        final url = scope.store.avatar;
        final icon = ColoredBox(
          color: colors.primaryContainer,
          child: Center(
            child: Icon(
              scope.store.loggedIn
                  ? Icons.person_rounded
                  : Icons.person_outline_rounded,
              size: size * .62,
              color: colors.onPrimaryContainer,
            ),
          ),
        );
        return ClipOval(
          child: SizedBox.square(
            dimension: size,
            child: url == null
                ? icon
                : MangaImage(
                    key: ValueKey(url),
                    url: url,
                    images: scope.images,
                    referer: MemberInfo.root.toString(),
                    width: size,
                    height: size,
                    placeholder: icon,
                    failure: icon,
                  ),
          ),
        );
      },
    );
  }
}

class MemberCenter extends StatelessWidget {
  const MemberCenter({
    super.key,
    required this.open,
    required this.refresh,
    required this.logout,
    required this.login,
    required this.busy,
  });
  final void Function(String title, Uri url) open;
  final VoidCallback refresh, logout, login;
  final bool busy;
  static const icons = [
    Icons.person_outline_rounded,
    Icons.mail_outline_rounded,
    Icons.rate_review_outlined,
    Icons.groups_outlined,
    Icons.history_rounded,
    Icons.help_outline_rounded,
    Icons.feedback_outlined,
  ];
  @override
  Widget build(BuildContext context) {
    final store = MangaScope.of(context).store;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final info = store.member ?? const MemberInfo();
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 26),
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    colors.primaryContainer.withValues(alpha: .58),
                    colors.surfaceContainerHigh,
                  ],
                ),
              ),
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 12),
              child: Column(
                children: [
                  const MemberAvatar(size: 84),
                  const SizedBox(height: 12),
                  Text(
                    store.account == '網站會員'
                        ? ui(context, '網站會員')
                        : store.account ?? '',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (info.level != null || info.badge != null) ...[
                    const SizedBox(height: 5),
                    UiText(
                      [?info.level, ?info.badge].join(' · '),
                      style: TextStyle(color: colors.primary),
                    ),
                  ],
                  if (info.stats.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.center,
                      runSpacing: 12,
                      spacing: 8,
                      children: [
                        for (final metric in info.stats.entries)
                          Container(
                            constraints: const BoxConstraints(minWidth: 89),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: colors.surface.withValues(alpha: .72),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                UiText(
                                  metric.key,
                                  style: theme.textTheme.bodySmall,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  metric.value,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, title) in MemberInfo.menus.indexed)
                    if (info.links.containsKey(title))
                      ListTile(
                        leading: Icon(icons[i], color: colors.primary),
                        title: UiText(title),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: busy
                            ? null
                            : () => open(title, info.links[title]!),
                      ),
                  ListTile(
                    leading: Icon(
                      Icons.language_rounded,
                      color: colors.primary,
                    ),
                    title: const UiText('網站會員中心'),
                    subtitle: info.links.isEmpty
                        ? const UiText('個人資料、消息、書評與更多服務')
                        : null,
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: busy ? null : () => open('網站會員中心', MemberInfo.root),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.sync_rounded),
                    title: const UiText('檢查狀態'),
                    subtitle: const UiText('同步會員資料與頭像'),
                    onTap: busy ? null : refresh,
                  ),
                  ListTile(
                    leading: const Icon(Icons.login_rounded),
                    title: const UiText('網頁登入'),
                    onTap: busy ? null : login,
                  ),
                  ListTile(
                    leading: const Icon(Icons.logout_rounded),
                    title: const UiText('登出'),
                    textColor: colors.error,
                    iconColor: colors.error,
                    onTap: busy ? null : logout,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
