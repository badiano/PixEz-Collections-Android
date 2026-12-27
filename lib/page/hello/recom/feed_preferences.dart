import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/hello/recom/home_recommendations.dart';

class FeedPreferences extends StatefulWidget {
  const FeedPreferences({
    super.key,
    required this.memory,
    required this.resolve,
    this.tags = const [],
    this.bookmarkTopics = const [],
    this.viewedTopics = const [],
  });
  final FeedMemory memory;
  final String Function(String) resolve;
  final List<String> tags, bookmarkTopics, viewedTopics;
  @override
  State<FeedPreferences> createState() => _FeedPreferencesState();
}

class _FeedPreferencesState extends State<FeedPreferences> {
  late FeedStyle style = widget.memory.style;
  late bool useRecent = widget.memory.useRecent;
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
  Widget _tagRow(String key, String label) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    trailing: DropdownButton<String>(
      value: muted.contains(key)
          ? '不推荐'
          : likes.contains(key)
          ? '多推荐'
          : '默认',
      items: [
        for (final choice in ['多推荐', '默认', '不推荐'])
          DropdownMenuItem(value: choice, child: Text(choice)),
      ],
      onChanged: (v) => setState(() {
        likes.remove(key);
        muted.remove(key);
        if (v == '多推荐') likes.add(key);
        if (v == '不推荐') muted.add(key);
      }),
    ),
  );
  Widget _topics(String title, List<String> names) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(names.isEmpty ? '暂无可用标签' : '查看并调整前 ${names.length} 个标签'),
    children: [for (final name in names) _tagRow(widget.resolve(name), name)],
  );
  void apply() {
    final memory = widget.memory;
    memory.style = style;
    memory.useRecent = useRecent;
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
                      '每 ${style.interval} 个位置留 1 个探索不同题材，优先发现曝光较少、收藏比例较高的作品。',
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
                    Text('兴趣画像', style: theme.textTheme.titleMedium),
                    const Text('按本机索引与近期记录估算，包含私密收藏。展开后可调整推荐。'),
                    _topics('收藏偏好', widget.bookmarkTopics),
                    _topics('近期浏览', widget.viewedTopics),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('根据近期浏览调整排序'),
                      subtitle: const Text(
                        '浏览影响每 7 天减半，满 60 天不再加权。关闭后仍保留去重设置。',
                      ),
                      value: useRecent,
                      onChanged: (v) => setState(() => useRecent = v),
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
                  for (final item in entries) _tagRow(item.key, item.value),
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
