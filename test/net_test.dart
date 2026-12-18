import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/probe_log.dart';
import 'package:flutter_test/flutter_test.dart';

Future<HttpServer> _server(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handler(request);
      await request.response.close();
    } on SocketException {
      // 超時及長度超限會由客戶端主動中斷。
    }
  });
  addTearDown(() => server.close(force: true));
  return server;
}

String _origin(HttpServer server) => 'http://127.0.0.1:${server.port}';

Net _net(HttpServer server, {Duration timeout = const Duration(seconds: 3)}) {
  final net = Net(base: _origin(server), timeout: timeout);
  addTearDown(net.close);
  return net;
}

void main() {
  test('圖片回傳 HTML 時不等待慢速正文，仍提示人工驗證且不重試', () async {
    final release = Completer<void>();
    var hits = 0;
    final site = await _server((req) async {
      hits++;
      req.response.headers.contentType = ContentType.html;
      req.response.write('<html>');
      await req.response.flush();
      await release.future;
    });
    final net = _net(site);
    try {
      await expectLater(
        net.fetchImage('/cover'),
        throwsA(
          isA<NetException>()
              .having((e) => e.blocked, 'blocked', true)
              .having((e) => e.canRetry, 'retry', false),
        ),
      );
      expect(hits, 1);
    } finally {
      release.complete();
    }
  });

  test('跨來源圖片與重新導向不轉交或採用 Cookie，表單也不離站', () async {
    final cdnCookies = <String?>[];
    final referers = <String?>[];
    final cdn = await _server((req) async {
      cdnCookies.add(req.headers.value('cookie'));
      referers.add(req.headers.value('referer'));
      req.response.cookies.add(Cookie('session', 'cdn'));
      req.response.add([0xff, 0xd8, 0xff, 0xd9]);
    });
    final other = '${_origin(cdn)}/image';
    final site = await _server((req) async {
      expect(req.headers.value('cookie'), 'session=site');
      req.response.statusCode = 302;
      req.response.headers.set('Location', other);
    });
    final net = _net(site)..restoreCookies({'session': 'site'});
    for (final url in [other, '/image']) {
      final image = await net.fetchImage(
        url,
        referer: '${net.base}/read/123?key=private',
      );
      expect(image.isJpeg, isTrue);
    }
    await expectLater(
      net.post('/form', {'password': 'secret'}),
      throwsA(isA<NetException>()),
    );
    await expectLater(net.get('/index'), throwsA(isA<NetException>()));
    await expectLater(net.post(other, {}), throwsA(isA<NetException>()));
    expect(cdnCookies, [null, null]);
    expect(referers, ['${net.base}/', '${net.base}/']);
    expect(net.cookieSnapshot, {'session': 'site'});
  });

  test('同源表單重新導向套用剛回傳的 Cookie，並處理到期', () async {
    final site = await _server((req) async {
      if (req.uri.path == '/login') {
        expect(req.method, 'POST');
        expect(Uri.splitQueryString(await utf8.decodeStream(req)), {
          'user': '測 試',
          'password': 'a+b&c',
        });
        req.response.cookies.add(Cookie('session', 'here'));
        req.response.statusCode = HttpStatus.seeOther;
        req.response.headers.set('location', '/profile');
      } else {
        expect(req.method, 'GET');
        expect(req.headers.value('cookie'), 'session=here');
        req.response.cookies.add(Cookie('session', 'expired')..maxAge = 0);
        req.response.write('ok');
      }
    });
    final net = _net(site);
    expect(
      await net.post('/login', {'user': '測 試', 'password': 'a+b&c'}),
      'ok',
    );
    expect(net.cookieSnapshot, isEmpty);
  });

  test('結束會話後舊回應不能重新寫入會話', () async {
    final reached = Completer<void>(), release = Completer<void>();
    final net = _net(
      await _server((req) async {
        reached.complete();
        await release.future;
        req.response.cookies.add(Cookie('session', 'old'));
        req.response.write('ok');
      }),
    );
    final pending = net.get('/');
    await reached.future;
    net.clearCookies();
    release.complete();
    await expectLater(pending, throwsA(isA<NetException>()));
    expect(net.cookieSnapshot, isEmpty);
  });

  test('永久錯誤、限流和驗證頁不重試', () async {
    var hits = 0;
    final net = _net(
      await _server((req) async {
        ++hits;
        req.response.statusCode = int.parse(req.uri.path.substring(1));
        if (req.response.statusCode == 200) {
          req.response.write(
            '<html><title>Just a moment...</title>${' ' * 8000}</html>',
          );
        }
      }),
    );
    for (final code in [400, 401, 403, 404, 429, 503, 200]) {
      await expectLater(net.get('/$code'), throwsA(isA<NetException>()));
    }
    expect(hits, 7);
  });

  test('短暫伺服器錯誤可以恢復', () async {
    var hits = 0;
    final net = _net(
      await _server((req) async {
        if (++hits == 1) req.response.statusCode = 502;
        req.response.write('ok');
      }),
    );
    expect(await net.get('/'), 'ok');
    expect(hits, 2);
  });

  test('串流解壓後超過上限會停止讀取', () async {
    final data = gzip.encode(Uint8List((8 << 20) + 1));
    final net = _net(
      await _server((req) async {
        req.response.headers.set('content-encoding', 'gzip');
        req.response.add(data);
      }),
    );
    await expectLater(
      net.get('/'),
      throwsA(isA<NetException>().having((e) => e.canRetry, 'canRetry', false)),
    );
  });

  test('慢速回應受整體時限約束', () async {
    final release = Completer<void>();
    final net = _net(
      await _server((req) async {
        req.response.write('half');
        await req.response.flush();
        await release.future;
      }),
      timeout: const Duration(milliseconds: 200),
    );
    try {
      await expectLater(
        net.get('/', retries: 0),
        throwsA(
          isA<NetException>().having((e) => e.transient, 'transient', true),
        ),
      );
    } finally {
      release.complete();
    }
  });

  test('辨認 PNG 和 WebP 時檢查完整簽名', () {
    NetImage from(String data) =>
        NetImage(bytes: Uint8List.fromList(data.codeUnits), contentType: '');
    expect(from('\x89PNG\r\n\x1a\n...').isPng, isTrue);
    expect(from('xPNGxxxxx').isPng, isFalse);
    expect(from('RIFFxxxxWEBP...').isWebp, isTrue);
    expect(from('RIFFxxxxWAVE...').isWebp, isFalse);
  });

  test('診斷資料排除登入資訊、網址、章節 ID 和 HTML', () {
    final clean = sanitizeProbeLog(
      '[cid=123 +50ms] loaded https://example.net/read?k=secret\n'
      'Set-Cookie: abc=secret\n{"password":"secret"}\n/reader?keyword=secret\n'
      'Authorization: Bearer secret\n/read/123/456.html',
    );
    expect(clean, contains('50ms'));
    expect(clean, isNot(contains('secret')));
    expect(clean, isNot(contains('123')));
    expect(sanitizeProbeLog('<div>secret</div>'), isNot(contains('secret')));
  });
}
