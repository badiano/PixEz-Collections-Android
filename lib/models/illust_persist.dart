/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:json_annotation/json_annotation.dart';
import 'package:path/path.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

part 'illust_persist.g.dart';

@JsonSerializable()
class IllustPersist {
  int? id;
  @JsonKey(name: 'illust_id')
  int illustId;
  @JsonKey(name: 'user_id')
  int userId;
  @JsonKey(name: 'picture_url')
  String pictureUrl;
  @JsonKey(name: 'user_name')
  String? userName;
  @JsonKey(name: "title")
  String? title;
  int time;

  IllustPersist({
    this.id,
    required this.illustId,
    required this.userId,
    required this.pictureUrl,
    required this.time,
    required this.title,
    required this.userName,
  });

  factory IllustPersist.fromJson(Map<String, dynamic> json) =>
      _$IllustPersistFromJson(json);

  Map<String, dynamic> toJson() => _$IllustPersistToJson(this);
}

final String tableIllustPersist = 'illustpersist';
final String cid = "id";
final String cillust_id = "illust_id";
final String cuser_id = "user_id";
final String cpicture_url = "picture_url";
final String ctitle = "title";
final String cuser_name = "user_name";
final String ctime = "time";

typedef TimedView = ({
  int id,
  int author,
  List<String> tags,
  int time,
  int level,
});

class IllustPersistProvider {
  late Database db;

  void _createTableV2(Batch batch) {
    batch.execute('''
create table $tableIllustPersist ( 
  $cid integer primary key autoincrement, 
  $cillust_id integer not null,
  $cuser_id integer not null,
  $cpicture_url text not null,
  $ctitle text,
  $cuser_name text,
    $ctime integer not null
  )
''');
  }

  void _updateTableV1ToV2(Batch batch) {
    batch.execute('''
        ALTER TABLE $tableIllustPersist ADD $ctitle TEXT;
            ''');
    batch.execute('''
        ALTER TABLE $tableIllustPersist ADD $cuser_name TEXT;
    ''');
  }

  Future open() async {
    String databasesPath = (await getDatabasesPath());
    String path = join(databasesPath, 'illustpersist.db');
    db = await openDatabase(
      path,
      version: 4,
      onCreate: (Database db, int version) async {
        var batch = db.batch();
        _createTableV2(batch);
        _addRecommendationFields(batch);
        _addReadingFields(batch);
        await batch.commit();
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        var batch = db.batch();
        if (oldVersion < 2) {
          _updateTableV1ToV2(batch);
        }
        if (oldVersion < 3) _addRecommendationFields(batch);
        if (oldVersion < 4) _addReadingFields(batch);
        await batch.commit();
      },
    );
  }

  void _addReadingFields(Batch batch) {
    batch.execute('ALTER TABLE $tableIllustPersist ADD reading_level INTEGER');
    batch.execute('ALTER TABLE $tableIllustPersist ADD interest_time INTEGER');
    batch.execute(
      'CREATE INDEX history_artwork_viewer ON $tableIllustPersist(illust_id,viewer_id)',
    );
  }

  // Preserve the strongest signal of the last week without renewing its age
  // on a brief revisit. A delayed timer cannot recreate a deleted row.
  Future<void> beginReading(
    IllustPersist view,
    int? viewer,
    List<String> tags,
  ) async {
    await db.transaction((txn) async {
      final rows = await txn.query(
        tableIllustPersist,
        where: 'illust_id = ? AND viewer_id IS ?',
        whereArgs: [view.illustId, viewer],
        orderBy: 'time DESC',
        limit: 1,
      );
      final old = rows.firstOrNull;
      if (old != null && (old[ctime] as int) > view.time) return;
      await txn.insert(tableIllustPersist, {
        ...view.toJson(),
        cid: old?[cid],
        'viewer_id': viewer,
        'viewed_tags': tags.join('\n'),
        'reading_level': old == null ? 0 : old['reading_level'] ?? 1,
        'interest_time': old?['interest_time'] ?? old?[ctime] ?? view.time,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> promoteReading(
    int artwork,
    int? viewer,
    int started,
    int level,
  ) async {
    await db.update(
      tableIllustPersist,
      {'reading_level': level, 'interest_time': started},
      where:
          'illust_id = ? AND viewer_id IS ? AND time = ? AND (reading_level <= ? OR interest_time <= ?)',
      whereArgs: [
        artwork,
        viewer,
        started,
        level,
        started - const Duration(days: 7).inMilliseconds,
      ],
    );
  }

  void _addRecommendationFields(Batch batch) {
    batch.execute('ALTER TABLE $tableIllustPersist ADD viewer_id INTEGER');
    batch.execute('ALTER TABLE $tableIllustPersist ADD viewed_tags TEXT');
    batch.execute(
      'CREATE INDEX history_recent ON $tableIllustPersist(time DESC)',
    );
  }

  Future<Map<int, int>> lastReadTimes(
    int viewer, {
    required bool includeLegacy,
  }) async {
    final rows = await db.rawQuery(
      '''SELECT illust_id, MAX(time) AS last_read FROM $tableIllustPersist
         WHERE viewer_id = ? ${includeLegacy ? 'OR viewer_id IS NULL' : ''}
         GROUP BY illust_id''',
      [viewer],
    );
    return {
      for (final row in rows) row['illust_id'] as int: row['last_read'] as int,
    };
  }

  Future<Set<int>> viewedIds(int viewer, {required bool includeLegacy}) async {
    final rows = await db.query(
      tableIllustPersist,
      columns: [cillust_id],
      where: includeLegacy
          ? 'viewer_id = ? OR viewer_id IS NULL'
          : 'viewer_id = ?',
      whereArgs: [viewer],
    );
    return rows.map((row) => row[cillust_id] as int).toSet();
  }

  Future<List<({int id, int author, List<String> tags})>> recentViews(
    int viewer, {
    required bool includeLegacy,
  }) async {
    final views = await timedRecentViews(viewer, includeLegacy: includeLegacy);
    return [
      for (final row in views)
        if (row.level > 0) (id: row.id, author: row.author, tags: row.tags),
    ];
  }

  Future<List<TimedView>> timedRecentViews(
    int viewer, {
    required bool includeLegacy,
  }) async {
    final rows = await db.query(
      tableIllustPersist,
      columns: [
        cillust_id,
        cuser_id,
        'viewed_tags',
        ctime,
        'reading_level',
        'interest_time',
      ],
      where: includeLegacy
          ? 'viewer_id = ? OR viewer_id IS NULL'
          : 'viewer_id = ?',
      whereArgs: [viewer],
      orderBy: 'time DESC',
      limit: 200,
    );
    return [
      for (final row in rows)
        (
          id: row[cillust_id] as int,
          author: row[cuser_id] as int,
          time: (row['interest_time'] ?? row[ctime]) as int,
          level: row['reading_level'] as int? ?? 1,
          tags: (row['viewed_tags'] as String?)?.split('\n') ?? <String>[],
        ),
    ];
  }

  Future<IllustPersist> insert(
    IllustPersist todo, {
    int? viewer,
    Iterable<String>? tags,
  }) async {
    final result = await getAccount(todo.illustId);
    if (result != null) {
      todo.id = result.id;
    }
    todo.id = await db.insert(tableIllustPersist, {
      ...todo.toJson(),
      'viewer_id': viewer,
      'viewed_tags': tags?.join('\n'),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return todo;
  }

  Future<IllustPersist?> getAccount(int illust_id) async {
    List<Map<String, dynamic>> maps = await db.query(
      tableIllustPersist,
      columns: [cid, cillust_id, cuser_id, cpicture_url, ctime],
      where: '$cillust_id = ?',
      whereArgs: [illust_id],
    );
    if (maps.length > 0) {
      return IllustPersist.fromJson(maps.first);
    }
    return null;
  }

  Future<List<IllustPersist>> getLikeIllusts(String word) async {
    List<IllustPersist> result = [];
    List<Map<String, dynamic>> maps = await db.query(
      tableIllustPersist,
      columns: [
        cid,
        cillust_id,
        cuser_id,
        cpicture_url,
        ctime,
        cuser_name,
        ctitle,
      ],
      where: '$ctitle LIKE ? or $cuser_name LIKE ?',
      whereArgs: ["%${word}%", "%${word}%"],
      orderBy: ctime,
    );

    if (maps.length > 0) {
      maps.forEach((f) {
        result.add(IllustPersist.fromJson(f));
      });
    }
    return result;
  }

  Future<List<IllustPersist>> getAllAccount() async {
    List<IllustPersist> result = [];
    List<Map<String, dynamic>> maps = await db.query(
      tableIllustPersist,
      columns: [
        cid,
        cillust_id,
        cuser_id,
        cpicture_url,
        ctime,
        cuser_name,
        ctitle,
      ],
      orderBy: ctime,
    );

    if (maps.length > 0) {
      maps.forEach((f) {
        result.add(IllustPersist.fromJson(f));
      });
    }
    return result;
  }

  Future<int> delete(int id) async {
    return await db.delete(
      tableIllustPersist,
      where: '$cillust_id = ?',
      whereArgs: [id],
    );
  }

  Future<int> update(IllustPersist todo) async {
    return await db.update(
      tableIllustPersist,
      todo.toJson(),
      where: '$cid = ?',
      whereArgs: [todo.id],
    );
  }

  Future close() async => db.close();

  Future deleteAll() async {
    return await db.delete(tableIllustPersist);
  }
}
