import 'dart:typed_data';
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:pixez/models/illust.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/page/search/search_order.dart';
import 'package:sqflite/sqflite.dart';

part 'library_backup.dart';
part 'rediscovery.dart';
part 'collection_insights.dart';
part 'assisted_filing.dart';

enum BookmarkVisibility { public, private }

const unfiledFolder = ':unfiled:';

enum FolderSort {
  original('默认顺序', 'f.rowid'),
  reverse('默认倒序', 'f.rowid DESC'),
  saved('收藏顺序', 'MIN(b.position) IS NULL, MIN(b.position), f.rowid'),
  published('最新发布', 'MAX(b.published_ms) DESC, f.rowid'),
  popular('收藏数最多', 'MAX(b.likes) DESC, f.rowid'),
  pages('页数最多', 'MAX(b.pages) DESC, f.rowid');

  const FolderSort(this.label, this.sql);
  final String label, sql;
}

enum BookmarkSearchMode { artworks, authors }

typedef BookmarkPageCursor = ({String? nextUrl, bool complete});
typedef BookmarkFolder = ({String id, String name});
typedef BookmarkAuthor = ({int id, String name, String account});

Map<String, Object?> _searchColumns(Illusts artwork) {
  final labels = [
    for (final tag in artwork.tags) ...[
      tag.name,
      if (tag.translatedName case final name?) name,
    ],
  ].join('\n');
  return {
    'published_ms': DateTime.tryParse(artwork.createDate)
        ?.millisecondsSinceEpoch,
    'likes': artwork.totalBookmarks,
    'pages': artwork.pageCount,
    'search_text': '${artwork.title}\n$labels'.toLowerCase(),
    'tag_labels': labels,
    'tag_pairs': jsonEncode([
      for (final t in artwork.tags)
        if (t.translatedName?.trim().isNotEmpty == true)
          [t.name, t.translatedName],
    ]),
    'author_id': artwork.user.id,
    'author_name': artwork.user.name,
    'author_account': artwork.user.account,
    'author_text': '${artwork.user.name}\n${artwork.user.account}'
        .toLowerCase(),
  };
}

List<Map<String, Object?>> _searchColumnsFromJson(List<String> artworks) => [
  for (final artwork in artworks)
    _searchColumns(
      Illusts.fromJson(jsonDecode(artwork) as Map<String, dynamic>),
    ),
];

List<String> _suggestionTerms(String term) => [
  term,
  if (term.length >= 2)
    ...aliasSuggestions(term).where((name) => name != tagAliases(term).first),
];

List<String> _rankTags(
  ({List<(int, String)> labels, String term, List<String> aliases, int limit})
  input,
) {
  final matches = <String, String>{};
  final aliases = input.aliases.map((name) => name.toLowerCase()).toSet();
  if (aliases.contains('girlsbandcry')) aliases.add('girls band cry');
  final counts = <String, int>{};
  final last = <String, int>{};
  for (final (id, labelList) in input.labels) {
    for (final rawLabel in labelList.split('\n')) {
      final label = rawLabel.trim();
      final key = label.toLowerCase();
      if (!aliases.any(key.contains) || last[key] == id) continue;
      last[key] = id;
      matches.putIfAbsent(key, () => label);
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }
  final keys = matches.keys.toList();
  keys.sort((a, b) {
    if (a == b) return 0;
    if (a == input.term) return -1;
    if (b == input.term) return 1;
    final aPrefix = a.startsWith(input.term);
    final bPrefix = b.startsWith(input.term);
    if (aPrefix != bPrefix) return aPrefix ? -1 : 1;
    final frequency = counts[b]!.compareTo(counts[a]!);
    if (frequency != 0) return frequency;
    final length = a.length.compareTo(b.length);
    return length == 0 ? a.compareTo(b) : length;
  });
  return [for (final key in keys.take(input.limit)) matches[key]!];
}

/// Local library data belongs to a Pixiv account, independent of cloud sync.
class BookmarkLibraryStore {
  BookmarkLibraryStore(this.accountId);

  final int accountId;
  static final _revision = <int, int>{};
  int get revision => _revision[accountId] ?? 0;
  void _changed() {
    _revision[accountId] = revision + 1;
  }

  static final Random _random = Random.secure();
  static final Future<Database> _database = _open();
  static final _searchBackfills = <int, Future<void>>{};
  static const _historyLimit = 30;
  static const _createSearchHistory = '''
    CREATE TABLE bookmark_search_history (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL,
      mode TEXT NOT NULL,
      query TEXT NOT NULL,
      query_key TEXT NOT NULL,
      UNIQUE (account_id, mode, query_key)
    )
  ''';

  static Future<void> _folderDisplay(Database db) async {
    for (final table in ['bookmark_folder', 'saved_folder']) {
      await db.execute('ALTER TABLE $table ADD COLUMN cover_id INTEGER');
      await db.execute(
        "ALTER TABLE $table ADD COLUMN sort_name TEXT NOT NULL DEFAULT 'original'",
      );
    }
    for (final field in ['published_ms', 'likes', 'pages']) {
      await db.execute('ALTER TABLE bookmark_index ADD COLUMN $field INTEGER');
    }
    await db.execute(
      'CREATE INDEX folder_by_work ON bookmark_folder_item(account_id,artwork_id,folder_id)',
    );
  }

  // Positive cover IDs refer to folder works. Negative IDs are local thumbnails.
  static const _createPictures = '''CREATE TABLE folder_picture (
    id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL, picture BLOB NOT NULL
  )''';

  static Future<Database> _open() async {
    return openDatabase(
      path.join(await getDatabasesPath(), 'bookmark_library.db'),
      version: 9,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 9) await _createRounds(db);
        if (oldVersion < 8) await db.execute(_createPictures);
        if (oldVersion < 6) await db.execute(_createAliases);
        if (oldVersion < 5) await _createHistory(db);
        if (oldVersion < 7) await _folderDisplay(db);
        if (oldVersion < 4) {
          await db.execute("ALTER TABLE bookmark_folder ADD COLUMN rule TEXT");
          await db.execute(
            "ALTER TABLE bookmark_index ADD COLUMN tag_pairs TEXT",
          );
        }
        if (oldVersion < 2)
          await db.execute(
            'ALTER TABLE bookmark_index ADD COLUMN search_text TEXT',
          );
        if (oldVersion < 3) {
          final batch = db.batch();
          for (final column in [
            'tag_labels TEXT',
            'author_id INTEGER',
            'author_name TEXT',
            'author_account TEXT',
            'author_text TEXT',
          ]) {
            batch.execute('ALTER TABLE bookmark_index ADD COLUMN $column');
          }
          batch.execute(_createSearchHistory);
          await batch.commit(noResult: true);
        }
      },
      onCreate: (db, version) async {
        await _createRounds(db);
        await db.execute(_createPictures);
        await db.execute(_createAliases);
        await _createHistory(db);
        final batch = db.batch();
        batch.execute('''
          CREATE TABLE bookmark_index (
            account_id INTEGER NOT NULL,
            visibility TEXT NOT NULL,
            artwork_id INTEGER NOT NULL,
            position INTEGER NOT NULL,
            artwork_json TEXT,
            search_text TEXT,
            tag_labels TEXT,
            tag_pairs TEXT,
            author_id INTEGER,
            author_name TEXT,
            author_account TEXT,
            author_text TEXT,
            PRIMARY KEY (account_id, visibility, artwork_id),
            UNIQUE (account_id, visibility, position)
          )
        ''');
        batch.execute('''
          CREATE TABLE bookmark_cursor (
            account_id INTEGER NOT NULL,
            visibility TEXT NOT NULL,
            next_url TEXT,
            position INTEGER NOT NULL,
            PRIMARY KEY (account_id, visibility)
          )
        ''');
        batch.execute('''
          CREATE TABLE bookmark_folder (
            account_id INTEGER NOT NULL,
            folder_id TEXT NOT NULL,
            name TEXT NOT NULL,
            rule TEXT,
            position INTEGER NOT NULL,
            PRIMARY KEY (account_id, folder_id)
          )
        ''');
        batch.execute('''
          CREATE TABLE bookmark_folder_item (
            account_id INTEGER NOT NULL,
            folder_id TEXT NOT NULL,
            artwork_id INTEGER NOT NULL,
            PRIMARY KEY (account_id, folder_id, artwork_id),
            FOREIGN KEY (account_id, folder_id)
              REFERENCES bookmark_folder (account_id, folder_id)
              ON DELETE CASCADE
          )
        ''');
        batch.execute(_createSearchHistory);
        await batch.commit(noResult: true);
        await _folderDisplay(db);
      },
    );
  }

  Future<Map<String, Object?>?> _cursorRow(
    DatabaseExecutor db,
    BookmarkVisibility visibility, {
    bool refresh = false,
  }) async {
    final rows = await db.query(
      'bookmark_cursor',
      where: 'account_id = ? AND visibility = ?',
      whereArgs: [accountId, _scope(visibility, refresh)],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single;
  }

  String _scope(BookmarkVisibility visibility, bool refresh) =>
      refresh ? '${visibility.name}:refresh' : visibility.name;

  Future<BookmarkPageCursor> cursor(
    BookmarkVisibility visibility, {
    bool refresh = false,
  }) async {
    final row = await _cursorRow(await _database, visibility, refresh: refresh);
    final nextUrl = row?['next_url'] as String?;
    return (nextUrl: nextUrl, complete: row != null && nextUrl == null);
  }

  /// Commits artwork order and the resume cursor together. If another caller
  /// already saved this page, leave the newer state intact.
  Future<bool> savePage({
    required BookmarkVisibility visibility,
    required String? requestedUrl,
    required String? nextUrl,
    required List<Illusts> artworks,
    bool refresh = false,
  }) async {
    if (nextUrl != null && nextUrl == requestedUrl) {
      throw StateError('Pixiv returned the same bookmark page cursor.');
    }
    final db = await _database;
    return db.transaction((txn) async {
      final row = await _cursorRow(txn, visibility, refresh: refresh);
      if (row?['next_url'] != requestedUrl ||
          (row != null && requestedUrl == null)) {
        return false;
      }
      var position = (row?['position'] as int?) ?? 0;
      final batch = txn.batch();
      final scope = _scope(visibility, refresh);
      for (final artwork in artworks) {
        batch.insert('bookmark_index', {
          'account_id': accountId,
          'visibility': scope,
          'artwork_id': artwork.id,
          'position': position++,
          'artwork_json': jsonEncode(artwork.toJson()),
          ..._searchColumns(artwork),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      batch.insert('bookmark_cursor', {
        'account_id': accountId,
        'visibility': scope,
        'next_url': nextUrl,
        'position': position,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (refresh && nextUrl == null) {
        // Swap the complete replacement in one transaction. An interrupted
        // refresh leaves the previous index available and the scan resumable.
        for (final table in ['bookmark_index', 'bookmark_cursor']) {
          batch.delete(
            table,
            where: 'account_id = ? AND visibility = ?',
            whereArgs: [accountId, visibility.name],
          );
          batch.update(
            table,
            {'visibility': visibility.name},
            where: 'account_id = ? AND visibility = ?',
            whereArgs: [accountId, scope],
          );
        }
      }
      await batch.commit(noResult: true);
      if (!refresh || nextUrl == null) _changed();
      return true;
    });
  }

  Future<List<Map<String, Object?>>> recommendationRows() async {
    final db = await _database;
    await _ensureSearchColumns(db);
    return db.rawQuery(
      '''
      SELECT artwork_id,author_id,tag_labels,tag_pairs,visibility
      FROM bookmark_index WHERE account_id=? AND visibility IN ('public','private')
      AND author_id IS NOT NULL ORDER BY visibility, position
    ''',
      [accountId],
    );
  }

  Future<Map<int, Illusts>> cachedArtworks(List<int> ids) async {
    if (ids.isEmpty) return {};
    final db = await _database;
    final rows = await db.query(
      'bookmark_index',
      columns: ['artwork_id', 'artwork_json'],
      where:
          "account_id = ? AND visibility IN ('public', 'private') AND artwork_json IS NOT NULL "
          'AND artwork_id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: [accountId, ...ids],
    );
    return {
      for (final row in rows)
        (row['artwork_id'] as int): Illusts.fromJson(
          jsonDecode(row['artwork_json'] as String) as Map<String, dynamic>,
        ),
    };
  }

  /// Recent bookmarks are inserted ahead of the existing index. The saved
  /// cursor and its next position still belong to the older scan.
  Future<void> prependArtworks(
    BookmarkVisibility visibility,
    List<Illusts> artworks,
  ) async {
    if (artworks.isEmpty) return;
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        '''
        SELECT MIN(position) FROM bookmark_index
        WHERE account_id = ? AND visibility = ?
      ''',
        [accountId, visibility.name],
      );
      var position = (rows.single.values.single as int? ?? 0) - artworks.length;
      final batch = txn.batch();
      for (final artwork in artworks) {
        batch.insert('bookmark_index', {
          'account_id': accountId,
          'visibility': visibility.name,
          'artwork_id': artwork.id,
          'position': position++,
          'artwork_json': jsonEncode(artwork.toJson()),
          ..._searchColumns(artwork),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await batch.commit(noResult: true);
    });
    _changed();
  }

  /// The offset counts unique entries, even when upstream pages overlapped.
  Future<List<int>> artworkIds(
    BookmarkVisibility visibility, {
    int? offset,
    int? limit,
  }) async {
    final db = await _database;
    final rows = await db.query(
      'bookmark_index',
      columns: ['artwork_id'],
      where: 'account_id = ? AND visibility = ?',
      whereArgs: [accountId, visibility.name],
      orderBy: 'position',
      offset: offset,
      limit: limit,
    );
    return rows.map((row) => row['artwork_id'] as int).toList();
  }

  static const _createAliases =
      'CREATE TABLE custom_aliases(account_id INTEGER PRIMARY KEY, groups_json TEXT NOT NULL)';
  Future<List<List<String>>> customAliases([DatabaseExecutor? executor]) async {
    final db = executor ?? await _database;
    final rows = await db.query(
      'custom_aliases',
      where: 'account_id=?',
      whereArgs: [accountId],
    );
    if (rows.isEmpty) return [];
    return validateAliases(jsonDecode(rows.single['groups_json'] as String));
  }

  static List<List<String>> validateAliases(Object? value) {
    if (value is! List) throw const FormatException('词典格式错误');
    final result = <List<String>>[];
    final used = <String>{};
    for (final row in value) {
      if (row is! List || row.any((v) => v is! String))
        throw const FormatException('标签格式错误');
      final names = row.cast<String>().map((s) => s.trim()).toSet().toList();
      if (names.length < 2 || names.length > 10)
        throw const FormatException('每组需要 2 至 10 个不同写法');
      final keys = <String>{};
      for (final name in names) {
        final key = tagKey(name);
        if (key.isEmpty ||
            name.length > 64 ||
            RegExp(r'[\s(),，]|^[+#＃-]').hasMatch(name) ||
            ['OR', 'AND'].contains(name.toUpperCase()))
          throw const FormatException('请使用单个标签，不含空格、括号或搜索运算符');
        if (used.contains(key)) throw FormatException('「$name」已在另一组中');
        keys.add(key);
      }
      used.addAll(keys);
      result.add(names);
    }
    return result;
  }

  Future<void> saveAliases(List<List<String>> groups) async {
    final checked = validateAliases(groups);
    await (await _database).insert('custom_aliases', {
      'account_id': accountId,
      'groups_json': jsonEncode(checked),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
    scheduleBackup();
  }

  static (int, int, Future<TagLexicon>)? _dictionary;
  Future<TagLexicon> dictionary() async {
    final current = _dictionary;
    final rev = revision;
    if (current != null && current.$1 == accountId && current.$2 == rev)
      return current.$3;
    final task = recommendationRows().then(
      (rows) async => compute(_buildDictionary, (
        rows: rows,
        groups: await customAliases(),
      )),
    );
    _dictionary = (accountId, rev, task);
    try {
      return await task;
    } catch (_) {
      if (_dictionary?.$3 == task) _dictionary = null;
      return const TagLexicon();
    }
  }

  /// Narrow the ordered query result before pagination or shuffle. Read only
  /// indexed columns; no work JSON or images need to be decoded.
  Future<List<int>> filteredArtworkIds(
    String input,
    SearchFilters filters, {
    String? folderId,
    int? authorId,
  }) async {
    if (!filters.valid) throw const FormatException('Invalid search range');
    final db = await _database;
    final List<int> ids;
    if (authorId != null) {
      ids = await authorArtworkIds(authorId, folderId: folderId);
    } else if (input.trim().isNotEmpty) {
      ids = await searchArtworkIds(input, folderId: folderId);
    } else {
      if (!filters.active) return [];
      await _refreshRule(folderId);
      ids = await _artworkIdsMatching(db, folderId, '1', []);
    }
    if (!filters.active || ids.isEmpty) return ids;
    await _ensureSearchColumns(db);
    final conditions = <String>[];
    final args = <int>[];
    void bound(String clause, int value) {
      conditions.add('AND $clause ?');
      args.add(value);
    }

    if (filters.minPages > 0) bound('pages >=', filters.minPages);
    if (filters.maxPages > 0) bound('pages <=', filters.maxPages);
    if (filters.minBookmarks > 0) bound('likes >=', filters.minBookmarks);
    if (filters.maxBookmarks > 0) bound('likes <=', filters.maxBookmarks);
    if (filters.start != null)
      bound('published_ms >=', filters.start!.millisecondsSinceEpoch);
    if (filters.end != null)
      bound('published_ms <', filters.until!.millisecondsSinceEpoch);
    final tags = filters.excludedTags.isNotEmpty;
    final lex = tags ? await dictionary() : const TagLexicon();
    final accepted = <int>{};
    final labels = <(int, String)>[];
    for (int offset = 0; offset < ids.length; offset += 700) {
      final chunk = ids.sublist(offset, min(offset + 700, ids.length));
      final rows = await db.rawQuery(
        '''
        SELECT artwork_id ${tags ? ', tag_labels' : ''} FROM bookmark_index
        WHERE account_id=? AND visibility IN ('public','private')
        AND artwork_id IN (${List.filled(chunk.length, '?').join(',')})
        ${conditions.join(' ')}
      ''',
        [accountId, ...chunk, ...args],
      );
      for (final row in rows) {
        final id = row['artwork_id'] as int;
        accepted.add(id);
        if (tags) labels.add((id, row['tag_labels'] as String? ?? ''));
      }
    }
    if (tags)
      accepted.removeAll(
        await compute(_excludedArtworkIds, (
          labels: labels,
          blocked: filters.excludedTags.map(lex.resolve).toSet(),
          links: lex.links,
        )),
      );
    return ids.where(accepted.contains).toList();
  }

  Future<List<int>> searchArtworkIds(String input, {String? folderId}) async {
    await _refreshRule(folderId);
    final query = input.trim();
    if (query.isEmpty) return [];
    final db = await _database;
    final artworkId = _pixivIdFromSearch(query, 'artworks');
    if (artworkId != null) {
      if (folderId == unfiledFolder)
        return _artworkIdsMatching(db, folderId, "b.artwork_id=?", [artworkId]);
      final rows = folderId == null
          ? await db.rawQuery(
              '''
              SELECT artwork_id FROM bookmark_index
              WHERE account_id = ? AND artwork_id = ? AND visibility IN ('public', 'private')
              UNION SELECT artwork_id FROM bookmark_folder_item
              WHERE account_id = ? AND artwork_id = ?
            ''',
              [accountId, artworkId, accountId, artworkId],
            )
          : await db.query(
              'bookmark_folder_item',
              columns: ['artwork_id'],
              where: 'account_id = ? AND folder_id = ? AND artwork_id = ?',
              whereArgs: [accountId, folderId, artworkId],
            );
      return rows.map((row) => row['artwork_id'] as int).toList();
    }

    await _ensureSearchColumns(db);
    final rule = TagQuery.parse(query);
    if (rule.groups.isNotEmpty) {
      final matches = await _matchingTags(db, query);
      if (folderId == null || matches.isEmpty) return matches;
      final ids = matches.toSet();
      return (await folderArtworkIds(folderId)).where(ids.contains).toList();
    }
    final (match, terms) = rule.sql('b.search_text', await dictionary());
    return _artworkIdsMatching(db, folderId, match, terms);
  }

  Future<List<int>> authorArtworkIds(int authorId, {String? folderId}) async {
    await _refreshRule(folderId);
    final db = await _database;
    await _ensureSearchColumns(db);
    return _artworkIdsMatching(db, folderId, 'b.author_id = ?', [authorId]);
  }

  Future<List<BookmarkAuthor>> searchAuthors(
    String input, {
    String? folderId,
  }) async {
    await _refreshRule(folderId);
    final query = input.trim();
    if (query.isEmpty || query == '@') return [];
    final authorId = _pixivIdFromSearch(query, 'users');
    final (match, args) = authorId == null
        ? _keywordMatch(
            query.replaceFirst(RegExp(r'^@'), '').trim(),
            'b.author_text',
          )
        : ('b.author_id = ?', <Object>[authorId]);
    final db = await _database;
    await _ensureSearchColumns(db);
    final rows = await db.rawQuery(
      '''
      SELECT b.author_id, b.author_name, b.author_account, MIN(b.position)
      FROM bookmark_index b
      WHERE b.account_id = ? AND b.visibility IN ('public', 'private')
        AND b.author_id IS NOT NULL AND $match
        ${_searchFolderFilter(folderId)}
      GROUP BY b.author_id
      ORDER BY b.author_name COLLATE NOCASE, b.author_id
      ''',
      [
        accountId,
        ...args,
        if (folderId != null && folderId != unfiledFolder) folderId,
      ],
    );
    final authors = <BookmarkAuthor>[
      for (final row in rows)
        (
          id: row['author_id'] as int,
          name: row['author_name'] as String,
          account: row['author_account'] as String,
        ),
    ];
    if (authorId != null || authors.length < 2) return authors;
    final handle = query.startsWith('@');
    final term = query.replaceFirst(RegExp(r'^@'), '').trim().toLowerCase();
    int relevance(BookmarkAuthor author) {
      final name = author.name.toLowerCase();
      final account = author.account.toLowerCase();
      final first = handle ? account : name;
      final second = handle ? name : account;
      if (first == term) return 0;
      if (second == term) return 1;
      if (first.startsWith(term)) return 2;
      if (second.startsWith(term)) return 3;
      return 4;
    }

    // Keep the database's name and ID order within each match tier.
    final tiers = List.generate(5, (_) => <BookmarkAuthor>[]);
    for (final author in authors) {
      tiers[relevance(author)].add(author);
    }
    return tiers.expand((tier) => tier).toList();
  }

  Future<List<String>> suggestTags(
    String input, {
    String? folderId,
    int limit = 8,
  }) async {
    await _refreshRule(folderId);
    final query = input.trim();
    if (query.isEmpty || _pixivIdFromSearch(query, 'artworks') != null)
      return [];
    final term = query.split(RegExp(r'\s+')).last.toLowerCase();
    final lexicon = await dictionary();
    final suggestions = {
      ..._suggestionTerms(term),
      ...lexicon.suggest(term),
    }.toList();
    final (match, args) = TagQuery(
      suggestions,
      TagMode.any,
    ).sql('b.search_text', lexicon, true);
    final db = await _database;
    await _ensureSearchColumns(db);
    final rows = await db.rawQuery(
      '''
      SELECT b.artwork_id,b.tag_labels
      FROM bookmark_index b
      WHERE b.account_id = ? AND b.visibility IN ('public', 'private')
        AND b.tag_labels IS NOT NULL AND $match
        ${_searchFolderFilter(folderId)}
        ORDER BY b.artwork_id
      ''',
      [
        accountId,
        ...args,
        if (folderId != null && folderId != unfiledFolder) folderId,
      ],
    );
    if (rows.isEmpty) return [];
    return compute(_rankTags, (
      limit: limit,
      labels: rows
          .map((row) => (row['artwork_id'] as int, row['tag_labels'] as String))
          .toList(),
      term: term,
      aliases: suggestions
          .expand(
            (name) => lexicon.links.containsKey(tagKey(name))
                ? lexicon.aliases(name)
                : tagAliases(name),
          )
          .toList(),
    ));
  }

  static const _unfiledFilter = '''AND NOT EXISTS (
    SELECT 1 FROM bookmark_folder_item i JOIN bookmark_folder m USING(account_id,folder_id)
    WHERE i.account_id=b.account_id AND i.artwork_id=b.artwork_id AND m.rule IS NULL)''';

  String _searchFolderFilter(String? folderId) => folderId == unfiledFolder
      ? _unfiledFilter
      : folderId == null
      ? ''
      : '''
        AND EXISTS (
          SELECT 1 FROM bookmark_folder_item f
          WHERE f.account_id = b.account_id AND f.artwork_id = b.artwork_id AND f.folder_id = ?
        )
        ''';

  (String, List<String>) _keywordMatch(String query, String column) {
    final terms = query.toLowerCase().split(RegExp(r'\s+')).toSet().toList();
    return (
      List.filled(terms.length, 'instr($column, ?) > 0').join(' AND '),
      terms,
    );
  }

  Future<List<int>> _artworkIdsMatching(
    Database db,
    String? folderId,
    String match,
    List<Object> terms,
  ) async {
    final rows = folderId == null || folderId == unfiledFolder
        ? await db.rawQuery(
            '''
            SELECT b.artwork_id FROM bookmark_index b
            WHERE b.account_id = ? AND b.visibility IN ('public', 'private') AND $match ${_searchFolderFilter(folderId)}
            GROUP BY b.artwork_id
            ORDER BY MIN(b.position), b.artwork_id DESC
          ''',
            [accountId, ...terms],
          )
        : await db.rawQuery(
            '''
            SELECT f.artwork_id FROM bookmark_folder_item f
            WHERE f.account_id = ? AND f.folder_id = ? AND EXISTS (
              SELECT 1 FROM bookmark_index b
              WHERE b.account_id = f.account_id AND b.artwork_id = f.artwork_id
              AND b.visibility IN ('public', 'private') AND $match
            ) ORDER BY f.rowid
          ''',
            [accountId, folderId, ...terms],
          );
    return rows.map((row) => row['artwork_id'] as int).toList();
  }

  int? _pixivIdFromSearch(String input, String kind) {
    if (RegExp(r'^\d+$').hasMatch(input)) return int.tryParse(input);
    final url = Uri.tryParse(input.contains('://') ? input : 'https://$input');
    if (url == null ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        (url.host != 'pixiv.net' && url.host != 'www.pixiv.net'))
      return null;
    final segments = url.pathSegments;
    if (segments.length >= 2 && segments[segments.length - 2] == kind) {
      return int.tryParse(segments.last);
    }
    if (kind == 'artworks' && url.path == '/member_illust.php')
      return int.tryParse(url.queryParameters['illust_id'] ?? '');
    if (kind == 'users' && url.path == '/member.php')
      return int.tryParse(url.queryParameters['id'] ?? '');
    return null;
  }

  Future<void> _ensureSearchColumns(Database db) {
    return _searchBackfills.putIfAbsent(accountId, () async {
      try {
        await _backfillSearchColumns(db);
      } catch (_) {
        _searchBackfills.remove(accountId);
        rethrow;
      }
    });
  }

  /// Existing installations already have the artwork JSON. Fill only the
  /// missing search fields, keeping the existing rows and cursors.
  Future<void> _backfillSearchColumns(Database db) async {
    var lastRow = 0;
    while (true) {
      final rows = await db.rawQuery(
        '''
        SELECT rowid, artwork_id, artwork_json FROM bookmark_index
        WHERE account_id = ? AND rowid > ? AND (author_id IS NULL OR tag_pairs IS NULL OR pages IS NULL) AND artwork_json IS NOT NULL
        ORDER BY rowid LIMIT 512
      ''',
        [accountId, lastRow],
      );
      if (rows.isEmpty) return;
      lastRow = rows.last['rowid'] as int;
      final columns = await compute(
        _searchColumnsFromJson,
        rows.map((row) => row['artwork_json'] as String).toList(),
      );
      final batch = db.batch();
      for (final (index, row) in rows.indexed) {
        batch.update(
          'bookmark_index',
          columns[index],
          where: 'account_id = ? AND rowid = ? AND (author_id IS NULL OR tag_pairs IS NULL OR pages IS NULL) AND artwork_id = ?',
          whereArgs: [accountId, row['rowid'], row['artwork_id']],
        );
      }
      await batch.commit(noResult: true);
    }
  }

  Future<List<String>> searchHistory(BookmarkSearchMode mode) async {
    final db = await _database;
    final rows = await db.query(
      'bookmark_search_history',
      columns: ['query'],
      where: 'account_id = ? AND mode = ?',
      whereArgs: [accountId, mode.name],
      orderBy: 'id DESC',
      limit: _historyLimit,
    );
    return rows.map((row) => row['query'] as String).toList();
  }

  Future<void> rememberSearch(BookmarkSearchMode mode, String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final db = await _database;
    await db.transaction((txn) async {
      await txn.insert('bookmark_search_history', {
        'account_id': accountId,
        'mode': mode.name,
        'query': trimmed,
        'query_key': trimmed.toLowerCase(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.rawDelete(
        '''
        DELETE FROM bookmark_search_history
        WHERE account_id = ? AND mode = ? AND id NOT IN (
          SELECT id FROM bookmark_search_history
          WHERE account_id = ? AND mode = ?
          ORDER BY id DESC LIMIT ?
        )
        ''',
        [accountId, mode.name, accountId, mode.name, _historyLimit],
      );
    });
  }

  Future<void> clearSearchHistory(BookmarkSearchMode mode) async {
    final db = await _database;
    await db.delete(
      'bookmark_search_history',
      where: 'account_id = ? AND mode = ?',
      whereArgs: [accountId, mode.name],
    );
  }

  Future<int> indexedCount(
    BookmarkVisibility visibility, {
    bool refresh = false,
  }) async {
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) FROM bookmark_index
      WHERE account_id = ? AND visibility = ?
    ''',
      [accountId, _scope(visibility, refresh)],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<Set<int>> indexedArtworkIds(
    BookmarkVisibility visibility,
    List<int> artworkIds,
  ) async {
    if (artworkIds.isEmpty) return {};
    final db = await _database;
    final rows = await db.query(
      'bookmark_index',
      columns: ['artwork_id'],
      where:
          'account_id = ? AND visibility = ? '
          'AND artwork_id IN (${List.filled(artworkIds.length, '?').join(',')})',
      whereArgs: [accountId, visibility.name, ...artworkIds],
    );
    return {for (final row in rows) row['artwork_id'] as int};
  }

  static Future<void> _createHistory(Database db) async {
    await db.execute('''CREATE TABLE folder_history(
      id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
      time_ms INTEGER NOT NULL, action TEXT NOT NULL)''');
    await db.execute('''CREATE TABLE saved_folder(
      snapshot INTEGER NOT NULL REFERENCES folder_history(id) ON DELETE CASCADE,
      folder_id TEXT NOT NULL,name TEXT NOT NULL,rule TEXT,position INTEGER NOT NULL,
      PRIMARY KEY(snapshot,folder_id))''');
    await db.execute('''CREATE TABLE saved_item(
      snapshot INTEGER NOT NULL REFERENCES folder_history(id) ON DELETE CASCADE,
      folder_id TEXT NOT NULL,artwork_id INTEGER NOT NULL)''');
    await db.execute(
      'CREATE INDEX saved_item_snapshot ON saved_item(snapshot)',
    );
  }

  // Snapshot manual membership in SQLite. Smart membership is derived from
  // the live index and must not roll back when a rule is restored.
  Future<void> _edit(
    String action,
    Future<void> Function(Transaction) apply,
  ) async {
    final db = await _database;
    await db.transaction((txn) async {
      final id = await txn.insert('folder_history', {
        'account_id': accountId,
        'time_ms': DateTime.now().millisecondsSinceEpoch,
        'action': action,
      });
      await txn.rawInsert(
        '''INSERT INTO saved_folder SELECT ?,folder_id,name,rule,position,cover_id,sort_name
        FROM bookmark_folder WHERE account_id=?''',
        [id, accountId],
      );
      await txn.rawInsert(
        '''INSERT INTO saved_item SELECT ?,i.folder_id,i.artwork_id
        FROM bookmark_folder_item i JOIN bookmark_folder f USING(account_id,folder_id)
        WHERE i.account_id=? AND f.rule IS NULL ORDER BY i.rowid''',
        [id, accountId],
      );
      await apply(txn);
      await txn.rawUpdate(
        '''UPDATE bookmark_folder SET cover_id=NULL WHERE account_id=? AND rule IS NULL AND cover_id>0
        AND NOT EXISTS (SELECT 1 FROM bookmark_folder_item i WHERE i.account_id=bookmark_folder.account_id AND i.folder_id=bookmark_folder.folder_id AND i.artwork_id=bookmark_folder.cover_id)''',
        [accountId],
      );
      await txn.rawDelete(
        '''DELETE FROM folder_history WHERE account_id=? AND id NOT IN
        (SELECT id FROM folder_history WHERE account_id=? ORDER BY id DESC LIMIT 10)''',
        [accountId, accountId],
      );
      // Keep images referenced by undo history, without copying blobs per edit.
      await txn.rawDelete(
        '''DELETE FROM folder_picture WHERE account_id=? AND id NOT IN (
        SELECT -cover_id FROM bookmark_folder WHERE account_id=? AND cover_id<0 UNION
        SELECT -s.cover_id FROM saved_folder s JOIN folder_history h ON h.id=s.snapshot
        WHERE h.account_id=? AND s.cover_id<0)''',
        [accountId, accountId, accountId],
      );
    });
    scheduleBackup();
  }

  Future<List<({int id, DateTime time, String action, int folders, int items})>>
  history() async {
    final rows = await (await _database).rawQuery(
      '''SELECT h.*,
      (SELECT COUNT(*) FROM saved_folder WHERE snapshot=h.id) AS folders,
      (SELECT COUNT(*) FROM saved_item WHERE snapshot=h.id) AS items
      FROM folder_history h WHERE h.account_id=? ORDER BY h.id DESC''',
      [accountId],
    );
    return [
      for (final r in rows)
        (
          id: r['id'] as int,
          time: DateTime.fromMillisecondsSinceEpoch(r['time_ms'] as int),
          action: r['action'] as String,
          folders: r['folders'] as int,
          items: r['items'] as int,
        ),
    ];
  }

  Future<void> restoreFolders(int id) async {
    await _edit('恢复历史版本', (txn) async {
      final exists = await txn.query(
        'folder_history',
        where: 'account_id=? AND id=?',
        whereArgs: [accountId, id],
      );
      if (exists.isEmpty) throw StateError('Unknown snapshot');
      for (final table in ['bookmark_folder_item', 'bookmark_folder']) {
        await txn.delete(table, where: 'account_id=?', whereArgs: [accountId]);
      }
      await txn.rawInsert(
        '''INSERT INTO bookmark_folder(account_id,folder_id,name,rule,position,cover_id,sort_name)
        SELECT ?,folder_id,name,rule,position,cover_id,sort_name FROM saved_folder WHERE snapshot=?''',
        [accountId, id],
      );
      await txn.rawInsert(
        '''INSERT INTO bookmark_folder_item(account_id,folder_id,artwork_id)
        SELECT ?,folder_id,artwork_id FROM saved_item WHERE snapshot=? ORDER BY rowid''',
        [accountId, id],
      );
    });
    _changed();
  }

  Future<void> deleteFolder(String id) async {
    await _edit('删除收藏夹', (txn) async {
      await txn.delete(
        'bookmark_folder_item',
        where: 'account_id=? AND folder_id=?',
        whereArgs: [accountId, id],
      );
      if (await txn.delete(
            'bookmark_folder',
            where: 'account_id=? AND folder_id=?',
            whereArgs: [accountId, id],
          ) !=
          1)
        throw StateError('Unknown folder');
    });
    _fresh.remove((accountId, id));
  }

  Future<String> createFolder(String name, {TagQuery? rule}) async {
    if (rule != null && rule.terms.isEmpty) throw ArgumentError('Empty rule');
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError.value(name, 'name');
    late String id;
    await _edit('新建收藏夹', (db) async {
      id = await _insertFolder(db, trimmed, rule: rule);
    });
    return id;
  }

  Future<String> _insertFolder(
    Transaction db,
    String name, {
    TagQuery? rule,
  }) async {
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await db.rawInsert(
      '''
      INSERT INTO bookmark_folder (account_id, folder_id, name, rule, position)
      SELECT ?, ?, ?, ?, COALESCE(MAX(position) + 1, 0)
      FROM bookmark_folder WHERE account_id = ?
    ''',
      [accountId, id, name, rule?.display, accountId],
    );
    return id;
  }

  Future<List<BookmarkFolder>> folders() async {
    final db = await _database;
    final rows = await db.query(
      'bookmark_folder',
      columns: ['folder_id', 'name'],
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'position, folder_id',
    );
    return rows
        .map(
          (row) =>
              (id: row['folder_id'] as String, name: row['name'] as String),
        )
        .toList();
  }

  Future<void> reorderFolders(List<String> orderedIds) async {
    await _edit('调整顺序', (txn) async {
      final rows = await txn.query(
        'bookmark_folder',
        columns: ['folder_id'],
        where: 'account_id = ?',
        whereArgs: [accountId],
        orderBy: 'position, folder_id',
      );
      final remaining = {for (final row in rows) row['folder_id'] as String};
      final order = [...orderedIds.where(remaining.remove), ...remaining];
      final batch = txn.batch();
      for (final (position, id) in order.indexed) {
        batch.update(
          'bookmark_folder',
          {'position': position},
          where: 'account_id = ? AND folder_id = ?',
          whereArgs: [accountId, id],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> renameFolder(String id, String name) async {
    if (name.trim().isEmpty) throw ArgumentError('Empty name');
    await _edit('重命名', (db) async {
      final count = await db.update(
        'bookmark_folder',
        {'name': name.trim()},
        where: 'account_id=? AND folder_id=? AND rule IS NULL',
        whereArgs: [accountId, id],
      );
      if (count != 1) throw StateError('Missing manual folder');
    });
  }

  Future<Map<String, ({int total, int selected})>> folderCounts(
    Iterable<int> ids,
  ) async {
    final db = await _database;
    final unique = ids.toSet().toList();
    return db.transaction((txn) async {
      final totals = await txn.rawQuery(
        '''
        SELECT folder_id,COUNT(*) n FROM bookmark_folder_item
        WHERE account_id=? GROUP BY folder_id''',
        [accountId],
      );
      final matched = <String, int>{};
      for (var i = 0; i < unique.length; i += 400) {
        final chunk = unique.skip(i).take(400).toList();
        final rows = await txn.rawQuery(
          '''
          SELECT folder_id,COUNT(*) n FROM bookmark_folder_item
          WHERE account_id=? AND artwork_id IN (${List.filled(chunk.length, '?').join(',')})
          GROUP BY folder_id''',
          [accountId, ...chunk],
        );
        for (final row in rows) {
          final id = row['folder_id'] as String;
          matched[id] = (matched[id] ?? 0) + (row['n'] as int);
        }
      }
      return {
        for (final row in totals)
          row['folder_id'] as String: (
            total: row['n'] as int,
            selected: matched[row['folder_id']] ?? 0,
          ),
      };
    });
  }

  Future<void> addToFolder(String folderId, Iterable<int> artworkIds) =>
      organize({folderId}, artworkIds);

  Future<void> organize(
    Set<String> targets,
    Iterable<int> artworkIds, {
    String? moveFrom,
  }) async {
    final ids = artworkIds.toSet();
    final destinations = targets.toSet();
    if (destinations.isEmpty || destinations.contains(moveFrom))
      throw ArgumentError('Invalid destination');
    await _edit(moveFrom == null ? '加入收藏夹' : '移动作品', (txn) async {
      final manual = await txn.query(
        'bookmark_folder',
        columns: ['folder_id'],
        where: 'account_id=? AND rule IS NULL',
        whereArgs: [accountId],
      );
      if (!manual.map((row) => row['folder_id']).toSet().containsAll({
        ...destinations,
        if (moveFrom != null) moveFrom,
      })) {
        throw StateError('Missing manual folder');
      }
      for (var i = 0; i < ids.length; i += 400) {
        final part = ids.skip(i).take(400).toList();
        final batch = txn.batch();
        for (final folder in destinations) {
          for (final id in part) {
            batch.insert('bookmark_folder_item', {
              'account_id': accountId,
              'folder_id': folder,
              'artwork_id': id,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
        if (moveFrom != null) {
          batch.rawDelete(
            'DELETE FROM bookmark_folder_item WHERE account_id=? AND folder_id=? AND artwork_id IN (${List.filled(part.length, '?').join(',')})',
            [accountId, moveFrom, ...part],
          );
        }
        await batch.commit(noResult: true);
      }
    });
  }

  Future<void> removeFromFolder(
    String folderId,
    Iterable<int> artworkIds,
  ) async {
    await _edit('移除作品', (db) async {
      final batch = db.batch();
      for (final id in artworkIds) {
        batch.delete(
          'bookmark_folder_item',
          where: 'account_id = ? AND folder_id = ? AND artwork_id = ?',
          whereArgs: [accountId, folderId, id],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<Map<String, String>> smartRules() async {
    final db = await _database;
    final rows = await db.query(
      'bookmark_folder',
      columns: ['folder_id', 'rule'],
      where: 'account_id = ? AND rule IS NOT NULL',
      whereArgs: [accountId],
    );
    return {
      for (final r in rows) r['folder_id'] as String: r['rule'] as String,
    };
  }

  Future<void> updateSmartFolder(String id, String name, TagQuery rule) async {
    if (name.trim().isEmpty || rule.terms.isEmpty)
      throw ArgumentError('Empty folder');
    await _edit('编辑智能收藏夹', (db) async {
      if (await db.update(
            'bookmark_folder',
            {'name': name.trim(), 'rule': rule.display},
            where: 'account_id = ? AND folder_id = ? AND rule IS NOT NULL',
            whereArgs: [accountId, id],
          ) !=
          1)
        throw StateError("Missing smart folder");
    });
    _fresh.remove((accountId, id));
  }

  static final _fresh = <(int, String), int>{};
  // Cache the derived membership so scoped search, authors and shuffle all
  // use the same snapshot. Manual folder membership is never rebuilt.
  // Group selections are exact tags. Share smart-folder matching so a title
  // cannot satisfy a group and large selections avoid SQLite variable limits.
  Future<List<int>> _matchingTags(Database db, String rule) async {
    final rows = await _tagRows(db);
    return compute(_matchSmart, (
      rule: rule,
      rows: rows,
      groups: await customAliases(),
    ));
  }

  Future<List<Map<String, Object?>>> _tagRows(Database db) async {
    return db.rawQuery(
      '''
      SELECT artwork_id, tag_labels, tag_pairs FROM bookmark_index
      WHERE account_id=? AND visibility IN ('public','private') AND tag_labels IS NOT NULL
      ORDER BY position, artwork_id DESC
    ''',
      [accountId],
    );
  }

  // Only held while editing. Learn aliases across the whole account, even
  // when the preview is restricted to one folder.
  Future<Discovery> discover({int? source}) async {
    final db = await _database;
    await _ensureSearchColumns(db);
    return compute(_discover, (
      source: source,
      rows: await _tagRows(db),
      aliases: await customAliases(),
      rules: source == null ? (await smartRules()).values.toList() : <String>[],
    ));
  }

  Future<TagPreviewIndex> previewIndex({String? folderId}) async {
    final db = await _database;
    await _ensureSearchColumns(db);
    final scope = folderId == null ? null : await folderArtworkIds(folderId);
    return compute(_buildPreview, (
      rows: await _tagRows(db),
      groups: await customAliases(),
      scope: scope,
    ));
  }

  Future<void> _refreshRule(String? id) async {
    if (id == null || _fresh[(accountId, id)] == revision) return;
    final rule = (await smartRules())[id];
    if (rule == null) return;
    final db = await _database;
    await _ensureSearchColumns(db);
    final before = revision;
    final ids = await _matchingTags(db, rule);
    await db.transaction((txn) async {
      final batch = txn.batch();
      batch.delete(
        'bookmark_folder_item',
        where: 'account_id=? AND folder_id=?',
        whereArgs: [accountId, id],
      );
      for (final artwork in ids) {
        batch.insert('bookmark_folder_item', {
          'account_id': accountId,
          'folder_id': id,
          'artwork_id': artwork,
        });
      }
      await batch.commit(noResult: true);
    });
    _fresh[(accountId, id)] = before;
  }

  Future<FolderSort> folderSort(String id) async {
    final rows = await (await _database).query(
      'bookmark_folder',
      columns: ['sort_name'],
      where: 'account_id=? AND folder_id=?',
      whereArgs: [accountId, id],
    );
    return FolderSort.values
            .where((v) => v.name == rows.firstOrNull?['sort_name'])
            .firstOrNull ??
        FolderSort.original;
  }

  Future<void> setFolderSort(String id, FolderSort sort) async {
    if (await (await _database).update(
          'bookmark_folder',
          {'sort_name': sort.name},
          where: 'account_id=? AND folder_id=?',
          whereArgs: [accountId, id],
        ) !=
        1)
      throw StateError('Unknown folder');
    scheduleBackup();
  }

  Future<void> setPicture(String folder, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > _maxPictureBytes)
      throw ArgumentError('Invalid thumbnail');
    await _edit('自定义封面', (txn) async {
      final picture = await txn.insert('folder_picture', {
        'account_id': accountId,
        'picture': bytes,
      });
      if (await txn.update(
            'bookmark_folder',
            {'cover_id': -picture},
            where: 'account_id=? AND folder_id=?',
            whereArgs: [accountId, folder],
          ) !=
          1)
        throw StateError('Missing folder');
    });
  }

  Future<Uint8List?> picture(int cover) async {
    if (cover >= 0) return null;
    final rows = await (await _database).query(
      'folder_picture',
      columns: ['picture'],
      where: 'account_id=? AND id=?',
      whereArgs: [accountId, -cover],
    );
    return rows.firstOrNull?['picture'] as Uint8List?;
  }

  Future<Map<int, List<BookmarkFolder>>> repeatedWorks([
    DatabaseExecutor? executor,
  ]) async {
    final db = executor ?? await _database;
    final rows = await db.rawQuery(
      '''
      WITH repeated AS (
        SELECT i.artwork_id FROM bookmark_folder_item i JOIN bookmark_folder f USING(account_id,folder_id)
        WHERE i.account_id=? AND f.rule IS NULL GROUP BY i.artwork_id HAVING COUNT(*)>1
      )
      SELECT i.artwork_id, f.folder_id, f.name FROM repeated r
      JOIN bookmark_folder_item i ON i.artwork_id=r.artwork_id
      JOIN bookmark_folder f ON f.account_id=i.account_id AND f.folder_id=i.folder_id
      WHERE i.account_id=? AND f.rule IS NULL ORDER BY i.artwork_id DESC,f.position,f.folder_id
    ''',
      [accountId, accountId],
    );
    final result = <int, List<BookmarkFolder>>{};
    for (final row in rows) {
      (result[row['artwork_id'] as int] ??= []).add((
        id: row['folder_id'] as String,
        name: row['name'] as String,
      ));
    }
    return result;
  }

  Future<void> resolveRepeated(
    Map<int, List<BookmarkFolder>> preview,
    Map<int, Set<String>> keep,
  ) async {
    if (keep.isEmpty) return;
    final choices = {for (final e in keep.entries) e.key: e.value.toSet()};
    await _edit('整理重复作品', (txn) async {
      final current = await repeatedWorks(txn);
      final byFolder = <String, List<int>>{};
      for (final entry in choices.entries) {
        final actual = current[entry.key];
        final expected = preview[entry.key];
        if (actual == null ||
            expected == null ||
            expected.length != actual.length ||
            !actual.toSet().containsAll(expected) ||
            entry.value.isEmpty ||
            !actual.map((f) => f.id).toSet().containsAll(entry.value))
          throw StateError('Membership changed');
        for (final folder in actual) {
          if (!entry.value.contains(folder.id))
            (byFolder[folder.id] ??= []).add(entry.key);
        }
      }
      for (final e in byFolder.entries) {
        for (int start = 0; start < e.value.length; start += 400) {
          final part = e.value.sublist(start, min(start + 400, e.value.length));
          await txn.rawDelete(
            'DELETE FROM bookmark_folder_item WHERE account_id=? AND folder_id=? AND artwork_id IN (${List.filled(part.length, '?').join(',')})',
            [accountId, e.key, ...part],
          );
        }
      }
    });
  }

  Future<void> setCover(String id, int? artwork) async {
    await _edit('设置封面', (txn) async {
      if (artwork != null &&
          (await txn.query(
            'bookmark_folder_item',
            where: 'account_id=? AND folder_id=? AND artwork_id=?',
            whereArgs: [accountId, id, artwork],
          )).isEmpty)
        throw StateError('Missing cover');
      if (await txn.update(
            'bookmark_folder',
            {'cover_id': artwork},
            where: 'account_id=? AND folder_id=?',
            whereArgs: [accountId, id],
          ) !=
          1)
        throw StateError('Missing folder');
    });
  }

  Future<Map<String, int>> folderCovers() async {
    final rows = await (await _database).rawQuery(
      '''
      SELECT f.folder_id, COALESCE(
        CASE WHEN f.cover_id<0 THEN f.cover_id END,
        (SELECT i.artwork_id FROM bookmark_folder_item i WHERE i.account_id=f.account_id AND i.folder_id=f.folder_id AND i.artwork_id=f.cover_id),
        (SELECT i.artwork_id FROM bookmark_folder_item i WHERE i.account_id=f.account_id AND i.folder_id=f.folder_id ORDER BY i.rowid LIMIT 1)
      ) AS cover FROM bookmark_folder f WHERE f.account_id=?''',
      [accountId],
    );
    return {
      for (final row in rows)
        if (row['cover'] != null)
          row['folder_id'] as String: row['cover'] as int,
    };
  }

  Future<void> reorderWorks(String id, List<int> ordered) async {
    final ids = ordered.toSet();
    if (ids.length != ordered.length) throw ArgumentError('Duplicates');
    await _edit('调整作品顺序', (txn) async {
      final rows = await txn.rawQuery(
        '''SELECT i.artwork_id FROM bookmark_folder_item i JOIN bookmark_folder f USING(account_id,folder_id)
        WHERE i.account_id=? AND i.folder_id=? AND f.rule IS NULL''',
        [accountId, id],
      );
      if (ids.isEmpty ||
          ids.length != rows.length ||
          rows.any((r) => !ids.contains(r['artwork_id'])))
        throw StateError('Folder changed');
      await txn.delete(
        'bookmark_folder_item',
        where: 'account_id=? AND folder_id=?',
        whereArgs: [accountId, id],
      );
      final list = ids.toList();
      for (var i = 0; i < list.length; i += 400) {
        final batch = txn.batch();
        for (final work in list.skip(i).take(400)) {
          batch.rawInsert(
            'INSERT INTO bookmark_folder_item(account_id,folder_id,artwork_id) VALUES(?,?,?)',
            [accountId, id, work],
          );
        }
        await batch.commit(noResult: true);
      }
      await txn.update(
        'bookmark_folder',
        {'sort_name': 'original'},
        where: 'account_id=? AND folder_id=?',
        whereArgs: [accountId, id],
      );
    });
  }

  Future<List<int>> folderArtworkIds(String folderId) async {
    final db = await _database;
    if (folderId == unfiledFolder)
      return _artworkIdsMatching(db, folderId, '1', []);
    await _refreshRule(folderId);
    final mode = await folderSort(folderId);
    if (mode == FolderSort.original || mode == FolderSort.reverse) {
      final rows = await db.rawQuery(
        'SELECT f.artwork_id FROM bookmark_folder_item f WHERE f.account_id=? AND f.folder_id=? ORDER BY ${mode.sql}',
        [accountId, folderId],
      );
      return rows.map((row) => row['artwork_id'] as int).toList();
    }
    if (mode != FolderSort.saved) await _ensureSearchColumns(db);
    final rows = await db.rawQuery(
      '''
      SELECT f.artwork_id FROM bookmark_folder_item f LEFT JOIN bookmark_index b ON
      b.account_id=f.account_id AND b.artwork_id=f.artwork_id AND b.visibility IN ('public','private')
      WHERE f.account_id=? AND f.folder_id=? GROUP BY f.rowid ORDER BY ${mode.sql}
    ''',
      [accountId, folderId],
    );
    return rows.map((row) => row['artwork_id'] as int).toList();
  }

  static final _timers = <int, Timer>{};
  static final _writes = <int, Future<void>>{};
  static final _failed = <int>{};
  bool get backupFailed => _failed.contains(accountId);

  void scheduleBackup() {
    if (!Platform.isAndroid) return;
    _timers.remove(accountId)?.cancel();
    _timers[accountId] = Timer(const Duration(seconds: 2), () async {
      _timers.remove(accountId);
      try {
        await saveSnapshot();
      } catch (_) {
        _failed.add(accountId);
      }
    });
  }

  Future<Directory> _backupDir() async => Directory(
    path.join(await getDatabasesPath(), 'collections_backup', '$accountId'),
  );
  Future<List<int>> snapshots() async {
    final dir = await _backupDir();
    if (!await dir.exists()) return [];
    final times = <int>[];
    await for (final f in dir.list(followLinks: false)) {
      if (f is! File ||
          !RegExp(r'^\d{16,17}\.json$').hasMatch(path.basename(f.path)))
        continue;
      times.add(int.parse(path.basenameWithoutExtension(f.path)));
    }
    return times..sort((a, b) => b.compareTo(a));
  }

  Future<String> readSnapshot(int time) async {
    final file = File(path.join((await _backupDir()).path, '$time.json'));
    final contents = await file.readAsString();
    await compute(_readBackup, (accountId, contents));
    return contents;
  }

  Future<void> saveSnapshot() async {
    final previous = _writes[accountId] ?? Future<void>.value();
    final task = previous
        .catchError((Object _) {})
        .then((_) => _saveSnapshot());
    _writes[accountId] = task;
    try {
      await task;
      _failed.remove(accountId);
    } finally {
      if (identical(task, _writes[accountId])) _writes.remove(accountId);
    }
  }

  Future<void> _saveSnapshot() async {
    final data = await _backupData(true);
    if ((data['folders'] as List).isEmpty &&
        (data['aliases'] as List).isEmpty &&
        BookmarkVisibility.values.every(
          (v) => (data['index'][v.name] as List).isEmpty,
        ))
      return;
    final contents = await compute(_encodeBackup, data);
    final dir = await _backupDir();
    await dir.create(recursive: true);
    final times = await snapshots();
    if (times.isNotEmpty) {
      try {
        final latest = File(path.join(dir.path, '${times.first}.json'));
        if (await latest.readAsString() == contents) return;
      } on FormatException {
        /* keep the last good file */
      }
    }
    final stamp = max(
      DateTime.now().microsecondsSinceEpoch,
      (times.firstOrNull ?? 0) + 1,
    );
    final target = path.join(dir.path, '$stamp.json');
    final temp = File(path.join(dir.path, 'pending.tmp'));
    await temp.writeAsString(contents, flush: true);
    if (await temp.readAsString() != contents)
      throw StateError('Backup verification failed');
    await temp.rename(target);
    for (final old in times.skip(6)) {
      await File(path.join(dir.path, '$old.json')).delete();
    }
  }

  Future<String> exportBackup({bool includePictures = true}) async {
    return compute(_encodeBackup, await _backupData(includePictures));
  }

  Future<Map<String, dynamic>> _backupData(bool includePictures) async {
    final db = await _database;
    return db.transaction((txn) async {
      final folders = await _backupFolders(txn, includePictures);
      final memberships = await txn.query(
        'bookmark_folder_item',
        columns: ['folder_id', 'artwork_id'],
        where: 'account_id = ?',
        whereArgs: [accountId],
        orderBy: 'rowid',
      );
      final index = await txn.query(
        'bookmark_index',
        columns: ['visibility', 'artwork_id'],
        where: 'account_id = ?',
        whereArgs: [accountId],
        orderBy: 'visibility, position',
      );
      final cursors = await txn.query(
        'bookmark_cursor',
        columns: ['visibility', 'next_url'],
        where: 'account_id = ?',
        whereArgs: [accountId],
      );
      final entriesByFolder = <String, List<int>>{};
      for (final entry in memberships) {
        entriesByFolder
            .putIfAbsent(entry['folder_id'] as String, () => [])
            .add(entry['artwork_id'] as int);
      }
      return <String, dynamic>{
        'version': 2,
        'aliases': await customAliases(txn),
        'accountId': accountId,
        'folders': [
          for (final folder in folders)
            <String, dynamic>{
              'id': folder['folder_id'],
              'name': folder['name'],
              if (includePictures && (folder['cover_id'] as int? ?? 0) < 0)
                'thumbnail': folder['picture'] as Uint8List,
              if ((folder['cover_id'] as int? ?? 0) > 0)
                'cover': folder['cover_id'],
              'sort': folder['sort_name'],
              if (folder['rule'] != null) 'rule': folder['rule'],
              'artworkIds': entriesByFolder[folder['folder_id']] ?? <int>[],
            },
        ],
        'index': {
          for (final visibility in BookmarkVisibility.values)
            visibility.name: [
              for (final entry in index)
                if (entry['visibility'] == visibility.name) entry['artwork_id'],
            ],
        },
        'cursors': {
          for (final cursor in cursors)
            if (cursor['visibility'] == 'public' ||
                cursor['visibility'] == 'private')
              cursor['visibility'] as String: cursor['next_url'],
        },
      };
    });
  }

  Map<String, dynamic> _parseBackup(String contents) {
    final backup = jsonDecode(contents);
    if (backup is! Map<String, dynamic> ||
        (backup['version'] != 1 && backup['version'] != 2) ||
        backup['folders'] is! List ||
        backup['index'] is! Map ||
        backup['cursors'] is! Map) {
      throw const FormatException('Unsupported backup.');
    }
    if (backup['accountId'] != accountId)
      throw const FormatException('account');
    if (backup['version'] == 2) {
      final expected = backup.remove('sha256');
      if (expected != _backupDigest(backup))
        throw const FormatException('checksum');
    } else if (backup.containsKey('sha256')) {
      throw const FormatException('checksum');
    }
    final ids = <String>{};
    for (final folder in backup['folders'] as List) {
      if (folder is! Map ||
          folder['id'] is! String ||
          (folder['id'] as String).isEmpty ||
          folder['name'] is! String ||
          (folder['name'] as String).trim().isEmpty) {
        throw const FormatException('Invalid folder in backup.');
      }
      final id = folder['id'] as String;
      if (folder.containsKey('thumbnail')) {
        if (backup['version'] != 2 || folder['cover'] != null) {
          throw const FormatException('thumbnail');
        }
        folder['thumbnail'] = _decodeThumbnail(folder['thumbnail']);
      }
      if (id == unfiledFolder ||
          (folder['cover'] != null &&
              (folder['cover'] is! int || folder['cover'] <= 0)) ||
          (folder['sort'] != null &&
              !FolderSort.values.any((v) => v.name == folder['sort'])))
        throw const FormatException('Invalid folder display');
      final rule = folder['rule'];
      if (rule != null &&
          (rule is! String || TagQuery.parse(rule).terms.isEmpty))
        throw const FormatException('Invalid smart folder');

      if (!ids.add(id)) throw const FormatException('Duplicate folder');
      final works = _backupIds(folder['artworkIds']);
      if (rule == null &&
          folder['cover'] != null &&
          !works.contains(folder['cover'])) {
        throw const FormatException('Invalid artwork cover');
      }
    }
    for (final visibility in BookmarkVisibility.values) {
      _backupIds(backup['index'][visibility.name]);
      final next = backup['cursors'][visibility.name];
      if (next != null && !_validBackupCursor(next, visibility))
        throw const FormatException('Invalid cursor');
    }
    if (backup.containsKey("aliases")) validateAliases(backup["aliases"]);
    return backup;
  }

  ({int manual, int smart, int public, int private}) previewBackup(
    String contents,
  ) {
    final backup = _parseBackup(contents);
    final folders = backup['folders'] as List;
    final smart = folders.where((f) => f['rule'] != null).length;
    return (
      manual: folders.length - smart,
      smart: smart,
      public: _backupIds(backup['index']['public']).length,
      private: _backupIds(backup['index']['private']).length,
    );
  }

  Future<void> importBackup(String contents) async {
    await applyBackup(await reviewBackup(contents));
  }

  Future<BackupReview> applyBackup(
    BackupReview review, {
    Set<String> replaceCovers = const {},
  }) async {
    final backup = review._data;
    if (backup['accountId'] != accountId)
      throw const FormatException('account');
    if (!review.hasAdditions && replaceCovers.isEmpty) return review;
    late BackupReview plan;
    await _edit('合并备份', (txn) async {
      plan = await _review(txn, backup);
      // A cover selected in the dialog must still be the one we showed.
      for (final id in replaceCovers) {
        final before = review.conflicts.where((c) => c.id == id).firstOrNull;
        if (before == null ||
            !plan.conflicts.any(
              (c) => c.id == id && c.localId == before.localId,
            )) {
          throw const FormatException('changed');
        }
      }
      if (plan.addedAliases > 0) {
        final groups = await customAliases(txn)
          ..addAll(plan._newAliases);
        await txn.insert('custom_aliases', {
          'account_id': accountId,
          'groups_json': jsonEncode(groups),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      final batch = txn.batch();
      for (final folder in plan._folders) {
        final id = folder['id'] as String;
        if (plan.newIds.contains(id)) {
          batch.rawInsert(
            '''
            INSERT INTO bookmark_folder(account_id,folder_id,name,rule,sort_name,position)
            SELECT ?,?,?,?,?,COALESCE(MAX(position)+1,0)
            FROM bookmark_folder WHERE account_id=?''',
            [
              accountId,
              id,
              folder['name'],
              folder['rule'],
              folder['sort'] ?? 'original',
              accountId,
            ],
          );
        }
        for (final artworkId in plan._items[id] ?? const <int>{}) {
          batch.insert('bookmark_folder_item', {
            'account_id': accountId,
            'folder_id': id,
            'artwork_id': artworkId,
          });
        }
        if (plan._missingCovers.contains(id) || replaceCovers.contains(id)) {
          final bytes = folder['thumbnail'] as Uint8List?;
          final cover = bytes == null
              ? folder['cover'] as int
              : -(await txn.insert('folder_picture', {
                  'account_id': accountId,
                  'picture': bytes,
                }));
          batch.update(
            'bookmark_folder',
            {'cover_id': cover},
            where: 'account_id=? AND folder_id=?',
            whereArgs: [accountId, id],
          );
        }
      }
      final cursors = backup['cursors'] as Map;
      for (final scope in plan.restoreIndex) {
        final ids = _backupIds(backup['index'][scope]);
        var position = cursors.containsKey(scope) ? 0 : -ids.length;
        for (final id in ids) {
          batch.insert('bookmark_index', {
            'account_id': accountId,
            'visibility': scope,
            'artwork_id': id,
            'position': position++,
          });
        }
        if (cursors.containsKey(scope)) {
          batch.insert('bookmark_cursor', {
            'account_id': accountId,
            'visibility': scope,
            'next_url': cursors[scope],
            'position': position,
          });
        }
      }
      await batch.commit(noResult: true);
    });
    _changed();
    return plan;
  }

  Set<int> _backupIds(Object? input) {
    if (input is! List || input.any((id) => id is! int || id <= 0)) {
      throw const FormatException('Invalid artwork IDs in backup.');
    }
    return input.cast<int>().toSet();
  }

  bool _validBackupCursor(Object input, BookmarkVisibility visibility) {
    final uri = input is String ? Uri.tryParse(input) : null;
    return uri != null &&
        uri.scheme == 'https' &&
        uri.authority == 'app-api.pixiv.net' &&
        uri.path == '/v1/user/bookmarks/illust' &&
        uri.queryParameters['user_id'] == accountId.toString() &&
        uri.queryParameters['restrict'] == visibility.name;
  }
}

List<int> _matchSmart(
  ({String rule, List<Map<String, Object?>> rows, List<List<String>> groups})
  data,
) {
  final query = TagQuery.parse(data.rule);
  final keys = <String, String>{};
  for (final row in data.rows) {
    for (final label in (row['tag_labels'] as String).split('\n')) {
      keys.putIfAbsent(label, () => tagKey(label));
    }
  }
  final links = learnTagLinks(data.rows, data.groups);
  final lexicon = TagLexicon(links);
  final literal = query.hasLiteral;
  final include = {
    for (final term in query.terms) term: termKey(term, lexicon),
  };
  final must = query.must.map((t) => termKey(t, lexicon)).toSet();
  final exclude = query.exclusions
      .map((e) => termKey(e.substring(1), lexicon))
      .toSet();
  final matches = <int>{};
  for (final row in data.rows) {
    final tags = <String>{};
    for (final t in (row['tag_labels'] as String).split('\n')) {
      final key = keys[t]!;
      if (key.isNotEmpty) tags.add(links[key] ?? key);
      if (literal) tags.add(literalKey(t));
    }
    if (!must.every(tags.contains) || exclude.any(tags.contains)) continue;
    if (query.accepts((term) => tags.contains(include[term])))
      matches.add(row['artwork_id'] as int);
  }
  return matches.toList();
}

/// Use actual Pixiv translations, never mere co-occurrence. Ambiguous
/// translations must not bridge unrelated original tags.
Map<String, String> learnTagLinks(
  List<Map<String, Object?>> rows, [
  List<List<String>> groups = const [],
  Map<String, Set<String>>? ambiguous,
  Map<String, String>? sources,
]) {
  final labels = <String>{};
  final names = <String, Set<String>>{};
  for (final row in rows) {
    labels.addAll((row['tag_labels'] as String? ?? '').split('\n'));
    for (final pair
        in jsonDecode(row['tag_pairs'] as String? ?? '[]') as List) {
      final original = tagKey(pair[0] as String);
      final translated = tagKey(pair[1] as String);
      if (original != translated &&
          translated.isNotEmpty &&
          original.isNotEmpty) {
        (names[translated] ??= <String>{}).add(original);
      }
    }
  }
  final links = <String, String>{};
  for (final entry in names.entries) {
    if (entry.value.length > 1) ambiguous?[entry.key] = entry.value;
    if (entry.value.length != 1 || tagAliases(entry.key).length > 1) continue;
    final target = entry.value.single;
    if (!names.containsKey(target)) {
      links[entry.key] = target;
      sources?[entry.key] = 'Pixiv 译名';
    }
  }
  for (final entry in inferInitials(labels, ambiguous).entries) {
    if (!names.containsKey(entry.key)) {
      links[entry.key] = links[entry.value] ?? entry.value;
      sources?[entry.key] = '英文首字母';
    }
  }
  final owners = <String, String>{
    for (final group in groups)
      for (final name in group) tagKey(name): tagKey(group.first),
  };
  links.updateAll((key, target) => owners[target] ?? target);
  links.addAll(owners);
  for (final key in owners.keys) {
    sources?[key] = '自定义词典';
    ambiguous?.remove(key);
  }
  return links;
}

TagLexicon _buildDictionary(
  ({List<Map<String, Object?>> rows, List<List<String>> groups}) data,
) => buildTagLexicon(data.rows, data.groups);

TagLexicon buildTagLexicon(
  List<Map<String, Object?>> rows, [
  List<List<String>> groups = const [],
]) {
  final ambiguous = <String, Set<String>>{};
  final sources = <String, String>{};
  final links = learnTagLinks(rows, groups, ambiguous, sources);
  final forms = <String, Set<String>>{
    for (final group in groups)
      tagKey(group.first): {...group, ...group.expand(tagAliases)},
  };
  final labels = <String>{};
  for (final row in rows) {
    labels.addAll((row['tag_labels'] as String? ?? '').split('\n'));
  }
  for (final label in labels) {
    final key = tagKey(label);
    if (key.isEmpty) continue;
    final concept = links[key] ?? key;
    (forms[concept] ??= <String>{}).add(label);
  }
  for (final entry in links.entries) {
    if (entry.key.length <= 6 && RegExp(r'^[a-z]+$').hasMatch(entry.key)) {
      (forms[entry.value] ??= <String>{}).add(entry.key);
    }
  }
  return TagLexicon(links, forms, ambiguous, sources);
}

class TagPreviewIndex {
  final List<int> _ids;
  final Map<String, Set<int>> _byTag;
  final TagLexicon _lexicon;
  final List<int>? _scope;
  TagPreviewIndex._(this._ids, this._byTag, this._lexicon, this._scope);

  String reason(TagQuery query, Illusts work) {
    final reasons = <String>[];
    for (final term in {...query.terms, ...query.must}) {
      final target = termKey(term, _lexicon);
      bool hit(String label) => isLiteralTag(term)
          ? literalKey(label) == target
          : _lexicon.resolve(label) == target;
      for (final tag in work.tags) {
        if (hit(tag.name)) {
          reasons.add(tag.name == term ? term : '$term ← ${tag.name}');
          break;
        }
        if (tag.translatedName != null && hit(tag.translatedName!)) {
          reasons.add('$term ← 译名 ${tag.translatedName}');
          break;
        }
      }
    }
    return reasons.isEmpty ? '' : '命中 · ${reasons.join("、")}';
  }

  List<int> match(TagQuery query) {
    if (query.terms.isEmpty) return [];
    Set<int> rows(String term) =>
        _byTag[termKey(term, _lexicon)] ?? const <int>{};
    final candidates = <int>{for (final t in query.terms) ...rows(t)};
    final result = <int>{};
    final resolved = {
      for (final t in {...query.terms, ...query.must}) t: rows(t),
    };
    final excluded = [for (final t in query.exclusions) rows(t.substring(1))];
    // Public and private copies must each satisfy the complete rule.
    for (final i in candidates) {
      bool hit(String t) => resolved[t]!.contains(i);
      if (query.accepts(hit) &&
          query.must.every(hit) &&
          !excluded.any((set) => set.contains(i)))
        result.add(_ids[i]);
    }
    return (_scope ?? _ids).where(result.remove).toList();
  }
}

TagPreviewIndex _buildPreview(
  ({
    List<Map<String, Object?>> rows,
    List<List<String>> groups,
    List<int>? scope,
  })
  data,
) {
  final lexicon = TagLexicon(learnTagLinks(data.rows, data.groups));
  final ids = <int>[];
  final byTag = <String, Set<int>>{};
  final scope = data.scope?.toSet();
  final keys = <String, String>{};
  for (final row in data.rows) {
    final id = row['artwork_id'] as int;
    if (scope != null && !scope.contains(id)) continue;
    final i = ids.length;
    ids.add(id);
    for (final label in (row['tag_labels'] as String).split('\n')) {
      final key = keys.putIfAbsent(label, () => lexicon.resolve(label));
      if (key.isNotEmpty) (byTag[key] ??= <int>{}).add(i);
      (byTag[literalKey(label)] ??= <int>{}).add(i);
    }
  }
  return TagPreviewIndex._(ids, byTag, lexicon, data.scope);
}

typedef Discovery = ({
  List<({String tag, int count})> folders,
  List<int> similar,
  Map<String, Set<int>> shared,
});

extension SimilarFilter on Discovery {
  List<int> matchingSimilar(Set<String> requiredTags, {bool multiple = false}) {
    if (requiredTags.isEmpty && !multiple) return similar;
    final filters = [
      for (final tag in requiredTags) shared[tag] ?? const <int>{},
    ];
    return [
      for (final id in similar)
        if (filters.every((ids) => ids.contains(id)) &&
            (!multiple ||
                filters.length >= 2 ||
                shared.values.where((ids) => ids.contains(id)).take(2).length ==
                    2))
          id,
    ];
  }
}

Discovery _discover(
  ({
    int? source,
    List<Map<String, Object?>> rows,
    List<List<String>> aliases,
    List<String> rules,
  })
  input,
) {
  final lex = TagLexicon(learnTagLinks(input.rows, input.aliases));
  final generic = {
    'r-18',
    'r-18g',
    'オリジナル',
    'original',
    'イラスト',
    '漫画',
    'illustration',
    '原创',
    'ai生成',
    'ai_generated',
  }.map(lex.resolve).toSet();
  final existing = <String>{};
  for (final rule in input.rules) {
    final q = TagQuery.parse(rule);
    if (q.terms.length == 1 && q.must.isEmpty && q.exclusions.isEmpty)
      existing.add(lex.resolve(q.terms.single));
  }
  final names = <String, String>{};
  final byWork = <int, Set<String>>{};
  final cache = <String, String>{};
  final count = <String, int>{};
  final invalid = RegExp(r'[\[\]\r\n]| OR ');
  for (final row in input.rows) {
    final tags = byWork.putIfAbsent(row['artwork_id'] as int, () => <String>{});
    for (final raw in (row['tag_labels'] as String).split('\n')) {
      final label = raw.trim();
      final key = cache.putIfAbsent(label, () => lex.resolve(label));
      if (key.isEmpty || generic.contains(key)) continue;
      if (!invalid.hasMatch(label)) names.putIfAbsent(key, () => label);
      if (tags.add(key)) count[key] = (count[key] ?? 0) + 1;
    }
  }
  if (input.source == null) {
    final keys =
        names.keys
            .where((k) => count[k]! >= 2 && !existing.contains(k))
            .toList()
          ..sort((a, b) {
            final d = count[b]!.compareTo(count[a]!);
            return d != 0 ? d : names[a]!.compareTo(names[b]!);
          });
    return (
      folders: [
        for (final k in keys.take(12)) (tag: names[k]!, count: count[k]!),
      ],
      similar: <int>[],
      shared: <String, Set<int>>{},
    );
  }
  final seed = byWork[input.source] ?? <String>{};
  final weights = {
    for (final k in seed) k: 1 + log((byWork.length + 1) / (count[k]! + 1)),
  };
  final scores = <int, double>{};
  final shared = <String, Set<int>>{};
  for (final e in byWork.entries) {
    if (e.key == input.source || e.value.isEmpty) continue;
    double score = 0;
    for (final t in e.value) {
      final weight = weights[t];
      if (weight == null) continue;
      score += weight;
      (shared[names[t] ?? t] ??= <int>{}).add(e.key);
    }
    if (score > 0) scores[e.key] = score / sqrt(e.value.length + 2);
  }
  final ids = scores.keys.toList()
    ..sort((a, b) {
      final d = scores[b]!.compareTo(scores[a]!);
      return d == 0 ? b.compareTo(a) : d;
    });
  final tags = shared.keys.toList()
    ..sort((a, b) => shared[b]!.length.compareTo(shared[a]!.length));
  return (
    folders: <({String tag, int count})>[],
    similar: ids,
    shared: {for (final tag in tags) tag: shared[tag]!},
  );
}

Set<int> _excludedArtworkIds(
  ({List<(int, String)> labels, Set<String> blocked, Map<String, String> links})
  data,
) {
  final lex = TagLexicon(data.links);
  return {
    for (final (id, labels) in data.labels)
      if (labels.split('\n').any((t) => data.blocked.contains(lex.resolve(t))))
        id,
  };
}
