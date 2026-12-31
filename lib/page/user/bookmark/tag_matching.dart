part of 'bookmark_library_page.dart';

Future<TagQuery?> _editMatching(
  BuildContext context,
  BookmarkLibraryStore library,
  TagQuery rule,
) async {
  FocusScope.of(context).unfocus();
  final dictionary = library.dictionary();
  return showDialog<TagQuery>(
    context: context,
    builder: (_) => FutureBuilder<TagLexicon>(
      future: dictionary,
      builder: (_, snapshot) => snapshot.hasError
          ? const AlertDialog(content: Text('无法读取标签词典，请稍后重试。'))
          : snapshot.hasData
          ? TagMatchingDialog(rule, snapshot.data!)
          : const AlertDialog(content: LinearProgressIndicator()),
    ),
  );
}

class TagMatchingDialog extends StatefulWidget {
  const TagMatchingDialog(this.rule, this.lexicon, {super.key});
  final TagQuery rule;
  final TagLexicon lexicon;
  @override
  State<TagMatchingDialog> createState() => _TagMatchingDialogState();
}

class _TagMatchingDialogState extends State<TagMatchingDialog> {
  final changed = <String>{};
  String convert(String term) => !changed.contains(term)
      ? term
      : isLiteralTag(term)
      ? term.substring(1)
      : '=$term';
  @override
  Widget build(BuildContext context) {
    final result = widget.rule.mapSelectors(convert);
    return AlertDialog(
      title: const Text('标签匹配说明'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            const Text('勾选后只匹配该写法的完整标签或译名，忽略大小写。取消勾选可恢复别名关联。只影响当前条件。'),
            const SizedBox(height: 12),
            Text(result.display, style: Theme.of(context).textTheme.titleSmall),
            const Divider(),
            for (final term in widget.rule.selectors.toSet())
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isLiteralTag(term) ? term.substring(1) : term),
                subtitle: Text(widget.lexicon.explain(convert(term))),
                value: isLiteralTag(convert(term)),
                onChanged: (_) => setState(() {
                  if (!changed.add(term)) changed.remove(term);
                }),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: changed.isEmpty
              ? null
              : () => Navigator.pop(context, result),
          child: const Text('应用'),
        ),
      ],
    );
  }
}
