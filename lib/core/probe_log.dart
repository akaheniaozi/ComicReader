import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 清理舊版自動產生的診斷檔。使用者手動匯出的檔案不在此範圍。
Future<void> cleanLegacyProbeLogs() async {
  for (final directory in [
    getApplicationSupportDirectory,
    getExternalStorageDirectory,
  ]) {
    try {
      final dir = await directory();
      if (dir == null) continue;
      final file = File('${dir.path}/probe.txt');
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 不支援外部儲存或無權限時，不影響啟動。
    }
  }
}

const _maxBytes = 64 << 10;
final _privateData = RegExp(
  r'cookie|authorization|bearer |password|passwd|username|user_?id|token|session_?id|cf_clearance|searchkey|keyword|密碼|帳號',
  caseSensitive: false,
);
final _url = RegExp(
  r'(?:https?:)?//\S+|/(?:read|detail)/\S+|\?\S+=\S*',
  caseSensitive: false,
);
final _id = RegExp(r'\b(?:cid|id)=\d+\s*');
final _markup = RegExp(r'<!?\w+[^>]*>');

/// 日誌只記錄本機診斷資料，不寫入 HTML、憑證、原始網址或閱讀識別碼。
String sanitizeProbeLog(String text) {
  if (text.length > _maxBytes || _markup.hasMatch(text)) return '[已隱藏原始內容]';
  return const LineSplitter()
      .convert(text)
      .take(100)
      .map((line) {
        if (_privateData.hasMatch(line)) return '[已隱藏敏感資料]';
        final clean = line
            .replaceAll(_url, '[網址]')
            .replaceAll(_id, '')
            .trimRight();
        return clean.length > 320 ? '${clean.substring(0, 320)}…' : clean;
      })
      .join('\n');
}

// 所有讀寫順序化，避免並行追加時互相覆寫；壓縮日誌只在達到上限時執行。
File? _file;
Future<void> _pending = Future.value();

Future<T> _withLog<T>(T fallback, Future<T> Function(File) operation) {
  final next = _pending.then((_) async {
    try {
      final file = _file ??= File(
        '${(await getApplicationSupportDirectory()).path}/probe-v2.txt',
      );
      return await operation(file);
    } catch (_) {
      return fallback;
    }
  });
  _pending = next.then<void>((_) {});
  return next;
}

String _bounded(String text) {
  if (utf8.encode(text).length <= _maxBytes) return text;
  // 每個 UTF-16 單位最多三個 UTF-8 位元組。
  final start = text.length - _maxBytes ~/ 3;
  final newline = text.indexOf('\n', start);
  return text.substring(newline < 0 ? start : newline + 1);
}

Future<String> writeProbeLog(String text) => _withLog('', (file) async {
  await file.writeAsString(_bounded('${sanitizeProbeLog(text)}\n'));
  return file.path;
});

Future<void> appendProbeLog(String line) => _withLog<void>(null, (file) async {
  await file.writeAsString(
    '${sanitizeProbeLog(line)}\n',
    mode: FileMode.append,
  );
  if (await file.length() > _maxBytes) {
    final text = await file.readAsString();
    await file.writeAsString(_bounded(text));
  }
});

Future<String> readProbeLog({int limit = 40}) =>
    _withLog('（還沒有日誌——先打開一次閱讀或首頁）', (file) async {
      if (limit <= 0) return '';
      final lines = const LineSplitter().convert(await file.readAsString());
      return lines
          .skip(lines.length > limit ? lines.length - limit : 0)
          .join('\n');
    });
