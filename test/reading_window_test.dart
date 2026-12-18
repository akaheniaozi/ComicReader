import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bilimanga_reader/core/image_loader.dart';
import 'package:bilimanga_reader/core/net.dart';
import 'package:bilimanga_reader/core/reading_window.dart';
import 'package:bilimanga_reader/ui/reader_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryNet extends Net {
  late Uint8List bytes;
  final calls = <String>[];
  @override
  Future<NetImage> fetchImage(String url, {String? referer}) async {
    calls.add(url);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    return NetImage(bytes: bytes, contentType: 'image/png');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('預讀方向、弱網、回翻、章節邊界', () {
    final window = ReadingWindow()..move(8);
    expect(window.ahead(20, depth: 8), [
      9,
      10,
      7,
      11,
      6,
      12,
      5,
      13,
      14,
      15,
      16,
    ]);
    expect(window.ahead(20, depth: 0), isEmpty);
    window.move(7);
    expect(window.ahead(20, depth: 4), [6, 5, 8, 4, 9, 3]);
    expect(window.rank(7), 0);
    expect(window.rank(6), lessThan(window.rank(8)));
    window.move(0);
    expect(window.ahead(20, depth: 8), [1, 2, 3]);
    window.move(19);
    expect(window.ahead(20, depth: 8), [18, 17, 16]);
    expect(ReadingWindow.depth(12, metered: true), 4);
    expect(ReadingWindow.depth(8, slow: true), 3);
    expect(ReadingWindow.depth(0, slow: true), 0);
  });
  test('60 頁連續移動，每次只補缺頁，跳頁後淘汰過期工作', () {
    final window = ReadingWindow();
    final cached = <int>{};
    for (int i = 0; i < 60; i++) {
      window.move(i);
      cached.add(i);
      final requests = ReadingWindow.targets(
        i,
        window.direction,
        60,
        depth: 8,
        occupied: cached.contains,
      ).toList();
      expect(
        requests,
        i == 0
            ? List.generate(8, (j) => j + 1)
            : i + 8 < 60
            ? [i + 8]
            : <int>[],
      );
      cached.addAll(requests);
    }
    expect(cached.length, 60);
    window.move(25);
    expect(window.contains(57, 8), false);
    expect(window.contains(17, 8), true);
    expect(window.contains(28, 8), true);
    expect(window.contains(29, 8), false);
    for (int i = 0; i < 60; i++) {
      final targets = ReadingWindow.targets(i, -1, 60, depth: 12).toList();
      expect(targets.toSet().length, targets.length);
      expect(targets, everyElement(inInclusiveRange(0, 59)));
      expect(targets, isNot(contains(i)));
    }
  });
  test('同一頁只請求一次，當前頁插隊，失效任務不下載', () async {
    final net = _MemoryNet();
    addTearDown(net.close);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xffa4b5bd), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(300, 420);
    net.bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
    final tone = await samplePage(net.bytes);
    expect(tone!.aspect, closeTo(300 / 420, .001));
    final session = Object();
    final images = MangaImages(net);
    var obsolete = false;
    Future<Uint8List> load(String label, int priority) => images.loadPage(
      'https://example.org/$label',
      referer: 'https://example.org',
      decode: (b) async => b,
      session: session,
      current: () => label != 'gone' || !obsolete,
      priority: () => priority,
    );
    final first = load('current', 0);
    expect(identical(first, load('current', 1)), isTrue);
    await first;
    final far = load('far', 4);
    final gone = expectLater(load('gone', 3), throwsStateError);
    final next = load('next', 0);
    obsolete = true;
    await Future.wait([far, next]);
    await gone;
    expect(net.calls.map((s) => s.split('/').last), ['current', 'next', 'far']);
  });
}
