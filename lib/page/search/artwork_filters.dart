import 'dart:convert';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, LengthLimitingTextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/search/search_order.dart';
import 'package:pixez/page/search/tag_controls.dart';

class ArtworkFilters extends StatefulWidget {
  const ArtworkFilters(
    this.initial, {
    super.key,
    required this.viewer,
    this.local = false,
  });
  final String? viewer;
  final bool local;
  final SearchFilters initial;
  @override
  State<ArtworkFilters> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<ArtworkFilters> {
  late SearchFilters f = SearchFilters.fromJson(widget.initial.toJson());
  String get _preset =>
      '${widget.local ? 'library' : 'artwork'}_filters_${widget.viewer}';
  late final tags = TextEditingController(text: f.excludedTags.join('，'));
  static final separator = RegExp(r'[,，、;；\n]');
  void editTags(String text) {
    f.excludedTags = text
        .split(separator)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
  }

  void pick(String tag) {
    final pieces = tags.text.split(separator)..removeLast();
    final text = [...pieces, tag, ''].join('，');
    tags.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() => editTags(text));
  }

  @override
  void dispose() {
    tags.dispose();
    super.dispose();
  }

  Future<void> chooseDates() async {
    FocusScope.of(context).unfocus();
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: f.start == null
          ? null
          : DateTimeRange(start: f.start!, end: f.end!),
      firstDate: DateTime(2007, 8),
      lastDate: DateTime.now(),
    );
    if (mounted && range != null)
      setState(() => f.dates(range.start, range.end));
  }

  bool save = false;
  int revision = 0;
  Widget number(String label, int value, void Function(int) update) => Expanded(
    child: TextFormField(
      key: ValueKey('$revision$label'),
      initialValue: value == 0 ? '' : value.toString(),
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(8),
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: '不限',
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) => setState(() => update(int.tryParse(text) ?? 0)),
    ),
  );
  Widget toggle(String label, bool value, void Function(bool) update) =>
      FilterChip(
        label: Text(label),
        selected: value,
        onSelected: (v) => setState(() => update(v)),
      );
  Widget choices(
    Map<String, String> options,
    String selected,
    void Function(String) update,
  ) => Wrap(
    spacing: 8,
    children: [
      for (final pair in options.entries)
        ChoiceChip(
          showCheckmark: false,
          label: Text(pair.value),
          selected: selected == pair.key,
          onSelected: (_) => setState(() => update(pair.key)),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final preset = Prefer.getString(_preset);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '高级筛选',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        if (preset != null)
                          TextButton(
                            onPressed: () => setState(() {
                              revision++;
                              f = SearchFilters.fromJson(jsonDecode(preset));
                              tags.text = f.excludedTags.join('，');
                            }),
                            child: const Text('套用常用'),
                          ),
                        TextButton(
                          onPressed: () => setState(() {
                            revision++;
                            f = SearchFilters();
                            tags.clear();
                            save = false;
                          }),
                          child: const Text('重置'),
                        ),
                      ],
                    ),
                    if (!widget.local) ...[
                      choices(
                        {
                          '': '全部类型',
                          'illust': '插画',
                          'manga': '漫画',
                          'ugoira': '动图',
                        },
                        f.kind,
                        (v) => f.kind = v,
                      ),
                      choices(
                        {'': '全部方向', '横图': '横图', '竖图': '竖图', '方图': '方图'},
                        f.shape,
                        (v) => f.shape = v,
                      ),
                    ],
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.date_range_outlined),
                      title: const Text('发布时间'),
                      subtitle: Text(f.dateLabel),
                      trailing: f.start == null
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: '清除日期',
                              icon: const Icon(Icons.clear),
                              onPressed: () =>
                                  setState(() => f.dates(null, null)),
                            ),
                      onTap: chooseDates,
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final days in [7, 30, 90, 365])
                          ChoiceChip(
                            label: Text('近$days天'),
                            selected: f.recentDays == days,
                            showCheckmark: false,
                            onSelected: (selected) => setState(() {
                              if (selected) {
                                f.recent(days);
                              } else {
                                f.dates(null, null);
                              }
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        number('最少页数', f.minPages, (v) => f.minPages = v),
                        const SizedBox(width: 12),
                        number('最多页数', f.maxPages, (v) => f.maxPages = v),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        number(
                          '最低收藏量',
                          f.minBookmarks,
                          (v) => f.minBookmarks = v,
                        ),
                        const SizedBox(width: 12),
                        number(
                          '最高收藏量',
                          f.maxBookmarks,
                          (v) => f.maxBookmarks = v,
                        ),
                      ],
                    ),
                    if (!f.valid)
                      Text(
                        '上限不能低于下限',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: tags,
                      maxLines: 2,
                      minLines: 1,
                      decoration: const InputDecoration(
                        labelText: '排除标签',
                        hintText: '例如 GBC，夜景',
                        helperText: '多个标签用逗号分隔，命中任一标签或已识别别名即排除',
                        helperMaxLines: 2,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (text) => setState(() => editTags(text)),
                    ),
                    if (tags.text.split(separator).last.trim().isNotEmpty)
                      TagSuggestions(
                        input: tags.text.split(separator).last.trim(),
                        local: widget.local,
                        onPick: pick,
                      ),
                    if (!widget.local)
                      Wrap(
                        spacing: 8,
                        children: [
                          toggle('短边 ≥ 1080px', f.hd, (v) => f.hd = v),
                          toggle('隐藏已收藏', f.hideSaved, (v) => f.hideSaved = v),
                          toggle('隐藏已浏览', f.hideSeen, (v) => f.hideSeen = v),
                          toggle('只看已关注', f.following, (v) => f.following = v),
                        ],
                      ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('将本页条件存为常用筛选'),
                      value: save,
                      onChanged: (v) => setState(() => save = v ?? false),
                    ),
                    Text(
                      widget.local
                          ? '按本机索引中的收藏量和作品发布时间筛选，可不填关键词。'
                          : '在已获取的作品中筛选。发布时间含起止两天，按本地日期计算。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: !f.valid
                  ? null
                  : () async {
                      if (save)
                        await Prefer.setString(_preset, jsonEncode(f.toJson()));
                      if (context.mounted) Navigator.pop(context, f);
                    },
              child: const Text('应用筛选'),
            ),
          ],
        ),
      ),
    );
  }
}
