import 'package:pixez/models/illust.dart';

enum TagMode { all, any }

// Each group represents one concept. The first entry is its Pixiv tag.
const _groups = [
  ['ガールズバンドクライ', 'GirlsBandCry', 'GBC', 'ガルクラ', '少女乐队的呐喊', '少女樂團吶喊吧'],
  ['ぼっち・ざ・ろっく!', 'ぼっち・ざ・ろっく！', '孤独摇滚', '孤獨搖滾', 'BocchiTheRock'],
  ['原神', 'GenshinImpact'],
  ['ブルーアーカイブ', 'ブルアカ', '碧蓝档案', '蔚蓝档案', 'BlueArchive'],
  ['崩壊スターレイル', '崩坏星穹铁道', 'HonkaiStarRail'],
  ['アークナイツ', '明日方舟', 'Arknights'],
];

String _key(String input) =>
    input.toLowerCase().replaceAll(RegExp(r'[\s_・:：-]'), '');

final _aliases = {
  for (final group in _groups)
    for (final name in group) _key(name): group,
};

List<String> tagAliases(String tag) {
  final group = _aliases[_key(tag)];
  return group == null ? [tag] : {...group, tag}.toList();
}

Iterable<String> aliasSuggestions(String prefix) sync* {
  final key = _key(prefix);
  if (key.isEmpty) return;
  for (final group in _groups) {
    if (group.any((name) => _key(name).startsWith(key))) yield group.first;
  }
}

class TagQuery {
  final List<String> terms;
  final List<String> exclusions;
  final TagMode mode;
  const TagQuery(this.terms, this.mode, [this.exclusions = const []]);

  factory TagQuery.parse(String input, {TagMode? mode}) {
    final words = input
        .trim()
        .replaceAll(
          RegExp(r'\bgirls\s+band\s+cry\b', caseSensitive: false),
          'GirlsBandCry',
        )
        .split(RegExp(r'\s+'));
    final found = <String, String>{};
    final excluded = <String>[];
    var parsed = TagMode.all;
    for (final word in words) {
      if (word.isEmpty || word == 'AND') continue;
      if (word == 'OR') {
        parsed = TagMode.any;
      } else if (word.startsWith('-') && word.length > 1) {
        excluded.add(word);
      } else {
        found.putIfAbsent(tagAliases(word).first.toLowerCase(), () => word);
      }
    }
    return TagQuery(found.values.toList(), mode ?? parsed, excluded);
  }

  String get display => [
    if (terms.isNotEmpty) terms.join(mode == TagMode.any ? ' OR ' : ' '),
    ...exclusions,
  ].join(' ');

  String get pixiv {
    if (terms.isEmpty) return display;
    String group(Iterable<String> labels) {
      final unique = {
        for (final label in labels) label.toLowerCase(): label,
      }.values;
      return unique.length == 1
          ? unique.first
          : '( ' + unique.join(' OR ') + ' )';
    }

    return [
      if (mode == TagMode.any && terms.isNotEmpty)
        group(terms.expand(tagAliases))
      else
        for (final term in terms) group(tagAliases(term)),
      ...exclusions,
    ].join(' ');
  }

  bool matches(Illusts artwork) {
    if (terms.isEmpty) return false;
    final labels = {
      for (final tag in artwork.tags) ...[
        _key(tag.name),
        if (tag.translatedName case final translation?) _key(translation),
      ],
    };
    bool hit(String term) => tagAliases(term).any((name) {
      final key = _key(name);
      return key.isNotEmpty &&
          labels.any(
            (label) => label == key || (key.length >= 4 && label.contains(key)),
          );
    });
    if (exclusions.any((word) => hit(word.substring(1)))) return false;
    return mode == TagMode.all ? terms.every(hit) : terms.any(hit);
  }

  (String, List<String>) sql(String column) {
    final args = <String>[];
    String group(String term) {
      final labels = tagAliases(term).map((tag) => tag.toLowerCase()).toSet();
      if (labels.contains('girlsbandcry')) labels.add('girls band cry');
      args.addAll(labels);
      return '(' +
          List.filled(labels.length, 'instr($column, ?) > 0').join(' OR ') +
          ')';
    }

    final clauses = [
      if (terms.isNotEmpty)
        '(' +
            terms.map(group).join(mode == TagMode.all ? ' AND ' : ' OR ') +
            ')',
      for (final word in exclusions) 'NOT ' + group(word.substring(1)),
    ];
    return (clauses.isEmpty ? '0' : clauses.join(' AND '), args);
  }
}
