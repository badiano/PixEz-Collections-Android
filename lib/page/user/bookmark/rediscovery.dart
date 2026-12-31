part of 'bookmark_library_store.dart';

enum ShuffleStyle {
  random('完全随机'),
  rested('久未浏览'),
  topics('题材均衡'),
  authors('作者均衡'),
  older('怀旧模式');

  const ShuffleStyle(this.label);
  final String label;
}

int _localDay(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

Future<void> _createRounds(Database db) async {
  await db.execute('''CREATE TABLE library_round (
    id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
    scope TEXT NOT NULL, daily INTEGER NOT NULL, day INTEGER NOT NULL,
    label TEXT NOT NULL, ids TEXT NOT NULL, cursor INTEGER NOT NULL,
    UNIQUE(account_id,scope,daily))''');
  await db.execute('''CREATE TABLE daily_pick (
    account_id INTEGER NOT NULL, artwork_id INTEGER NOT NULL, day INTEGER NOT NULL,
    PRIMARY KEY(account_id,artwork_id))''');
}

class LibraryRound {
  LibraryRound(this.label, List<int> ids, {this.daily = false, DateTime? date})
    : ids = List.unmodifiable(ids),
      day = _localDay(date ?? DateTime.now());
  LibraryRound._(Map<String, Object?> row)
    : savedId = row['id'] as int,
      label = row['label'] as String,
      daily = row['daily'] == 1,
      day = row['day'] as int,
      ids = List<int>.unmodifiable(jsonDecode(row['ids'] as String) as List),
      _cursor = row['cursor'] as int;
  final String label;
  int? savedId;
  final List<int> ids;
  final bool daily;
  final int day;
  int _cursor = 0;
  // Persist the offset in the frozen order, even when works disappear.
  int get cursor => _cursor;
  List<int> remainingScope(List<int> current) {
    final available = current.toSet();
    return ids.where(available.contains).toList();
  }

  int resumeOffset(List<int> available) {
    if (_cursor == 0) return 0;
    final done = ids.take(_cursor).toSet();
    return available.takeWhile(done.contains).length;
  }

  void moveTo(List<int> available, int next) {
    if (available.isEmpty) return;
    final offset = next >= available.length
        ? ids.length
        : ids.indexOf(available[next]);
    if (offset >= 0) _cursor = offset;
  }
}

extension Rediscovery on BookmarkLibraryStore {
  static String scopeKey(List<Object?> parts) =>
      sha256.convert(utf8.encode(jsonEncode(parts))).toString();

  Future<Map<bool, LibraryRound>> rounds(String scope, {DateTime? now}) async {
    final db = await BookmarkLibraryStore._database;
    final rows = await db.query(
      'library_round',
      where: 'account_id=? AND scope=? AND (daily=0 OR day=?)',
      whereArgs: [accountId, scope, _localDay(now ?? DateTime.now())],
    );
    return {for (final row in rows) row['daily'] == 1: LibraryRound._(row)};
  }

  Future<int> saveRound(String scope, LibraryRound round) async {
    if (round.ids.isEmpty) throw ArgumentError('Empty round');
    final db = await BookmarkLibraryStore._database;
    final saved = await db.transaction((txn) async {
      final id = await txn.insert('library_round', {
        'account_id': accountId,
        'scope': scope,
        'daily': round.daily ? 1 : 0,
        'day': round.day,
        'label': round.label,
        'ids': jsonEncode(round.ids),
        'cursor': round.cursor,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (round.daily) {
        await txn.delete(
          'daily_pick',
          where: 'account_id=? AND day<?',
          whereArgs: [accountId, round.day - 7],
        );
        await txn.delete(
          'library_round',
          where: 'account_id=? AND daily=1 AND day<?',
          whereArgs: [accountId, round.day],
        );
        final batch = txn.batch();
        for (final work in round.ids) {
          batch.insert('daily_pick', {
            'account_id': accountId,
            'artwork_id': work,
            'day': round.day,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      } else {
        await txn.rawDelete(
          '''DELETE FROM library_round WHERE account_id=? AND daily=0
          AND id NOT IN (SELECT id FROM library_round WHERE account_id=? AND daily=0 ORDER BY id DESC LIMIT 50)''',
          [accountId, accountId],
        );
      }
      return id;
    });
    round.savedId = saved;
    return saved;
  }

  Future<void> saveCursor(int id, int offset) async {
    final db = await BookmarkLibraryStore._database;
    await db.update(
      'library_round',
      {'cursor': offset},
      where: 'account_id=? AND id=?',
      whereArgs: [accountId, id],
    );
  }

  Future<void> clearRounds(String scope) async {
    await (await BookmarkLibraryStore._database).delete(
      'library_round',
      where: 'account_id=? AND scope=?',
      whereArgs: [accountId, scope],
    );
  }

  Future<LibraryRound> makeRound(
    List<int> ids,
    ShuffleStyle style, {
    int avoidDays = 0,
    int? dailySize,
    Map<int, int> views = const {},
    DateTime? now,
    List<int> previous = const [],
    BookmarkVisibility? visibility,
  }) async {
    final date = now ?? DateTime.now();
    final db = await BookmarkLibraryStore._database;
    final recent = <int, int>{};
    if (dailySize != null) {
      final rows = await db.query(
        'daily_pick',
        where: 'account_id=? AND day BETWEEN ? AND ?',
        whereArgs: [accountId, _localDay(date) - 7, _localDay(date)],
      );
      for (final row in rows) {
        recent[row['artwork_id'] as int] = row['day'] as int;
      }
      for (final id in previous) {
        recent[id] = _localDay(date) + 1;
      }
    }
    final needTags = style == ShuffleStyle.topics;
    final needRows =
        needTags ||
        style == ShuffleStyle.authors ||
        style == ShuffleStyle.older;
    if (needRows) await _ensureSearchColumns(db);
    final rows = needRows
        ? await db.rawQuery(
            '''SELECT artwork_id,author_id,position
       ${needTags ? ',tag_labels,tag_pairs' : ''} FROM bookmark_index WHERE account_id=?
       AND visibility IN ('public','private') ${visibility == null ? '' : 'AND visibility=?'}''',
            [accountId, if (visibility != null) visibility.name],
          )
        : <Map<String, Object?>>[];
    final order = await compute(_shuffleLibrary, (
      ids: ids,
      style: style,
      views: views,
      rows: rows,
      cutoff: avoidDays == 0
          ? null
          : date.subtract(Duration(days: avoidDays)).millisecondsSinceEpoch,
      recent: recent,
      groups: needTags ? await customAliases() : <List<String>>[],
    ));
    final label = style.label + (avoidDays == 0 ? '' : ' · 排除近 $avoidDays 天');
    return LibraryRound(
      dailySize == null ? label : '每日重温 · $label',
      dailySize == null ? order : order.take(dailySize).toList(),
      daily: dailySize != null,
      date: date,
    );
  }
}

List<int> _shuffleLibrary(
  ({
    List<int> ids,
    ShuffleStyle style,
    Map<int, int> views,
    List<Map<String, Object?>> rows,
    int? cutoff,
    Map<int, int> recent,
    List<List<String>> groups,
  })
  data,
) {
  final ids =
      data.ids
          .toSet()
          .where(
            (id) => data.cutoff == null || (data.views[id] ?? 0) < data.cutoff!,
          )
          .toList()
        ..shuffle();
  final meta = {for (final row in data.rows) row['artwork_id'] as int: row};
  final style = data.style;
  if (style == ShuffleStyle.older || style == ShuffleStyle.rested) {
    // Randomize within age bands; missing history is unknown, never proof of a view.
    final key = <int, int>{};
    if (style == ShuffleStyle.rested) {
      for (final id in ids) {
        key[id] = (data.views[id] ?? 0) ~/ Duration.millisecondsPerDay;
      }
    } else {
      for (final id in ids) {
        key[id] = -((meta[id]?['position'] as int?) ?? -2147483648);
      }
    }
    final bands = <int, List<int>>{};
    for (final id in ids) {
      (bands[key[id]!] ??= []).add(id);
    }
    final ordered = [
      for (final k in (bands.keys.toList()..sort())) ...bands[k]!,
    ];
    final size = max(1, ids.length ~/ 10);
    ids.clear();
    for (var i = 0; i < ordered.length; i += size) {
      ids.addAll(ordered.sublist(i, min(i + size, ordered.length))..shuffle());
    }
  } else if (style == ShuffleStyle.authors || style == ShuffleStyle.topics) {
    final byAuthor = style == ShuffleStyle.authors;
    final lex = byAuthor
        ? const TagLexicon()
        : TagLexicon(learnTagLinks(data.rows, data.groups));
    final generic = [
      'R-18',
      'R-18G',
      '漫画',
      'オリジナル',
      '原创',
      'イラスト',
      'original',
      'illustration',
      'AI生成',
    ].map(lex.resolve).toSet();
    final cache = <String, String>{};
    final keys = <int, Set<String>>{};
    for (final id in ids) {
      final row = meta[id];
      keys[id] = byAuthor
          ? {if (row?['author_id'] != null) '${row!["author_id"]}'}
          : (row?['tag_labels'] as String? ?? '')
                .split('\n')
                .map((s) => cache.putIfAbsent(s, () => lex.resolve(s)))
                .where((s) => s.isNotEmpty && !generic.contains(s))
                .toSet();
    }
    // Sample a bounded window instead of comparing every pair in a large library.
    for (int i = 1; i < ids.length; i++) {
      int best = i, low = 1 << 30;
      for (int j = i; j < min(ids.length, i + 24); j++) {
        final tags = keys[ids[j]]!;
        int penalty = 0;
        for (int d = 1; d <= min(i, 3); d++) {
          final previous = keys[ids[i - d]]!;
          penalty +=
              tags.where(previous.contains).length * (d == 1 ? 8 : 4 - d);
        }
        if (penalty < low) {
          low = penalty;
          best = j;
        }
        if (low == 0) break;
      }
      final swap = ids[i];
      ids[i] = ids[best];
      ids[best] = swap;
    }
  }
  if (data.recent.isEmpty) return ids;
  final buckets = <int, List<int>>{};
  for (final id in ids) {
    (buckets[data.recent[id] ?? -1] ??= []).add(id);
  }
  return [for (final day in (buckets.keys.toList()..sort())) ...buckets[day]!];
}
