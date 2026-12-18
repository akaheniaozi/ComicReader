import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../core/net.dart';
import '../core/site_session.dart';

const _paths = ['/login.php', '/register.php', '/getpass.php'];

bool isAccountForm(String url) =>
    isSiteLoginUrl(url) && _paths.contains(Uri.parse(url).path);

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';

// Only add a stylesheet. The site's form, events and verification widgets stay intact.
String accountStyle(ThemeData theme) {
  final colors = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final css =
      '''
:root {
  color-scheme: ${dark ? 'dark' : 'light'} !important;
  --bg:${_hex(theme.scaffoldBackgroundColor)};
  --card:${_hex(theme.cardTheme.color ?? colors.surface)};
  --field:${_hex(colors.surfaceContainerHigh)};
  --ink:${_hex(colors.onSurface)};
  --hint:${_hex(colors.onSurfaceVariant)};
  --pink:${_hex(colors.primary)};
  --onpink:${_hex(colors.onPrimary)};
}
html,body,.aui-flexView,.aui-scrollView {
  background:var(--bg)!important;color:var(--ink)!important;
  font-family:system-ui,sans-serif!important;
}
html,body {height:auto!important;overflow:auto!important;margin:0!important}
.aui-flexView,.aui-scrollView {display:block!important;height:auto!important;overflow:visible!important}
.aui-flexView {width:100%!important;max-width:540px;margin:auto!important;padding:0 16px 20px;box-sizing:border-box}
.aui-scrollView {margin:0!important}
.aui-ver-head,.aui-navBar-item:first-child {display:none!important}
.aui-navBar {position:static!important;align-items:center;height:auto!important;min-height:56px;background:none!important;padding:4px 0;gap:8px}
.aui-center {margin:0!important;flex:1;min-width:0;width:auto!important;height:auto!important}
.aui-center-title {color:var(--ink)!important;text-align:left!important;font-weight:700!important;font-size:18px!important;line-height:1.45;white-space:normal!important}
.aui-center-title::before {content:"";display:inline-block;background:var(--pink);width:4px;height:16px;border-radius:2px;margin-right:9px;vertical-align:-1px}
.aui-navBar-item:last-child,.aui-ver-form a {color:var(--pink)!important;font-size:15px!important;font-weight:600;min-width:0!important;padding:0 4px!important}
.aui-ver-form {box-sizing:border-box;position:static!important;width:100%!important;margin:0!important;padding:14px 16px!important;border-radius:20px!important;background:var(--card)!important;color:var(--ink)!important;font-size:15px!important}
.aui-ver-form .aui-flex {padding:7px 0!important;gap:8px;flex-wrap:wrap}
.aui-ver-form .aui-flex-box {background:none!important;color:var(--ink)!important;min-width:min(155px,100%);flex:1 1 155px}
form[name=frmlogin] .aui-flex:nth-child(1) .aui-flex-box::before,
form[name=frmlogin] .aui-flex:nth-child(2) .aui-flex-box::before {display:block;font-size:15px;font-weight:600;color:var(--ink);margin:0 0 8px 3px;line-height:1.4}
form[name=frmlogin] .aui-flex:nth-child(1) .aui-flex-box::before {content:"使用者名稱或電子郵件"}
form[name=frmlogin] .aui-flex:nth-child(2) .aui-flex-box::before {content:"密碼"}
.aui-ver-form .aui-flex-box input:not([type=hidden]) {
  box-sizing:border-box!important;background:var(--field)!important;color:var(--ink)!important;
  border:1px solid transparent!important;border-radius:14px!important;
  padding:0 12px!important;height:52px!important;line-height:normal!important;
  font-size:16px!important;caret-color:var(--pink);width:100%!important;
}
.aui-flex-box input::placeholder {color:var(--hint)!important;opacity:.85;font-size:14px}
.aui-ver-form .aui-flex-box input:focus {outline:0!important;border-color:var(--pink)!important}
.aui-ver-form input:-webkit-autofill {-webkit-text-fill-color:var(--ink)!important;box-shadow:inset 0 0 0 100px var(--field)!important}
.aui-ver-button {margin:16px 0 0!important}
.aui-ver-button button,.aui-button-code input[type=button] {
  background:var(--pink)!important;color:var(--onpink)!important;
  border:none!important;border-radius:14px!important;box-shadow:none!important;
  min-height:48px!important;line-height:1.3!important;font:600 16px system-ui,sans-serif!important;
}
.aui-button-code input[type=button] {padding:0 10px!important;width:auto!important;font-size:14px!important}
.aui-button-code img {max-width:100%;height:auto}
.aui-ver-form button:active {opacity:.8}
.aui-ver-form :disabled {opacity:.6}
.aui-cell-box {position:static!important;margin:6px 0 -6px!important;width:auto!important;text-align:center!important}
.aui-cell-box a {display:inline-flex;align-items:center;min-height:44px}
@media(max-width:355px){.aui-flexView{padding:0 10px 14px}.aui-ver-form{padding:10px!important}.aui-center-title{font-size:16px!important}}
''';
  return '''
(() => {
  if (location.origin !== ${jsonEncode(Net.siteBase)} ||
      !${jsonEncode(_paths)}.includes(location.pathname) ||
      !document.querySelector('.aui-ver-form form')) return;
  const id = 'manga-account-theme';
  const sheet = document.getElementById(id) || document.createElement('style');
  sheet.id = id;
  sheet.textContent = ${jsonEncode(css)};
  if (!sheet.isConnected) document.head.appendChild(sheet);
})();
''';
}
