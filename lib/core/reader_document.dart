import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Android 的 evaluateJavascript 會把 JS 字串再做一次 JSON 編碼。
Object? webValue(Object? value) {
  if (value is String && value.startsWith('"')) return jsonDecode(value);
  return value;
}

class ChapterSnapshot {
  ChapterSnapshot(this.title, this.urls, this.positions, this.diag);

  final String title;
  final List<String> urls;
  final List<dynamic> positions;
  final Map<String, dynamic> diag;

  bool get ready => diag['complete'] == true && diag['loaded'] == urls.length;
  int get pending => diag['pending'] as int? ?? 0;
  int get overlaps => diag['overlaps'] as int? ?? 0;
  String get pairs => jsonEncode(
    List.generate(positions.length.clamp(0, 40), (i) {
      final name = Uri.parse(urls[i]).pathSegments.last;
      return [
        name.length > 12 ? name.substring(name.length - 12) : name,
        ...positions[i] as List,
      ];
    }),
  );

  static ChapterSnapshot? read(
    Object result,
    String chapter, {
    void Function(Map<String, dynamic>)? report,
  }) {
    final raw = webValue(result);
    if (raw is! String || raw.isEmpty || raw == 'null') return null;
    final data = jsonDecode(raw) as Map<String, dynamic>;
    if (data['chapter'] != chapter) return null;
    final diag =
        (data['diag'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    report?.call(diag);
    final urls = (data['urls'] as List).cast<String>();
    if (urls.isEmpty) return null;
    return ChapterSnapshot(
      data['title'] as String,
      urls,
      data['positions'] as List,
      diag,
    );
  }
}

/// 比對完整、有順序的網址。相同張數的兩次取樣也可能換了頁。
class ChapterStability {
  List<String>? _last;
  int _matches = 0;

  bool add(ChapterSnapshot? snapshot) {
    final urls = snapshot?.urls;
    _matches = urls != null && listEquals(_last, urls) ? _matches + 1 : 0;
    _last = urls;
    if (snapshot == null) return false;
    // 若有尚未寫入網址的圖片節點，保留時間給網站補齊清單。
    if (snapshot.pending > 0) return _matches >= 9;
    if (snapshot.overlaps > 0 && !snapshot.ready) return _matches >= 5;
    if (snapshot.ready && snapshot.urls.length > 3) return _matches >= 1;
    if (snapshot.urls.length <= 3 && snapshot.diag.isNotEmpty) {
      return _matches >= (snapshot.ready ? 2 : 5);
    }
    return _matches >= 2;
  }
}

// 先排除網頁實際縮為零的副本，再按文件座標排序。
const chapterScript = r'''
(function () {
  if (document.readyState === 'loading') return '';
  var root = document.querySelector('#acontentz') || document.querySelector('.bcontent');
  var chapter = location.origin + location.pathname;
  var diag = {complete:document.readyState === 'complete', imgs:document.images.length,
    scoped:0, pending:0, loaded:0, overlaps:0, stub:false, collapsed:0, dup:0, dropped:[]};
  if (!root) return JSON.stringify({chapter:chapter, urls:[], diag:diag});
  if (!document.getElementById('reader-layout')) {
    var style = document.createElement('style');
    style.id = 'reader-layout';
    // 只隱藏廣告，不動圖片排版：站點自己的 CSS 才決定真實閱讀順序，
    // 我們強加 width/display 會把版面壓成重疊（實測出現 top/left 完全相同的兩張圖）。
    style.textContent =
      '#acontentz .ad-slot,.bcontent .ad-slot,ins.adsbygoogle{display:none!important}';
    document.head.appendChild(style);
  }
  // 使用文件座標，避免捲動和包裹層的 offsetParent 差異。
  var candidates = [], firstPending = null;
  var slots = new Map();
  Array.from(root.children).forEach(function(el) {
    if (!el.matches('.ad-slot,ins.adsbygoogle,[data-ad-slot],script,style')) slots.set(el, slots.size);
  });
  root.querySelectorAll('img').forEach(function (img, i) {
    if (img.closest('.ad-slot,ins.adsbygoogle,[data-ad-slot],noscript,template,[hidden]')) return;
    diag.scoped++;
    var css = getComputedStyle(img);
    if (!img.getClientRects().length || css.visibility !== 'visible') return;
    var r = img.getBoundingClientRect();
    // scale(0) 仍有 client rect，座標落在原圖中心。未載入的真頁也可能沒有
    // 高度，不能只看尺寸，更不能讓隱藏副本先佔用真頁的網址。
    if (r.width === 0 && r.height === 0 && css.transform !== 'none') {
      var m = new DOMMatrixReadOnly(css.transform);
      if (!m.a && !m.b && !m.c && !m.d) {
        diag.collapsed++;
        if (diag.dropped.length < 6) diag.dropped.push('scale-zero:' + i);
        return;
      }
    }
    var attrs = ['data-src', 'data-original', 'data-lazy-src', 'src'];
    var src;
    for (var k = 0; k < attrs.length; ++k) {
      var value = img.getAttribute(attrs[k]);
      if (!value) continue;
      var u;
      try { u = new URL(value, document.baseURI); } catch (_) { continue; }
      if (u.protocol !== 'https:' || u.username || u.password ||
          !(u.origin === location.origin || u.hostname === 'i.motiezw.com' ||
            (u.origin === 'https://w.motiezw.com' && u.pathname.startsWith('/img/')))) continue;
      if (!/\.(avif|jpe?g|png|webp)$/i.test(u.pathname) ||
          /\/(themes\/|ads\/|ok\.avif$|loading|placeholder|blank\.|spacer\.)/i.test(u.pathname)) continue;
      u.hash = '';
      src = u.href;
      break;
    }
    if (!src) {
      if (diag.dropped.length < 6) {
        diag.dropped.push(String(img.currentSrc || img.getAttribute('src') || img.getAttribute('data-src') || '-').slice(-28));
      }
      if (img.matches('.imagecontent, .lazyload, [data-src=""]')) {
        diag.pending++;
        if (!firstPending) firstPending = img;
      }
      return;
    }
    var anchor = img;
    while (anchor.parentElement && anchor.parentElement !== root) anchor = anchor.parentElement;
    var slot = slots.get(anchor);
    var order = Number(getComputedStyle(anchor).order) || 0;
    var label = img.getAttribute('data-index') || img.getAttribute('data-i') ||
      anchor.getAttribute('data-index') || anchor.getAttribute('data-i') || '';
    candidates.push({src:src, i:i, slot:slot == null ? i : slot, order:order,
      rank:/^[0-9]{1,6}$/.test(label) ? Number(label) : null,
      top:Math.round(r.top + window.scrollY), left:Math.round(r.left + window.scrollX),
      loaded:img.complete && img.naturalWidth >= 50 && img.naturalHeight >= 50});
  });
  // 頁碼連續性只供診斷。
  var ranks = candidates.map(function(p){return p.rank;});
  var indexed = ranks.length > 0 && ranks.every(Number.isInteger) &&
    new Set(ranks).size === ranks.length && Math.max.apply(null,ranks) - Math.min.apply(null,ranks) + 1 === ranks.length;
  // 懶載入的相鄰頁可能暫時同座標，保留 DOM 次序，不能整組刪除。
  candidates.sort(function(a,b) {
    return a.top-b.top || a.left-b.left || a.i-b.i;
  });
  diag.allLoaded = candidates.length > 0 && candidates.every(function(p){ return p.loaded; });
  var seen = new Set(), urls = [], positions = [], prev;
  candidates.forEach(function(p) {
    if (seen.has(p.src)) { diag.dup++; return; }
    seen.add(p.src);
    if (p.loaded) diag.loaded++;
    if (prev && p.top === prev.top && p.left === prev.left) diag.overlaps++;
    prev = p;
    urls.push(p.src);
    positions.push([p.i, p.top, p.left, p.order, p.slot, p.rank]);
  });
  diag.indexed = indexed;
  if (!urls.length) diag.stub = /不支[持援]桌面/.test(root.textContent || '');
  // 僅觸發沒有地址的懶載入節點，避免每次都捲完整章、重複下載全部圖片。
  if (firstPending && (root.__readerSteps || 0) < 4) {
    root.__readerSteps = (root.__readerSteps || 0) + 1;
    firstPending.scrollIntoView({block:'center', behavior:'instant'});
  } else if (root.__readerSteps && window.scrollY) {
    window.scrollTo(0,0);
  }
  var h = document.querySelector('.atitle h1, h1');
  return JSON.stringify({chapter:chapter, diag:diag,
    title:h ? h.innerText.trim() : '', urls:urls, positions:positions});
})()
''';

/// 在本機空白文件中解碼已下載的位元組，無需再次向圖床發出請求。
/// 以工作編號隔離逾時的 onload。黑色或透明占位不可當作有效頁。
const decodeScript = r'''
(function(token, input) {
  if (document.title !== 'reader-codec') return false;
  window.readerJob = token;
  window.readerResult = '';
  function finish(value) {
    if (window.readerJob === token) window.readerResult = value;
  }
  var img = new Image();
  img.onerror = function() { finish('invalid'); };
  img.onload = function() {
    if (window.readerJob !== token) return;
    try {
      var w = img.naturalWidth, h = img.naturalHeight;
      if (!img.complete || !w || !h || Math.min(w,h) < 50 || w*h < 40000) {
        finish('placeholder'); return;
      }
      var c = document.createElement('canvas');
      c.width = c.height = 32;
      var g = c.getContext('2d');
      g.drawImage(img, 0, 0, 32, 32);
      var px = g.getImageData(0, 0, 32, 32).data;
      var visible = false, peak = 0;
      for (var i = 0; i < px.length; i += 4) {
        if (px[i+3] > 8) {
          visible = true;
          peak = Math.max(peak, px[i], px[i+1], px[i+2]);
        }
      }
      if (!visible || peak <= 8) { finish('blank'); return; }
      var scale = Math.min(1, 2600 / Math.max(w,h));
      c.width = Math.max(1, Math.round(w * scale));
      c.height = Math.max(1, Math.round(h * scale));
      g.fillStyle = 'white';
      g.fillRect(0, 0, c.width, c.height);
      g.drawImage(img, 0, 0, c.width, c.height);
      finish(c.toDataURL('image/jpeg', 0.9));
      c.width = c.height = 0;
    } catch (_) { finish('canvas'); }
  };
  img.src = input;
  return true;
})
''';

Uint8List decodeCanvasJpeg(String value) {
  const prefix = 'data:image/jpeg;base64,';
  if (!value.startsWith(prefix)) throw const FormatException('canvas');
  final bytes = base64Decode(value.substring(prefix.length));
  if (bytes.length < 1024 ||
      bytes[0] != 0xff ||
      bytes[1] != 0xd8 ||
      bytes[bytes.length - 2] != 0xff ||
      bytes.last != 0xd9) {
    throw const FormatException('incomplete JPEG');
  }
  return bytes;
}
