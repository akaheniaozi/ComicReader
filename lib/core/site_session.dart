import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'net.dart';
import 'store.dart';

bool isSiteLoginUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.host == Uri.parse(Net.siteBase).host &&
      uri.port == 443;
}

extension SessionMessage on SessionStatus {
  String get message => switch (this) {
    SessionStatus.active => '登入狀態正常',
    SessionStatus.signedOut => '尚未登入或登入已過期，請在網站登入。',
    SessionStatus.verification => '網站需要驗證，請在網頁完成後再確認。',
    SessionStatus.unavailable => '暫時無法確認，請檢查網路後再試。',
  };
}

class SiteSession {
  static const _channel = MethodChannel('bilimanga/siteSession');
  static int _epoch = 0;
  static void cancel() => _epoch++;

  static Future<Map<String, String>> _read() async {
    final header = await _channel
        .invokeMethod<String>('current')
        .timeout(const Duration(seconds: 4));
    if (header == null) throw StateError('WebView unavailable');
    final values = <String, String>{};
    for (final part in header.split(';')) {
      final split = part.indexOf('=');
      if (split < 1) continue;
      final name = part.substring(0, split).trim();
      final value = part.substring(split + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) {
        values.putIfAbsent(name, () => value);
      }
    }
    return values;
  }

  static Future<void> restore(Net net, MangaStore store) async {
    await store.discardLegacyCookies();
    if (!store.loggedIn) return;
    try {
      net.restoreCookies(await _read());
      if (net.cookieSnapshot.isEmpty) await store.clearSession();
    } catch (_) {
      // A WebView startup failure is not evidence of logout.
    }
  }

  // Verify against the account page without changing the active HTTP client.
  static Future<SessionStatus> sync(
    BilimangaApi api,
    MangaStore store, {
    bool Function()? current,
    Net Function()? createClient,
  }) async {
    final epoch = ++_epoch;
    bool active() => epoch == _epoch && (current?.call() ?? true);
    final candidate =
        createClient?.call() ?? Net(timeout: const Duration(seconds: 10));
    try {
      candidate.restoreCookies(await _read());
      if (!active()) return SessionStatus.unavailable;
      final check = BilimangaApi(net: candidate);
      final status = await check.sessionStatus();
      if (!active()) return SessionStatus.unavailable;
      if (status == SessionStatus.active) {
        await store.rememberAccount(
          check.member?.name ?? '網站會員',
          avatar: check.member?.avatar,
          member: check.member,
        );
        if (active() &&
            !mapEquals(api.net.cookieSnapshot, candidate.cookieSnapshot)) {
          api.adoptSession(candidate.cookieSnapshot);
        }
      } else if (status == SessionStatus.signedOut && store.loggedIn) {
        api.adoptSession({});
        await store.clearSession();
      }
      return status;
    } catch (_) {
      return SessionStatus.unavailable;
    } finally {
      candidate.close();
    }
  }
}
