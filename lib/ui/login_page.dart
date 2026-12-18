import 'ui_language.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';
import '../core/net.dart';
import '../core/site_session.dart';
import 'widgets.dart';
import 'login_theme.dart';
import 'member_center.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.memberUrl, this.memberTitle});
  final Uri? memberUrl;
  final String? memberTitle;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  WebViewController? _web;
  Timer? _timer;
  bool _busy = false;
  bool _loading = false;
  bool _failed = false;
  bool _started = false;
  int _navigation = 0;
  String _url = '';
  late ThemeData _theme;

  Future<void> _style(WebViewController web, String url) async {
    if (!isAccountForm(url)) return;
    try {
      await web.setBackgroundColor(_theme.scaffoldBackgroundColor);
      if (!mounted || web != _web || url != _url) return;
      await web
          .runJavaScript(accountStyle(_theme))
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // A styling failure must not prevent using the original site form.
    }
  }

  int _generation = 0;
  String? _info;
  static final _login = Uri.parse('${Net.siteBase}/login.php');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = Theme.of(context);
    final changed = _started && _theme.colorScheme != theme.colorScheme;
    _theme = theme;
    if (changed && _web != null && !_failed && !_loading) {
      unawaited(_style(_web!, _url));
    }
    if (_started) return;
    _started = true;
    if (widget.memberUrl != null || !MangaScope.of(context).store.loggedIn) {
      unawaited(_open());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _generation++;
    super.dispose();
  }

  void _startLoading() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 20), _fail);
    setState(() {
      _loading = true;
      _failed = false;
      _info = null;
    });
  }

  void _fail() {
    if (!mounted) return;
    _timer?.cancel();
    _generation++;
    setState(() {
      _failed = true;
      _loading = _busy = false;
    });
  }

  Future<void> _open() async {
    final generation = ++_generation;
    final target = widget.memberUrl ?? _login;
    if (!isSiteLoginUrl(target.toString())) return;
    _url = target.toString();
    bool current() => mounted && generation == _generation;
    _startLoading();
    try {
      final web = WebViewController();
      await web.setUserAgent(Net.mobileUserAgent);
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (!current()) return NavigationDecision.prevent;
            if (request.isMainFrame && !isSiteLoginUrl(request.url)) {
              setState(() => _info = '僅允許在本站完成登入。');
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (url) {
            if (!current()) return;
            _navigation++;
            _url = url;
            _startLoading();
          },
          onPageFinished: (url) async {
            if (!current() || !isSiteLoginUrl(url)) return;
            final navigation = _navigation;
            _url = url;
            await _style(web, url);
            if (!current() || navigation != _navigation) return;
            _timer?.cancel();
            setState(() => _loading = false);
            if (widget.memberUrl != null) return;
            final uri = Uri.parse(url);
            if (!isAccountForm(url) || uri.queryParameters['do'] == 'submit') {
              unawaited(_verify(automatic: true));
            }
          },
          onWebResourceError: (error) {
            if (current() && error.isForMainFrame == true) _fail();
          },
        ),
      );
      if (!current()) return;
      setState(() => _web = web);
      await web.loadRequest(target);
    } catch (_) {
      if (current()) _fail();
    }
  }

  Future<void> _verify({bool automatic = false}) async {
    if (_busy || _loading) return;
    final scope = MangaScope.of(context);
    final generation = _generation;
    bool current() =>
        mounted &&
        generation == _generation &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() => _busy = true);
    final status = await SiteSession.sync(
      scope.api,
      scope.store,
      current: current,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _busy = false;
      if (!automatic || status != SessionStatus.signedOut) {
        _info = status.message;
      }
    });
    if (!current()) return;
    if (status == SessionStatus.active && _web != null) {
      Navigator.of(context).pop(true);
    } else if (status == SessionStatus.signedOut && _web == null) {
      await _open();
    }
  }

  Future<void> _logout() async {
    if (!await confirmLogout(context) || !mounted) return;
    final scope = MangaScope.of(context);
    setState(() => _busy = true);
    final message = await scope.signOut();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: UiText(message)));
    setState(() {
      _busy = false;
    });
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final account = MangaScope.of(context).store.account;
    final web = _web;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final compact = keyboard || MediaQuery.sizeOf(context).height < 480;
    final showAccount = web == null && account != null && !_failed && !_loading;
    return Scaffold(
      appBar: AppBar(
        title: UiText(widget.memberTitle ?? (showAccount ? '帳號管理' : '網頁登入')),
        actions: [
          if (web != null && !_failed)
            IconButton(
              tooltip: ui(
                context,
                widget.memberUrl == null ? '重新開啟登入頁' : '重新載入',
              ),
              onPressed: _busy ? null : _open,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!showAccount && !compact && widget.memberUrl == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 17,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: UiText(
                        'www.bilimanga.net',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_loading || _busy) const LinearProgressIndicator(minHeight: 2),
            if (_info != null && !compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: UiText(_info!, style: TextStyle(color: colors.primary)),
              ),
            if (showAccount)
              Expanded(
                child: MemberCenter(
                  busy: _busy,
                  refresh: _verify,
                  logout: _logout,
                  login: _open,
                  open: (title, url) async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            LoginPage(memberUrl: url, memberTitle: title),
                      ),
                    );
                    if (mounted) await _verify();
                  },
                ),
              )
            else if (_failed)
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.cloud_off_outlined,
                          size: 44,
                          color: colors.primary,
                        ),
                        const SizedBox(height: 12),
                        const UiText('網頁載入失敗，請檢查網路後重試。'),
                        const SizedBox(height: 14),
                        FilledButton.tonal(
                          onPressed: _open,
                          child: const UiText('重新載入'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (web != null) ...[
              Expanded(
                key: ObjectKey(web),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    WebViewWidget(controller: web),
                    if (_loading && isAccountForm(_url))
                      ColoredBox(
                        color: _theme.scaffoldBackgroundColor,
                        child: const Center(child: UiText('正在載入網頁…')),
                      ),
                  ],
                ),
              ),
              if (!keyboard && widget.memberUrl == null)
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, compact ? 0 : 10),
                  child: Column(
                    children: [
                      if (!compact)
                        UiText(
                          '密碼與驗證碼由網站處理，應用程式不保存密碼。',
                          textAlign: TextAlign.center,
                          style: _theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _busy || _loading ? null : _verify,
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 19,
                          ),
                          label: UiText(_busy ? '確認中…' : '已完成登入，確認狀態'),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmLogout(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const UiText('登出'),
      content: const UiText('登出後 VIP 章節會讀不到，書架和進度不會受影響。'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const UiText('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const UiText('登出'),
        ),
      ],
    ),
  );
  return confirmed == true;
}
