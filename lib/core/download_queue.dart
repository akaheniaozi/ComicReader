import 'dart:convert';

import 'package:flutter/services.dart';

import 'models.dart';

class DownloadTask {
  const DownloadTask(
    this.book,
    this.chapter,
    this.title,
    this.label, {
    this.error,
  });
  final int book, chapter;
  final String title, label;
  final String? error;
  String get key => '$book-$chapter';
  factory DownloadTask.fromJson(Map<String, dynamic> row) => DownloadTask(
    row['book'] as int,
    row['chapter'] as int,
    row['title'] as String,
    row['label'] as String,
    error: row['error'] as String?,
  );
  Map<String, Object> toJson() => {
    'book': book,
    'chapter': chapter,
    'title': title,
    'label': label,
  };
}

List<DownloadTask> planDownloads(
  Manga book,
  Iterable<MangaChapter> chapters,
  Set<String> excluded,
) {
  final seen = {...excluded};
  return [
    for (final c in chapters)
      if (book.id > 0 && c.id > 0 && seen.add('${book.id}-${c.id}'))
        DownloadTask(book.id, c.id, book.title, c.title),
  ];
}

class QueueSnapshot {
  QueueSnapshot(Map<String, dynamic> data, QueueSnapshot? last)
    : revision = data['revision'] as int,
      running = data['running'] as bool,
      active = data['active'] as String,
      count = data['count'] as int,
      total = data['total'] as int,
      message = data['message'] as String,
      phase = data['phase'] as String,
      tasks =
          (data['tasks'] as List?)
              ?.map((e) => DownloadTask.fromJson(e as Map<String, dynamic>))
              .toList() ??
          last!.tasks;
  final int revision, count, total;
  final bool running;
  final String active, message, phase;
  final List<DownloadTask> tasks;
  bool get stopping => !running && active.isNotEmpty;
  int get failed => tasks.where((t) => t.error != null).length;
}

class DownloadQueue {
  static const _platform = MethodChannel('bilimanga/downloads');
  static Future<QueueSnapshot> status([QueueSnapshot? last]) async {
    final json = await _platform.invokeMethod<String>('status', {
      'revision': last?.revision,
    });
    return QueueSnapshot(jsonDecode(json!) as Map<String, dynamic>, last);
  }

  static Future<int> enqueue(List<DownloadTask> tasks) async =>
      await _platform.invokeMethod<int>('enqueue', {
        'rows': jsonEncode(tasks),
      }) ??
      0;
  static Future<void> control(String action, [String? key]) =>
      _platform.invokeMethod<void>(action, {'key': key});
}
