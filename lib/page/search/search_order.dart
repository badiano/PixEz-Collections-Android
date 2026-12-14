import 'package:pixez/models/illust.dart';
import 'package:pixez/page/search/tag_query.dart';

enum SearchOrder { relevance, bookmarks, original }

String normalizeSearch(String input) =>
    input.trim().split(RegExp(r'\s+')).join(' ');

/// Rank each response separately so loading more never moves earlier cards.
List<Illusts> orderSearchPage(
  List<Illusts> page,
  String query,
  SearchOrder order,
) {
  if (order == SearchOrder.original) return page;
  final terms = [
    for (final term in TagQuery.parse(query).terms)
      tagAliases(term).map((name) => name.toLowerCase()).toSet(),
  ];
  int score(Illusts work) {
    if (order == SearchOrder.bookmarks) return 0;
    final tags = {
      for (final tag in work.tags) ...[
        tag.name.toLowerCase(),
        tag.name.toLowerCase().replaceAll(" ", ""),
        if (tag.translatedName case final translated?) ...[
          translated.toLowerCase(),
          translated.toLowerCase().replaceAll(" ", ""),
        ],
      ],
    };
    final title = work.title.toLowerCase();
    var coverage = 0;
    var strength = 0;
    for (final term in terms) {
      if (term.any(tags.contains) || term.contains(title)) {
        strength += 3;
      } else if (tags.any((tag) => term.any(tag.contains))) {
        strength += 2;
      } else if (term.any(title.contains)) {
        strength++;
      } else {
        continue;
      }
      coverage++;
    }
    return coverage * (terms.length * 3 + 1) + strength;
  }

  final ranked = [
    for (final (index, work) in page.indexed)
      (index: index, work: work, score: score(work)),
  ];
  ranked.sort((a, b) {
    final relevance = b.score.compareTo(a.score);
    if (relevance != 0) return relevance;
    final popularity = b.work.totalBookmarks.compareTo(a.work.totalBookmarks);
    return popularity != 0 ? popularity : a.index.compareTo(b.index);
  });
  return [for (final entry in ranked) entry.work];
}
