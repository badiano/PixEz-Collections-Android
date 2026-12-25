import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/page/search/tag_query.dart';

class HomeTopics extends StatefulWidget {
  const HomeTopics({super.key, required this.initial});
  final TagQuery initial;

  @override
  State<HomeTopics> createState() => _HomeTopicsState();
}

class _HomeTopicsState extends State<HomeTopics> {
  late final _input = TextEditingController(
    text: widget.initial.editable.join(' '),
  );
  late TagMode _mode = widget.initial.mode;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = TagQuery.parse(_input.text, mode: _mode);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '推荐偏好',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                CombineTagsButton(
                  initial: query,
                  apply: (result) => setState(() {
                    _mode = result.mode;
                    _input.text = result.editable.join(' ');
                  }),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('匹配的作品会优先出现，也会保留其他推荐。'),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              controller: _input,
              maxLength: query.groups.isEmpty ? 128 : null,
              decoration: const InputDecoration(
                labelText: '感兴趣的标签',
                hintText: '多个标签用空格隔开',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => Navigator.pop(context, query),
            ),
            if (query.groups.isEmpty)
              TagSuggestions(
                input: _input.text,
                onPick: (tag) => setState(() => completeTag(_input, tag)),
              ),
            if (query.groups.isEmpty && query.terms.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final term in query.editable)
                    InputChip(
                      label: Text(tagAliases(term).first),
                      onDeleted: () => setState(() {
                        _input.text = (query.editable..remove(term)).join(' ');
                      }),
                    ),
                ],
              ),
            if (query.groups.isEmpty && query.terms.length > 1)
              TagModePicker(
                mode: _mode,
                onChanged: (mode) => setState(() => _mode = mode),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, const TagQuery([], TagMode.all)),
                  child: const Text('清空偏好'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, query),
                  child: const Text('应用并刷新'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
