import 'member_center.dart';
import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import 'widgets.dart';
import 'login_page.dart';
import 'profile_page.dart';

class AccountButton extends StatelessWidget {
  const AccountButton({super.key});
  @override
  Widget build(BuildContext context) {
    final store = MangaScope.of(context).store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => IconButton(
        tooltip: ui(context, '帳號'),
        padding: const EdgeInsets.all(6),
        onPressed: () => openMemberMenu(context),
        icon: const IgnorePointer(child: MemberAvatar()),
      ),
    );
  }
}

enum _Action { login, recent, language, settings, logout }

Future<void> openMemberMenu(BuildContext context) async {
  final scope = MangaScope.of(context);
  final store = scope.store;
  final action = await showDialog<_Action>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final colors = theme.colorScheme;
      Widget item(
        _Action id,
        IconData icon,
        String title, {
        bool danger = false,
        String? value,
      }) => ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: Icon(icon),
        textColor: danger ? colors.error : null,
        iconColor: danger ? colors.error : colors.onSurfaceVariant,
        title: UiText(
          title,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        trailing: value != null
            ? UiText(value, style: theme.textTheme.bodySmall)
            : null,
        onTap: () => Navigator.pop(ctx, id),
      );
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
        backgroundColor: colors.surfaceContainerHigh,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 366),
          child: ListenableBuilder(
            listenable: store,
            builder: (ctx, _) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 28, 12, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MemberAvatar(size: 88),
                  const SizedBox(height: 14),
                  Text(
                    store.account == null || store.account == '網站會員'
                        ? ui(ctx, store.account ?? '訪客模式')
                        : store.account!,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  UiText(
                    '書架 ${store.shelfCount} 部  ·  最近讀過 ${store.recentManga.length} 部',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  item(
                    _Action.login,
                    store.loggedIn
                        ? Icons.manage_accounts_outlined
                        : Icons.login_rounded,
                    store.loggedIn ? '管理帳號' : '登入',
                  ),
                  item(_Action.recent, Icons.history_rounded, '最近閱讀'),
                  item(
                    _Action.language,
                    Icons.translate_rounded,
                    '介面語言',
                    value: store.simplified.value ? '简体中文' : '繁體中文',
                  ),
                  item(_Action.settings, Icons.settings_outlined, '設定'),
                  if (store.loggedIn) ...[
                    const Divider(indent: 16, endIndent: 16),
                    item(
                      _Action.logout,
                      Icons.logout_rounded,
                      '登出',
                      danger: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  if (!context.mounted) return;
  switch (action) {
    case _Action.login:
      await Navigator.push(
        context,
        MaterialPageRoute<bool>(builder: (_) => const LoginPage()),
      );
    case _Action.settings:
      await Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const ProfilePage()),
      );
    case _Action.recent:
      await showRecent(context, store);
    case _Action.language:
      await chooseLanguage(context, store);
    case _Action.logout:
      if (await confirmLogout(context) && context.mounted) {
        final message = await scope.signOut();
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: UiText(message)));
        }
      }
    case null:
      return;
  }
}
