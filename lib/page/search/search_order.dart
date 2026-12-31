import 'dart:math';

import 'package:pixez/models/illust.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/page/search/tag_query.dart';

enum SearchOrder {
  relevance('智能排序'),
  personal('个性化排序'),
  exact('精确标签'),
  bookmarks('高收藏'),
  recent('近期热门'),
  discovery('冷门佳作'),
  newest('最新发布'),
  random('随机浏览'),
  original('原排序');

  const SearchOrder(this.label);
  final String label;
}

String normalizeSearch(String input) =>
    input.trim().split(RegExp(r'\s+')).join(' ');

/// Only reorder the new window. A failed speculative fetch leaves its cursor
/// intact so loading more can retry without losing the successful pages.
Future<Recommend> searchWindow(
  Recommend first,
  Future<Recommend> Function(String) next, {
  int pages = 3,
  bool Function()? active,
}) async {
  final seen = <int>{};
  final cursors = <String>{};
  final items = <Illusts>[];
  var page = first;
  final clock = Stopwatch()..start();
  for (var i = 1; ; i++) {
    items.addAll(page.illusts.where((work) => seen.add(work.id)));
    final cursor = page.nextUrl;
    if (cursor == null || cursor.isEmpty || !cursors.add(cursor))
      return Recommend(illusts: items);
    final left =
        Duration(milliseconds: pages <= 3 ? 2600 : pages * 850) - clock.elapsed;
    if (i >= pages || left.isNegative || active?.call() == false) break;
    try {
      page = await next(cursor).timeout(left);
    } catch (_) {
      break;
    }
  }
  return Recommend(illusts: items, nextUrl: page.nextUrl);
}

class SearchFilters {
  String kind = '', shape = '';
  DateTime? start, end;
  int? recentDays;
  void recent(int days, {DateTime? today}) {
    final now = today ?? DateTime.now();
    dates(DateTime(now.year, now.month, now.day - days + 1), now);
    recentDays = days;
  }

  List<String> excludedTags = [];
  static DateTime day(DateTime value) =>
      DateTime(value.year, value.month, value.day);
  DateTime? get until =>
      end == null ? null : DateTime(end!.year, end!.month, end!.day + 1);
  void dates(DateTime? from, DateTime? to) {
    recentDays = null;
    start = from == null ? null : day(from);
    end = to == null ? null : day(to);
  }

  String get dateLabel => start == null || end == null
      ? '不限'
      : '${start!.toIso8601String().substring(0, 10)} 至 ${end!.toIso8601String().substring(0, 10)}';
  String get summary {
    String range(int a, int b) => b == 0
        ? '≥$a'
        : a == 0
        ? '≤$b'
        : a == b
        ? '$a'
        : '$a–$b';
    return [
      if (minPages + maxPages > 0) '页数${range(minPages, maxPages)}',
      if (minBookmarks + maxBookmarks > 0)
        '收藏${range(minBookmarks, maxBookmarks)}',
      if (start != null) recentDays == null ? dateLabel : '近$recentDays天',
      if (excludedTags.isNotEmpty) '排除 ${excludedTags.join('、')}',
    ].join(' · ');
  }

  int minPages = 0, maxPages = 0, minBookmarks = 0, maxBookmarks = 0;
  bool hd = false, hideSaved = false, hideSeen = false, following = false;
  bool get active =>
      start != null ||
      end != null ||
      excludedTags.isNotEmpty ||
      kind.isNotEmpty ||
      shape.isNotEmpty ||
      minPages + maxPages + minBookmarks + maxBookmarks > 0 ||
      hd ||
      hideSaved ||
      hideSeen ||
      following;
  bool get valid =>
      ((start == null && end == null) ||
          (start != null && end != null && !start!.isAfter(end!))) &&
      (maxPages == 0 || maxPages >= minPages) &&
      (maxBookmarks == 0 || maxBookmarks >= minBookmarks);
  bool accepts(
    Illusts work,
    Set<int> seen, {
    TagLexicon lexicon = const TagLexicon(),
  }) {
    if (start != null || end != null) {
      final created = DateTime.tryParse(work.createDate);
      if (created == null ||
          (start != null && created.isBefore(start!)) ||
          (end != null && !created.isBefore(until!)))
        return false;
    }
    if (excludedTags.isNotEmpty) {
      final blocked = excludedTags.map(lexicon.resolve).toSet();
      for (final tag in work.tags) {
        if (blocked.contains(lexicon.resolve(tag.name)) ||
            (tag.translatedName != null &&
                blocked.contains(lexicon.resolve(tag.translatedName!))))
          return false;
      }
    }
    if (kind.isNotEmpty && work.type != kind) return false;
    if (shape == '横图' && work.width <= work.height ||
        shape == '竖图' && work.height <= work.width ||
        shape == '方图' && work.height != work.width)
      return false;
    if (work.pageCount < minPages || maxPages > 0 && work.pageCount > maxPages)
      return false;
    if (work.totalBookmarks < minBookmarks ||
        maxBookmarks > 0 && work.totalBookmarks > maxBookmarks)
      return false;
    return !(hd && min(work.width, work.height) < 1080 ||
        hideSaved && work.isBookmarked ||
        hideSeen && seen.contains(work.id) ||
        following && work.user.isFollowed != true);
  }

  Map<String, dynamic> toJson() => {
    'recentDays': recentDays,
    'from': start?.toIso8601String(),
    'through': end?.toIso8601String(),
    'exclude': excludedTags,
    'kind': kind,
    'shape': shape,
    'minP': minPages,
    'maxP': maxPages,
    'minB': minBookmarks,
    'maxB': maxBookmarks,
    'hd': hd,
    'saved': hideSaved,
    'seen': hideSeen,
    'follow': following,
  };
  SearchFilters();
  SearchFilters.fromJson(Map<String, dynamic> m) {
    dates(
      DateTime.tryParse(m['from'] ?? ''),
      DateTime.tryParse(m['through'] ?? ''),
    );
    final days = m['recentDays'];
    if (days is int && days > 0 && days <= 365) recent(days);
    excludedTags = List<String>.from(m['exclude'] ?? const []);
    kind = m['kind'];
    shape = m['shape'];
    minPages = m['minP'];
    maxPages = m['maxP'];
    minBookmarks = m['minB'];
    maxBookmarks = m['maxB'];
    hd = m['hd'];
    hideSaved = m['saved'];
    hideSeen = m['seen'];
    following = m['follow'];
  }
}

List<Illusts> orderSearchPage(
  List<Illusts> page,
  String query,
  SearchOrder order, {
  TagLexicon lexicon = const TagLexicon(),
  Set<String> interests = const {},
  double Function(Illusts)? affinity,
  bool tagSearch = true,
}) {
  final rule = TagQuery.parse(query);
  final terms = [
    ...rule.terms,
    ...rule.must,
  ].map(lexicon.resolve).where((t) => t.isNotEmpty).toSet();
  final now = DateTime.now();
  final ranked = <(int, Illusts, double)>[];
  for (final (index, work) in page.indexed) {
    final tags = {
      for (final tag in work.tags) ...[
        lexicon.resolve(tag.name),
        if (tag.translatedName case final name?) lexicon.resolve(name),
      ],
    };
    bool hit(String label) => isLiteralTag(label)
        ? TagQuery.literalHit(work, label)
        : tags.contains(lexicon.resolve(label));
    if (tagSearch &&
        (!rule.must.every(hit) ||
            rule.exclusions.any((t) => hit(t.substring(1)))))
      continue;
    if (tagSearch &&
        rule.terms.isNotEmpty &&
        (rule.terms.any(isLiteralTag) ||
            rule.groups.isNotEmpty ||
            rule.terms.every(
              (term) =>
                  tagAliases(term).length > 1 ||
                  lexicon.links.containsKey(tagKey(term)),
            )) &&
        !rule.accepts(hit))
      continue;
    if (order == SearchOrder.exact && !rule.accepts(hit)) continue;
    final title = tagKey(work.title);
    var coverage = 0, strength = 0;
    for (final term in terms) {
      if (tags.contains(term) || title == term) {
        strength += 3;
      } else if (tags.any((label) => label.contains(term))) {
        strength += 2;
      } else if (title.contains(term)) {
        strength++;
      } else {
        continue;
      }
      coverage++;
    }
    final likes = work.totalBookmarks;
    final views = max(likes, work.totalView);
    final date = DateTime.tryParse(work.createDate);
    final days = date == null ? 3650 : max(0, now.difference(date).inDays);
    final quality = (likes + 2) / (views + 100);
    final value = switch (order) {
      SearchOrder.original || SearchOrder.random => 0.0,
      SearchOrder.newest => (date?.millisecondsSinceEpoch ?? 0).toDouble(),
      SearchOrder.recent => log(1 + likes) / pow(1 + days / 7, 0.7),
      SearchOrder.discovery => quality * log(1 + likes) / sqrt(1 + likes / 500),
      SearchOrder.bookmarks => likes.toDouble(),
      SearchOrder.personal =>
        coverage * (terms.length * 3 + 1) +
            strength +
            .38 * (affinity?.call(work) ?? 0) +
            min(.20, log(likes + 1) / 60),
      _ =>
        coverage * (terms.length * 3 + 1) +
            strength +
            min(0.45, tags.where(interests.contains).length * 0.15) +
            min(0.45, log(likes + 1) / 32),
    };
    ranked.add((index, work, value.toDouble()));
  }
  if (order == SearchOrder.random) {
    ranked.shuffle();
  } else if (order != SearchOrder.original) {
    ranked.sort((a, b) {
      final diff = b.$3.compareTo(a.$3);
      return diff == 0 ? a.$1.compareTo(b.$1) : diff;
    });
  }
  return [for (final item in ranked) item.$2];
}
