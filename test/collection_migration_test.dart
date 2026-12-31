import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('migrate 10000 v13 bookmarks and retain folder order', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('pixez-v13-test');
    await databaseFactory.setDatabasesPath(temp.path);
    final path = temp.path + '/bookmark_library.db';
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE bookmark_cursor(account_id INTEGER,visibility TEXT,next_url TEXT,position INTEGER)',
          );
          await db.execute(
            'CREATE TABLE bookmark_index (account_id INTEGER,visibility TEXT,artwork_id INTEGER,position INTEGER,artwork_json TEXT,search_text TEXT,tag_labels TEXT,author_id INTEGER,author_name TEXT,author_account TEXT,author_text TEXT,PRIMARY KEY(account_id,visibility,artwork_id), UNIQUE(account_id,visibility,position))',
          );
          await db.execute(
            'CREATE TABLE bookmark_folder (account_id INTEGER,folder_id TEXT,name TEXT,position INTEGER,PRIMARY KEY(account_id,folder_id))',
          );
          await db.execute(
            'CREATE TABLE bookmark_folder_item (account_id INTEGER,folder_id TEXT,artwork_id INTEGER,PRIMARY KEY(account_id,folder_id,artwork_id))',
          );
          await db.execute(
            "INSERT INTO bookmark_folder VALUES(1,'a','A',1),(1,'b','B',0)",
          );
          await db.execute(
            "INSERT INTO bookmark_folder_item VALUES(1,'a',100),(1,'a',2)",
          );
        },
      ),
    );
    addTearDown(() async {
      final current = await databaseFactory.openDatabase(path);
      await current.close();
      await temp.delete(recursive: true);
    });
    const tags = ['gbc', 'ガールズバンドクライ', 'GirlsBandCry', 'GBCextra', '夜景'];
    for (var i = 0; i < 10000; i += 500) {
      final batch = db.batch();
      for (var j = i; j < i + 500; j++) {
        final name = tags[j % tags.length];
        final work = _artwork(j + 1)..tags = [Tags(name: name)];
        batch.rawInsert(
          "INSERT INTO bookmark_index(account_id,visibility,artwork_id,position,artwork_json,author_id,tag_labels) VALUES(1,'public',?,?,?,1,?)",
          [work.id, j, jsonEncode(work.toJson()), name],
        );
      }
      await batch.commit(noResult: true);
    }
    await db.close();
    final store = BookmarkLibraryStore(1);
    expect((await store.folders()).map((f) => f.id), ['b', 'a']);
    final smart = await store.createFolder('乐队', rule: TagQuery.parse('GBC'));
    final ids = await store.folderArtworkIds(smart);
    expect(ids.length, 6000);
    expect(ids.take(4), [1, 2, 3, 6]);
    expect(await store.folderArtworkIds('a'), [100, 2]);
    expect((await store.recommendationRows()).length, 10000);
    final range = List.generate(10000, (index) => index + 1);
    final round = await store.makeRound(range, ShuffleStyle.topics);
    expect(round.ids.toSet(), hasLength(10000));
    await store.saveRound('migration', round);
    await store.saveCursor(round.savedId!, 300);
    final resumed = (await store.rounds('migration'))[false]!;
    expect(resumed.ids[resumed.cursor], round.ids[300]);
    final stats = await store.insights(
      visibility: BookmarkVisibility.public,
      views: const {},
    );
    expect(stats.ids, hasLength(10000));
    expect(stats.filed, unorderedEquals([100, 2]));
    expect(stats.authors.single.ids, hasLength(10000));
    expect(stats.tags.first.ids, hasLength(6000));
    expect(stats.unknown, hasLength(10000));
    final plan = await store.filingPlan(BookmarkVisibility.public);
    expect(plan.unfiled, 9998);
    final night = plan.groups.singleWhere((g) => g.name == '夜景');
    expect(night.ids.length, 1999);
    await store.applyFiling(plan, {night: night.ids.toSet()});
    final created = (await store.folders()).last;
    expect(await store.folderArtworkIds(created.id), night.ids.toList());
    await store.restoreFolders((await store.history()).first.id);
    expect((await store.folders()).map((f) => f.id), ['b', 'a', smart]);
    expect(await store.folderArtworkIds('a'), [100, 2]);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

Illusts _artwork(int id) => Illusts(
  id: id,
  title: 'Artwork $id',
  type: 'illust',
  imageUrls: ImageUrls(squareMedium: '', medium: '', large: ''),
  caption: '',
  restrict: 0,
  user: User(
    id: 1,
    name: '',
    account: '',
    profileImageUrls: ProfileImageUrls(medium: ''),
  ),
  tags: [],
  tools: [],
  createDate: '',
  pageCount: 1,
  width: 1,
  height: 1,
  sanityLevel: 0,
  xRestrict: 0,
  metaPages: [],
  totalView: 0,
  totalBookmarks: 0,
  isBookmarked: true,
  visible: true,
  isMuted: false,
  illustAIType: 0,
  totalComments: null,
);
