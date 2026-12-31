part of 'bookmark_library_page.dart';

extension _FilingNavigation on _BookmarkLibraryPageState {
  Future<void> _openFiling() async {
    final count = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _FilingPage(_library, widget.visibility),
      ),
    );
    if (!mounted || count == null) return;
    await _loadOrder(keepPosition: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已整理 $count 件作品，可从收藏夹历史恢复'),
        action: SnackBarAction(
          label: '查看历史',
          onPressed: () {
            if (mounted) unawaited(_showHistory());
          },
        ),
      ),
    );
  }
}

class _FilingPage extends StatefulWidget {
  const _FilingPage(this.library, this.initial);
  final BookmarkLibraryStore library;
  final BookmarkVisibility? initial;
  @override
  State<_FilingPage> createState() => _FilingPageState();
}

class _FilingPageState extends State<_FilingPage> {
  late BookmarkVisibility? visibility = widget.initial;
  late Future<FilingPlan> pending = widget.library.filingPlan(visibility);
  final selected = <FilingGroup, Set<int>>{};
  final query = TextEditingController();
  bool review = false, saving = false;

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  void reload() {
    setState(() {
      selected.clear();
      query.clear();
      review = false;
      pending = widget.library.filingPlan(visibility);
    });
  }

  Future<void> leave() async {
    if (saving) return;
    if (review) {
      setState(() => review = false);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃本次选择？'),
        content: const Text('还没有写入收藏夹。退出后需重新勾选。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('继续整理'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('放弃选择'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  void choose(FilingGroup group, Set<int> ids) {
    setState(() {
      if (ids.isEmpty) {
        selected.remove(group);
      } else {
        selected[group] = ids;
      }
      if (selected.isEmpty) review = false;
    });
  }

  Future<void> inspect(FilingGroup group) async {
    final draft = {...?selected[group]};
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _FilingWorks(widget.library, group, draft, review),
      ),
    );
    if (mounted) choose(group, draft);
  }

  Future<void> save(FilingPlan plan, int count) async {
    final created = selected.keys.where((g) => g.create).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('整理 $count 件作品？'),
        content: Text(
          '将加入 ${selected.length} 个普通夹，其中新建 $created 个。不会移动已有归类或更改 Pixiv 收藏。可在「收藏夹历史」整批恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认整理'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => saving = true);
    try {
      await widget.library.applyFiling(plan, selected);
      if (mounted) Navigator.pop(context, count);
    } catch (error) {
      if (!mounted) return;
      setState(() => saving = false);
      final stale = error is StateError;
      final reset = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('未写入任何更改'),
          content: Text(stale ? '收藏或目标夹已经变化，请刷新建议并重新勾选。' : '整理失败，已保留选择，请稍后重试。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('返回'),
            ),
            if (stale)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('刷新建议'),
              ),
          ],
        ),
      );
      if (mounted && reset == true) reload();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<int>(
    canPop: selected.isEmpty && !saving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(leave());
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(review ? '核对归类' : '智能辅助整理'),
        actions: [
          if (selected.isNotEmpty && !saving)
            TextButton(
              onPressed: () => setState(() {
                selected.clear();
                review = false;
              }),
              child: const Text('清空选择'),
            ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<FilingPlan>(
          future: pending,
          builder: (_, state) {
            if (state.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            if (!state.hasData)
              return Center(
                child: TextButton(
                  onPressed: reload,
                  child: const Text('建议读取失败，点击重试'),
                ),
              );
            return _content(state.requireData);
          },
        ),
      ),
    ),
  );

  Widget _content(FilingPlan plan) {
    final term = query.text.trim().toLowerCase();
    final groups = review ? selected.keys.toList() : plan.search(term);
    final count = selected.values.expand((ids) => ids).toSet().length;
    final total = selected.values.fold(0, (n, ids) => n + ids.length);
    final theme = Theme.of(context);
    final scope = visibility == null
        ? '全部'
        : visibility == BookmarkVisibility.public
        ? '公开'
        : '私密';
    return AbsorbPointer(
      absorbing: saving,
      child: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              key: ValueKey((review, visibility)),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  sliver: SliverList.list(
                    children: [
                      if (!review) ...[
                        SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 'public', label: Text('公开')),
                            ButtonSegment(value: 'private', label: Text('私密')),
                            ButtonSegment(value: 'all', label: Text('全部')),
                          ],
                          selected: {visibility?.name ?? 'all'},
                          onSelectionChanged: selected.isNotEmpty
                              ? null
                              : (s) {
                                  visibility = BookmarkVisibility.values
                                      .where((v) => v.name == s.single)
                                      .firstOrNull;
                                  reload();
                                },
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '未分类 ${plan.unfiled} 件',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '按夹名、夹内常见标签和画师推荐。点开分组逐件查看，勾选整组可批量加入。同一作品可加入多个普通夹。',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (plan.incomplete)
                          const Text('当前仅分析已索引作品，可在「更多」中补齐旧收藏。'),
                        if (selected.isNotEmpty)
                          Text(
                            '清空选择后可切换公开或私密范围。',
                            style: theme.textTheme.bodySmall,
                          ),
                        if (plan.groups.length > 5)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: TextField(
                              controller: query,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.search),
                                hintText: '搜索夹名或标签别名',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                      ] else ...[
                        Text(
                          '$scope · $count 件作品 · $total 条归类',
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          '以下仅列出勾选的归类，点开可逐件取消。${total > count ? "部分作品将加入多个夹。" : ""}',
                        ),
                      ],
                      if (groups.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 36),
                          child: Text(
                            term.isNotEmpty
                                ? '没有匹配的夹名'
                                : plan.unfiled == 0
                                ? '当前范围没有未分类作品'
                                : '暂无合适的建议。至少 3 件未分类作品带有相同题材标签时，可建议新建普通夹。',
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: groups.length,
                  itemBuilder: (_, index) {
                    final g = groups[index];
                    final picked = selected[g]?.length ?? 0;
                    final size = g.ids.length;
                    final first = review ? selected[g]!.first : g.ids.first;
                    final all = picked == size;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!review &&
                            (index == 0 ||
                                groups[index - 1].create != g.create))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: Text(
                              g.create ? '建议新建普通夹' : '推荐加入已有夹',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                        ListTile(
                          onTap: () => inspect(g),
                          leading: review
                              ? Icon(
                                  g.create
                                      ? Icons.create_new_folder_outlined
                                      : Icons.folder_outlined,
                                )
                              : Checkbox(
                                  tristate: true,
                                  value: all
                                      ? true
                                      : picked == 0
                                      ? false
                                      : null,
                                  onChanged: (_) =>
                                      choose(g, all ? <int>{} : g.ids.toSet()),
                                ),
                          title: Text(
                            '${review && g.create ? "新建 · " : ""}${g.displayName}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            review
                                ? '已选 $picked 件，点击核对'
                                : '已选 $picked / $size 件\n${g.create ? "" : "示例 · "}${g.reason(first)}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          if (plan.groups.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(child: Text('已选 $count 件 · $total 条归类')),
                  if (saving)
                    const CircularProgressIndicator()
                  else
                    FilledButton(
                      onPressed: count == 0
                          ? null
                          : review
                          ? () => save(plan, count)
                          : () => setState(() => review = true),
                      child: Text(review ? '应用归类' : '预览归类'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _FilingWorks extends StatefulWidget {
  const _FilingWorks(this.library, this.group, this.draft, this.review);
  final BookmarkLibraryStore library;
  final FilingGroup group;
  final Set<int> draft;
  final bool review;
  @override
  State<_FilingWorks> createState() => _FilingWorksState();
}

class _FilingWorksState extends State<_FilingWorks> {
  late final ids = (widget.review ? widget.draft : widget.group.ids).toList();
  @override
  Widget build(BuildContext context) {
    final chosen = widget.draft;
    final all = chosen.length == ids.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.group.displayName),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              if (all) {
                chosen.clear();
              } else {
                chosen.addAll(ids);
              }
            }),
            child: Text(all ? '取消全选' : '全选'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            ListTile(
              title: Text(
                '${widget.group.create ? "新建普通夹" : "加入已有夹"} · 已选 ${chosen.length} / ${ids.length} 件',
              ),
              subtitle: const Text('返回保留选择，在核对页确认后才会写入。'),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: ids.length,
                itemBuilder: (_, i) {
                  final id = ids[i];
                  return CheckboxListTile(
                    key: ValueKey(id),
                    value: chosen.contains(id),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        chosen.add(id);
                      } else {
                        chosen.remove(id);
                      }
                    }),
                    title: _FolderThumb(
                      library: widget.library,
                      id: id,
                      details: true,
                    ),
                    subtitle: Text(widget.group.reason(id)),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('完成选择'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
