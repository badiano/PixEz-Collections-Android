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
  int minPages = 0, maxPages = 0, minBookmarks = 0, maxBookmarks = 0;
  bool hd = false, hideSaved = false, hideSeen = false, following = false;
  bool get active =>
      kind.isNotEmpty ||
      shape.isNotEmpty ||
      minPages + maxPages + minBookmarks + maxBookmarks > 0 ||
      hd ||
      hideSaved ||
      hideSeen ||
      following;
  bool get valid =>
      (maxPages == 0 || maxPages >= minPages) &&
      (maxBookmarks == 0 || maxBookmarks >= minBookmarks);
  bool accepts(Illusts work, Set<int> seen) {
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
    bool hit(String label) => tags.contains(lexicon.resolve(label));
    if (tagSearch &&
        (!rule.must.every(hit) ||
            rule.exclusions.any((t) => hit(t.substring(1)))))
      continue;
    if (tagSearch &&
        rule.terms.isNotEmpty &&
        rule.terms.every(
          (term) =>
              tagAliases(term).length > 1 ||
              lexicon.links.containsKey(tagKey(term)),
        ) &&
        !(rule.mode == TagMode.all
            ? rule.terms.every(hit)
            : rule.terms.any(hit)))
      continue;
    if (order == SearchOrder.exact &&
        !(rule.mode == TagMode.all
            ? rule.terms.every(hit)
            : rule.terms.any(hit)))
      continue;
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
