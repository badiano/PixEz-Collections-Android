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
  final restoreWorks = <int>{};
  final restoreAuthors = <int>{};

  Future<void> _manage(bool works) async {
    final memory = widget.memory;
    final target = works ? restoreWorks : restoreAuthors;
    final ids = (works ? memory.hidden : memory.less)
        .toList()
        .reversed
        .toList();
    final names = works ? memory.hiddenTitles : memory.authorNames;
    final pending = {...target};
    var query = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final matches = ids
              .where(
                (id) =>
                    id.toString().contains(query) ||
                    (names[id] ?? '').toLowerCase().contains(query),
              )
              .toList();
          return AlertDialog(
            title: Text(works ? '恢复隐藏作品' : '恢复作者推荐'),
            content: SizedBox(
              width: 420,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      hintText: works ? '搜索标题或作品 ID' : '搜索作者名或 ID',
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (value) =>
                        update(() => query = value.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: matches.isEmpty
                        ? const Center(child: Text('没有匹配的记录'))
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, index) {
                              final id = matches[index];
                              final label = names[id];
                              return CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  label == null || label.isEmpty
                                      ? (works ? '作品' : '作者')
                                      : label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text('ID $id'),
                                value: pending.contains(id),
                                onChanged: (checked) => update(() {
                                  if (checked == true) {
                                    pending.add(id);
                                  } else {
                                    pending.remove(id);
                                  }
                                }),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('选好（${pending.length}）'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && ok == true)
      setState(() {
        target
          ..clear()
          ..addAll(pending);
      });
  }

  Widget _manageRow(bool works) {
    final count = works
        ? widget.memory.hidden.length
        : widget.memory.less.length;
    final pending = works ? restoreWorks.length : restoreAuthors.length;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(works ? '已隐藏的作品' : '减少推荐的作者'),
      subtitle: pending == 0 ? null : Text('应用后恢复 $pending 项'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text('$count'), const Icon(Icons.chevron_right)],
      ),
      onTap: () => _manage(works),
    );
  }

  void apply() {
    final memory = widget.memory;
    restoreWorks.forEach(memory.restoreWork);
    restoreAuthors.forEach(memory.restoreAuthor);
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
                    if (widget.memory.hidden.isNotEmpty ||
                        widget.memory.less.isNotEmpty) ...[
                      Text('推荐反馈', style: theme.textTheme.titleMedium),
                      if (widget.memory.hidden.isNotEmpty) _manageRow(true),
                      if (widget.memory.less.isNotEmpty) _manageRow(false),
                      const Divider(),
                    ],
                    Text('兴趣画像', style: theme.textTheme.titleMedium),
                    const Text('按本机索引与近期记录估算，包含私密收藏。展开后可调整推荐。'),
                    _topics('收藏偏好', widget.bookmarkTopics),
                    _topics('近期浏览', widget.viewedTopics),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('根据近期浏览调整排序'),
                      subtitle: const Text(
                        '详情页前台停留不足 3 秒仅去重，满 3 秒轻度加权，满 12 秒提高权重。每 7 天减半，满 60 天失效。关闭后仍去重。',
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
