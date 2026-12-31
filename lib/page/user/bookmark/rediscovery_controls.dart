part of 'bookmark_library_page.dart';

typedef _RoundChoice = ({
  LibraryRound? resume,
  ShuffleStyle style,
  int days,
  int? size,
  bool clear,
});

extension _RediscoveryControls on _BookmarkLibraryPageState {
  String get _roundScope => Rediscovery.scopeKey([
    if (widget._insight case final selection?) ...[
      'insights',
      selection.scope,
    ] else if (widget._searchOnly) ...[
      'search',
      _searchScope,
      widget._searchAuthor?.id,
      _searchQuery,
      _filters.toJson(),
    ] else if (_folder != null) ...[
      'folder',
      _folder,
    ] else ...[
      'bookmarks',
      widget.visibility.name,
    ],
  ]);

  void _trackRound(LibraryRound round) {
    if (round.ids.isEmpty) return;
    _round = round;
    _savingRound = _library
        .saveRound(_roundScope, round)
        .then<void>((_) {})
        .catchError((Object _) {
          if (mounted && identical(_round, round))
            _updateRound(() => _message = '本轮进度保存失败，仍可继续浏览。');
        });
  }

  void _checkpoint(int next) {
    final round = _round;
    if (round == null || _ids.isEmpty) return;
    final old = round.cursor;
    round.moveTo(_ids, next);
    if (old != round.cursor) unawaited(_writeProgress(round, round.cursor));
  }

  Future<void> _writeProgress(LibraryRound round, int offset) async {
    try {
      await _savingRound;
      if (round.savedId != null)
        await _library.saveCursor(round.savedId!, offset);
    } catch (_) {
      if (mounted && identical(_round, round))
        _updateRound(() => _message = '浏览进度保存失败。');
    }
  }

  void _openedInRound(LibraryRound round, int id) {
    if (!mounted || !identical(round, _round)) return;
    final index = _ids.indexOf(id);
    if (index >= 0) _updateRound(() => _checkpoint(index + 1));
  }

  void _scrollCheckpoint(LibraryRound round) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(round, _round) ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      final box = _viewport.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      for (final id in _visibleIds) {
        final card = _anchors[id]?.currentContext?.findRenderObject();
        if (card is! RenderBox || !card.attached || !card.hasSize) continue;
        final top = card.localToGlobal(Offset.zero, ancestor: box).dy;
        if (top < box.size.height && top + card.size.height > 0) {
          final index = _ids.indexOf(id);
          if (index >= 0) _updateRound(() => _checkpoint(index));
          return;
        }
      }
    });
  }

  Future<void> _rediscover() async {
    if (_preparingRound || _orderedIds.isEmpty) return;
    FocusScope.of(context).unfocus();
    final scope = _roundScope;
    _updateRound(() => _preparingRound = true);
    try {
      await _savingRound;
      final saved = await _library.rounds(scope);
      if (!mounted || scope != _roundScope) return;
      final choice = await showModalBottomSheet<_RoundChoice>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => _RoundPicker(
          saved,
          _orderedIds,
          widget._insight?.title ??
              (widget._searchOnly
                  ? '当前搜索结果'
                  : _folderName ??
                        (widget.visibility == BookmarkVisibility.public
                            ? '公开收藏'
                            : '私密收藏')),
        ),
      );
      if (!mounted || choice == null || scope != _roundScope) return;
      if (choice.clear) {
        if (!await _confirmChange(
          '清除本范围的进度？',
          '清除保存的打乱顺序和今日批次。保留收藏、详情浏览历史和最近 7 天的重温去重记录。',
          '清除',
        ))
          return;
        await _library.clearRounds(scope);
        if (mounted && scope == _roundScope && _round != null) _toggleShuffle();
        return;
      }
      var round = choice.resume;
      if (round == null) {
        Map<int, int> views = {};
        if (choice.days > 0 || choice.style == ShuffleStyle.rested) {
          final history = IllustPersistProvider();
          await history.open();
          views = await history.lastReadTimes(
            widget.accountId,
            includeLegacy: accountStore.accounts.length == 1,
          );
        }
        if (!mounted || scope != _roundScope) return;
        round = await _library.makeRound(
          _orderedIds,
          choice.style,
          avoidDays: choice.days,
          views: views,
          dailySize: choice.size,
          previous: saved[true]?.ids ?? const [],
          visibility: !widget._searchOnly && _folder == null
              ? widget.visibility
              : null,
        );
      }
      if (!mounted || scope != _roundScope) return;
      final selected = round;
      final order = selected.remainingScope(_orderedIds);
      if (order.isEmpty) {
        _updateRound(() => _message = '没有符合条件的作品，请缩短排除时间或重新生成。');
        return;
      }
      final offset = selected.resumeOffset(order);
      _updateRound(() {
        _message = null;
        _shuffled = true;
        _shuffleRange = null;
        _tagSuggestions = [];
        _ids = order;
        _round = selected;
        if (choice.resume == null) _trackRound(selected);
        _showPage(
          offset == order.length ? 0 : offset,
          checkpoint: offset == order.length,
        );
      });
    } catch (_) {
      if (mounted) _updateRound(() => _message = '无法读取重温记录，请稍后重试。');
    } finally {
      if (mounted) _updateRound(() => _preparingRound = false);
    }
  }
}

class _RoundPicker extends StatefulWidget {
  const _RoundPicker(this.saved, this.ids, this.scope);
  final Map<bool, LibraryRound> saved;
  final List<int> ids;
  final String scope;
  @override
  State<_RoundPicker> createState() => _RoundPickerState();
}

class _RoundPickerState extends State<_RoundPicker> {
  ShuffleStyle style = ShuffleStyle.random;
  int days = 0, size = 30;
  late final available = {
    for (final entry in widget.saved.entries)
      entry.key: entry.value.remainingScope(widget.ids),
  };

  void finish({LibraryRound? resume, bool daily = false, bool clear = false}) =>
      Navigator.pop<_RoundChoice>(context, (
        resume: resume,
        style: style,
        days: days,
        size: daily ? size : null,
        clear: clear,
      ));

  Widget _resume(LibraryRound round) {
    final ids = available[round.daily]!;
    final offset = round.resumeOffset(ids);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(round.daily ? Icons.today : Icons.play_circle_outline),
      title: Text(round.label),
      subtitle: Text(
        ids.isEmpty
            ? '已无可用作品'
            : offset >= ids.length
            ? '已到末尾 · 从头再看'
            : '继续第 ${offset + 1} 件 · 共 ${ids.length} 件',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: ids.isEmpty ? null : () => finish(resume: round),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('收藏重温', style: theme.titleLarge),
            Text(
              '${widget.scope} · ${widget.ids.length} 件',
              style: theme.bodyMedium,
            ),
            if (widget.saved[true] case final daily?) _resume(daily),
            if (widget.saved[false] case final random?) _resume(random),
            const Divider(),
            Text('智能随机', style: theme.titleMedium),
            Wrap(
              spacing: 8,
              children: [
                for (final mode in ShuffleStyle.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: style == mode,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => style = mode),
                  ),
              ],
            ),
            Text(switch (style) {
              ShuffleStyle.random => '随机排列当前范围的作品。',
              ShuffleStyle.rested => '优先浏览时间未知或很久没打开过的作品。',
              ShuffleStyle.older => '按收藏索引位置估算，优先看较早收藏的作品。',
              ShuffleStyle.authors => '尽量隔开同一作者的作品。',
              ShuffleStyle.topics => '按共同标签减少相似题材连排，合并已知别名。',
            }),
            const SizedBox(height: 12),
            Text('排除近期打开的作品', style: theme.titleSmall),
            Wrap(
              spacing: 8,
              children: [
                for (final d in [0, 7, 30, 90])
                  ChoiceChip(
                    label: Text(d == 0 ? '不排除' : '$d 天'),
                    selected: days == d,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => days = d),
                  ),
              ],
            ),
            if (days > 0 || style == ShuffleStyle.rested)
              Text('只依据本机详情浏览记录，时间未知的作品会保留。', style: theme.bodySmall),
            FilledButton.tonalIcon(
              onPressed: () => finish(),
              icon: const Icon(Icons.shuffle),
              label: Text(
                widget.saved.containsKey(false) ? '重新打乱并替换上轮' : '开始随机浏览',
              ),
            ),
            const Divider(),
            Text('每日重温', style: theme.titleMedium),
            const Text('沿用上方条件，优先避开最近 7 天的批次。当天可继续同一批，作品不足时按实际数量显示。'),
            Wrap(
              spacing: 8,
              children: [
                for (final n in [30, 50, 100])
                  ChoiceChip(
                    label: Text('$n 件'),
                    selected: size == n,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => size = n),
                  ),
              ],
            ),
            FilledButton.icon(
              onPressed: () => finish(daily: true),
              icon: const Icon(Icons.today),
              label: Text(
                widget.saved.containsKey(true) ? '换一批并替换今天的进度' : '生成今日重温',
              ),
            ),
            Text(
              '打乱和每日重温各自保存进度。打开详情后从下一件继续，滚动停下时记录屏幕顶部位置。',
              style: theme.bodySmall,
            ),
            if (widget.saved.isNotEmpty)
              TextButton(
                onPressed: () => finish(clear: true),
                child: const Text('清除本范围的进度'),
              ),
          ],
        ),
      ),
    );
  }
}
