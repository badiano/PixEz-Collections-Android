import 'dart:async';
import 'package:pixez/main.dart' show accountStore;
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';

import 'package:material_ui/material_ui.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/tag_query.dart';

class TagModePicker extends StatelessWidget {
  const TagModePicker({super.key, required this.mode, required this.onChanged});
  final TagMode mode;
  final ValueChanged<TagMode> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: SegmentedButton<TagMode>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: TagMode.all, label: Text('全部匹配 AND')),
        ButtonSegment(value: TagMode.any, label: Text('任一匹配 OR')),
      ],
      selected: {mode},
      onSelectionChanged: (value) => onChanged(value.single),
    ),
  );
}

/// Keep the original text editable. Picking a suggestion completes only the last tag.
class TagSuggestions extends StatefulWidget {
  const TagSuggestions({
    super.key,
    required this.input,
    required this.onPick,
    this.local = false,
  });
  final String input;
  final bool local;
  final ValueChanged<String> onPick;

  @override
  State<TagSuggestions> createState() => _TagSuggestionsState();
}

class _TagSuggestionsState extends State<TagSuggestions> {
  Timer? _timer;
  List<String> _items = [];
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _suggest();
  }

  @override
  void didUpdateWidget(TagSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.input != widget.input) _suggest();
  }

  void _suggest() {
    _timer?.cancel();
    final generation = ++_generation;
    final last = widget.input.split(RegExp(r'\s+')).last;
    _items = aliasSuggestions(last).toList();
    if (last.isEmpty || last.contains('://') || int.tryParse(last) != null)
      return;
    _timer = Timer(const Duration(milliseconds: 250), () async {
      try {
        final lexicon = await searchLexicon();
        if (!mounted || generation != _generation) return;
        setState(() => _items = {..._items, ...lexicon.suggest(last)}.toList());
        if (widget.local) return;
        final words = await apiClient.getSearchAutoCompleteKeywords(last);
        if (!mounted || generation != _generation) return;
        setState(
          () => _items = {
            ..._items,
            for (final tag in words.tags) tag.name,
          }.take(10).toList(),
        );
      } catch (_) {
        // Local aliases remain usable while offline.
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        spacing: 8,
        children: [
          for (final tag in _items)
            ActionChip(label: Text(tag), onPressed: () => widget.onPick(tag)),
        ],
      ),
    );
  }
}

void completeTag(TextEditingController controller, String tag) {
  final text = controller.text.replaceFirst(RegExp(r'\S*$'), '$tag ');
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
}

Future<TagLexicon> searchLexicon() async {
  try {
    final viewer = int.tryParse(accountStore.now?.userId ?? '');
    if (viewer != null) {
      final lexicon = await BookmarkLibraryStore(
        viewer,
      ).dictionary().timeout(const Duration(seconds: 3));
      if (accountStore.now?.userId == viewer.toString()) return lexicon;
    }
  } catch (_) {
    /* Ordinary online search still works without an index. */
  }
  return const TagLexicon();
}

class CombineTagsButton extends StatelessWidget {
  final TagQuery initial;
  final ValueChanged<TagQuery> apply;
  final bool local;
  const CombineTagsButton({
    super.key,
    required this.initial,
    required this.apply,
    this.local = false,
  });
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '组合标签',
    icon: const Icon(Icons.playlist_add_check_rounded),
    onPressed: () async {
      FocusScope.of(context).unfocus();
      final result = await showModalBottomSheet<TagQuery>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _CombineTags(initial, local),
      );
      if (context.mounted && result != null) apply(result);
    },
  );
}

class _CombineTags extends StatefulWidget {
  const _CombineTags(this.initial, this.local);
  final TagQuery initial;
  final bool local;
  @override
  State<_CombineTags> createState() => _CombineTagsState();
}

class _CombineTagsState extends State<_CombineTags> {
  late final fields = [
    TextEditingController(
      text: widget.initial.mode == TagMode.any
          ? widget.initial.terms.join(' ')
          : '',
    ),
    TextEditingController(
      text: [
        if (widget.initial.mode == TagMode.all) ...widget.initial.terms,
        ...widget.initial.must,
      ].join(' '),
    ),
    TextEditingController(
      text: widget.initial.exclusions.map((t) => t.substring(1)).join(' '),
    ),
  ];
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  TagQuery get query {
    final terms = fields.map((f) => TagQuery.parse(f.text).terms).toList();
    final exclusions = [for (final t in terms[2]) '-$t'];
    if (terms[0].isEmpty) return TagQuery(terms[1], TagMode.all, exclusions);
    return TagQuery(terms[0], TagMode.any, exclusions, terms[1]);
  }

  @override
  Widget build(BuildContext context) {
    final rule = query;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('组合标签', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('多个标签用空格分开。相同含义的标签会自动合并。'),
            for (final (i, name) in ['包含任意一个', '必须全部包含', '排除这些标签'].indexed) ...[
              const SizedBox(height: 16),
              TextField(
                controller: fields[i],
                maxLength: 72,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: name,
                  hintText: ['gbc 孤独摇滚', '吉他', '漫画'][i],
                  counterText: '',
                ),
              ),
              TagSuggestions(
                input: fields[i].text,
                local: widget.local,
                onPick: (tag) => setState(() => completeTag(fields[i], tag)),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    for (final f in fields) {
                      f.clear();
                    }
                  }),
                  child: const Text('清空'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: rule.terms.isEmpty
                      ? null
                      : () => Navigator.pop(context, rule),
                  child: const Text('应用组合'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
