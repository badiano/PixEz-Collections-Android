part of 'bookmark_library_page.dart';

typedef _InsightSelection = ({String title, String scope, List<int> ids});

extension _InsightsNavigation on _BookmarkLibraryPageState {
  Future<void> _openInsights() async {
    final revision = _library.revision;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CollectionInsightsPage(
          library: _library,
          initial: widget.visibility,
        ),
      ),
    );
    if (mounted && revision != _library.revision)
      await _loadOrder(keepPosition: true);
  }
}

class CollectionInsightsPage extends StatefulWidget {
  const CollectionInsightsPage({
    super.key,
    required this.library,
    required this.initial,
  });
  final BookmarkLibraryStore library;
  final BookmarkVisibility initial;
  @override
  State<CollectionInsightsPage> createState() => _CollectionInsightsPageState();
}

class _CollectionInsightsPageState extends State<CollectionInsightsPage> {
  late BookmarkVisibility? visibility = widget.initial;
  int days = 30;
  late Future<CollectionInsights> pending = _load();
  bool artists = true;
  final query = TextEditingController();

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<CollectionInsights> _load() async {
    final scope = visibility;
    final period = days;
    Map<int, int>? views;
    try {
      final history = IllustPersistProvider();
      await history.open();
      views = await history.lastReadTimes(
        widget.library.accountId,
        includeLegacy: accountStore.accounts.length == 1,
      );
    } catch (_) {
      // A missing history database should not hide the collection totals.
    }
    return widget.library.insights(
      visibility: scope,
      views: views,
      days: period,
    );
  }

  void reload() => setState(() {
    pending = _load();
  });

  Future<void> open(String title, String key, List<int> ids) async {
    if (ids.isEmpty) return;
    final scope = Rediscovery.scopeKey([visibility?.name, key]);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BookmarkLibraryPage._search(
          accountId: widget.library.accountId,
          visibility: visibility ?? widget.initial,
          folder: null,
          insight: (title: title, scope: scope, ids: ids),
        ),
      ),
    );
    if (mounted) reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('收藏统计与兴趣分析'),
        actions: [
          IconButton(
            tooltip: '刷新统计',
            onPressed: reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'public', label: Text('公开')),
                    ButtonSegment(value: 'private', label: Text('私密')),
                    ButtonSegment(value: 'all', label: Text('全部')),
                  ],
                  selected: {visibility?.name ?? 'all'},
                  onSelectionChanged: (value) {
                    visibility = BookmarkVisibility.values
                        .where((v) => v.name == value.single)
                        .firstOrNull;
                    query.clear();
                    reload();
                  },
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<CollectionInsights>(
                future: pending,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done)
                    return const Center(child: CircularProgressIndicator());
                  if (!snapshot.hasData)
                    return Center(
                      child: TextButton.icon(
                        onPressed: reload,
                        icon: const Icon(Icons.refresh),
                        label: const Text('统计读取失败，点击重试'),
                      ),
                    );
                  return _report(snapshot.requireData);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _report(CollectionInsights stats) {
    final term = query.text.trim().toLowerCase();
    final ranks = artists ? stats.authors : stats.tags;
    final concept = artists ? '' : stats.lexicon.resolve(term);
    final filtered = term.isEmpty
        ? ranks
        : ranks
              .where(
                (r) =>
                    r.label.toLowerCase().contains(term) ||
                    (artists ? r.key.contains(term) : r.key == concept),
              )
              .toList();
    return CustomScrollView(
      key: PageStorageKey('insights-${visibility?.name}'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.list(
            children: [
              _overview(stats),
              if (stats.ids.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(child: _section('收藏夹覆盖率')),
                    if (stats.unfiled.isNotEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                        label: const Text('辅助整理'),
                        onPressed: () async {
                          final count = await Navigator.of(context).push<int>(
                            MaterialPageRoute(
                              builder: (_) =>
                                  _FilingPage(widget.library, visibility),
                            ),
                          );
                          if (!mounted || count == null) return;
                          reload();
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已整理 $count 件作品，可从收藏夹历史恢复'),
                              ),
                            );
                        },
                      ),
                  ],
                ),
                _meter('已加入普通夹', 'filed', stats.filed, stats.ids.length),
                _meter('未分类', 'unfiled', stats.unfiled, stats.ids.length),
                _note('每件作品只计一次。仅加入智能夹的作品仍归入未分类。'),
                _section('近期浏览与兴趣'),
                if (!stats.historyAvailable)
                  _note('暂时无法读取本机浏览历史，其他统计仍可查看。')
                else ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in [7, 30, 90])
                        ChoiceChip(
                          label: Text('近 $n 天'),
                          showCheckmark: false,
                          selected: days == n,
                          onSelected: (_) {
                            if (days != n) {
                              days = n;
                              reload();
                            }
                          },
                        ),
                    ],
                  ),
                  _meter(
                    '近 $days 天打开过',
                    'recent:$days',
                    stats.recent,
                    stats.ids.length,
                  ),
                  _meter('更早打开过', 'older:$days', stats.older, stats.ids.length),
                  _meter('浏览时间未知', 'unknown', stats.unknown, stats.ids.length),
                  _note('仅统计本机详情页记录。没有记录的作品可能已在其他设备上看过。'),
                  _changes(stats),
                ],
                _section('收藏排行'),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('画师')),
                    ButtonSegment(value: false, label: Text('标签')),
                  ],
                  selected: {artists},
                  onSelectionChanged: (s) => setState(() {
                    artists = s.single;
                    query.clear();
                  }),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: query,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.search),
                    hintText: artists ? '搜索画师名或 ID' : '搜索标签',
                    suffixIcon: term.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空',
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(query.clear),
                          ),
                  ),
                ),
                if (filtered.isEmpty) _note('没有符合条件的记录。'),
              ],
            ],
          ),
        ),
        SliverList.builder(
          itemCount: filtered.length,
          itemBuilder: (_, i) {
            final rank = filtered[i];
            return ListTile(
              leading: Text(
                '${i + 1}',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              title: Text(
                rank.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: artists ? Text('ID ${rank.key}') : null,
              trailing: Text('${rank.ids.length} 件  ›'),
              onTap: () => open(
                rank.label,
                '${artists ? "author" : "tag"}:${rank.key}',
                rank.ids,
              ),
            );
          },
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.bold),
    ),
  );
  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
  String percent(double value) => '${(100 * value).toStringAsFixed(1)}%';

  Widget _overview(CollectionInsights data) {
    final theme = Theme.of(context);
    final scopeNames = data.incomplete
        .map((s) => s == 'public' ? '公开' : '私密')
        .join('、');
    Widget number(String label, int value) => Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '$value',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          Text(label),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card.filled(
          margin: EdgeInsets.zero,
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Row(
                  children: [
                    number('已索引作品', data.ids.length),
                    number('画师', data.authors.length),
                    number('标签', data.tags.length),
                  ],
                ),
                if (visibility == null) ...[
                  const SizedBox(height: 12),
                  Text(
                    '公开 ${data.counts["public"] ?? 0} · 私密 ${data.counts["private"] ?? 0} · 相同作品已去重',
                  ),
                ],
              ],
            ),
          ),
        ),
        if (scopeNames.isNotEmpty)
          _note('$scopeNames收藏索引尚未补齐。可回到相应收藏列表，在「更多」中补齐旧收藏。'),
        if (data.ids.isEmpty)
          _note('当前范围还没有已索引的收藏。')
        else
          _note('按账号本地统计，标签合并可识别的别名和译名。点统计条或排行可查看作品。'),
        if (data.missingAuthors > 0 || data.tagged < data.ids.length)
          _note(
            '缺少画师信息 ${data.missingAuthors} 件，无可用标签 ${data.ids.length - data.tagged} 件。作品总数仍包含这些记录。',
          ),
      ],
    );
  }

  Widget _meter(
    String label,
    String key,
    List<int> ids,
    int total, {
    String? title,
    Color? color,
  }) {
    final share = ids.length / total;
    return InkWell(
      onTap: ids.isEmpty ? null : () => open(title ?? label, key, ids),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(child: Text(label)),
                Text('${ids.length} 件 · ${percent(share)}'),
                if (ids.isNotEmpty) const Icon(Icons.chevron_right, size: 18),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: share,
              color: color,
              minHeight: 7,
              borderRadius: BorderRadius.circular(5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _changes(CollectionInsights data) {
    final theme = Theme.of(context);
    if (data.recentTagged == 0) return _note('近 $days 天没有带标签的收藏浏览记录，暂不比较兴趣。');
    return Card.outlined(
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('兴趣变化', style: theme.textTheme.titleMedium),
            _note(
              '对比近期打开的 ${data.recentTagged} 件与所选范围全部 ${data.tagged} 件带标签的作品。按占比差异列出最多 5 个题材，略过通用标签。',
            ),
            if (data.recentTagged < 10) _note('近期样本较少，比例容易受个别作品影响。'),
            if (data.changes.isEmpty) _note('暂无明显的题材占比差异。'),
            for (final tag in data.changes.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tag.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Text(
                          '${data.difference(tag) > 0 ? "+" : ""}${(100 * data.difference(tag)).toStringAsFixed(1)} 个百分点',
                        ),
                      ],
                    ),
                    _meter(
                      '近期',
                      'tag-recent:$days:${tag.key}',
                      tag.recent,
                      data.recentTagged,
                      title: '近 $days 天 · ${tag.label}',
                    ),
                    _meter(
                      '全部',
                      'tag:${tag.key}',
                      tag.ids,
                      data.tagged,
                      title: tag.label,
                      color: theme.colorScheme.tertiary,
                    ),
                  ],
                ),
              ),
            _note('浏览记录只反映打开过的作品，不代表喜爱程度，也不会改变推荐偏好。'),
          ],
        ),
      ),
    );
  }
}
