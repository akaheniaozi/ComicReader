/// 站點模型。欄位全部圍繞 bilimanga.net 的頁面結構，序列化用於書架/進度持久化。
class Manga {
  Manga({
    required this.id,
    required this.title,
    this.alias = '',
    this.cover = '',
    this.authors = '',
    this.status = '',
    this.intro = '',
    this.tags = const <String>[],
    this.latest = '',
    this.updated = '',
    this.serializedAt = '',
    this.volumes = const <MangaVolume>[],
  });

  final int id;
  final String title;
  final String alias;
  final String cover;
  final String authors;
  final String status;
  final String intro;
  final List<String> tags;
  final String latest;
  final String updated;
  final String serializedAt;
  final List<MangaVolume> volumes;

  String get subtitle {
    final parts = <String>[
      if (authors.isNotEmpty) authors,
      if (status.isNotEmpty) status,
    ];
    return parts.join(' · ');
  }

  Manga copyWith({
    String? title,
    String? alias,
    String? cover,
    String? authors,
    String? status,
    String? intro,
    List<String>? tags,
    String? latest,
    String? updated,
    String? serializedAt,
    List<MangaVolume>? volumes,
  }) {
    return Manga(
      id: id,
      title: title ?? this.title,
      alias: alias ?? this.alias,
      cover: cover ?? this.cover,
      authors: authors ?? this.authors,
      status: status ?? this.status,
      intro: intro ?? this.intro,
      tags: tags ?? this.tags,
      latest: latest ?? this.latest,
      updated: updated ?? this.updated,
      serializedAt: serializedAt ?? this.serializedAt,
      volumes: volumes ?? this.volumes,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'alias': alias,
    'cover': cover,
    'authors': authors,
    'status': status,
    'intro': intro,
    'tags': tags,
    'latest': latest,
    'updated': updated,
    'serializedAt': serializedAt,
  };

  factory Manga.fromJson(Map<String, dynamic> json) => Manga(
    id: (json['id'] as num?)?.toInt() ?? 0,
    title: (json['title'] as String?) ?? '',
    alias: (json['alias'] as String?) ?? '',
    cover: (json['cover'] as String?) ?? '',
    authors: (json['authors'] as String?) ?? '',
    status: (json['status'] as String?) ?? '',
    intro: (json['intro'] as String?) ?? '',
    tags:
        (json['tags'] as List?)?.map((e) => '$e').toList(growable: false) ??
        const <String>[],
    latest: (json['latest'] as String?) ?? '',
    updated: (json['updated'] as String?) ?? '',
    serializedAt: (json['serializedAt'] as String?) ?? '',
  );
}

class MangaVolume {
  const MangaVolume({
    required this.index,
    required this.label,
    required this.path,
  });

  final int index;
  final String label;
  final String path;
}

class MangaChapter {
  const MangaChapter({
    required this.id,
    required this.title,
    this.volume = '',
    this.path = '',
  });

  final int id;
  final String title;
  final String volume;
  final String path;

  bool get isValid => id > 0;
}

/// 章節頁解析結果：圖片列表 + 上一話/下一話。
class ChapterPages {
  const ChapterPages({
    required this.mangaId,
    required this.chapterId,
    required this.title,
    required this.images,
    this.previousId,
    this.nextId,
  });

  final int mangaId;
  final int chapterId;
  final String title;
  final List<String> images;
  final int? previousId;
  final int? nextId;
}

/// 首頁 / 分類頁的一段書架。
class MangaSection {
  const MangaSection({
    required this.title,
    required this.items,
    this.morePath,
    this.slides = false,
  });

  final String title;
  final List<Manga> items;
  final String? morePath;

  /// true = 橫滑大封面（首頁強推那種），false = 豎排列表。
  final bool slides;
}

class MangaListPage {
  const MangaListPage({required this.items, this.nextPath, this.title = ''});

  final List<Manga> items;
  final String? nextPath;
  final String title;
}

/// 首張可見圖片的索引、章節圖片數，以及螢幕頂端相對圖片高度的位置。
typedef ReadingAnchor = ({int index, int count, double offset});

class ReadingProgress {
  const ReadingProgress({
    required this.mangaId,
    required this.chapterId,
    required this.chapterTitle,
    required this.page,
    required this.pageCount,
    required this.updatedAt,
    this.anchor,
  });

  final int mangaId;
  final int chapterId;
  final String chapterTitle;
  final int page;
  final int pageCount;
  final int updatedAt;
  final ReadingAnchor? anchor;

  double get ratio {
    if (pageCount <= 0) return 0;
    final value = pageCount == 1000 ? page : page + 1;
    return (value / pageCount).clamp(0.0, 1.0);
  }

  /// 進度文案。WebView 閱讀器用千分比存位置（pageCount = 1000），
  /// 舊的圖片閱讀器用「第幾頁」，這裡統一出口。
  String get summary {
    if (pageCount == 1000) {
      final percent = (page / 10).clamp(0, 100).toStringAsFixed(0);
      return '讀到 $chapterTitle · $percent%';
    }
    if (pageCount <= 0) return '讀到 $chapterTitle';
    return '讀到 $chapterTitle · 第 ${page + 1}/$pageCount 頁';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'mangaId': mangaId,
    'chapterId': chapterId,
    'chapterTitle': chapterTitle,
    'page': page,
    'pageCount': pageCount,
    'updatedAt': updatedAt,
    if (anchor case final point?)
      'anchor': {
        'index': point.index,
        'count': point.count,
        'offset': point.offset,
      },
  };

  static ReadingAnchor? _readAnchor(Object? raw) {
    if (raw case {
      'index': int index,
      'count': int count,
      'offset': num offset,
    }) {
      if (index >= 0 && index < count && offset >= 0 && offset <= 1) {
        return (index: index, count: count, offset: offset.toDouble());
      }
    }
    return null;
  }

  factory ReadingProgress.fromJson(Map<String, dynamic> json) =>
      ReadingProgress(
        mangaId: (json['mangaId'] as num?)?.toInt() ?? 0,
        chapterId: (json['chapterId'] as num?)?.toInt() ?? 0,
        chapterTitle: (json['chapterTitle'] as String?) ?? '',
        page: (json['page'] as num?)?.toInt() ?? 0,
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        anchor: _readAnchor(json['anchor']),
      );
}
