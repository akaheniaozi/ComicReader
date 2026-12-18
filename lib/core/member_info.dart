import 'package:html/dom.dart';

import 'net.dart';

class MemberInfo {
  const MemberInfo({
    this.name,
    this.avatar,
    this.level,
    this.badge,
    this.stats = const {},
    this.links = const {},
  });
  final String? name, avatar, level, badge;
  final Map<String, String> stats;
  final Map<String, Uri> links;
  static const menus = ['個人中心', '消息中心', '我的書評', '我的圈子', '互動記錄', '幫助中心', '問題反饋'];
  static const _labels = {
    '會員經驗': ['會員經驗', '会员经验'],
    '現有積分': ['現有積分', '现有积分', '當前積分'],
    '漫嗶哩幣': ['漫嗶哩幣', '漫哔哩币', '嗶哩幣', '哔哩币'],
    '網站貢獻': ['網站貢獻', '网站贡献'],
    '推薦票': ['送推薦票', '送推荐票', '推薦票', '推荐票'],
  };
  static const _aliases = [
    '个人中心',
    '消息中心',
    '我的书评',
    '我的圈子',
    '互动记录',
    '帮助中心',
    '问题反馈',
  ];
  static final root = Uri.parse('${Net.siteBase}/user.php');

  static Uri? _resolve(String? raw, {bool picture = false}) {
    if (raw == null || raw.trim().isEmpty || raw.trim().startsWith('#')) {
      return null;
    }
    final relative = Uri.tryParse(raw.trim());
    if (relative == null) return null;
    var u = root.resolveUri(relative);
    if (!picture && u.host == 'bilimanga.net') u = u.replace(host: root.host);
    if (u.host != 'bilimanga.net' && !u.host.endsWith('.bilimanga.net')) {
      return null;
    }
    if (u.scheme == 'http' && !u.hasPort) u = u.replace(scheme: 'https');
    if (u.scheme != 'https' || u.userInfo.isNotEmpty || u.port != 443) {
      return null;
    }
    if (!picture &&
        (u.host != root.host ||
            RegExp(
              r'logout|delete|remove|submit',
              caseSensitive: false,
            ).hasMatch(u.toString()))) {
      return null;
    }
    return u;
  }

  factory MemberInfo.fromDocument(Document doc) {
    final body = doc.body;
    if (body == null) return const MemberInfo();
    final name = body.querySelector(
      '.user-name,.user_name,.username,.nickname,.user-info .name,.userinfo .name,[data-username],.user-nickname',
    );
    final label = (name?.attributes['data-username'] ?? name?.text ?? '')
        .trim();
    String? avatar;
    final elements = <Element>{
      ...body.querySelectorAll(
        'img.avatar,.avatar img,.user-pic img,.user-avatar img,img.user-avatar,.header-avatar img,img.header-avatar,.user-avatar[style],.avatar[style],.header-avatar[style],[data-avatar]',
      ),
      ...body.querySelectorAll(
        'img[data-src*="avatar"],img[src*="avatar"],img[src*="userface"],img[src*="headimg"],[style*="avatar"]',
      ),
    };
    for (final el in elements) {
      if (el.classes.contains('book-author-avatar')) continue;
      final attr = el.attributes;
      final css = RegExp(r'''url\(\s*['"]?([^)'"]+)''')
          .firstMatch(attr['style'] ?? '')
          ?.group(1);
      for (final src in [
        attr['data-src'],
        attr['data-original'],
        attr['data-lazy-src'],
        attr['data-avatar'],
        css,
        attr['src'],
      ]) {
        final url = _resolve(src, picture: true);
        if (url != null && !url.path.toLowerCase().contains('noavatar')) {
          avatar = url.toString();
          break;
        }
      }
      if (avatar != null) break;
    }
    final clean = body.clone(true);
    for (final node in clean.querySelectorAll('script,style,noscript')) {
      node.remove();
    }
    final text = clean.text.replaceAll(RegExp(r'\s+'), '');
    final stats = <String, String>{};
    for (final e in _labels.entries) {
      final found = RegExp(
        '(?:${e.value.join('|')}'
        r')[：:·\-—]*([0-9][0-9,]*(?:\.[0-9]+)?)',
      ).firstMatch(text);
      if (found != null) stats[e.key] = found.group(1)!;
    }
    final level = RegExp(
      r'(?:普通|高級|高级|黃金|黄金|白金|永久|VIP|一般|註冊|注册)(?:會員|会员)',
      caseSensitive: false,
    ).firstMatch(text)?.group(0);
    final tag = body
        .querySelector(
          '.user-level,.user-rank,.user-badge,.user_level,.user-grade,.user-avatar span,.avatar span',
        )
        ?.text
        .trim();
    final links = <String, Uri>{};
    for (final a in body.querySelectorAll('a[href]')) {
      final value = a.text.replaceAll(RegExp(r'\s+'), '');
      for (var i = 0; i < menus.length; i++) {
        if (!value.startsWith(menus[i]) && !value.startsWith(_aliases[i])) {
          continue;
        }
        final uri = _resolve(a.attributes['href']);
        if (uri != null) links[menus[i]] = uri;
      }
    }
    return MemberInfo(
      name: label.isNotEmpty && label.length <= 40 && !label.contains('@')
          ? label
          : null,
      avatar: avatar,
      level: level,
      badge: tag != null && tag.isNotEmpty && tag.length <= 12 && tag != level
          ? tag
          : null,
      stats: stats,
      links: links,
    );
  }
}
