import 'dart:math';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:pixez/er/prefer.dart';

import 'package:dio/dio.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/main.dart' show accountStore;
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';

part 'feed_tuning.dart';

typedef InterestSample = ({int id, int author, List<String> tags});

enum FeedStyle {
  focus('偏好优先', 12),
  balanced('均衡', 6),
  explore('多探索', 3);

  const FeedStyle(this.label, this.interval);
  final String label;
  final int interval;
}

class FeedMemory {
  FeedMemory(this.viewer) {
    final data = jsonDecode(Prefer.getString(key) ?? '{}') as Map;
    for (final entry in (data['seen'] as Map? ?? {}).entries) {
      seen[int.parse(entry.key)] = entry.value as int;
    }
    hidden.addAll((data['hidden'] as List? ?? []).cast<int>());
    for (final labels in [
      (hiddenTitles, 'hiddenTitles'),
      (authorNames, 'authorNames'),
    ]) {
      final values = data[labels.$2] as Map?;
      values?.forEach((key, value) {
        final id = int.tryParse(key.toString());
        if (id != null && value is String) labels.$1[id] = value;
      });
    }
    less.addAll((data['less'] as List? ?? []).cast<int>());
    liked.addAll((data['liked'] as List? ?? []).cast<String>());
    mutedTags.addAll((data['mutedTags'] as List? ?? []).cast<String>());
    useRecent = data['useRecent'] != false;
    final percent = data['exploration'];
    if (percent is int && percent >= 0 && percent <= 50 && percent % 5 == 0) {
      exploration = percent;
    }
    if (data['temporary'] case final List entries) {
      for (final entry in entries) {
        if (entry case {
          'label': final String label,
          'more': final bool more,
          'until': final int until,
        }) {
          if (tagKey(label).isNotEmpty &&
              until > 0 &&
              until < 8640000000000000) {
            temporary[tagKey(label)] = TopicAdjustment(
              label,
              more,
              DateTime.fromMillisecondsSinceEpoch(until),
            );
          }
        }
      }
    }
    fresh = data['fresh'] == true;
    style =
        FeedStyle.values.where((e) => e.name == data['style']).firstOrNull ??
        FeedStyle.balanced;
    prune();
  }
  final int viewer;
  String get key => 'feed_memory_$viewer';
  final seen = <int, int>{};
  final hidden = <int>{};
  final less = <int>{};
  final hiddenTitles = <int, String>{};
  final authorNames = <int, String>{};

  void hide(Illusts work) {
    hidden.add(work.id);
    hiddenTitles[work.id] = work.title;
  }

  void reduce(Illusts work) {
    less.add(work.user.id);
    authorNames[work.user.id] = work.user.name;
  }

  void restoreWork(int id) {
    if (hidden.remove(id)) seen.remove(id);
    hiddenTitles.remove(id);
  }

  void restoreAuthor(int id) {
    less.remove(id);
    authorNames.remove(id);
  }

  FeedStyle style = FeedStyle.balanced;
  int? exploration;
  String get styleLabel =>
      exploration == null ? style.label : '探索 $exploration%';
  final temporary = <String, TopicAdjustment>{};

  // One-based positions keep the ratio stable across page boundaries.
  bool exploreAt(int position) {
    final percent = exploration;
    if (percent == null) return position % style.interval == 0;
    return position * percent ~/ 100 > (position - 1) * percent ~/ 100;
  }

  bool fresh = false;
  bool useRecent = true;
  final mutedTags = <String>{};
  final liked = <String>{};
  void prune({DateTime? now}) {
    final current = now ?? DateTime.now();
    temporary.removeWhere((_, item) => !item.until.isAfter(current));
    final cutoff = current
        .subtract(const Duration(days: 7))
        .millisecondsSinceEpoch;
    seen.removeWhere((_, time) => time < cutoff);
    while (seen.length > 2000) {
      seen.remove(seen.keys.first);
    }
  }

  void remember(Iterable<int> ids) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in ids) {
      seen.remove(id);
      seen[id] = now;
    }
    prune();
  }

  Future<void> save() => Prefer.setString(
    key,
    jsonEncode({
      'seen': {
        for (final pair in seen.entries) pair.key.toString(): pair.value,
      },
      'hidden': hidden.toList(),
      'hiddenTitles': {
        for (final id in hidden)
          if (hiddenTitles.containsKey(id)) id.toString(): hiddenTitles[id],
      },
      'authorNames': {
        for (final id in less)
          if (authorNames.containsKey(id)) id.toString(): authorNames[id],
      },
      'less': less.toList(),
      'liked': liked.toList(),
      'mutedTags': mutedTags.toList(),
      'fresh': fresh,
      'useRecent': useRecent,
      'style': style.name,
      if (exploration != null) 'exploration': exploration,
      'temporary': [
        for (final item in temporary.values)
          {
            'label': item.label,
            'more': item.more,
            'until': item.until.millisecondsSinceEpoch,
          },
      ],
    }),
  );
  Future<void> reset() {
    seen.clear();
    hidden.clear();
    hiddenTitles.clear();
    authorNames.clear();
    less.clear();
    liked.clear();
    mutedTags.clear();
    temporary.clear();
    return save();
  }
}

HomeInterests _customProfile(
  ({List<Map<String, Object?>> rows, List<List<String>> groups}) data,
) => buildLongTerm(data.rows, data.groups);
HomeInterests buildLongTerm(
  List<Map<String, Object?>> rows, [
  List<List<String>> groups = const [],
]) {
  final profile = HomeInterests()..links = learnTagLinks(rows, groups);
  for (final scope in ['public', 'private']) {
    final samples = rows
        .where((row) => row['visibility'] == scope)
        .map(
          (row) => (
            id: row['artwork_id'] as int,
            author: row['author_id'] as int,
            tags: (row['tag_labels'] as String? ?? '').split('\n'),
          ),
        );
    profile.add(samples, bookmarks: true);
    if (scope == 'public') profile._public.addAll(samples.map((s) => s.id));
  }
  profile.bookmarkTopics; // Prepare the long-term summary in the worker.
  return profile;
}

class HomeInterests {
  HomeInterests({this.topics = const TagQuery([], TagMode.all)});
  final TagQuery topics;
  final _authors = <int, double>{};
  final _tags = <String, double>{};
  final _recentTags = <String, double>{};
  final _recentAuthors = <int, double>{};
  final _names = <String, String>{};
  List<String>? _top;
  List<String> _summary(Map<String, double> weights) {
    final sorted = weights.keys.toList()
      ..sort((a, b) => weights[b]!.compareTo(weights[a]!));
    return sorted.take(10).map((key) => _names[key] ?? key).toList();
  }

  List<String> get bookmarkTopics => _top ??= _summary(_tags);
  List<String> get viewedTopics => _summary(_recentTags);
  bool get _useRecent => memory?.useRecent ?? true;
  final _saved = <int>{};
  final _viewed = <int>{};
  final _public = <int>[];
  FeedMemory? memory;
  Map<String, String> links = const {};
  String _resolve(String key) => links[key] ?? history?.links[key] ?? key;
  HomeInterests? history;
  double _tagScore(String tag) =>
      (_tags[tag] ?? 0) +
      (history?._tags[tag] ?? 0) +
      (_useRecent ? 2.5 * (_recentTags[tag] ?? 0) : 0);
  double _authorScore(int id) =>
      (_authors[id] ?? 0) +
      (history?._authors[id] ?? 0) +
      (_useRecent ? (_recentAuthors[id] ?? 0) : 0);
  bool saved(int id) =>
      _saved.contains(id) || (history?._saved.contains(id) ?? false);
  String concept(String name) => _resolve(tagKey(name));

  Iterable<String> _workKeys(Illusts work) => work.tags.expand(
    (tag) => [
      concept(tag.name),
      if (tag.translatedName != null) concept(tag.translatedName!),
    ],
  );

  bool _liked(Illusts work) =>
      memory != null &&
      memory!.liked.isNotEmpty &&
      _workKeys(work).any(memory!.liked.contains);

  bool _allowed(Illusts work) {
    final prefs = memory;
    if (prefs == null) return true;
    if (prefs.hidden.contains(work.id) ||
        (prefs.fresh &&
            (prefs.seen.containsKey(work.id) || _viewed.contains(work.id))))
      return false;
    return prefs.mutedTags.isEmpty ||
        !_workKeys(work).any(prefs.mutedTags.contains);
  }

  String reason(Illusts work) {
    final adjustment = _applied[work.id];
    if (adjustment != null) {
      if (!adjustment.more) return '加载时已降低「${adjustment.label}」的排序，仍可能出现';
      return '加载时符合临时兴趣「${adjustment.label}」';
    }
    if (topics.matches(work, TagLexicon(history?.links ?? links)))
      return '符合你的推荐标签';
    if (_liked(work)) return '符合你选择多推荐的标签';
    if (_discovered.contains(work.id)) return '探索推荐 · 综合收藏比例、曝光量和题材差异';
    if (_useRecent) {
      for (final tag in work.tags) {
        if (_recentTags.containsKey(concept(tag.name)))
          return '近期浏览过「${tag.name}」相关作品';
      }
    }
    if (_authorScore(work.user.id) > 0) return '你曾收藏或浏览这位作者的作品';
    for (final tag in work.tags) {
      if (_tagScore(concept(tag.name)) > 0)
        return '与你收藏或看过的作品有共同标签「${tag.name}」';
    }
    return '来自本轮候选，未匹配到明确的兴趣标签';
  }

  static const _generic = {
    'r-18',
    'r-18g',
    'オリジナル',
    'original',
    'イラスト',
    '漫画',
    'illustration',
    '原创',
    'ai生成',
  };

  static bool specific(String key) =>
      key.isNotEmpty && !_genericKeys.contains(key);
  static final _genericKeys = _generic.map(tagKey).toSet();
  Set<String> _labels(Iterable<String> tags) => tags
      .map(tagKey)
      .map(_resolve)
      .where((tag) => tag.isNotEmpty && !_genericKeys.contains(tag))
      .toSet();

  // History records real time. Bookmark position is the only available
  // recency signal for saves, as artwork publication dates can be years off.
  void addViews(List<TimedView> views, {DateTime? now}) {
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final samples = <int, TimedView>{};
    for (final view in views) {
      samples.putIfAbsent(view.id, () => view);
    }
    add(
      views.map((v) => (id: v.id, author: v.author, tags: v.tags)),
      bookmarks: false,
      ageWeight: (id) {
        final view = samples[id]!;
        if (view.level == 0 ||
            memory?.hidden.contains(id) == true ||
            memory?.less.contains(view.author) == true)
          return 0;
        final days = max(0, current - view.time) / Duration.millisecondsPerDay;
        return days >= 60
            ? 0.0
            : (view.level >= 2 ? .60 : .20) * pow(.5, days / 7).toDouble();
      },
    );
  }

  void add(
    Iterable<InterestSample> samples, {
    required bool bookmarks,
    double Function(int)? ageWeight,
  }) {
    final authors = bookmarks ? _authors : _recentAuthors;
    final tags = bookmarks ? _tags : _recentTags;
    if (bookmarks) _top = null;
    var positive = 0;
    for (final (index, item) in samples.indexed) {
      if (bookmarks) {
        if (saved(item.id)) continue;
        _saved.add(item.id);
      } else if (!_viewed.add(item.id) || saved(item.id)) {
        continue;
      }
      final weight = bookmarks
          ? 0.35 + 3.65 / (1 + index / 80)
          : (ageWeight?.call(item.id) ?? 1.0) / (1 + positive / 20);
      if (weight <= 0) continue;
      positive++;
      authors[item.author] = (authors[item.author] ?? 0) + weight;
      final counted = <String>{};
      for (final label in item.tags) {
        final tag = concept(label);
        if (!specific(tag) || !counted.add(tag)) continue;
        _names.putIfAbsent(tag, () => label);
        tags[tag] = (tags[tag] ?? 0) + weight;
      }
    }
  }

  double _score(Illusts work) {
    final matches = [
      for (final tag in _labels(
        work.tags.expand((tag) => [tag.name, tag.translatedName ?? ""]),
      ))
        if (_tagScore(tag) > 0) log(1 + _tagScore(tag)),
    ]..sort((a, b) => b.compareTo(a));
    final author = log(1 + _authorScore(work.user.id));
    final affinity = matches
        .take(3)
        .fold<double>(0, (sum, value) => sum + value);
    final boost = topics.matches(work, TagLexicon(history?.links ?? links))
        ? 14.0
        : 0.0;
    final like = _liked(work);
    return boost +
        2 * author +
        affinity +
        (like ? 8 : 0) -
        (_viewed.contains(work.id) ? 12 : 0);
  }

  double searchAffinity(Illusts work) {
    final negative =
        memory?.less.contains(work.user.id) == true ||
        memory?.hidden.contains(work.id) == true ||
        (memory != null && _workKeys(work).any(memory!.mutedTags.contains));
    if (negative) return -1;
    return (_score(work) / 15).clamp(-1.0, 1.0).toDouble();
  }

  double _trend(Illusts work) {
    if (!_useRecent || _recentTags.isEmpty) return 0;
    double strongest = 0;
    for (final tag in _workKeys(work)) {
      strongest = max(strongest, _recentTags[tag] ?? 0);
    }
    return 4 * strongest / (strongest + 3);
  }

  final _tail = <({int author, Set<String> labels})>[];
  final _discovered = <int>{};
  final _applied = <int, TopicAdjustment>{};

  // Prefer underexposed work with a credible save rate. Smooth small samples,
  // and give no popularity bonus when Pixiv has not supplied counters.
  static double _discoveryScore(Illusts work) {
    final views = work.totalView;
    final saves = work.totalBookmarks;
    if (views <= 0 || saves <= 0) return 0;
    final evidence = min(1.0, saves / 12);
    final quality = ((min(views, saves) + 3) / (views + 100)).clamp(0.0, .16);
    final exposure = 1 / (1 + views / 4000);
    return evidence * (quality * 20 + exposure * 2.5);
  }

  List<Illusts> rank(
    List<Illusts> candidates,
    Set<int> shown,
    int limit, {
    List<Illusts>? reserve,
    DateTime? now,
  }) {
    if (shown.isEmpty) {
      _tail.clear();
      _discovered.clear();
      _applied.clear();
    }
    final prefs = memory;
    final current = now ?? DateTime.now();
    final active = <String, TopicAdjustment>{
      if (prefs != null)
        for (final item in prefs.temporary.values)
          if (item.until.isAfter(current)) concept(item.label): item,
    };
    TopicAdjustment? adjustment(Illusts work) {
      if (active.isEmpty) return null;
      TopicAdjustment? boost;
      for (final key in _workKeys(work)) {
        final item = active[key];
        if (item == null) continue;
        if (!item.more) return item;
        if (prefs?.less.contains(work.user.id) != true) boost = item;
      }
      return boost;
    }

    final unique = <int>{};
    final pool = [
      for (final work in candidates)
        if (!shown.contains(work.id) &&
            unique.add(work.id) &&
            !work.isBookmarked &&
            !saved(work.id) &&
            _allowed(work))
          (
            work: work,
            adjustment: adjustment(work),
            score: _score(work) + _trend(work),
            discovery: _discoveryScore(work),
            repeat:
                memory?.seen.containsKey(work.id) == true ||
                _viewed.contains(work.id),
            labels: _workKeys(work).where(specific).toSet(),
          ),
    ];
    final result = <Illusts>[];
    final counts = <int, int>{};

    var unseen = pool.where((item) => !item.repeat).length;
    while (pool.isNotEmpty && result.length < limit) {
      var best = 0;
      var high = double.negativeInfinity;
      final position = shown.length + result.length + 1;
      final explore =
          prefs?.exploreAt(position) ??
          position % FeedStyle.balanced.interval == 0;
      final lastAuthor = _tail.lastOrNull?.author;
      final alternative = pool.any(
        (item) =>
            (unseen == 0 || !item.repeat) &&
            item.work.user.id != lastAuthor &&
            memory?.less.contains(item.work.user.id) != true,
      );
      for (final (index, item) in pool.indexed) {
        // Never displace a new work with a high-affinity repeat.
        if (unseen > 0 && item.repeat) continue;
        final author = item.work.user.id;
        if (alternative && lastAuthor == author) continue;
        var overlap = 0.0;
        for (final previous in _tail) {
          final shared = previous.labels.where(item.labels.contains).length;
          if (shared > 0)
            overlap +=
                .55 +
                1.2 * shared / min(previous.labels.length, item.labels.length);
        }
        final score =
            (explore
                ? item.discovery + min(1.0, max(0.0, item.score) * .07)
                : item.score) +
            (item.adjustment?.weight(explore) ?? 0) -
            (memory?.seen.containsKey(item.work.id) == true ? 24 : 0) -
            (memory?.less.contains(author) == true ? 18 : 0) -
            overlap -
            3 * (counts[author] ?? 0);
        if (score > high) {
          high = score;
          best = index;
        }
      }
      final pick = pool.removeAt(best);
      if (!pick.repeat) unseen--;
      _tail.add((author: pick.work.user.id, labels: pick.labels));
      if (_tail.length > 3) _tail.removeAt(0);
      if (explore) _discovered.add(pick.work.id);
      final work = pick.work;
      if (pick.adjustment case final applied?) {
        if (!applied.more || !explore) _applied[work.id] = applied;
      }
      counts[work.user.id] = (counts[work.user.id] ?? 0) + 1;
      result.add(work);
    }
    if (reserve != null) {
      // Only unused new candidates can move forward, for one page at most.
      final previous = reserve.map((w) => w.id).toSet();
      pool.removeWhere(
        (item) =>
            item.repeat ||
            item.adjustment?.more == false ||
            previous.contains(item.work.id) ||
            memory?.less.contains(item.work.user.id) == true,
      );
      pool.sort((a, b) {
        final left = a.score + (a.adjustment?.weight(false) ?? 0);
        final right = b.score + (b.adjustment?.weight(false) ?? 0);
        return left != right
            ? right.compareTo(left)
            : b.discovery.compareTo(a.discovery);
      });
      reserve
        ..clear()
        ..addAll(pool.take(24).map((item) => item.work));
    }
    return result;
  }
}

class HomeRecommendations {
  HomeRecommendations(this.viewer, this.topics, {FeedComparison? comparison})
    : memory = FeedMemory(viewer),
      comparison = comparison ?? FeedComparison();
  final FeedComparison comparison;
  final FeedMemory memory;
  String reason(Illusts work) => _profile.reason(work);
  String concept(String name) => _profile.concept(name);
  List<String> get bookmarkTopics =>
      [...?_profile.history?.bookmarkTopics, ..._profile.bookmarkTopics]
          .map(concept)
          .toSet()
          .take(10)
          .map(
            (key) =>
                _profile.history?._names[key] ?? _profile._names[key] ?? key,
          )
          .toList();
  List<String> get viewedTopics => _profile.viewedTopics;
  bool excluded(Illusts work) =>
      _profile._workKeys(work).any(memory.mutedTags.contains);
  static (int, int, Future<HomeInterests>)? _cached;
  static Future<HomeInterests> longTerm(BookmarkLibraryStore library) async {
    final viewer = library.accountId;
    final revision = library.revision;
    final cached = _cached;
    if (cached != null && cached.$1 == viewer && cached.$2 == revision)
      return cached.$3;
    final task = library.recommendationRows().then(
      (rows) async => compute(_customProfile, (
        rows: rows,
        groups: await library.customAliases(),
      )),
    );
    _cached = (viewer, revision, task);
    try {
      return await task;
    } catch (_) {
      if (_cached?.$3 == task) _cached = null;
      rethrow;
    }
  }

  final TagQuery topics;
  String? _topicNext;
  TagLexicon _lexicon = const TagLexicon();
  Future<List<Illusts>>? _firstTopics;

  Future<List<Illusts>> _loadTopics(bool first) async {
    if (topics.terms.isEmpty || !_active) return [];
    final next = _topicNext;
    if (!first && (next == null || next.isEmpty)) return [];
    if (first) {
      _lexicon = await BookmarkLibraryStore(viewer).dictionary().timeout(
        const Duration(milliseconds: 650),
        onTimeout: () => const TagLexicon(),
      );
      if (!_active) return [];
    }
    final request = first
        ? apiClient.getSearchIllust(
            topics.remote(_lexicon),
            search_target: 'partial_match_for_tags',
            sort: 'date_desc',
          )
        : apiClient.getNext(next!);
    // A late page must never overwrite the next cursor after a timeout.
    final response = await request.timeout(const Duration(milliseconds: 2250));
    final result = Recommend.fromJson(response.data);
    _topicNext = result.nextUrl;
    return result.illusts
        .where((work) => topics.matches(work, _lexicon))
        .toList();
  }

  final int viewer;
  final _random = Random();
  final _shown = <int>{};
  final _seeds = <int>[];
  final _reserve = <Illusts>[];
  HomeInterests _profile = HomeInterests();

  bool get _active => accountStore.now?.userId == viewer.toString();

  Future<List<T>> _optional<T>(Future<List<T>> Function() load) async {
    try {
      return await load().timeout(const Duration(seconds: 3));
    } catch (_) {
      return [];
    }
  }

  Future<void>? _loading;
  Future<Response> fetch(bool force) {
    _loading = _refreshProfile();
    _topicNext = null;
    _firstTopics = _optional(() => _loadTopics(true));
    return apiClient.getRecommend(refresh: force);
  }

  Future<void> _refreshProfile() async {
    final library = BookmarkLibraryStore(viewer);
    final history = IllustPersistProvider();
    final saved = _optional(() async => [await longTerm(library)]);
    final latest = _optional(() async {
      final response = await apiClient.getBookmarksIllust(
        viewer,
        'public',
        null,
        refresh: true,
      );
      return Recommend.fromJson(response.data).illusts
          .where(
            (work) =>
                work.visible &&
                !work.isMuted &&
                !work.hIsNotAllow() &&
                !work.hateByUser(),
          )
          .toList();
    });
    final views = await _optional(() async {
      await history.open();
      return history.timedRecentViews(
        viewer,
        includeLegacy: accountStore.accounts.length == 1,
      );
    });
    final public = await latest;
    final full = (await saved).firstOrNull;
    if (!_active) return;
    memory.prune();
    _profile = HomeInterests(topics: topics)
      ..memory = memory
      ..history = full
      ..add([
        for (final work in public)
          (
            id: work.id,
            author: work.user.id,
            tags: work.tags.map((tag) => tag.name).toList(),
          ),
      ], bookmarks: true)
      ..addViews(views);
    _seeds
      ..clear()
      ..addAll(public.map((work) => work.id))
      ..shuffle(_random);
    // Alternate recent and older public seeds. Private bookmark IDs stay local.
    final older = [...?full?._public]..shuffle(_random);
    final fresh = _seeds.toList();
    _seeds.clear();
    for (var i = 0; i < max(older.length, fresh.length); i++) {
      if (i < older.length) _seeds.add(older[i]);
      if (i < fresh.length) _seeds.add(fresh[i]);
    }
    if (_seeds.isNotEmpty) {
      final ordered = _seeds.toSet().toList().reversed.toList();
      _seeds
        ..clear()
        ..addAll(ordered);
    }
    _shown.clear();
    _reserve.clear();
  }

  Future<List<Illusts>> prepare(List<Illusts> original, bool first) async {
    if (!_active) return [];
    if (first) await _loading;
    if (!_active) return [];
    final topicPage = first
        ? _firstTopics
        : _optional(() => _loadTopics(false));
    // Vary the starting point across refreshes, including the first screen.
    final seed = _seeds.length > 1 && first && _random.nextBool()
        ? _seeds.removeAt(_seeds.length - 2)
        : (_seeds.isEmpty ? null : _seeds.removeLast());
    final related = seed == null
        ? <Illusts>[]
        : await _optional(() async {
            final response = await apiClient.getIllustRelated(seed);
            return Recommend.fromJson(response.data).illusts;
          });
    if (!_active) return [];

    final preferred = await topicPage ?? <Illusts>[];
    if (!_active) return [];
    final additions = preferred
        .where(
          (work) =>
              !work.isBookmarked &&
              !_shown.contains(work.id) &&
              work.visible &&
              !work.isMuted &&
              !work.hIsNotAllow() &&
              !work.hateByUser(),
        )
        .take(10);
    final candidates = [...original, ...related, ...additions, ..._reserve]
        .where(
          (work) =>
              work.visible &&
              !work.isMuted &&
              !work.hIsNotAllow() &&
              !work.hateByUser(),
        )
        .toList();
    memory.prune();
    final result = _profile.rank(
      candidates,
      _shown,
      max(24, original.length),
      reserve: _reserve,
    );
    if (first) comparison.start();
    comparison.record(result, _profile, memory.seen);
    _shown.addAll(result.map((work) => work.id));
    memory.remember(result.map((work) => work.id));
    try {
      await memory.save();
    } catch (_) {
      /* A preference write must not discard a loaded page. */
    }
    return result;
  }
}
