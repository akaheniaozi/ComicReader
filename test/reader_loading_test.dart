import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bilimanga_reader/core/reader_document.dart';
import 'package:bilimanga_reader/core/reader_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _chapter = '${ReaderSession.site}/read/10/20.html';

/// Same chapter in both runs, with an intentionally fast fixture. No network.
class _Browser extends Fake implements WebViewController {
  final documents = <String>[];
  int samples = 0;
  void Function(String)? onFinished;

  @override
  Future<void> loadRequest(
    Uri uri, {
    LoadRequestMethod method = LoadRequestMethod.get,
    Map<String, String> headers = const {},
    Uint8List? body,
  }) async {
    documents.add(uri.toString());
    Timer(
      Duration(milliseconds: uri.path == '/' ? 40 : 60),
      () => onFinished?.call(uri.toString()),
    );
  }

  @override
  Future<Object> runJavaScriptReturningResult(String script) async {
    if (script != chapterScript) return true;
    samples++;
    return jsonEncode({
      'chapter': _chapter,
      'title': '第二話',
      'positions': [],
      'urls': ['p0', 'p1', 'p2', 'p3'],
      'diag': {'complete': true, 'loaded': 4},
    });
  }
}

void main() {
  testWidgets(
    'first page and cached resume overlap ready signals with a full stability check',
    (tester) async {
      Future<int> measure({
        required bool optimized,
        required bool resume,
      }) async {
        final web = _Browser();
        final session = ReaderSession(web, _chapter, (_) {});
        if (optimized) web.onFinished = session.onPageFinished;
        final start = tester.binding.clock.now();
        int? done;
        final reads = <String>[];
        Future<Uint8List> read(String url) async {
          reads.add(url);
          await Future<void>.delayed(Duration(milliseconds: resume ? 80 : 240));
          return Uint8List(1);
        }

        ReaderPageLookup? local;
        Future<Uint8List>? first;
        final run = session
            .extract(
              warmUp: true,
              onFirstCandidate: (urls) {
                if (!resume) {
                  first = read(urls.first);
                } else if (optimized) {
                  local = ReaderPageLookup(urls[2], read);
                }
              },
            )
            .then((result) async {
              final url = result!.urls[resume ? 2 : 0];
              await (first ??
                  local?.resolve(url, () => read(url)) ??
                  read(url));
              done = tester.binding.clock
                  .now()
                  .difference(start)
                  .inMilliseconds;
            });
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await run;
        expect(web.documents, ['${ReaderSession.site}/', _chapter]);
        expect(web.samples, 2);
        expect(reads, [resume ? 'p2' : 'p0']);
        return done!;
      }

      // Previous fixed first polls at 125 and 165 ms; second sample is still 165 ms later.
      expect(await measure(optimized: false, resume: false), 530);
      expect(await measure(optimized: true, resume: false), 340);
      expect(await measure(optimized: false, resume: true), 535);
      expect(await measure(optimized: true, resume: true), 265);
    },
  );

  testWidgets(
    'web home accepts only the requested page and retains timeout fallback',
    (tester) async {
      Future<int> measure(bool correct) async {
        final ready = ReaderPageReady('${ReaderSession.site}/');
        final start = tester.binding.clock.now();
        int? done;
        final result = ready.wait(const Duration(milliseconds: 1200)).then((_) {
          done = tester.binding.clock.now().difference(start).inMilliseconds;
        });
        await tester.pump(const Duration(milliseconds: 40));
        ready.report(correct ? '${ReaderSession.site}/' : _chapter);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1200));
        await result;
        return done!;
      }

      expect(await measure(false), 1200);
      expect(await measure(true), 40);
    },
  );

  test(
    'confirmed URLs win when page order changes or the local lookup fails',
    () async {
      final cached = Uint8List.fromList([5]);
      final fresh = Uint8List.fromList([7]);
      final candidate = ReaderPageLookup('old', (_) async => cached);
      expect(await candidate.resolve('new', () async => fresh), same(fresh));
      final miss = ReaderPageLookup('new', (_) async => null);
      expect(await miss.resolve('new', () async => fresh), same(fresh));
      final failed = ReaderPageLookup(
        'new',
        (_) async => throw StateError('disk'),
      );
      expect(await failed.resolve('new', () async => fresh), same(fresh));
    },
  );

  testWidgets('a late readiness event advances a pending poll only once', (
    tester,
  ) async {
    final ready = ReaderPageReady(_chapter);
    final start = tester.binding.clock.now();
    final samples = <int>[];
    Future<void> sample() async {
      for (var i = 0; i < 3; ++i) {
        await ready.wait(const Duration(milliseconds: 165));
        samples.add(
          tester.binding.clock.now().difference(start).inMilliseconds,
        );
      }
    }

    final result = sample();
    await tester.pump(const Duration(milliseconds: 220));
    ready.report(_chapter);
    await tester.pump();
    ready.report(_chapter);
    await tester.pump(const Duration(milliseconds: 200));
    await result;
    expect(samples, [165, 220, 385]);
  });
}
