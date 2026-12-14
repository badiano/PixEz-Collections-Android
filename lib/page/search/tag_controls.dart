import 'dart:async';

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
  const TagSuggestions({super.key, required this.input, required this.onPick});
  final String input;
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
