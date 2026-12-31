part of 'bookmark_library_store.dart';

class CollectionRank {
  CollectionRank(this.key, this.label);
  final String key;
  String label;
  final ids = <int>[];
  final recent = <int>[];

  static int compare(CollectionRank a, CollectionRank b) {
    final size = b.ids.length.compareTo(a.ids.length);
    if (size != 0) return size;
    final name = a.label.compareTo(b.label);
    return name != 0 ? name : a.key.compareTo(b.key);
  }
}

class CollectionInsights {
  CollectionInsights(
    this.days,
    this.historyAvailable,
    this.incomplete,
    this.lexicon,
  );
  final TagLexicon lexicon;
  final int days;
  final bool historyAvailable;
  final List<String> incomplete;
  final counts = <String, int>{};
  final authors = <CollectionRank>[],
      tags = <CollectionRank>[],
      changes = <CollectionRank>[];
  final ids = <int>[],
      unfiled = <int>[],
      filed = <int>[],
      recent = <int>[],
      unknown = <int>[],
      older = <int>[];
  int missingAuthors = 0, tagged = 0, recentTagged = 0;

  // Use distinct works with tag data in each sample, not total tag occurrences.
  double difference(CollectionRank tag) => tagged == 0 || recentTagged == 0
      ? 0
      : tag.recent.length / recentTagged - tag.ids.length / tagged;
}

extension CollectionAnalysis on BookmarkLibraryStore {
  Future<CollectionInsights> insights({
    required BookmarkVisibility? visibility,
    required Map<int, int>? views,
    int days = 30,
    DateTime? now,
  }) async {
    final db = await BookmarkLibraryStore._database;
    await _ensureSearchColumns(db);
    final data = await db.transaction(
      (txn) =>
          _collectionData(txn, visibility, views: views, days: days, now: now),
    );
    return compute(_summarizeCollection, data);
  }

  Future<_CollectionData> _collectionData(
    Transaction txn,
    BookmarkVisibility? visibility, {
    Map<int, int>? views,
    int days = 30,
    DateTime? now,
    bool memberships = false,
  }) async {
    final scopes = visibility == null
        ? BookmarkVisibility.values
        : [visibility];
    final incomplete = <String>[];
    for (final scope in scopes) {
      final cursor = await _cursorRow(txn, scope);
      if (cursor == null || cursor['next_url'] != null)
        incomplete.add(scope.name);
    }
    final rows = await txn.rawQuery(
      '''SELECT artwork_id,visibility,author_id,author_name,tag_labels,tag_pairs
        FROM bookmark_index WHERE account_id=? AND visibility IN (${List.filled(scopes.length, '?').join(',')})
        ORDER BY position,visibility DESC,artwork_id''',
      [accountId, ...scopes.map((s) => s.name)],
    );
    final filed = await txn.rawQuery(
      '''SELECT ${memberships ? 'i.folder_id,' : 'DISTINCT'} i.artwork_id
        FROM bookmark_folder_item i JOIN bookmark_folder f USING(account_id,folder_id)
        WHERE i.account_id=? AND f.rule IS NULL''',
      [accountId],
    );
    return (
      rows: rows,
      filed: filed,
      groups: await customAliases(txn),
      incomplete: incomplete,
      views: views,
      days: days,
      now: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
  }
}

typedef _CollectionData = ({
  List<Map<String, Object?>> rows,
  List<Map<String, Object?>> filed,
  List<List<String>> groups,
  List<String> incomplete,
  Map<int, int>? views,
  int days,
  int now,
});

CollectionInsights _summarizeCollection(_CollectionData data) {
  final lex = TagLexicon(learnTagLinks(data.rows, data.groups));
  final result = CollectionInsights(
    data.days,
    data.views != null,
    data.incomplete,
    lex,
  );
  final filed = data.filed.map((r) => r['artwork_id'] as int).toSet();
  final names = {
    for (final group in data.groups) lex.resolve(group.first): group.first,
  };
  final generic = _genericSubjects(lex);
  final authors = <int, CollectionRank>{}, tags = <String, CollectionRank>{};
  final cache = <String, String>{};
  final works = <int, Map<String, Object?>>{};
  for (final row in data.rows) {
    final id = row['artwork_id'] as int;
    final scope = row['visibility'] as String;
    result.counts[scope] = (result.counts[scope] ?? 0) + 1;
    // A restored ID-only row must not shadow a complete copy in the other scope.
    if (!works.containsKey(id) || works[id]!['author_id'] == null)
      works[id] = row;
  }
  final cutoff = data.now - data.days * Duration.millisecondsPerDay;
  for (final entry in works.entries) {
    final id = entry.key;
    final row = entry.value;
    result.ids.add(id);
    (filed.contains(id) ? result.filed : result.unfiled).add(id);
    final time = data.views?[id];
    final recent =
        time != null && time > 0 && time >= cutoff && time <= data.now;
    if (data.views != null) {
      if (time == null || time <= 0 || time > data.now) {
        result.unknown.add(id);
      } else if (recent) {
        result.recent.add(id);
      } else {
        result.older.add(id);
      }
    }
    final author = row['author_id'] as int?;
    if (author == null || author <= 0) {
      result.missingAuthors++;
    } else {
      final name = (row['author_name'] as String? ?? '').trim();
      final rank = authors.putIfAbsent(
        author,
        () => CollectionRank('$author', name),
      );
      if (rank.label.isEmpty) rank.label = name;
      rank.ids.add(id);
      if (recent) rank.recent.add(id);
    }
    // The search index interleaves original labels and translations. Remove
    // one occurrence per translated pair, including ambiguous translations.
    final translations = <String, int>{};
    final pairs = row['tag_pairs'] as String?;
    if (pairs != null && pairs != '[]') {
      for (final pair in jsonDecode(pairs) as List) {
        final translation = pair[1] as String;
        translations[translation] = (translations[translation] ?? 0) + 1;
      }
    }
    final counted = <String>{};
    for (final label in (row['tag_labels'] as String? ?? '').split('\n')) {
      if ((translations[label] ?? 0) > 0) {
        translations[label] = translations[label]! - 1;
        continue;
      }
      final key = cache.putIfAbsent(label, () => lex.resolve(label));
      if (key.isEmpty || !counted.add(key)) continue;
      final rank = tags.putIfAbsent(
        key,
        () => CollectionRank(key, names[key] ?? label),
      );
      rank.ids.add(id);
      if (recent) rank.recent.add(id);
    }
    if (counted.isNotEmpty) {
      result.tagged++;
      if (recent) result.recentTagged++;
    }
  }
  for (final author in authors.values) {
    if (author.label.isEmpty) author.label = '画师 ${author.key}';
  }
  result.authors.addAll(authors.values);
  result.authors.sort(CollectionRank.compare);
  result.tags.addAll(tags.values);
  result.tags.sort(CollectionRank.compare);
  if (result.recentTagged > 0) {
    result.changes.addAll(
      result.tags.where(
        (tag) =>
            !generic.contains(tag.key) &&
            result.difference(tag).abs() >= 0.0005,
      ),
    );
    result.changes.sort((a, b) {
      final difference = result
          .difference(b)
          .abs()
          .compareTo(result.difference(a).abs());
      return difference == 0 ? CollectionRank.compare(a, b) : difference;
    });
  }
  return result;
}

Set<String> _genericSubjects(TagLexicon lex) => [
  'R-18',
  'R-18G',
  'オリジナル',
  'original',
  'イラスト',
  '漫画',
  'illustration',
  '原创',
  'AI生成',
  'ai_generated',
].map(lex.resolve).toSet();
