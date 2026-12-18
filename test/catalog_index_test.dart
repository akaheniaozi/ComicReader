import 'dart:io';

import 'package:bilimanga_reader/core/catalog_index.dart';
import 'package:bilimanga_reader/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('收錄公開 53 頁的書名作者，簡繁片段及作者本機可查', () {
    final data = CatalogData.decode(
      File('assets/catalog.json').readAsStringSync(),
      null,
    );
    expect(data.books.length, 1588);
    expect(data.books.values.where((b) => b.authors.isEmpty), isEmpty);
    expect(data.index.find('关于我在无意间被隔壁的天使').map((b) => b.id), contains(3));
    expect(data.index.find('芝田わん').map((b) => b.id), contains(3));
    expect(data.index.find('深夜心频率').first.id, 1799);
  });
  test('解析公開書目，略過圖示、廣告和驗證頁', () {
    final page = '''<a href="/detail/333.html">外部</a>
      <ol class="book-ol"><li class="book-li"><a class="book-layout" href="/detail/8.html">
        <h4 class="book-title">天使</h4><span class="book-author"><svg><title>作者</title></svg>作者甲</span>
      </a></li></ol><div id="pagelink"><strong>1</strong><a class="last" href="${catalogPath(53, newest: true)}">53</a></div>''';
    final parsed = parseCatalog(page, 1, true);
    expect(parsed.last, 53);
    expect(parsed.items.single.authors, '作者甲');
    expect(() => parseCatalog(page, 2, true), throwsFormatException);
    expect(() => parseCatalog(page, 1, false), throwsFormatException);
    expect(
      () => parseCatalog('<input id="search_code">', 1, true),
      throwsFormatException,
    );
  });
  test('增量合併、舊頁輪巡、斷點還原、索引損壞時保留內建書目', () async {
    const seed = '[[1,"原書","甲"]]';
    var data = CatalogData.decode(seed, null);
    final calls = <String>[];
    Future<CatalogPage> fetch(int n, bool newest) async {
      calls.add('$newest/$n');
      return (
        items: newest
            ? [Manga(id: 100 + n, title: '新書$n', authors: '新作者')]
            : [
                Manga(id: 1, title: '改名'),
                for (int i = 2; i <= 8; i++)
                  Manga(id: i, title: '舊書$i', authors: '乙'),
              ],
        last: 6,
      );
    }

    await data.update(fetch);
    expect(calls, ['true/1', 'false/1', 'true/2', 'true/3']);
    data = CatalogData.decode(seed, data.encode());
    expect(data.index.find('改名').single.authors, '甲');
    expect(data.cursor, 4);
    calls.clear();
    await data.update(fetch);
    expect(calls, ['true/1', 'false/1', 'true/4', 'true/5']);
    expect(data.changes, 2);
    expect(CatalogData.decode(seed, '{').books[1]!.title, '原書');
  });
}
