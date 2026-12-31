import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('upgrade v37 without changing folder pictures or membership', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final temp = await Directory.systemTemp.createTemp('pixez-v37-test');
    await databaseFactory.setDatabasesPath(temp.path);
    final path = '${temp.path}/bookmark_library.db';
    addTearDown(() async {
      await (await databaseFactory.openDatabase(path)).close();
      await temp.delete(recursive: true);
    });
    final db = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE bookmark_folder(account_id INTEGER,folder_id TEXT,name TEXT,cover_id INTEGER,position INTEGER)',
          );
          await db.execute(
            'CREATE TABLE bookmark_folder_item(account_id INTEGER,folder_id TEXT,artwork_id INTEGER)',
          );
          await db.execute(
            'CREATE TABLE folder_picture(id INTEGER PRIMARY KEY,account_id INTEGER,picture BLOB)',
          );
          await db.execute(
            "INSERT INTO bookmark_folder VALUES(1,'a','A',-7,0)",
          );
          await db.execute("INSERT INTO bookmark_folder_item VALUES(1,'a',99)");
          await db.insert('folder_picture', {
            'id': 7,
            'account_id': 1,
            'picture': Uint8List.fromList([1, 2, 3]),
          });
        },
      ),
    );
    await db.close();
    final store = BookmarkLibraryStore(1);
    expect(await store.rounds('a'), isEmpty);
    await store.saveRound('a', LibraryRound('随机', [99]));
    expect((await store.rounds('a'))[false]!.ids, [99]);
    expect(await store.folders(), [(id: 'a', name: 'A')]);
    expect(await store.folderCovers(), {'a': -7});
    expect(await store.picture(-7), [1, 2, 3]);
    final migrated = await databaseFactory.openDatabase(path);
    expect(
      (await migrated.query('bookmark_folder_item')).single['artwork_id'],
      99,
    );
  });
}
