import 'ui_language.dart';

import 'package:material_ui/material_ui.dart';

import '../core/store.dart';

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.store,
    required this.onAccount,
    required this.onRecent,
    required this.onDownloads,
    required this.onOffline,
  });
  final MangaStore store;
  final VoidCallback onAccount, onRecent, onDownloads;
  final VoidCallback? onOffline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final logged = store.loggedIn;
    final shortcuts = [
      (Icons.history_rounded, '最近閱讀', onRecent),
      (Icons.download_rounded, '下載管理', onDownloads),
      if (onOffline != null) (Icons.offline_pin_outlined, '離線重讀', onOffline!),
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context);
          final wide = box.maxWidth >= scale.scale(16) * 18;
          final stacked = box.maxWidth / shortcuts.length < scale.scale(15) * 5;
          return Column(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colors.primary.withValues(alpha: .035),
                      colors.primary.withValues(alpha: .16),
                    ],
                    begin: Alignment.bottomLeft,
                    end: Alignment.topRight,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 12, 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              logged && store.account != '網站會員'
                                  ? store.account!
                                  : ui(
                                      context,
                                      logged ? store.account! : '訪客模式',
                                    ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 5),
                            UiText(
                              '書架 ${store.shelfCount} 部  ·  最近讀過 ${store.recentManga.length} 部',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: onAccount,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 38),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 7,
                                ),
                              ),
                              icon: Icon(
                                logged
                                    ? Icons.manage_accounts_outlined
                                    : Icons.person_outline_rounded,
                                size: 19,
                              ),
                              label: UiText(logged ? '管理帳號' : '登入'),
                            ),
                          ],
                        ),
                      ),
                      if (wide)
                        ExcludeSemantics(
                          child: CustomPaint(
                            size: Size.square(
                              (box.maxWidth * .33).clamp(92, 135).toDouble(),
                            ),
                            painter: _BookCat(colors.primary),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (stacked)
                for (final item in shortcuts)
                  ListTile(
                    leading: Icon(item.$1, color: colors.primary),
                    title: UiText(item.$2),
                    onTap: item.$3,
                    trailing: const Icon(Icons.chevron_right_rounded),
                  )
              else
                Row(
                  children: [
                    for (final item in shortcuts)
                      Expanded(
                        child: InkWell(
                          onTap: item.$3,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Column(
                              children: [
                                Icon(item.$1, color: colors.primary, size: 26),
                                const SizedBox(height: 6),
                                UiText(
                                  item.$2,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

// Small original illustration for the account card, drawn without network assets.
class _BookCat extends CustomPainter {
  const _BookCat(this.accent);
  final Color accent;
  @override
  bool shouldRepaint(_BookCat old) => old.accent != accent;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 120);
    final stroke = Paint()
      ..color = const Color(0xff523741)
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final fill = Paint();
    const paper = Color(0xfffff4e8),
        pink = Color(0xfffc94af),
        ink = Color(0xff523741);
    void shape(Path p, Color color) {
      c.drawPath(p, fill..color = color);
      c.drawPath(p, stroke);
    }

    void line(double x, double y, double x2, double y2) =>
        c.drawLine(Offset(x, y), Offset(x2, y2), stroke);
    void star(double x, double y, double r) {
      c.drawPath(
        Path()
          ..moveTo(x, y - r)
          ..quadraticBezierTo(x + 1, y - 1, x + r * .8, y)
          ..quadraticBezierTo(x + 1, y + 1, x, y + r)
          ..quadraticBezierTo(x - 1, y + 1, x - r * .8, y)
          ..quadraticBezierTo(x - 1, y - 1, x, y - r),
        fill..color = accent,
      );
    }

    c.drawOval(
      const Rect.fromLTRB(11, 96, 109, 107),
      fill..color = accent.withValues(alpha: .20),
    );
    star(12, 43, 8);
    star(105, 27, 9);
    star(91, 12, 4);
    star(22, 20, 4);
    // Two volumes, a ribbon and a curled tail.
    shape(
      Path()
        ..moveTo(88, 76)
        ..cubicTo(115, 76, 98, 54, 110, 54)
        ..cubicTo(123, 55, 112, 90, 88, 88)
        ..close(),
      paper,
    );
    void volume(double x, double y, Color color) {
      shape(
        Path()..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, 80, 16),
            const Radius.circular(5),
          ),
        ),
        color,
      );
      shape(
        Path()
          ..moveTo(x + 29, y + 3)
          ..lineTo(x + 79, y + 3)
          ..quadraticBezierTo(x + 76, y + 8, x + 79, y + 13)
          ..lineTo(x + 29, y + 13)
          ..quadraticBezierTo(x + 24, y + 8, x + 29, y + 3)
          ..close(),
        paper,
      );
      line(x + 7, y + 6, x + 17, y + 6);
      line(x + 7, y + 10, x + 13, y + 10);
    }

    volume(18, 84, const Color(0xffc7afe9));
    volume(12, 68, pink);
    shape(
      Path()
        ..moveTo(66, 76)
        ..lineTo(76, 76)
        ..lineTo(76, 93)
        ..lineTo(71, 89)
        ..lineTo(66, 93)
        ..close(),
      pink,
    );
    shape(
      Path()
        ..moveTo(27, 46)
        ..quadraticBezierTo(24, 32, 29, 21)
        ..quadraticBezierTo(32, 17, 46, 31)
        ..quadraticBezierTo(58, 27, 69, 31)
        ..quadraticBezierTo(82, 16, 86, 22)
        ..quadraticBezierTo(90, 32, 88, 45)
        ..cubicTo(99, 66, 79, 69, 58, 69)
        ..cubicTo(31, 69, 17, 64, 27, 46)
        ..close(),
      paper,
    );
    for (final x in [34.0, 80.0]) {
      c.drawCircle(Offset(x, 55), 4, fill..color = pink);
      c.drawPath(
        Path()
          ..moveTo(x - 4, 38)
          ..lineTo(x, 27)
          ..lineTo(x + 5, 35),
        fill..color = pink,
      );
      shape(Path()..addOval(Rect.fromLTWH(x - 7, 62, 15, 11)), paper);
    }
    line(27, 52, 18, 50);
    line(27, 57, 18, 59);
    line(88, 52, 97, 50);
    line(88, 57, 97, 59);
    for (final x in [44.0, 70.0]) {
      c.drawOval(
        Rect.fromCenter(center: Offset(x, 48), width: 5.5, height: 8),
        fill..color = ink,
      );
      c.drawCircle(Offset(x - 1, 46), 1, fill..color = paper);
    }
    c.drawPath(
      Path()
        ..moveTo(51, 54)
        ..quadraticBezierTo(54, 58, 57, 53)
        ..quadraticBezierTo(60, 58, 63, 54),
      stroke,
    );
  }
}
