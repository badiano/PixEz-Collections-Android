part of 'feed_preferences.dart';

String _adjustmentText(TopicAdjustment item) {
  final date = item.until.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${item.more ? "多看" : "少看"}至 ${date.month}月${date.day}日 ${two(date.hour)}:${two(date.minute)}';
}

class _AdjustmentDialog extends StatefulWidget {
  const _AdjustmentDialog({
    required this.label,
    required this.initialMore,
    required this.blocked,
  });
  final String? label;
  final bool initialMore;
  final bool Function(String) blocked;
  @override
  State<_AdjustmentDialog> createState() => _AdjustmentDialogState();
}

class _AdjustmentDialogState extends State<_AdjustmentDialog> {
  late String label = widget.label ?? '';
  late bool more = widget.initialMore;
  int hours = 24;
  @override
  Widget build(BuildContext context) {
    final valid = label.trim().isNotEmpty && tagKey(label).isNotEmpty;
    return AlertDialog(
      scrollable: true,
      title: const Text('临时调整题材'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.label == null)
            TextField(
              autofocus: true,
              maxLength: 64,
              decoration: const InputDecoration(
                labelText: '输入一个标签',
                hintText: '例如 GBC 或 夜景',
              ),
              onChanged: (text) => setState(() => label = text.trim()),
            )
          else
            Text(label, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('多看')),
              ButtonSegment(value: false, label: Text('少看')),
            ],
            selected: {more},
            onSelectionChanged: (s) => setState(() => more = s.single),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children: [
              for (final duration in {1: '1 小时', 24: '1 天', 168: '7 天'}.entries)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(duration.value),
                  selected: hours == duration.key,
                  onSelected: (_) => setState(() => hours = duration.key),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            valid && widget.blocked(label)
                ? '该标签已设为不推荐，解除后临时偏好才会生效。'
                : more
                ? '在现有候选中靠前显示，不额外搜索。'
                : '降低排序，候选较少时仍会出现。',
          ),
          const Text('同义标签一起生效。请在偏好页保存，长期设置保持不变。'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (widget.label != null)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              TopicAdjustment(
                label,
                more,
                DateTime.fromMillisecondsSinceEpoch(0),
              ),
            ),
            child: const Text('清除临时设置'),
          ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  TopicAdjustment(
                    label,
                    more,
                    DateTime.now().add(Duration(hours: hours)),
                  ),
                )
              : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _ComparisonPanel extends StatelessWidget {
  const _ComparisonPanel(this.comparison);
  final FeedComparison comparison;
  @override
  Widget build(BuildContext context) {
    final current = comparison.current;
    final previous = comparison.previous;
    String rate(FeedStats stats) => stats.count == 0
        ? '—'
        : '${(stats.repeats * 100 / stats.count).toStringAsFixed(1)}%';
    Widget row(String label, String Function(FeedStats) value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text(label)),
          Expanded(child: Text(value(current), textAlign: TextAlign.end)),
          Expanded(
            child: Text(
              previous == null ? '—' : value(previous),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('推荐对比'),
      subtitle: const Text('每轮按前 100 件已加载作品统计，仅本次使用期间保留'),
      children: [
        const Row(
          children: [
            Spacer(flex: 2),
            Expanded(child: Text('本轮', textAlign: TextAlign.end)),
            Expanded(child: Text('上轮', textAlign: TextAlign.end)),
          ],
        ),
        row('已加载', (s) => '${s.count}'),
        row('同作者连排次数', (s) => '${s.adjacent}'),
        row('近 7 天重复率', rate),
        row('不同题材标签', (s) => '${s.topics}'),
        row('探索位', (s) => '${s.exploration}'),
        row('卡片已收藏', (s) => '${s.saves}'),
        const SizedBox(height: 8),
        const Text(
          '刷新开始新一轮。重复率按最近 2000 条推荐记录计算。题材合并同义词并排除通用标签。收藏按卡片当前状态计数，不从停留时间推断。已加载不代表看过。',
        ),
      ],
    );
  }
}
