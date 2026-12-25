import 'package:pixez/er/prefer.dart';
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

typedef TagPreviewBuilder = Widget Function(TagQuery rule);

class CombineTagsButton extends StatelessWidget {
  final TagQuery initial;
  final ValueChanged<TagQuery> apply;
  final bool local;
  final TagPreviewBuilder? preview;
  final String? folderId;
  const CombineTagsButton({
    super.key,
    required this.initial,
    required this.apply,
    this.local = false,
    this.preview,
    this.folderId,
  });
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '组合标签',
    icon: const Icon(Icons.playlist_add_check_rounded),
    onPressed: () async {
      FocusScope.of(context).unfocus();
      final result = initial.groups.isNotEmpty
          ? await showTagGroups(
              context,
              initial,
              local: local,
              preview: preview,
              folderId: folderId,
            )
          : await showModalBottomSheet<TagQuery>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _CombineTags(initial, local, preview, folderId),
            );
      if (context.mounted && result != null) apply(result);
    },
  );
}

class _CombineTags extends StatefulWidget {
  const _CombineTags(this.initial, this.local, this.preview, this.folderId);
  final TagQuery initial;
  final bool local;
  final TagPreviewBuilder? preview;
  final String? folderId;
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    '组合标签',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text('分组选择'),
                  onPressed: () async {
                    final result = await showTagGroups(
                      context,
                      rule,
                      local: widget.local,
                      preview: widget.preview,
                      folderId: widget.folderId,
                    );
                    if (context.mounted && result != null)
                      Navigator.pop(context, result);
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            SavedTagBar(
              viewer: accountStore.now?.userId,
              local: widget.local,
              rule: rule,
              apply: (value) => Navigator.pop(context, value),
            ),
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

Future<TagQuery?> showTagGroups(
  BuildContext context,
  TagQuery initial, {
  required bool local,
  BookmarkLibraryStore? library,
  TagPreviewBuilder? preview,
  String? folderId,
}) {
  FocusScope.of(context).unfocus();
  return showModalBottomSheet<TagQuery>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TagGroups(initial, local, library, preview, folderId),
  );
}

class _TagGroups extends StatefulWidget {
  const _TagGroups(
    this.initial,
    this.local,
    this.library,
    this.preview,
    this.folderId,
  );
  final TagQuery initial;
  final bool local;
  final TagPreviewBuilder? preview;
  final String? folderId;
  final BookmarkLibraryStore? library;
  @override
  State<_TagGroups> createState() => _TagGroupsState();
}

class _TagGroupsState extends State<_TagGroups> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final groups = <List<String>>[];
  int active = 0;
  TagMode mode = TagMode.any;
  late final List<String> must = [...widget.initial.must];
  late final List<String> exclusions = [...widget.initial.exclusions];
  Timer? timer;
  int generation = 0;
  List<String> suggestions = [];
  bool loading = false;

  @override
  void initState() {
    super.initState();
    loadRule(widget.initial);
  }

  void loadRule(TagQuery rule) {
    active = 0;
    mode = TagMode.any;
    groups.clear();
    must
      ..clear()
      ..addAll(rule.must);
    exclusions
      ..clear()
      ..addAll(rule.exclusions);
    if (rule.groups.isNotEmpty) {
      groups.addAll(rule.groups.map((g) => g.toList()));
    } else if (rule.mode == TagMode.all && rule.terms.length > 1) {
      groups.addAll(rule.terms.map((t) => [t]));
    } else {
      groups.add(rule.terms.toList());
    }
    if (groups.length > 1) mode = rule.mode;
  }

  @override
  void dispose() {
    timer?.cancel();
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void suggest(String value) {
    final word = value.trim();
    timer?.cancel();
    final id = ++generation;
    bool valid(String t) =>
        t.isNotEmpty && !t.contains(RegExp(r'[\[\]\r\n]| OR '));
    setState(() {
      suggestions = valid(word)
          ? {word, ...aliasSuggestions(word).where(valid)}.toList()
          : [];
      loading = suggestions.isNotEmpty;
    });
    if (!loading) return;
    timer = Timer(const Duration(milliseconds: 240), () async {
      void add(Iterable<String> tags) {
        if (mounted && generation == id)
          setState(
            () => suggestions = {...suggestions, ...tags.where(valid)}.toList(),
          );
      }

      Future<void> local() async {
        try {
          var library = widget.library;
          if (library == null) {
            final user = int.tryParse(accountStore.now?.userId ?? '');
            if (user == null) return;
            library = BookmarkLibraryStore(user);
          }
          add(
            await library.suggestTags(
              word,
              limit: 60,
              folderId: widget.folderId,
            ),
          );
        } catch (_) {
          /* Input and built-in aliases are always available. */
        }
      }

      Future<void> online() async {
        if (widget.local) return;
        try {
          final words = await apiClient.getSearchAutoCompleteKeywords(word);
          add(words.tags.map((t) => t.name));
        } catch (_) {
          /* Keep local matches offline. */
        }
      }

      await Future.wait([local(), online()]);
      if (mounted && generation == id) setState(() => loading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = groups[active];
    final query = TagQuery.grouped(
      groups,
      mode: mode,
      must: must,
      exclusions: exclusions,
    );
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .94,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('分组选择', style: theme.textTheme.titleLarge),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: query.terms.isEmpty
                          ? null
                          : () => Navigator.pop(context, query),
                      child: const Text('应用分组'),
                    ),
                  ],
                ),
              ),
              if (widget.preview != null) widget.preview!(query),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  children: [
                    SavedTagBar(
                      viewer:
                          widget.library?.accountId.toString() ??
                          accountStore.now?.userId,
                      rule: query,
                      local: widget.local,
                      editing: true,
                      apply: (rule) {
                        input.clear();
                        suggest('');
                        if (scroll.hasClients) scroll.jumpTo(0);
                        setState(() => loadRule(rule));
                      },
                    ),
                    if (groups.length > 1) ...[
                      const Text('组间关系 · 每组内匹配任一标签'),
                      TagModePicker(
                        mode: mode,
                        onChanged: (v) => setState(() => mode = v),
                      ),
                    ] else
                      const Text('组内匹配任一标签（OR），可连续点选'),
                    Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            controller: scroll,
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: 6,
                              children: [
                                for (int i = 0; i < groups.length; i++)
                                  ChoiceChip(
                                    label: Text(
                                      '第${i + 1}组 · ${groups[i].length}',
                                    ),
                                    selected: active == i,
                                    onSelected: (_) =>
                                        setState(() => active = i),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '添加一组',
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () {
                            setState(() {
                              active = groups.length;
                              groups.add([]);
                            });
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (scroll.hasClients)
                                scroll.jumpTo(scroll.position.maxScrollExtent);
                            });
                          },
                        ),
                        if (groups.length > 1)
                          IconButton(
                            tooltip: '删除当前组',
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: () => setState(() {
                              groups.removeAt(active);
                              if (active >= groups.length) active--;
                            }),
                          ),
                      ],
                    ),
                    TextField(
                      controller: input,
                      onChanged: suggest,
                      decoration: InputDecoration(
                        hintText: '输入关键词，点选下方标签',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: input.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清空输入',
                                onPressed: () {
                                  input.clear();
                                  suggest('');
                                },
                                icon: const Icon(Icons.close),
                              ),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (loading) const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    if (input.text.isNotEmpty && suggestions.isEmpty)
                      const Text('标签中不能包含方括号或分隔符 OR'),
                    if (suggestions.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final tag in suggestions)
                            FilterChip(
                              label: Text(tag),
                              selected: selected.contains(tag),
                              onSelected: (v) => setState(() {
                                if (v) {
                                  selected.add(tag);
                                } else {
                                  selected.remove(tag);
                                }
                              }),
                            ),
                        ],
                      ),
                    const Divider(),
                    Text(
                      '第${active + 1}组已选 · ${selected.length}',
                      style: theme.textTheme.titleSmall,
                    ),
                    if (selected.isEmpty) const Text('空组不计入规则'),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final tag in selected)
                          InputChip(
                            label: Text(tag),
                            onDeleted: () =>
                                setState(() => selected.remove(tag)),
                          ),
                      ],
                    ),
                    if (must.isNotEmpty || exclusions.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final t in must)
                            InputChip(
                              label: Text('必须 · $t'),
                              onDeleted: () => setState(() => must.remove(t)),
                            ),
                          for (final t in exclusions)
                            InputChip(
                              label: Text('排除 · ' + t.substring(1)),
                              onDeleted: () =>
                                  setState(() => exclusions.remove(t)),
                            ),
                        ],
                      ),
                    if (query.terms.isNotEmpty)
                      Text(query.display, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SavedTagBar extends StatefulWidget {
  const SavedTagBar({
    super.key,
    required this.viewer,
    required this.local,
    required this.rule,
    required this.apply,
    this.editing = false,
  });
  final String? viewer;
  final bool local, editing;
  final TagQuery rule;
  final ValueChanged<TagQuery> apply;
  @override
  State<SavedTagBar> createState() => _SavedTagBarState();
}

class _SavedTagBarState extends State<SavedTagBar> {
  String get storage =>
      'tag_presets_${widget.viewer}_${widget.local ? 'local' : 'online'}';
  bool busy = false;
  String? error;
  List<String> get saved => Prefer.getStringList(storage) ?? const [];

  Future<void> toggle(String text) async {
    if (busy) return;
    final key = storage;
    final items = [...saved];
    if (!items.remove(text)) items.insert(0, text);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final prefs = await Prefer.getInstance();
      if (!await prefs.setStringList(key, items)) throw StateError('save');
    } catch (_) {
      error = '保存失败，请重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose() async {
    FocusScope.of(context).unfocus();
    final key = storage;
    final items = saved;
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('常用条件'),
              subtitle: Text(
                widget.editing ? '点选替换当前分组，可继续修改' : '点选后直接应用到当前范围',
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (context, i) => ListTile(
                  leading: const Icon(Icons.bookmark_outline),
                  title: Text(items[i]),
                  onTap: () => Navigator.pop(context, items[i]),
                  trailing: IconButton(
                    tooltip: '移除常用条件',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final remove = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: const Text('移除常用条件？'),
                          content: SingleChildScrollView(child: Text(items[i])),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c),
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('移除'),
                            ),
                          ],
                        ),
                      );
                      if (!mounted ||
                          !context.mounted ||
                          remove != true ||
                          key != storage)
                        return;
                      Navigator.pop(context);
                      if (saved.contains(items[i])) await toggle(items[i]);
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (mounted && key == storage && result != null)
      widget.apply(TagQuery.parse(result));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.viewer?.isNotEmpty != true) return const SizedBox.shrink();
    final text = widget.rule.display;
    final items = saved;
    final stored = items.contains(text);
    return Wrap(
      spacing: 4,
      children: [
        TextButton.icon(
          onPressed: busy || widget.rule.terms.isEmpty || stored
              ? null
              : () => toggle(text),
          icon: Icon(
            stored ? Icons.bookmark : Icons.bookmark_add_outlined,
            size: 18,
          ),
          label: Text(stored ? '已保存' : '保存条件'),
        ),
        TextButton(
          onPressed: busy || items.isEmpty ? null : choose,
          child: Text('常用条件 (${items.length})'),
        ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
