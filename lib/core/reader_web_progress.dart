import 'dart:convert';

/// 只接受目前這一話、已載入圖片的進度。換話期間舊文件仍可能發訊息。
typedef WebReaderPosition = ({int images, double ratio, bool atBottom});

WebReaderPosition? readWebReaderPosition(
  String message, {
  required String chapter,
  required int generation,
}) {
  if (message.length > 2048) return null;
  try {
    final data = jsonDecode(message);
    if (data is! Map ||
        data['type'] != 'progress' ||
        data['chapter'] != chapter ||
        data['generation'] != generation) {
      return null;
    }
    final count = data['images'];
    final ratio = data['ratio'];
    if (count is! int || count < 1 || ratio is! num || !ratio.isFinite) {
      return null;
    }
    return (
      images: count,
      ratio: ratio.toDouble().clamp(0.0, 1.0),
      atBottom: data['bottom'] == true,
    );
  } on FormatException {
    return null;
  }
}

/// 腳本可重複注入，只有首次進章、且讀者尚未捲動時會還原位置。
String webReaderProgressScript({
  required int generation,
  required double ratio,
}) =>
    '''
  if (window.__readerProgress) {
    window.__readerProgress();
    return;
  }
  var generation = $generation;
  var target = $ratio;
  var restoring = target > 0;
  var until = 0;
  var last = 0;
  var timer;
  var pending;
  var selector = '#acontentz img, .bcontent img';

  function report() {
    var images = document.querySelectorAll(selector);
    if (!Array.prototype.some.call(images, function (image) {
      return image.naturalWidth > 32 && image.naturalHeight > 32 &&
        image.offsetHeight > 0;
    })) return;
    var h = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)
      - window.innerHeight;
    if (restoring) {
      if (h <= 0) return;
      if (!until) until = Date.now() + 5000;
      if (Date.now() < until) {
        if (Math.abs(window.scrollY - h * target) > 1) {
          window.scrollTo(0, h * target);
        }
      } else {
        restoring = false;
      }
    }
    last = Date.now();
    if (window.MangaBridge) {
      window.MangaBridge.postMessage(JSON.stringify({
        type: 'progress',
        chapter: location.origin + location.pathname,
        generation: generation,
        ratio: restoring ? target : (h > 0 ? window.scrollY / h : 0),
        images: images.length,
        bottom: h > 0 && window.scrollY >= h - 60
      }));
    }
  }

  function schedule() {
    if (pending) return;
    pending = requestAnimationFrame(function () {
      pending = null;
      report();
    });
  }

  function stopRestore() { restoring = false; }
  window.addEventListener('touchmove', stopRestore, {passive: true});
  window.addEventListener('wheel', stopRestore, {passive: true});
  window.addEventListener('keydown', stopRestore);
  window.addEventListener('scroll', function () {
    clearTimeout(timer);
    if (Date.now() - last >= 180) schedule();
    timer = setTimeout(report, 100);
  }, {passive: true});
  document.addEventListener('load', function (event) {
    if (event.target.matches && event.target.matches(selector)) schedule();
  }, true);
  document.addEventListener('visibilitychange', report);
  window.__readerSeek = function (address, activeGeneration, value) {
    if (activeGeneration !== generation || location.origin + location.pathname !== address ||
        typeof value !== 'number' || !isFinite(value)) return;
    var h = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)
      - window.innerHeight;
    if (h <= 0) return;
    stopRestore();
    clearTimeout(timer);
    window.scrollTo(0, h * Math.max(0, Math.min(1, value)));
    schedule();
  };
  window.__readerProgress = schedule;
  schedule();
''';
