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
Map<String, String> inferInitials(
  Iterable<String> labels, [
  Map<String, Set<String>>? ambiguous,
]) {
  final candidates = <String, Set<String>>{};
  final spellings = <String, String>{};
  for (final label in labels) {
    final words = label
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .split(RegExp(r'[\s_-]+'));
    if (words.length < 3 ||
        words.length > 6 ||
        words.any((w) => !RegExp(r'^[a-zA-Z]+$').hasMatch(w)))
      continue;
    final key = words.map((w) => w[0]).join().toLowerCase();
    if (!_concepts.containsKey(key)) {
      final concept = tagKey(label);
      (candidates[key] ??= <String>{}).add(concept);
      if (ambiguous != null) spellings.putIfAbsent(concept, () => label);
    }
  }
  for (final entry in candidates.entries) {
    if (entry.value.length > 1)
      ambiguous?[entry.key] = entry.value.map((k) => spellings[k]!).toSet();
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

/// Map a spelling to the same concept as a smart folder, retaining real
/// spellings for the server (which does not know our normalized keys).
class TagLexicon {
  final Map<String, String> links;
  final Map<String, Set<String>> forms;
  final Map<String, Set<String>> ambiguous;
  final Map<String, String> sources;
  const TagLexicon([
    this.links = const {},
    this.forms = const {},
    this.ambiguous = const {},
    this.sources = const {},
  ]);

  String explain(String term) {
    if (isLiteralTag(term)) return '仅匹配完整标签或译名，不扩展别名';
    final key = tagKey(term);
    final alternatives = ambiguous[key];
    final labels = aliases(term)
        .where((s) => s.toLowerCase() != term.toLowerCase())
        .take(10);
    final source =
        sources[key] ?? (tagAliases(term).length > 1 ? '内置别名' : '标签与译名');
    return [
      if (alternatives != null)
        '存在歧义，未自动合并 · ${alternatives.take(5).join("、")}',
      if (labels.isNotEmpty) '$source · ${labels.join("、")}' else '没有其他关联写法',
    ].join('\n');
  }

  String resolve(String name) {
    final key = tagKey(name);
    return links[key] ?? key;
  }

  List<String> aliases(String term) {
    final key = resolve(term);
    return {
      ...tagAliases(term),
      ...?forms[key],
      if (links.containsKey(tagKey(term))) key,
    }.toList();
  }

  Iterable<String> suggest(String prefix) sync* {
    final part = tagKey(prefix);
    if (part.length < 2) return;
    final seen = <String>{};
    for (final alias in links.keys) {
      if (!alias.startsWith(part)) continue;
      for (final name in forms[links[alias]] ?? const <String>{}) {
        if (!name.contains(RegExp(r'\s')) &&
            tagKey(name) != part &&
            seen.add(name))
          yield name;
        if (seen.length >= 5) return;
      }
    }
  }
}

bool isLiteralTag(String term) => term.startsWith('=') && term.length > 1;
String literalKey(String label) => '\u0000${label.toLowerCase()}';
String termKey(String term, TagLexicon lexicon) =>
    isLiteralTag(term) ? literalKey(term.substring(1)) : lexicon.resolve(term);

class TagQuery {
  final List<String> terms;
  final List<String> exclusions;
  final TagMode mode;
  final List<String> must;
  final List<List<String>> groups;
  const TagQuery(
    this.terms,
    this.mode, [
    this.exclusions = const [],
    this.must = const [],
    this.groups = const [],
  ]);

  factory TagQuery.grouped(
    Iterable<List<String>> input, {
    TagMode mode = TagMode.any,
    List<String> exclusions = const [],
    List<String> must = const [],
  }) {
    final groups = [
      for (final g in input)
        if (g.isNotEmpty) List<String>.unmodifiable(g.toSet()),
    ];
    return TagQuery(
      groups.expand((g) => g).toSet().toList(),
      mode,
      exclusions,
      must,
      groups,
    );
  }

  bool accepts(bool Function(String) hit) {
    if (groups.isEmpty)
      return mode == TagMode.all ? terms.every(hit) : terms.any(hit);
    bool matchesGroup(List<String> g) => g.any(hit);
    return mode == TagMode.all
        ? groups.every(matchesGroup)
        : groups.any(matchesGroup);
  }

  Iterable<String> get selectors sync* {
    yield* terms;
    yield* must;
    yield* exclusions.map((t) => t.substring(1));
  }

  bool get hasLiteral => selectors.any(isLiteralTag);

  TagQuery mapSelectors(String Function(String) convert) => TagQuery(
    terms.map(convert).toList(),
    mode,
    exclusions.map((t) => '-${convert(t.substring(1))}').toList(),
    must.map(convert).toList(),
    groups.map((g) => g.map(convert).toList()).toList(),
  );

  // Brackets leave parentheses in Pixiv character tags intact.
  static final _bracket = RegExp(r'\[([^\[\]]+)\]');
  static TagQuery? _readGroups(String text) {
    if (!text.startsWith('[')) return null;
    final groups = <List<String>>[];
    String? join;
    int offset = 0;
    for (final match in _bracket.allMatches(text)) {
      final op = text.substring(offset, match.start).trim();
      if (groups.isEmpty
          ? op.isNotEmpty
          : (op != 'AND' && op != 'OR') || (join != null && join != op))
        return null;
      if (groups.isNotEmpty) join = op;
      final tags = match[1]!.split(' OR ').map((t) => t.trim()).toList();
      if (tags.any((t) => t.isEmpty)) return null;
      groups.add(tags);
      offset = match.end;
    }
    if (groups.isEmpty) return null;
    final rest = text
        .substring(offset)
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty);
    if (rest.any(
      (t) => t.length < 2 || !t.startsWith('+') && !t.startsWith('-'),
    ))
      return null;
    return TagQuery.grouped(
      groups,
      mode: join == 'AND' ? TagMode.all : TagMode.any,
      exclusions: [
        for (final t in rest)
          if (t.startsWith('-')) t,
      ],
      must: [
        for (final t in rest)
          if (t.startsWith('+')) t.substring(1),
      ],
    );
  }

  factory TagQuery.parse(String input, {TagMode? mode}) {
    final grouped = _readGroups(input.trim());
    if (grouped != null) return grouped;
    final words = input
        .trim()
        .replaceAll(
          RegExp(r'\bgirls\s+band\s+cry\b', caseSensitive: false),
          'GirlsBandCry',
        )
        .split(RegExp(r'\s+'));
    final found = <String, String>{};
    final excluded = <String>[];
    final requiredTags = <String, String>{};
    var parsed = TagMode.all;
    for (final word in words) {
      if (word.isEmpty || word == 'AND') continue;
      if (word == 'OR') {
        parsed = TagMode.any;
      } else if (word.startsWith('+') && word.length > 1) {
        final term = word.substring(1);
        requiredTags.putIfAbsent(termKey(term, const TagLexicon()), () => term);
      } else if (word.startsWith('-') && word.length > 1) {
        excluded.add(word);
      } else {
        found.putIfAbsent(termKey(word, const TagLexicon()), () => word);
      }
    }
    if (found.isEmpty && requiredTags.isNotEmpty)
      return TagQuery(requiredTags.values.toList(), TagMode.all, excluded);
    return TagQuery(
      found.values.toList(),
      mode ?? parsed,
      excluded,
      requiredTags.values.toList(),
    );
  }

  List<String> get editable => groups.isNotEmpty
      ? [display]
      : [...terms, for (final term in must) '+$term', ...exclusions];

  String get display => [
    if (groups.isNotEmpty)
      groups
          .map((g) => '[' + g.join(' OR ') + ']')
          .join(mode == TagMode.any ? ' OR ' : ' AND ')
    else if (terms.isNotEmpty)
      terms.join(mode == TagMode.any ? ' OR ' : ' '),
    for (final tag in must) '+$tag',
    ...exclusions,
  ].join(' ');

  String get pixiv => remote(const TagLexicon());
  String remote(TagLexicon lexicon) {
    Iterable<String> expand(String term) =>
        (isLiteralTag(term) ? [term.substring(1)] : lexicon.aliases(term))
            .where(
              (label) =>
                  label == term ||
                  (isLiteralTag(term) && label == term.substring(1)) ||
                  (!label.contains(RegExp(r'[\s()]')) &&
                      !label.startsWith('-') &&
                      !label.startsWith('+') &&
                      label != 'OR' &&
                      label != 'AND'),
            )
            .take(14);
    if (terms.isEmpty) return display;
    String group(Iterable<String> labels) {
      final unique = {for (final label in labels) label.toLowerCase(): label}
          .values;
      return unique.length == 1
          ? unique.first
          : '( ' + unique.join(' OR ') + ' )';
    }

    return [
      if (groups.isNotEmpty && mode == TagMode.all)
        for (final g in groups) group(g.expand(expand))
      else if (mode == TagMode.any && terms.isNotEmpty)
        group(terms.expand(expand))
      else
        for (final term in terms) group(expand(term)),
      for (final term in must) group(expand(term)),
      for (final word in exclusions)
        for (final label in expand(word.substring(1))) '-$label',
    ].join(' ');
  }

  bool matches(Illusts artwork, [TagLexicon lexicon = const TagLexicon()]) {
    if (terms.isEmpty) return false;
    final labels = {
      for (final tag in artwork.tags) ...[
        lexicon.resolve(tag.name),
        if (tag.translatedName case final translation?)
          lexicon.resolve(translation),
      ],
    };
    bool hit(String term) => isLiteralTag(term)
        ? literalHit(artwork, term)
        : tagAliases(term).any((name) {
            final key = lexicon.resolve(name);
            return key.isNotEmpty &&
                labels.any(
                  (label) =>
                      label == key ||
                      (groups.isEmpty &&
                          key.length >= 4 &&
                          tagAliases(term).length == 1 &&
                          label.contains(key)),
                );
          });
    if (!must.every(hit) || exclusions.any((word) => hit(word.substring(1))))
      return false;
    return accepts(hit);
  }

  static bool literalHit(Illusts artwork, String term) {
    final label = term.substring(1).toLowerCase();
    return artwork.tags.any(
      (t) =>
          t.name.toLowerCase() == label ||
          t.translatedName?.toLowerCase() == label,
    );
  }

  (String, List<String>) sql(
    String column, [
    TagLexicon lexicon = const TagLexicon(),
    bool suggest = false,
  ]) {
    final args = <String>[];
    String group(String term) {
      if (isLiteralTag(term)) {
        args.add('\n${term.substring(1).toLowerCase()}\n');
        return 'instr($column || char(10), ?) > 0';
      }
      final labels = lexicon
          .aliases(term)
          .take(24)
          .map((tag) => tag.toLowerCase())
          .toSet();
      if (labels.contains('girlsbandcry'))
        labels.addAll([
          'girls band cry',
          'girls_band_cry',
          'girls-band-cry',
          'ｇｂｃ',
        ]);
      // Known aliases are whole tags. Keep title keywords and plain
      // partial queries searchable without matching GBC inside GBCextra.
      if (!suggest &&
          (labels.length > 1 || lexicon.links.containsKey(tagKey(term)))) {
        args.add(term.toLowerCase());
        args.addAll(labels.map((label) => '\n$label\n'));
        final names = List.filled(
          labels.length,
          'instr($column || char(10), ?) > 0',
        ).join(' OR ');
        final wholeTag =
            tagAliases(term).length > 1 ||
            lexicon.links.containsKey(tagKey(term));
        final field = wholeTag
            ? 'substr($column,1,instr($column,char(10))-1)'
            : column;
        return '(instr($field,?)>0 OR $names)';
      }
      args.addAll(labels);
      return '(' +
          List.filled(labels.length, 'instr($column, ?) > 0').join(' OR ') +
          ')';
    }

    final clauses = [
      if (groups.isNotEmpty)
        '(' +
            groups
                .map((g) => '(' + g.map(group).join(' OR ') + ')')
                .join(mode == TagMode.all ? ' AND ' : ' OR ') +
            ')'
      else if (terms.isNotEmpty)
        '(' +
            terms.map(group).join(mode == TagMode.all ? ' AND ' : ' OR ') +
            ')',
      for (final term in must) group(term),
      for (final word in exclusions) 'NOT ' + group(word.substring(1)),
    ];
    return (clauses.isEmpty ? '0' : clauses.join(' AND '), args);
  }
}
