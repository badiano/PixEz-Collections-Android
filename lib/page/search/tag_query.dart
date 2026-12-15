import 'package:pixez/models/illust.dart';

enum TagMode { all, any }

// Each group represents one concept. The first entry is its Pixiv tag.
const _groups = [
  [
    'ガールズバンドクライ',
    'GirlsBandCry',
    'GBC',
    'ガルクラ',
    '少女乐队的呐喊',
    '少女樂團吶喊吧',
    '少女樂隊的吶喊',
    '少女乐团呐喊吧',
  ],
  ['ぼっち・ざ・ろっく!', 'ぼっち・ざ・ろっく！', '孤独摇滚', '孤獨搖滾', 'BocchiTheRock', 'BTR', 'ぼざろ'],
  ['原神', 'GenshinImpact'],
  ['ブルーアーカイブ', 'ブルアカ', '碧蓝档案', '蔚蓝档案', 'BlueArchive', '蔚藍檔案'],
  ['崩壊スターレイル', '崩坏星穹铁道', 'HonkaiStarRail', '崩壊:スターレイル', '崩壞星穹鐵道', 'HSR'],
  ['アークナイツ', '明日方舟', 'Arknights', '明日方舟手游'],
  ['BanG_Dream!', 'BanGDream', 'バンドリ', '邦邦'],
  ['けいおん!', 'K-ON!', '轻音少女', '輕音少女'],
  ['プロセカ', 'ProjectSekai', '世界计划', '世界計畫', 'PJSK'],
  ['初音ミク', '初音未来', '初音未來', 'HatsuneMiku'],
  ['東方Project', '东方Project', 'TouhouProject', '東方', '东方'],
  ['リコリス・リコイル', 'LycorisRecoil', '莉可丽丝', '莉可麗絲', 'リコリコ'],
  ['学園アイドルマスター', '学マス', '学园偶像大师', 'GakuenIdolmaster'],
  ['葬送のフリーレン', '葬送的芙莉莲', '葬送的芙莉蓮', 'FrierenBeyondJourneysEnd'],
  ['井芹仁菜', 'IseriNina', 'NinaIseri'],
  ['河原木桃香', 'KawaragiMomoka', 'MomokaKawaragi'],
  ['安和すばる', '安和昴', 'AwaSubaru', 'SubaruAwa'],
  ['トゲナシトゲアリ', 'TogenashiTogeari', 'トゲトゲ'],
];

final _spacing = RegExp(r'[\s_・:：!！‐‑–—-]');
final _wide = RegExp(r'[！-～]');
String _key(String input) => input
    .replaceAllMapped(
      _wide,
      (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xfee0),
    )
    .toLowerCase()
    .replaceAll(_spacing, '');

String tagKey(String label) {
  final key = _key(label.trim().replaceFirst(RegExp(r'^[#＃]'), ''));
  return _concepts[key] ?? key;
}

final _concepts = {
  for (final group in _groups)
    for (final alias in group) _key(alias): _key(group.first),
};

/// Infer initials only for unambiguous multi-word Latin tags in this library.
/// Never merge two titles just because they share an abbreviation.
Map<String, String> inferInitials(Iterable<String> labels) {
  final candidates = <String, Set<String>>{};
  for (final label in labels) {
    final words = label
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .split(RegExp(r'[\s_-]+'));
    if (words.length < 3 ||
        words.length > 6 ||
        words.any((w) => !RegExp(r'^[a-zA-Z]+$').hasMatch(w)))
      continue;
    final key = words.map((w) => w[0]).join().toLowerCase();
    if (!_concepts.containsKey(key))
      (candidates[key] ??= <String>{}).add(tagKey(label));
  }
  return {
    for (final entry in candidates.entries)
      if (entry.value.length == 1) entry.key: entry.value.single,
  };
}

final _aliases = {
  for (final group in _groups)
    for (final name in group) _key(name): group,
};

List<String> tagAliases(String tag) {
  final group = _aliases[tagKey(tag)];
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
      if (labels.contains('girlsbandcry'))
        labels.addAll([
          'girls band cry',
          'girls_band_cry',
          'girls-band-cry',
          'ｇｂｃ',
        ]);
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
