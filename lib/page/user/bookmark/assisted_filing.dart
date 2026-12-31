part of 'bookmark_library_store.dart';

class FilingGroup {
  FilingGroup._(this.folderId, this.name, {this.position});
  final String? folderId;
  final String name;
  final int? position;
  String get displayName => position == null ? name : '$name（第 $position 个夹）';
  final _matches = <int, List<String>>{};
  bool get create => folderId == null;
  Iterable<int> get ids => _matches.keys;
  String reason(int id) => _matches[id]!.join(' · ');

  void _match(int id, String reason) {
    final reasons = _matches[id] ??= [];
    if (reasons.length < 3) reasons.add(reason);
  }
}

class FilingPlan {
  FilingPlan._(
    this.accountId,
    this.visibility,
    this.unfiled,
    this.incomplete,
    this.groups,
    this._lexicon,
  );
  final int accountId, unfiled;
  final BookmarkVisibility? visibility;
  final bool incomplete;
  final List<FilingGroup> groups;
  final TagLexicon _lexicon;

  List<FilingGroup> search(String text) {
    final term = text.trim().toLowerCase();
    if (term.isEmpty) return groups;
    final key = _lexicon.resolve(term);
    return groups
        .where(
          (g) =>
              g.name.toLowerCase().contains(term) ||
              (key.isNotEmpty && _lexicon.resolve(g.name) == key),
        )
        .toList();
  }
}

extension AssistedFiling on BookmarkLibraryStore {
  Future<FilingPlan> filingPlan(BookmarkVisibility? visibility) async {
    final db = await BookmarkLibraryStore._database;
    await _ensureSearchColumns(db);
    final input = await db.transaction(
      (txn) async => (
        account: accountId,
        visibility: visibility,
        data: await _collectionData(txn, visibility, memberships: true),
        folders: await _filingFolders(txn),
      ),
    );
    return compute(_suggestFiling, input);
  }

  Future<List<Map<String, Object?>>> _filingFolders(Transaction txn) =>
      txn.query(
        'bookmark_folder',
        columns: ['folder_id', 'name', 'rule'],
        where: 'account_id=?',
        whereArgs: [accountId],
        orderBy: 'position,folder_id',
      );

  // Check the entire selection before writing. One work may be explicitly
  // selected in several groups, so a per-group unfiled check would be wrong.
  Future<void> applyFiling(
    FilingPlan plan,
    Map<FilingGroup, Set<int>> chosen,
  ) async {
    if (plan.accountId != accountId) throw ArgumentError('Wrong account');
    final allowed = plan.groups.toSet();
    final changes = <FilingGroup, List<int>>{};
    final ids = <int>{};
    for (final e in chosen.entries) {
      if (e.value.isEmpty) continue;
      if (!allowed.contains(e.key) ||
          !e.value.every(e.key._matches.containsKey)) {
        throw ArgumentError('Outside preview');
      }
      changes[e.key] = e.key.ids.where(e.value.contains).toList();
      ids.addAll(e.value);
    }
    if (ids.isEmpty) return;
    final scope = plan.visibility;
    final ordered = ids.toList();
    await _edit('智能辅助整理', (txn) async {
      final folders = await _filingFolders(txn);
      final manual = {
        for (final row in folders)
          if (row['rule'] == null) row['folder_id']: row['name'],
      };
      final names = {
        for (final row in folders) plan._lexicon.resolve(row['name'] as String),
      };
      for (final group in changes.keys) {
        if (group.create
            ? !names.add(plan._lexicon.resolve(group.name))
            : manual[group.folderId] != group.name) {
          throw StateError('Folder changed');
        }
      }
      for (var start = 0; start < ordered.length; start += 400) {
        final part = ordered.sublist(start, min(ordered.length, start + 400));
        final rows = await txn.rawQuery(
          '''
          SELECT DISTINCT b.artwork_id FROM bookmark_index b
          WHERE b.account_id=? AND ${scope == null ? "b.visibility IN ('public','private')" : 'b.visibility=?'}
          AND b.artwork_id IN (${List.filled(part.length, '?').join(',')})
          ${BookmarkLibraryStore._unfiledFilter}
        ''',
          [accountId, if (scope != null) scope.name, ...part],
        );
        if (rows.length != part.length) throw StateError('Selection changed');
      }
      for (final e in changes.entries) {
        final folder = e.key.folderId ?? await _insertFolder(txn, e.key.name);
        for (var start = 0; start < e.value.length; start += 400) {
          final batch = txn.batch();
          for (final id in e.value.skip(start).take(400)) {
            batch.insert('bookmark_folder_item', {
              'account_id': accountId,
              'folder_id': folder,
              'artwork_id': id,
            });
          }
          await batch.commit(noResult: true);
        }
      }
    });
    _changed();
  }
}

FilingPlan _suggestFiling(
  ({
    int account,
    BookmarkVisibility? visibility,
    _CollectionData data,
    List<Map<String, Object?>> folders,
  })
  input,
) {
  final stats = _summarizeCollection(input.data);
  final lex = stats.lexicon;
  final excluded = _genericSubjects(lex)
    ..addAll(
      [
        '女の子',
        '男の子',
        '1girl',
        '1boy',
        '少女',
        '美少女',
        '落書き',
        '插画',
        'pixiv',
      ].map(lex.resolve),
    );
  final unfiled = stats.unfiled.toSet();
  final filed = stats.filed.toSet();
  final byWork = <int, List<String>>{};
  final sizes = <String, int>{};
  for (final row in input.data.filed) {
    final id = row['artwork_id'] as int;
    if (!filed.contains(id)) continue;
    final folder = row['folder_id'] as String;
    (byWork[id] ??= []).add(folder);
    sizes[folder] = (sizes[folder] ?? 0) + 1;
  }

  final existing = <String, FilingGroup>{};
  final byName = <String, List<String>>{};
  final reserved = <String>{};
  final nameCounts = <String, int>{};
  for (final f in input.folders) {
    final name = f['name'] as String;
    nameCounts[name] = (nameCounts[name] ?? 0) + 1;
  }
  for (final (index, f) in input.folders.indexed) {
    final name = f['name'] as String;
    final key = lex.resolve(name);
    reserved.add(key);
    if (f['rule'] != null) continue;
    final id = f['folder_id'] as String;
    existing[id] = FilingGroup._(
      id,
      name,
      position: nameCounts[name]! > 1 ? index + 1 : null,
    );
    (byName[key] ??= []).add(id);
  }
  final fresh = <FilingGroup>[];

  // Visit each tag/author's postings rather than comparing every work with
  // every folder. Only in-scope manual examples contribute to the profile.
  void suggest(CollectionRank rank, {required bool author}) {
    if (!author && excluded.contains(rank.key)) return;
    final candidates = <int>[];
    final counts = <String, int>{};
    for (final id in rank.ids) {
      if (unfiled.contains(id)) candidates.add(id);
      for (final folder in byWork[id] ?? const <String>[]) {
        counts[folder] = (counts[folder] ?? 0) + 1;
      }
    }
    if (candidates.isEmpty) return;
    final label = rank.label.trim();
    final exact = author
        ? const <String>[]
        : byName[rank.key] ?? const <String>[];
    final exactReason = '标签「$label」与夹名匹配';
    for (final folder in exact) {
      for (final id in candidates) {
        existing[folder]!._match(id, exactReason);
      }
    }

    // Two examples and a substantial share prevent isolated coincidences.
    // Prefer signals concentrated in the folder over library-wide habits.
    final baseline = rank.ids.length / stats.ids.length;
    final supported =
        counts.keys.where((id) {
          final share = counts[id]! / sizes[id]!;
          return !exact.contains(id) &&
              counts[id]! >= 2 &&
              share >= .25 &&
              (share >= .6 || share >= baseline * 1.5);
        }).toList()..sort((a, b) {
          final strength = (counts[b]! / (sizes[b]! + 2)).compareTo(
            counts[a]! / (sizes[a]! + 2),
          );
          return strength != 0 ? strength : a.compareTo(b);
        });
    for (final folder in supported.take(3)) {
      final reason =
          '${author ? "画师" : "标签"}「$label」· 夹内 ${counts[folder]}/${sizes[folder]} 件';
      for (final id in candidates) {
        existing[folder]!._match(id, reason);
      }
    }
    if (!author &&
        candidates.length >= 3 &&
        label.isNotEmpty &&
        !reserved.contains(rank.key)) {
      final group = FilingGroup._(null, label);
      final reason = '${candidates.length} 件未分类作品共有「$label」标签';
      for (final id in candidates) {
        group._match(id, reason);
      }
      fresh.add(group);
    }
  }

  for (final tag in stats.tags) {
    suggest(tag, author: false);
  }
  for (final author in stats.authors) {
    suggest(author, author: true);
  }
  final groups =
      [...existing.values.where((g) => g._matches.isNotEmpty), ...fresh]
        ..sort((a, b) {
          if (a.create != b.create) return a.create ? 1 : -1;
          final size = b.ids.length.compareTo(a.ids.length);
          return size != 0 ? size : a.name.compareTo(b.name);
        });
  return FilingPlan._(
    input.account,
    input.visibility,
    unfiled.length,
    stats.incomplete.isNotEmpty,
    List.unmodifiable(groups),
    lex,
  );
}
