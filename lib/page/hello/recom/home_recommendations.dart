import 'dart:math';

import 'package:dio/dio.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/main.dart' show accountStore;
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';

typedef InterestSample = ({int id, int author, List<String> tags});

class HomeInterests {
  HomeInterests({this.topics = const TagQuery([], TagMode.all)});
  final TagQuery topics;
  final _authors = <int, double>{};
  final _tags = <String, double>{};
  final _saved = <int>{};
  final _viewed = <int>{};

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

  static Set<String> _labels(Iterable<String> tags) => tags
      .map((tag) => tag.trim().toLowerCase())
      .where((tag) => tag.isNotEmpty && !_generic.contains(tag))
      .toSet();

  void add(Iterable<InterestSample> samples, {required bool bookmarks}) {
    for (final (index, item) in samples.indexed) {
      if (bookmarks) {
        if (!_saved.add(item.id)) continue;
      } else if (!_viewed.add(item.id) || _saved.contains(item.id)) {
        continue;
      }
      final weight = bookmarks ? 4 / (1 + index / 80) : 1 / (1 + index / 30);
      _authors[item.author] = (_authors[item.author] ?? 0) + weight;
      for (final tag in _labels(item.tags)) {
        _tags[tag] = (_tags[tag] ?? 0) + weight;
      }
    }
  }

  double _score(Illusts work) {
    final matches = [
      for (final tag in _labels(work.tags.map((tag) => tag.name)))
        if (_tags.containsKey(tag)) log(1 + _tags[tag]!),
    ]..sort((a, b) => b.compareTo(a));
    final author = log(1 + (_authors[work.user.id] ?? 0));
    final affinity = matches
        .take(3)
        .fold<double>(0, (sum, value) => sum + value);
    final boost = topics.matches(work) ? 14.0 : 0.0;
    return boost + 2 * author + affinity - (_viewed.contains(work.id) ? 12 : 0);
  }

  List<Illusts> rank(List<Illusts> candidates, Set<int> shown, int limit) {
    final unique = <int>{};
    final pool = [
      for (final work in candidates)
        if (!shown.contains(work.id) &&
            unique.add(work.id) &&
            !work.isBookmarked &&
            !_saved.contains(work.id))
          (work: work, score: _score(work)),
    ];
    final result = <Illusts>[];
    final counts = <int, int>{};
    while (pool.isNotEmpty && result.length < limit) {
      var best = 0;
      var high = double.negativeInfinity;
      // Reserve every sixth slot for discovery in Pixiv's original order.
      final explore = result.length % 6 == 5;
      for (final (index, item) in pool.indexed) {
        final author = item.work.user.id;
        final recent = result.lastOrNull?.user.id == author;
        final score =
            (explore
                ? (_viewed.contains(item.work.id) ? -12.0 : 0.0)
                : item.score) -
            3 * (counts[author] ?? 0) -
            (recent ? 10 : 0);
        if (score > high) {
          high = score;
          best = index;
        }
      }
      final work = pool.removeAt(best).work;
      counts[work.user.id] = (counts[work.user.id] ?? 0) + 1;
      result.add(work);
    }
    return result;
  }
}

class HomeRecommendations {
  HomeRecommendations(this.viewer, this.topics);
  final TagQuery topics;
  String? _topicNext;
  Future<List<Illusts>>? _firstTopics;

  Future<List<Illusts>> _loadTopics(bool first) async {
    if (topics.terms.isEmpty || !_active) return [];
    final next = _topicNext;
    if (!first && (next == null || next.isEmpty)) return [];
    final request = first
        ? apiClient.getSearchIllust(
            topics.pixiv,
            search_target: 'partial_match_for_tags',
            sort: 'date_desc',
          )
        : apiClient.getNext(next!);
    // A late page must never overwrite the next cursor after a timeout.
    final response = await request.timeout(const Duration(seconds: 3));
    final result = Recommend.fromJson(response.data);
    _topicNext = result.nextUrl;
    return result.illusts.where(topics.matches).toList();
  }

  final int viewer;
  final _random = Random();
  final _shown = <int>{};
  final _seeds = <int>[];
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
    final samples = await Future.wait([
      for (final visibility in BookmarkVisibility.values)
        _optional(() => library.recommendationSample(visibility)),
      _optional(() async {
        await history.open();
        return history.recentViews(
          viewer,
          includeLegacy: accountStore.accounts.length == 1,
        );
      }),
    ]);
    final public = await latest;
    if (!_active) return;
    _profile = HomeInterests(topics: topics)
      ..add([
        for (final work in public)
          (
            id: work.id,
            author: work.user.id,
            tags: work.tags.map((tag) => tag.name).toList(),
          ),
        ...samples[0],
      ], bookmarks: true)
      ..add(samples[1], bookmarks: true)
      ..add(samples[2], bookmarks: false);
    _seeds
      ..clear()
      ..addAll(public.map((work) => work.id))
      ..shuffle(_random);
    _shown.clear();
  }

  Future<List<Illusts>> prepare(List<Illusts> original, bool first) async {
    if (!_active) return [];
    if (first) await _loading;
    if (!_active) return [];
    final topicPage = first
        ? _firstTopics
        : _optional(() => _loadTopics(false));
    final seed = _seeds.lastOrNull;
    final related = seed == null
        ? <Illusts>[]
        : await _optional(() async {
            final response = await apiClient.getIllustRelated(seed);
            return Recommend.fromJson(response.data).illusts;
          });
    if (!_active) return [];
    if (seed != null) _seeds.removeLast();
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
    final candidates = [...original, ...related, ...additions]
        .where(
          (work) =>
              work.visible &&
              !work.isMuted &&
              !work.hIsNotAllow() &&
              !work.hateByUser(),
        )
        .toList();
    final result = _profile.rank(candidates, _shown, max(24, original.length));
    if (result.isEmpty) {
      // Keep the feed scrollable if every available candidate was bookmarked.
      final seen = {..._shown};
      result.addAll(candidates.where((work) => seen.add(work.id)).take(24));
    }
    _shown.addAll(result.map((work) => work.id));
    return result;
  }
}
