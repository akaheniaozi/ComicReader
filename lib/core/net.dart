import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 站點被 Cloudflare / WAF 攔截時統一拋這個異常，UI 層據此提示。
class NetException implements Exception {
  NetException(
    this.message, {
    this.statusCode,
    this.blocked = false,
    this.transient = false,
    this.retryAfter,
  });

  final String message;
  final int? statusCode;
  final bool blocked;
  final bool transient;
  final Duration? retryAfter;

  bool get canRetry =>
      !blocked &&
      (transient || const {408, 500, 502, 503, 504}.contains(statusCode));

  @override
  String toString() => message;
}

/// bilimanga.net 的最小 HTTP 客戶端。
///
/// 關鍵點（比頁面結構更值錢，改版時先看這裡）：
/// * 必須帶 **手機 UA**，桌面 UA 訪問 /read/ 章節頁只會拿到
///   「章節不支援桌面電腦端瀏覽器顯示」 的空殼，抓不到圖片節點。
/// * 圖片走 `Referer` 白名單，Image.network 也要帶同樣的頭。
/// * 站點文字是繁體（zh-Hant），不要做 GBK 解碼，UTF-8 即可。
class Net {
  Net({this.base = Net.siteBase, this.timeout = const Duration(seconds: 35)});

  static const siteBase = 'https://www.bilimanga.net';

  static const mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 14; MIS-AL00) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  final String base;
  final Duration timeout;

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 6;

  final _cookies = <String, String>{};
  final _expires = <String, DateTime>{};
  late final Uri _origin = Uri.parse(base);
  int _session = 0;

  Map<String, String> get cookieSnapshot {
    _removeExpired();
    return Map.unmodifiable(_cookies);
  }

  void restoreCookies(Map<String, String> cookies) {
    clearCookies();
    for (final entry in cookies.entries) {
      if (entry.value.isEmpty ||
          entry.key.contains(RegExp(r'[\s;=]')) ||
          entry.value.contains(RegExp(r'[\r\n;]'))) {
        continue;
      }
      _cookies[entry.key] = entry.value;
    }
  }

  // 登出前已發出的請求，即使在登出後才完成，也不能恢復舊會話。
  void clearCookies() {
    _session++;
    _cookies.clear();
    _expires.clear();
  }

  void _removeExpired() {
    final now = DateTime.now();
    _expires.removeWhere((key, expiry) {
      if (expiry.isAfter(now)) return false;
      _cookies.remove(key);
      return true;
    });
  }

  void _acceptCookies(HttpClientResponse response) {
    final now = DateTime.now();
    for (final cookie in response.cookies) {
      final ttl = cookie.maxAge;
      final expires = ttl == null
          ? cookie.expires
          : now.add(Duration(seconds: ttl.clamp(0, 315360000)));
      if (cookie.value.isEmpty || (expires != null && !expires.isAfter(now))) {
        _cookies.remove(cookie.name);
        _expires.remove(cookie.name);
      } else {
        _cookies[cookie.name] = cookie.value;
        if (expires == null) {
          _expires.remove(cookie.name);
        } else {
          _expires[cookie.name] = expires;
        }
      }
    }
  }

  Map<String, String> get imageHeaders => {
    HttpHeaders.userAgentHeader: mobileUserAgent,
    HttpHeaders.refererHeader: '$base/',
    HttpHeaders.acceptHeader:
        'image/webp,image/jpeg,image/png,image/*;q=0.9,*/*;q=0.8',
  };

  Uri resolve(String path, [Map<String, String>? query]) {
    final uri = _origin.resolve(path.trim());
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: {...uri.queryParameters, ...query});
  }

  Future<String> post(
    String path,
    Map<String, String> fields, {
    String? referer,
  }) async {
    final reply = await _send(
      resolve(path),
      fields: fields,
      referer: referer ?? '$base/login.php',
      session: _session,
    );
    return _html(reply);
  }

  Future<String> get(
    String path, {
    Map<String, String>? query,
    String? referer,
    bool mobile = true,
    int retries = 2,
    String? userAgent,
    Map<String, String>? extraHeaders,
  }) async {
    final uri = resolve(path, query);
    final session = _session;
    for (var attempt = 0; ; attempt++) {
      try {
        final reply = await _send(
          uri,
          referer: referer,
          userAgent: userAgent ?? (mobile ? mobileUserAgent : desktopUserAgent),
          extraHeaders: extraHeaders,
          session: session,
        );
        return _html(reply);
      } on NetException catch (error) {
        if (attempt >= retries || !error.canRetry || session != _session) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
      }
    }
  }

  Future<NetImage> fetchImage(String url, {String? referer}) async {
    final reply = await _send(
      resolve(url),
      image: true,
      referer: referer,
      session: _session,
    );
    final bytes = reply.bytes;
    final image = NetImage(bytes: bytes, contentType: reply.mime);
    if (!image.isJpeg && !image.isPng && !image.isWebp && !image.isAvif) {
      final prefix = String.fromCharCodes(
        bytes,
        0,
        bytes.length.clamp(0, 64),
      ).trimLeft().toLowerCase();
      if (prefix.startsWith('<html') || prefix.startsWith('<!doctype html')) {
        throw _htmlImageError();
      }
    }
    return image;
  }

  NetException _htmlImageError() =>
      NetException('圖片地址返回網頁，請稍後再試或在站點完成驗證', blocked: true);

  String _html(_Reply reply) {
    final body = utf8.decode(reply.bytes, allowMalformed: true);
    if (body.contains('Attention Required') ||
        body.contains('you have been blocked') ||
        body.contains('cf-browser-verification') ||
        body.contains('Just a moment...')) {
      throw NetException('請在站點完成驗證，或稍後再試。', blocked: true);
    }
    return body;
  }

  // HTML、表單和會話限於站點同源。圖片可來自 HTTPS CDN，
  // 每次重新導向都重新判斷來源，絕不把站點 Cookie 轉交給 CDN。
  Future<_Reply> _send(
    Uri uri, {
    required int session,
    bool image = false,
    Map<String, String>? fields,
    String? referer,
    String userAgent = mobileUserAgent,
    Map<String, String>? extraHeaders,
  }) async {
    final watch = Stopwatch()..start();
    Duration remaining() {
      final limit = image && timeout > const Duration(seconds: 18)
          ? const Duration(seconds: 18)
          : timeout;
      final left = limit - watch.elapsed;
      if (left <= Duration.zero) throw TimeoutException('timeout');
      return left;
    }

    try {
      for (var hop = 0; hop <= 5; hop++) {
        if (uri.scheme != _origin.scheme ||
            !uri.hasAuthority ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            (!image && uri.origin != _origin.origin)) {
          throw NetException('不支援的站點地址');
        }
        if (session != _session) throw NetException('會話已更新');
        final sameOrigin = uri.origin == _origin.origin;
        final opening = _client.openUrl(fields == null ? 'GET' : 'POST', uri);
        final HttpClientRequest request;
        try {
          request = await opening.timeout(remaining());
        } on TimeoutException {
          unawaited(
            opening.then<void>((lateRequest) {
              lateRequest.done.ignore();
              lateRequest.abort();
            }, onError: (Object _) {}),
          );
          rethrow;
        }
        if (session != _session) {
          request.done.ignore();
          request.abort();
          throw NetException('會話已更新');
        }
        request.followRedirects = false;
        final headers = request.headers;
        headers.set(HttpHeaders.userAgentHeader, userAgent);
        headers.set(
          HttpHeaders.acceptHeader,
          image ? imageHeaders[HttpHeaders.acceptHeader]! : 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        );
        headers.set(
          HttpHeaders.acceptLanguageHeader,
          'zh-CN,zh;q=0.9,zh-TW;q=0.8',
        );
        // 跨站圖片只提供必要的來源，避免洩漏搜尋詞和查詢參數。
        headers.set(
          HttpHeaders.refererHeader,
          sameOrigin ? (referer ?? '$base/') : '$base/',
        );
        if (!image) headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        if (sameOrigin) {
          extraHeaders?.forEach(headers.set);
          _removeExpired();
          if (_cookies.isNotEmpty) {
            headers.set(
              HttpHeaders.cookieHeader,
              _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
            );
          }
        }
        if (fields != null) {
          headers.contentType = ContentType(
            'application',
            'x-www-form-urlencoded',
            charset: 'utf-8',
          );
          request.write(
            fields.entries
                .map(
                  (e) =>
                      '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
                )
                .join('&'),
          );
        }
        final HttpClientResponse response;
        try {
          response = await request.close().timeout(remaining());
        } on TimeoutException {
          request.abort();
          rethrow;
        }
        final status = response.statusCode;
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (sameOrigin && session == _session) _acceptCookies(response);

        if (status < 200 || status >= 300) {
          await response.listen((_) {}).cancel();
          if (location != null &&
              const {301, 302, 303, 307, 308}.contains(status)) {
            if (fields != null && (status == 307 || status == 308)) {
              throw NetException('請重新提交表單', statusCode: status);
            }
            fields = null;
            uri = uri.resolve(location);
            continue;
          }
          final blocked = status == 403 || status == 429 || status == 503;
          throw NetException(
            blocked ? '站點暫時限制存取（$status），請稍後再試。' : '伺服器返回 $status',
            statusCode: status,
            blocked: blocked,
            retryAfter: status == 429
                ? parseRetryAfter(response.headers.value('retry-after'))
                : null,
          );
        }
        final mime = response.headers.contentType?.mimeType ?? '';
        if (image && mime.contains('html')) {
          // 收到驗證或錯誤頁時立即釋放圖片名額，不下載整個網頁。
          await response.listen((_) {}).cancel();
          throw _htmlImageError();
        }
        final maxBytes = image ? 24 << 20 : 8 << 20;
        if (response.contentLength > maxBytes) {
          await response.listen((_) {}).cancel();
          throw NetException('檔案過大，已停止載入');
        }
        final bytes = await _read(response, maxBytes, remaining());
        if (session != _session) throw NetException('會話已更新');
        return (bytes: bytes, mime: mime);
      }
      throw NetException('重新導向次數過多');
    } on TimeoutException {
      throw NetException('請求超時，請檢查網路後重試', transient: true);
    } on SocketException {
      throw NetException('網路不可用，請檢查連線', transient: true);
    } on HttpException {
      throw NetException('連線中斷，請稍後重試', transient: true);
    } on TlsException {
      throw NetException('無法建立安全連線');
    } on FormatException {
      throw NetException('無法識別站點回應');
    }
  }

  static Duration parseRetryAfter(String? value, {DateTime? now}) {
    const fallback = Duration(seconds: 60);
    if (value == null) return fallback;
    final seconds = int.tryParse(value);
    if (seconds != null) {
      return seconds > 0
          ? Duration(seconds: seconds.clamp(1, 86400))
          : fallback;
    }
    try {
      final delta = HttpDate.parse(value).difference(now ?? DateTime.now());
      return delta.isNegative ? fallback : delta;
    } catch (_) {
      return fallback;
    }
  }

  /// 同時限制解壓後的總長度與下載總時長。超時、超量都會取消串流。
  Future<Uint8List> _read(
    HttpClientResponse response,
    int limit,
    Duration left,
  ) async {
    final chunks = StreamIterator(response);
    Future<Uint8List> read() async {
      final bytes = BytesBuilder(copy: false);
      while (await chunks.moveNext()) {
        final chunk = chunks.current;
        if (bytes.length + chunk.length > limit) {
          throw NetException('檔案過大，已停止載入');
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }

    try {
      return await read().timeout(left);
    } finally {
      await chunks.cancel();
    }
  }

  void close() => _client.close(force: true);
}

typedef _Reply = ({Uint8List bytes, String mime});

/// 圖片響應：原始字節 + 服務端聲明的類型（診斷頁會顯示）。
class NetImage {
  const NetImage({required this.bytes, required this.contentType});

  final Uint8List bytes;
  final String contentType;

  /// 前 16 字節，用來判斷真實格式（站點常把 avif 偽裝成 .jpg）。
  String get magicHex {
    final head = bytes.take(16).toList(growable: false);
    return head.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  bool get isAvif {
    if (bytes.length < 12 || bytes[4] != 0x66) return false;
    final brand = String.fromCharCodes(bytes, 4, 12);
    return brand == 'ftypavif' || brand == 'ftypavis';
  }

  bool get isWebp =>
      bytes.length > 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      String.fromCharCodes(bytes, 8, 12) == 'WEBP';

  bool get isJpeg => bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;

  bool get isPng =>
      bytes.length > 8 &&
      String.fromCharCodes(bytes, 0, 8) == '\x89PNG\r\n\x1a\n';

  String get formatName {
    if (isAvif) return 'avif';
    if (isWebp) return 'webp';
    if (isJpeg) return 'jpeg';
    if (isPng) return 'png';
    return '未知';
  }
}
