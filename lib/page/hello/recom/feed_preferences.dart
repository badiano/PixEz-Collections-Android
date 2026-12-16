import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/hello/recom/home_recommendations.dart';

class FeedPreferences extends StatefulWidget {
  const FeedPreferences({
    super.key,
    required this.memory,
    required this.resolve,
    this.tags = const [],
  });
  final FeedMemory memory;
  final String Function(String) resolve;
  final List<String> tags;
  @override
  State<FeedPreferences> createState() => _FeedPreferencesState();
}

class _FeedPreferencesState extends State<FeedPreferences> {
  late FeedStyle style = widget.memory.style;
  late bool fresh = widget.memory.fresh;
  late final likes = widget.memory.liked.map(widget.resolve).toSet();
  late final muted = widget.memory.mutedTags.map(widget.resolve).toSet();
  late final labels = <String, String>{
    for (final name in [
      ...widget.memory.liked,
      ...widget.memory.mutedTags,
      ...widget.tags,
    ])
      widget.resolve(name): name,
  };
  void apply() {
    final memory = widget.memory;
    memory.style = style;
    memory.fresh = fresh;
    memory.liked
      ..clear()
      ..addAll(likes.difference(muted));
    memory.mutedTags
      ..clear()
      ..addAll(muted);
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = widget.tags.map(widget.resolve).toSet();
    final entries = selected.isEmpty
        ? labels.entries
        : labels.entries.where((item) => selected.contains(item.key));
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: .86,
        child: Column(
          children: [
            Text(
              selected.isEmpty ? '推荐偏好' : '调整作品标签',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  if (selected.isEmpty) ...[
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final mode in FeedStyle.values)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(mode.label),
                            selected: style == mode,
                            onSelected: (_) => setState(() => style = mode),
                          ),
                      ],
                    ),
                    Text(
                      '每 ${style.interval} 个位置留 1 个按 Pixiv 原顺序探索，减少同作者连排。',
                      style: theme.textTheme.bodySmall,
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('优先看新面孔'),
                      subtitle: const Text('过滤近 7 天推荐过的作品（最多 2000 条）和近期浏览记录'),
                      value: fresh,
                      onChanged: (v) => setState(() => fresh = v),
                    ),
                    const Divider(),
                    Text('标签偏好', style: theme.textTheme.titleMedium),
                    if (entries.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('长按首页作品，选择「调整作品标签」即可添加。'),
                      ),
                  ],
                  if (entries.isNotEmpty)
                    Text(
                      '只影响个性化推荐，已识别的同义标签一起生效。',
                      style: theme.textTheme.bodySmall,
                    ),
                  for (final item in entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.value),
                      trailing: DropdownButton<String>(
                        value: muted.contains(item.key)
                            ? '不推荐'
                            : likes.contains(item.key)
                            ? '多推荐'
                            : '默认',
                        items: [
                          for (final choice in ['多推荐', '默认', '不推荐'])
                            DropdownMenuItem(
                              value: choice,
                              child: Text(choice),
                            ),
                        ],
                        onChanged: (v) => setState(() {
                          likes.remove(item.key);
                          muted.remove(item.key);
                          if (v == '多推荐') likes.add(item.key);
                          if (v == '不推荐') muted.add(item.key);
                        }),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: apply,
                    child: Text(selected.isEmpty ? '应用并刷新' : '保存偏好'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
