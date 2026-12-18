import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models.dart';
import 'offline_reading.dart';
import 'local_chapters.dart';
import 'ui_language.dart';

class LocalLibraryEntry extends StatelessWidget {
  const LocalLibraryEntry({super.key});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: colors.primaryContainer,
          child: Icon(
            Icons.folder_open_rounded,
            color: colors.onPrimaryContainer,
          ),
        ),
        title: const UiText(
          '本地漫畫',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: const UiText('匯入資料夾、ZIP、RAR、7Z 等壓縮檔'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const LocalLibrary()),
        ),
      ),
    );
  }
}

class LocalBook {
  LocalBook(this.dir, this.title, this.count, this.created, this.chapters);
  final List<LocalChapter> chapters;
  final Directory dir;
  final String title;
  final int count, created;
  String get key => 'local.page.${dir.uri.pathSegments.reversed.elementAt(1)}';
  File page(int index) => File('${dir.path}/$index.img');
  ReadingProgress saved(SharedPreferences prefs) {
    final index = (prefs.getInt(key) ?? 0).clamp(0, count - 1);
    return ReadingProgress(
      mangaId: 0,
      chapterId: 0,
      chapterTitle: title,
      page: index,
      pageCount: count,
      updatedAt: 0,
      anchor: (
        index: index,
        count: count,
        offset: (prefs.getDouble('$key.offset') ?? 0.0).clamp(0.0, 1.0),
      ),
    );
  }

  static Future<List<LocalBook>> scan(Directory root) async {
    final result = <LocalBook>[];
    if (!await root.exists()) return result;
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory ||
          !RegExp(r'^[0-9a-f-]{36}$')
              .hasMatch(dir.uri.pathSegments.reversed.elementAt(1))) {
        continue;
      }
      try {
        final data = jsonDecode(
          await File('${dir.path}/book.json').readAsString(),
        );
        if (data
            case {
              'title': String title,
              'count': int count,
              'created': int created,
            }
            when count > 0 && count <= 15000) {
          result.add(
            LocalBook(
              dir,
              title,
              count,
              created,
              localChapters(data["chapters"], count),
            ),
          );
        }
      } on FileSystemException {
        continue;
      } on FormatException {
        continue;
      }
    }
    return result..sort((a, b) => b.created.compareTo(a.created));
  }
}

class LocalLibrary extends StatefulWidget {
  const LocalLibrary({super.key});
  @override
  State<LocalLibrary> createState() => _LocalLibraryState();
}

class _LocalLibraryState extends State<LocalLibrary> {
  static const channel = MethodChannel('bilimanga/local');
  List<LocalBook>? books;
  late SharedPreferences prefs;
  bool busy = false;
  int current = 0, total = 0;
  String importing = '';
  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    super.dispose();
  }

  String? error;
  @override
  void initState() {
    super.initState();
    channel.setMethodCallHandler((call) async {
      if (call.method == 'progress' && mounted) {
        final data = call.arguments as Map;
        setState(() {
          current = data['current'];
          total = data['total'];
          importing = data['name'];
        });
      }
    });
    refresh();
  }

  Future<void> refresh() async {
    try {
      prefs = await SharedPreferences.getInstance();
      final base = await getApplicationSupportDirectory();
      final list = await LocalBook.scan(Directory('${base.path}/local_books'));
      if (mounted) {
        setState(() {
          books = list;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '無法開啟本地書庫');
    }
  }

  Future<void> pick(String kind) async {
    if (busy) return;
    setState(() {
      busy = true;
      current = total = 0;
      importing = '';
    });
    try {
      final id = await channel.invokeMapMethod<String, dynamic>(kind);
      if (id != null && mounted) {
        await refresh();
        if (!mounted || error != null) return;
        final errors = (id['errors'] as List).cast<String>();
        final skipped = id['duplicates'] as int? ?? 0;
        final message =
            "已匯入 ${id['books']} 本漫畫${skipped > 0 ? '，略過 $skipped 本重複漫畫' : ''}";
        if (errors.isEmpty) {
          notice(message);
        } else {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: UiText(message),
              content: SingleChildScrollView(
                child: UiText(
                  "未完成 ${errors.length} 項\n\n${errors.join('\n\n')}",
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const UiText('關閉'),
                ),
              ],
            ),
          );
        }
      }
    } on PlatformException catch (e) {
      notice(e.message ?? '匯入失敗');
    } catch (_) {
      notice('無法開啟系統檔案選擇器');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: UiText(text)));
    }
  }

  Future<void> remove(LocalBook book) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const UiText('移除本地漫畫？'),
        content: UiText('刪除《${book.title}》的應用內副本和進度，保留原始檔案。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const UiText('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const UiText('移除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await book.dir.delete(recursive: true);
      await prefs.remove(book.key);
      await prefs.remove('${book.key}.offset');
      await refresh();
    } on FileSystemException {
      notice('移除失敗，請重試');
    }
  }

  Future<void> read(LocalBook book, {int? start}) async {
    ReadingAnchor? latest;
    Timer? timer;
    void flush() {
      final point = latest;
      if (point == null) return;
      unawaited(prefs.setInt(book.key, point.index));
      unawaited(prefs.setDouble('${book.key}.offset', point.offset));
      latest = null;
    }

    if (start != null) {
      latest = (index: start, count: book.count, offset: 0.0);
      flush();
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => OfflineReader(
          chapters: book.chapters,
          title: book.title,
          total: book.count,
          available: List.generate(book.count, (i) => i),
          saved: book.saved(prefs),
          read: (index) => book.page(index).readAsBytes(),
          onAnchor: (point) {
            latest = point;
            if (timer?.isActive != true) {
              timer = Timer(const Duration(milliseconds: 500), flush);
            }
          },
        ),
      ),
    );
    timer?.cancel();
    flush();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = books;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const UiText('本地漫畫'),
          automaticallyImplyLeading: !busy,
        ),
        body: SafeArea(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            itemCount: 1 + (list?.length ?? 0),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            UiText(
                              '匯入漫畫',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const UiText(
                              '長按可多選壓縮檔。「資料夾」匯入一本，子目錄作為章節。「批次目錄」匯入其中各書夾與壓縮檔。',
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: busy ? null : () => pick('folder'),
                                  icon: const Icon(Icons.folder_open_rounded),
                                  label: const UiText('資料夾'),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: busy
                                      ? null
                                      : () => pick('archive'),
                                  icon: const Icon(Icons.folder_zip_outlined),
                                  label: const UiText('壓縮檔'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: busy ? null : () => pick('batch'),
                                  icon: const Icon(
                                    Icons.drive_folder_upload_outlined,
                                  ),
                                  label: const UiText('批次目錄'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            UiText(
                              'ZIP、RAR、7Z、CBZ、CBR、CB7  ·  匯入後可離線閱讀',
                              style: theme.textTheme.bodySmall,
                            ),
                            if (busy) ...[
                              const SizedBox(height: 12),
                              LinearProgressIndicator(
                                value: total == 0
                                    ? null
                                    : (current - 1) / total,
                              ),
                              UiText(
                                total == 0
                                    ? '請選擇檔案或資料夾'
                                    : '正在匯入 $current / $total · $importing',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (error != null)
                      TextButton(
                        onPressed: refresh,
                        child: UiText('$error · 重試'),
                      )
                    else if (list == null)
                      const LinearProgressIndicator()
                    else
                      UiText(
                        '我的本地漫畫  ·  ${list.length}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                );
              }
              final book = list![i - 1];
              final page = book.saved(prefs).page + 1;
              final started = prefs.containsKey(book.key);
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: busy ? null : () => read(book),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            book.page(0),
                            width: 74,
                            height: 98,
                            cacheWidth: 200,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                book.title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 8),
                              UiText(
                                started
                                    ? '續讀 · 第 $page / ${book.count} 頁'
                                    : '未讀 · ${book.count} 頁',
                              ),
                              if (book.chapters.length > 1)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    alignment: Alignment.centerLeft,
                                  ),
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          final start =
                                              await chooseLocalChapter(
                                                context,
                                                book.chapters,
                                                page - 1,
                                                book.count,
                                              );
                                          if (start != null && mounted) {
                                            await read(book, start: start);
                                          }
                                        },
                                  icon: const Icon(
                                    Icons.format_list_bulleted,
                                    size: 18,
                                  ),
                                  label: UiText(
                                    '目錄 · ${book.chapters.length} 章',
                                  ),
                                ),
                              if (started) ...[
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: page / book.count,
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: ui(context, '移除本地漫畫'),
                          onPressed: busy ? null : () => remove(book),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
