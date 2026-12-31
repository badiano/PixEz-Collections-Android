import 'package:pixez/component/scroll_speed.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart' as picker;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/page/search/search_order.dart';
import 'package:pixez/page/search/artwork_filters.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart' show IllustPersistProvider;
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/saf_plugin.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

import 'bookmark_indexer.dart';
import 'bookmark_library_store.dart';

part 'folder_tools.dart';
part 'backup_dialog.dart';
part 'tag_matching.dart';
part 'rediscovery_controls.dart';
part 'collection_insights_page.dart';
part 'assisted_filing_page.dart';

enum _LibraryAction {
  insights,
  filing,
  duplicates,
  sync,
  completeIndex,
  snapshots,
  export,
  restore,
  history,
  rescan,
}

enum _FolderAction {
  cover,
  open,
  create,
  smart,
  reorder,
  rename,
  apply,
  delete,
}

class BookmarkLibraryPage extends StatefulWidget {
  const BookmarkLibraryPage({
    super.key,
    required this.accountId,
    required this.visibility,
  }) : _searchOnly = false,
       _insight = null,
       _similarSource = null,
       _searchFolder = null,
       _searchAuthor = null;

  const BookmarkLibraryPage._search({
    required this.accountId,
    required this.visibility,
    required BookmarkFolder? folder,
    BookmarkAuthor? author,
    _InsightSelection? insight,
    int? source,
  }) : _similarSource = source,
       _insight = insight,
       _searchOnly = true,
       _searchFolder = folder,
       _searchAuthor = author;

  final int accountId;
  final BookmarkVisibility visibility;
  final bool _searchOnly;
  final int? _similarSource;
  final BookmarkFolder? _searchFolder;
  final BookmarkAuthor? _searchAuthor;
  final _InsightSelection? _insight;

  @override
  State<BookmarkLibraryPage> createState() => _BookmarkLibraryPageState();
}

class _BookmarkLibraryPageState extends State<BookmarkLibraryPage> {
  static const _pageSize = 40;
  late final _library = BookmarkLibraryStore(widget.accountId);
  late final _indexer = BookmarkIndexer(_library);
  late final _lighting = LightingStore(
    ApiForceSource(
      futureGet: (_) => throw StateError('Library pages are loaded locally.'),
    ),
  );
  late Future<List<IllustStore>> _visibleArtworks;
  List<int> _visibleIds = [];
  List<int> _orderedIds = [];
  List<int> _ids = [];
  int _start = 0;
  int _indexed = 0;
  bool _indexing = false;
  bool _pauseRequested = false;
  bool _syncing = false;
  bool _complete = false;
  bool _refreshPending = false;
  bool _shuffled = false;
  LibraryRound? _round;
  Future<void>? _savingRound;
  bool _preparingRound = false;
  final _anchors = <int, GlobalKey>{};
  final _viewport = GlobalKey();
  void _updateRound(VoidCallback update) => setState(update);
  ({int first, int last})? _shuffleRange;
  String? _message;
  String? _folder;
  String? _folderName;
  bool _smart = false;
  bool get _realFolder => _folder != null && _folder != unfiledFolder;
  FolderSort _sort = FolderSort.original;
  bool _grouping = false;
  bool _selecting = false;
  int _orderRequest = 0;
  final _selection = <int>{};
  final _scanCount = ValueNotifier<int?>(null);
  late final _searchInput = TextEditingController();
  Timer? _searchTimer;
  Discovery? _similar;
  final _requiredTags = <String>{};
  bool _multiple = false;
  bool _searching = false;
  bool _searchAll = false;
  BookmarkSearchMode _searchMode = BookmarkSearchMode.artworks;
  List<BookmarkAuthor> _authors = [];
  List<String> _tagSuggestions = [];
  TagMode _tagMode = TagMode.all;

  SearchFilters _filters = SearchFilters();
  bool get _filtered => !_searchingAuthors && _filters.active;

  Future<void> _editFilters() async {
    FocusScope.of(context).unfocus();
    final filters = await showModalBottomSheet<SearchFilters>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ArtworkFilters(
        _filters,
        local: true,
        viewer: widget.accountId.toString(),
      ),
    );
    if (!mounted || filters == null) return;
    _filters = filters;
    if (widget._searchAuthor != null) {
      _round = null;
      _shuffled = false;
      await _runSearch();
    } else {
      _scheduleSearch(_searchInput.text, submit: true);
    }
  }

  String get _searchQuery {
    final input = _searchInput.text.trim();
    if (_searchingAuthors || input.contains('://')) return input;
    return TagQuery.parse(input, mode: _tagMode).display;
  }

  List<String> _history = [];
  int _historyRequest = 0;

  String? get _searchScope => _searchAll ? null : _folder;
  bool get _searchingAuthors => _searchMode == BookmarkSearchMode.authors;

  @override
  void initState() {
    super.initState();
    _visibleArtworks = Future.value([]);
    if (widget._insight case final selection?) {
      _ids = _orderedIds = selection.ids;
      _showPage(0);
      return;
    }
    if (widget._searchOnly) {
      _folder = widget._searchFolder?.id;
      _folderName = widget._searchFolder?.name;
      if (widget._searchAuthor == null && widget._similarSource == null) {
        unawaited(_loadSearchHistory());
      } else {
        unawaited(_runSearch());
      }
    } else {
      unawaited(_initialize());
    }
  }

  @override
  void dispose() {
    _indexer.stop();
    _searchTimer?.cancel();
    if (widget._searchOnly) _searchInput.dispose();
    _scanCount.dispose();
    _lighting.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      await _loadOrder();
      if (mounted) await _syncLatest();
    } catch (_) {
      if (mounted) setState(() => _message = '读取本地收藏失败。');
    }
  }

  Future<void> _loadOrder({
    bool? shuffle,
    bool keepPosition = false,
    bool forcePage = false,
  }) async {
    if (widget._searchOnly) {
      await _runSearch();
      return;
    }
    final request = ++_orderRequest;
    final folder = _folder;
    final ids = folder == null
        ? await _library.artworkIds(widget.visibility)
        : await _library.folderArtworkIds(folder);
    final cursor = await _library.cursor(widget.visibility);
    final refreshCursor = await _library.cursor(
      widget.visibility,
      refresh: true,
    );
    final indexed = folder == null
        ? ids.length
        : await _library.indexedCount(widget.visibility);
    if (!mounted || request != _orderRequest) return;
    final shuffled = shuffle ?? _shuffled;
    final range = shuffled ? _shuffleRange : null;
    final currentId = keepPosition && _start < _ids.length
        ? _ids[_start]
        : null;
    final List<int> order;
    if (shuffled && _round != null) {
      order = _round!.remainingScope(ids);
    } else if (range != null) {
      final available = ids.toSet();
      order = _ids.where(available.contains).toList();
    } else if (shuffled && _shuffled && keepPosition) {
      final remaining = ids.toSet();
      final retained = _ids.where(remaining.remove).toList();
      order = [...retained, ...(remaining.toList()..shuffle())];
    } else {
      order = shuffled ? (ids.toList()..shuffle()) : ids;
    }
    setState(() {
      _indexed = indexed;
      _complete = cursor.complete;
      _refreshPending = refreshCursor.nextUrl != null;
      if (!shuffled || order.isEmpty) _round = null;
      _shuffled = shuffled && order.isNotEmpty;
      _shuffleRange = _shuffled ? range : null;
      _orderedIds = ids;
      _ids = _shuffled ? order : ids;
      _showPage(
        currentId == null
            ? 0
            : order.contains(currentId)
            ? order.indexOf(currentId)
            : max(0, min(_start, order.length - 1)),
        force: forcePage,
        checkpoint: false,
      );
    });
  }

  Future<void> _openSearch({BookmarkAuthor? author}) async {
    final folder = author == null ? _folder : _searchScope;
    final name = _folderName;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BookmarkLibraryPage._search(
          accountId: widget.accountId,
          visibility: widget.visibility,
          folder: folder == null || name == null
              ? null
              : (id: folder, name: name),
          author: author,
        ),
      ),
    );
    if (mounted && _searchScope == unfiledFolder)
      await _loadOrder(keepPosition: true);
  }

  void _scheduleSearch(String input, {bool submit = false}) {
    _searchTimer?.cancel();
    _orderRequest++;
    setState(() {
      _searching = input.trim().isNotEmpty || _filtered;
      _message = null;
      _authors = [];
      _tagSuggestions = [];
      _round = null;
      _shuffled = false;
      _orderedIds = [];
      _ids = [];
      _showPage(0);
    });
    if (input.trim().isEmpty && !_filtered) return;
    if (submit) {
      unawaited(_runSearch(remember: true));
    } else {
      _searchTimer = Timer(const Duration(milliseconds: 280), () {
        unawaited(_runSearch(suggestTags: true));
      });
    }
  }

  Future<void> _runSearch({
    bool remember = false,
    bool suggestTags = false,
  }) async {
    if (widget._insight != null) {
      setState(() => _showPage(_start, force: true, checkpoint: false));
      return;
    }
    _searchTimer?.cancel();
    final query = _searchQuery;
    final author = widget._searchAuthor;
    final source = widget._similarSource;
    if (source == null && author == null && query.isEmpty && !_filtered) return;
    if (remember) unawaited(_rememberSearch());
    final request = ++_orderRequest;
    final folder = _searchScope;
    setState(() {
      _searching = true;
      _tagSuggestions = [];
    });
    try {
      if (_searchingAuthors) {
        final authors = await _library.searchAuthors(query, folderId: folder);
        if (!mounted || request != _orderRequest) return;
        setState(() {
          _message = null;
          _authors = authors;
        });
        return;
      }
      if (source != null) {
        final data = await _library.discover(source: source);
        if (!mounted || request != _orderRequest) return;
        setState(() {
          _message = null;
          _similar = data;
          _requiredTags.retainAll(data.shared.keys);
          if (data.shared.length < 2) _multiple = false;
          _filterSimilar(force: true);
        });
        return;
      }
      final ids = await _library.filteredArtworkIds(
        query,
        _filters,
        folderId: folder,
        authorId: author?.id,
      );
      if (!mounted || request != _orderRequest) return;
      setState(() {
        _message = null;
        if (_shuffled && listEquals(_orderedIds, ids)) return;
        _orderedIds = ids;
        _ids =
            _round?.remainingScope(ids) ??
            (_shuffled ? (ids.toList()..shuffle()) : ids);
        if (_round != null && _ids.isEmpty) {
          _round = null;
          _shuffled = false;
          _ids = ids;
        }
        _showPage(
          _round == null ? 0 : max(0, min(_start, _ids.length - 1)),
          checkpoint: false,
        );
      });
      if (suggestTags &&
          query.isNotEmpty &&
          author == null &&
          TagQuery.parse(query).groups.isEmpty) {
        final tags = await _library.suggestTags(query, folderId: folder);
        if (!mounted || request != _orderRequest) return;
        if (!_shuffled) setState(() => _tagSuggestions = tags);
      }
    } catch (_) {
      if (mounted && request == _orderRequest)
        setState(() => _message = '搜索失败，请重试。');
    } finally {
      if (mounted && request == _orderRequest)
        setState(() => _searching = false);
    }
  }

  void _searchFromSuggestion(String query) {
    _searchInput.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    FocusScope.of(context).unfocus();
    _scheduleSearch(query, submit: true);
  }

  void _useTagSuggestion(String tag) {
    final input = _searchInput.text.trimRight();
    final lastSpace = input.lastIndexOf(RegExp(r'\s'));
    _searchFromSuggestion('${input.substring(0, lastSpace + 1)}$tag');
  }

  Future<void> _loadSearchHistory() async {
    final mode = _searchMode;
    final request = ++_historyRequest;
    try {
      final history = await _library.searchHistory(mode);
      if (mounted && request == _historyRequest) {
        setState(() => _history = history);
      }
    } catch (_) {
      if (mounted && request == _historyRequest) {
        setState(() => _message = '读取搜索历史失败。');
      }
    }
  }

  Future<void> _rememberSearch() async {
    final mode = _searchMode;
    final query = _searchQuery;
    if (query.isEmpty) return;
    try {
      await _library.rememberSearch(mode, query);
      if (mounted && mode == _searchMode) await _loadSearchHistory();
    } catch (_) {
      if (mounted && mode == _searchMode) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存搜索历史失败。')));
      }
    }
  }

  Future<void> _clearSearchHistory() async {
    final mode = _searchMode;
    try {
      await _library.clearSearchHistory(mode);
      if (mounted && mode == _searchMode) await _loadSearchHistory();
    } catch (_) {
      if (mounted && mode == _searchMode) {
        setState(() => _message = '清空搜索历史失败。');
      }
    }
  }

  void _openAuthor(BookmarkAuthor author) {
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => UsersPage(id: author.id)));
  }

  Future<void> _syncLatest() async {
    if (!mounted || _syncing || _indexing) return;
    setState(() {
      _syncing = true;
      _message = null;
    });
    try {
      final changed = await _indexer.syncLatest(widget.visibility);
      if (mounted && changed)
        await _loadOrder(keepPosition: _shuffled || _start > 0);
    } catch (_) {
      if (mounted) setState(() => _message = '同步最新收藏失败，可以重试。');
    } finally {
      _library.scheduleBackup();
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _showPage(int offset, {bool force = false, bool checkpoint = true}) {
    _start = offset;
    if (checkpoint && _round != null) _checkpoint(offset);
    final visibleIds = _ids.sublist(
      offset,
      min(offset + _pageSize, _ids.length),
    );
    if (!force && listEquals(visibleIds, _visibleIds)) return;
    _anchors.clear();
    _visibleIds = visibleIds;
    _visibleArtworks = _loadVisibleArtworks(visibleIds);
  }

  void _toggleShuffle() {
    if (widget._searchOnly &&
        widget._insight == null &&
        widget._similarSource == null &&
        widget._searchAuthor == null &&
        !_shuffled) {
      unawaited(_rememberSearch());
      FocusScope.of(context).unfocus();
    }
    setState(() {
      _shuffled = !_shuffled;
      _shuffleRange = null;
      _tagSuggestions = [];
      _ids = _shuffled ? (_orderedIds.toList()..shuffle()) : _orderedIds;
      _round = null;
      if (_shuffled && widget._similarSource == null)
        _trackRound(LibraryRound('完全随机', _ids));
      _showPage(0, checkpoint: false);
    });
  }

  Future<void> _shuffleWithinRange({bool select = false}) async {
    final folder = _folder;
    final orderedIds = select ? _ids : _orderedIds;
    final count = orderedIds.length;
    final range = await showDialog<({int first, int last})>(
      context: context,
      builder: (context) {
        int? first = 1;
        int? last = count;
        return StatefulBuilder(
          builder: (context, update) {
            final start = first;
            final end = last;
            return AlertDialog(
              title: Text(select ? '按范围选择' : '范围打乱'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    select
                        ? '按当前显示顺序选择第 1–$count 条，保留已选作品。'
                        : '按当前列表的原顺序选择第 1–$count 条，包含起止两条。',
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: '1',
                    decoration: const InputDecoration(labelText: '起始序号'),
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.next,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (input) =>
                        update(() => first = int.tryParse(input)),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    initialValue: '$count',
                    decoration: const InputDecoration(labelText: '结束序号'),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (input) =>
                        update(() => last = int.tryParse(input)),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed:
                      start != null &&
                          end != null &&
                          start >= 1 &&
                          start <= end &&
                          end <= count
                      ? () => Navigator.pop(context, (first: start, last: end))
                      : null,
                  child: Text(select ? '加入选择' : '打乱此范围'),
                ),
              ],
            );
          },
        );
      },
    );
    if (!mounted || range == null || _folder != folder) return;
    final selected = orderedIds.sublist(range.first - 1, range.last);
    if (select) {
      if (_selecting && identical(orderedIds, _ids))
        setState(() => _selection.addAll(selected));
      return;
    }
    if (!identical(orderedIds, _orderedIds)) {
      final available = _orderedIds.toSet();
      selected.retainWhere(available.contains);
    }
    setState(() {
      _shuffled = true;
      _shuffleRange = range;
      _ids = selected..shuffle();
      _selection.clear();
      _trackRound(LibraryRound('范围打乱 · ${range.first}–${range.last}', _ids));
      _showPage(0, checkpoint: false);
    });
  }

  Future<List<IllustStore>> _loadVisibleArtworks(List<int> ids) async {
    final artworks = await _library.cachedArtworks(ids);
    final missing = ids.where((id) => !artworks.containsKey(id)).toList();
    for (var start = 0; start < missing.length && mounted; start += 4) {
      await Future.wait(
        missing.skip(start).take(4).map((id) async {
          if (accountStore.now?.userId != widget.accountId.toString()) return;
          try {
            final response = await apiClient.getIllustDetail(id);
            if (accountStore.now?.userId != widget.accountId.toString()) return;
            final data = response.data['illust'] as Map<String, dynamic>;
            artworks[id] = Illusts.fromJson(data);
          } catch (_) {
            // Deleted or unavailable works keep their place in the index.
          }
        }),
      );
    }
    return [
      for (final id in ids)
        if (artworks[id] case final artwork?)
          if (!artwork.hateByUser(ai: false)) IllustStore(id, artwork),
    ];
  }

  Future<bool> _confirmChange(
    String title,
    String message,
    String action,
  ) async {
    if (!mounted) return false;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return mounted && approved == true;
  }

  Future<void> _showHistory() async {
    try {
      final rows = await _library.history();
      if (!mounted) return;
      final choice = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: FractionallySizedBox(
            heightFactor: .78,
            child: Column(
              children: [
                Text('收藏夹历史', style: Theme.of(ctx).textTheme.titleLarge),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 10, 20, 14),
                  child: Text('保留最近 10 次操作前的状态，仅存于本机。卸载或换机前请另行导出备份。'),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('整理收藏夹后，这里会自动留存记录'))
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, i) {
                            final row = rows[i];
                            final stamp = row.time.toString().split('.').first;
                            return ListTile(
                              leading: const Icon(Icons.history),
                              title: Text('${row.action}前'),
                              subtitle: Text(
                                '$stamp\n${row.folders} 个收藏夹 · ${row.items} 条手动归类',
                              ),
                              isThreeLine: true,
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.pop(ctx, i),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
      if (choice == null || !mounted) return;
      final row = rows[choice];
      if (!await _confirmChange(
        '恢复收藏夹？',
        '将全部收藏夹恢复到 ${row.time.toString().split('.').first}，共 ${row.folders} 个夹。此后新增的夹和归类会被替换。\n\n当前状态也会保留在历史中。Pixiv 收藏和本机索引不变。',
        '确认恢复',
      ))
        return;
      await _library.restoreFolders(row.id);
      if (!mounted) return;
      await _useFolder(null);
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已恢复收藏夹，先前状态可在历史中找回')));
    } catch (_) {
      if (mounted) setState(() => _message = '无法读取或恢复历史，请重新打开收藏夹历史。');
    }
  }

  Future<void> _snapshots() async {
    try {
      bool failed = false;
      try {
        await _library.saveSnapshot();
      } catch (_) {
        failed = true;
      }
      final times = await _library.snapshots();
      if (!mounted) return;
      final selected = await showModalBottomSheet<({int time, bool export})>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('自动备份'),
                subtitle: Text(
                  '本机保留最近 7 份不同的快照，包含收藏夹、封面、词典和索引。卸载会清除，请另行导出备份。' +
                      (failed ? '\n最新快照保存失败。' : ''),
                ),
              ),
              if (times.isEmpty) const ListTile(title: Text('暂无可恢复的快照')),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: times.length,
                  itemBuilder: (_, i) => ListTile(
                    leading: const Icon(Icons.restore),
                    title: Text(
                      DateTime.fromMicrosecondsSinceEpoch(times[i])
                          .toString()
                          .split('.')
                          .first,
                    ),
                    subtitle: const Text('查看与合并'),
                    trailing: IconButton(
                      tooltip: '导出此快照',
                      icon: const Icon(Icons.file_download_outlined),
                      onPressed: () =>
                          Navigator.pop(ctx, (time: times[i], export: true)),
                    ),
                    onTap: () =>
                        Navigator.pop(ctx, (time: times[i], export: false)),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (selected != null && mounted)
        await _backup(!selected.export, snapshot: selected.time);
    } catch (_) {
      if (mounted) setState(() => _message = '自动备份读取失败。');
    }
  }

  bool _backupBusy = false;

  Future<void> _backup(bool restore, {int? snapshot}) async {
    if (_backupBusy) return;
    _backupBusy = true;
    var message = '已导出备份';
    try {
      if (restore) {
        final String contents;
        if (snapshot != null) {
          contents = await _library.readSnapshot(snapshot);
        } else {
          final bytes = await SAFPlugin.openFile();
          if (bytes == null) return;
          contents = utf8.decode(bytes);
        }
        final review = await _library.reviewBackup(contents);
        if (!mounted) return;
        final selected = await showDialog<Set<String>>(
          context: context,
          builder: (_) => BackupDialog(review),
        );
        if (selected == null || !mounted) return;
        final result = await _library.applyBackup(
          review,
          replaceCovers: selected,
        );
        message = result.hasAdditions || selected.isNotEmpty
            ? '已合并备份，补入或替换 ${result.addedCovers + selected.length} 个封面'
            : '没有需要合并的新内容';
        if (!mounted) return;
        await _loadOrder();
      } else {
        var contents = snapshot == null
            ? await _library.exportBackup()
            : await _library.readSnapshot(snapshot);
        if (!mounted) return;
        if (contents.contains('"thumbnail":')) {
          final include = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('导出相册封面？'),
              content: const Text('备份可包含 256 × 256 的封面缩略图，不含相册原图。文件未加密，请妥善保管。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('不含相册封面'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('包含封面'),
                ),
              ],
            ),
          );
          if (include == null || !mounted) return;
          if (!include) contents = await omitBackupPictures(contents);
          if (!mounted) return;
        }
        final time = snapshot == null
            ? DateTime.now().millisecondsSinceEpoch
            : snapshot ~/ 1000;
        final uri = await SAFPlugin.createFile(
          'pixez-collections-${widget.accountId}-$time.json',
          'application/json',
        );
        if (uri == null) return;
        await SAFPlugin.writeUri(
          uri,
          Uint8List.fromList(utf8.encode(contents)),
        );
      }
      if (mounted) {
        setState(() => _message = null);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              duration: const Duration(seconds: 2),
            ),
          );
      }
    } on FormatException catch (error) {
      if (mounted)
        setState(
          () => _message = switch (error.message) {
            'account' => '备份属于其他 Pixiv 账号，请切换账号。',
            'checksum' => '备份校验失败，请换用完整的备份。',
            'thumbnail' => '备份中的封面损坏，已取消恢复。',
            'changed' => '本机封面已改变，请重新预览备份。',
            _ => '备份格式错误或版本不支持。',
          },
        );
    } catch (_) {
      if (mounted)
        setState(
          () => _message = restore ? '无法恢复此备份，请检查文件和 Pixiv 账号。' : '保存备份失败。',
        );
    } finally {
      _backupBusy = false;
    }
  }

  Future<void> _buildIndex({bool refresh = false}) async {
    if (_indexing || _syncing) return;
    setState(() {
      _indexing = true;
      _pauseRequested = false;
      _message = null;
    });
    try {
      final changed = await _indexer.syncLatest(widget.visibility);
      if (!mounted || _pauseRequested) return;
      if (changed) await _loadOrder(keepPosition: _shuffled || _start > 0);
      if (!mounted || _pauseRequested) return;
      final progressClock = Stopwatch()..start();
      await _indexer.index(
        widget.visibility,
        refresh: refresh,
        onPageSaved: () async {
          if (progressClock.elapsedMilliseconds < 350) return;
          progressClock.reset();
          final count = await _library.indexedCount(
            widget.visibility,
            refresh: refresh,
          );
          if (mounted && _indexing) _scanCount.value = count;
        },
      );
      if (mounted && !_pauseRequested) {
        await _indexer.syncLatest(widget.visibility);
      }
    } catch (_) {
      if (mounted) setState(() => _message = '读取收藏失败，可从上次进度重试。');
    } finally {
      _library.scheduleBackup();
      if (mounted) {
        try {
          await _loadOrder(
            keepPosition: _shuffled || _start > 0,
            forcePage: refresh,
          );
        } finally {
          if (mounted) {
            _scanCount.value = null;
            setState(() => _indexing = false);
          }
        }
      }
    }
  }

  void _pauseIndex() {
    setState(() => _pauseRequested = true);
    _indexer.stop();
  }

  Future<void> _jump() async {
    final result = await showDialog<int>(
      context: context,
      builder: (context) {
        int? target;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(
              widget._searchOnly || _shuffled ? '跳转到列表位置' : '跳转到收藏位置',
            ),
            content: TextField(
              decoration: InputDecoration(hintText: '1–${_ids.length}'),
              keyboardType: TextInputType.number,
              autofocus: true,
              onChanged: (value) => update(() => target = int.tryParse(value)),
            ),
            actions: [
              TextButton(
                onPressed:
                    target != null && target! > 0 && target! <= _ids.length
                    ? () => Navigator.pop(context, target)
                    : null,
                child: const Text('跳转'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || result == null) return;
    if (result <= _ids.length) setState(() => _showPage(result - 1));
  }

  Future<void> _chooseFolder({List<int>? addIds}) async {
    try {
      await _showFolders(addIds: addIds);
    } catch (_) {
      if (mounted) setState(() => _message = '无法读取或保存收藏夹，请重试。');
    }
  }

  Future<void> _showFolders({List<int>? addIds}) async {
    final folders = await _library.folders();
    final rules = await _library.smartRules();
    if (!mounted) return;
    final counts = await _library.folderCounts(addIds ?? const []);
    final covers = addIds == null
        ? await _library.folderCovers()
        : <String, int>{};
    if (!mounted) return;
    final targets = <String>{};
    final current = _folder;
    final canMove =
        addIds != null &&
        current != null &&
        current != unfiledFolder &&
        !widget._searchOnly &&
        !rules.containsKey(current);
    var move = false;
    var query = '';
    final choice = await showModalBottomSheet<({String? folder, _FolderAction action})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final visible = folders
              .where(
                (f) =>
                    (addIds == null || !rules.containsKey(f.id)) &&
                    f.name.toLowerCase().contains(query),
              )
              .toList();
          void choose(_FolderAction action, [String? folder]) =>
              Navigator.pop(ctx, (action: action, folder: folder));
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: SafeArea(
              child: FractionallySizedBox(
                heightFactor: .88,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: ValueKey(folders.length),
                              onChanged: (v) =>
                                  update(() => query = v.trim().toLowerCase()),
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search),
                                hintText: '查找收藏夹',
                                filled: true,
                                fillColor: Theme.of(ctx)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          if (addIds != null)
                            IconButton(
                              tooltip: '新建收藏夹',
                              icon: const Icon(
                                Icons.create_new_folder_outlined,
                              ),
                              onPressed: () async {
                                final name = await _folderNameDialog();
                                if (name == null || !ctx.mounted) return;
                                try {
                                  final id = await _library.createFolder(name);
                                  if (ctx.mounted)
                                    update(() {
                                      query = '';
                                      folders.insert(0, (id: id, name: name));
                                      targets.add(id);
                                    });
                                } catch (_) {
                                  if (ctx.mounted)
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('新建失败，请重试')),
                                    );
                                }
                              },
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        children: [
                          if (addIds == null && query.isEmpty) ...[
                            ListTile(
                              leading: const Icon(
                                Icons.collections_bookmark_outlined,
                              ),
                              title: const Text('全部收藏'),
                              selected: current == null,
                              onTap: () => choose(_FolderAction.open),
                            ),
                            ListTile(
                              leading: const Icon(Icons.inbox_outlined),
                              title: const Text('未分类收藏'),
                              subtitle: const Text('未加入普通夹的公开和私密收藏'),
                              selected: current == unfiledFolder,
                              onTap: () =>
                                  choose(_FolderAction.open, unfiledFolder),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              child: Wrap(
                                spacing: 8,
                                children: [
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        choose(_FolderAction.create),
                                    icon: const Icon(Icons.add, size: 18),
                                    label: const Text('新建收藏夹'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        choose(_FolderAction.smart),
                                    icon: const Icon(
                                      Icons.auto_awesome_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('新建智能收藏夹'),
                                  ),
                                ],
                              ),
                            ),
                            if (folders.length > 1)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 16,
                                  right: 8,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '我的收藏夹 · ${folders.length}',
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .titleSmall,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    TextButton.icon(
                                      icon: const Icon(
                                        Icons.swap_vert,
                                        size: 18,
                                      ),
                                      label: const Text('调整收藏夹顺序'),
                                      onPressed: () =>
                                          choose(_FolderAction.reorder),
                                    ),
                                  ],
                                ),
                              ),
                            const Divider(),
                          ],
                          if (visible.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(
                                query.isEmpty
                                    ? (addIds == null
                                          ? '新建收藏夹，开始整理作品'
                                          : '暂无普通收藏夹')
                                    : '没有匹配的收藏夹',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          for (final f in visible)
                            Builder(
                              builder: (_) {
                                final stats =
                                    counts[f.id] ?? (total: 0, selected: 0);
                                final smart = rules.containsKey(f.id);
                                final title = Text(
                                  f.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                );
                                if (addIds == null)
                                  return ListTile(
                                    leading: _FolderThumb(
                                      key: ValueKey((f.id, covers[f.id])),
                                      library: _library,
                                      id: covers[f.id],
                                      smart: smart,
                                    ),
                                    title: title,
                                    selected: current == f.id,
                                    subtitle: Text(
                                      smart
                                          ? '智能 · ${rules[f.id]}'
                                          : '${stats.total} 件作品',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    selectedTileColor: Theme.of(ctx)
                                        .colorScheme
                                        .secondaryContainer,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    trailing: PopupMenuButton<_FolderAction>(
                                      tooltip: '管理收藏夹',
                                      onSelected: (v) => choose(v, f.id),
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: smart
                                              ? _FolderAction.smart
                                              : _FolderAction.rename,
                                          child: Text(smart ? '编辑规则' : '重命名'),
                                        ),
                                        const PopupMenuItem(
                                          value: _FolderAction.cover,
                                          child: Text('管理封面'),
                                        ),
                                        PopupMenuItem(
                                          value: _FolderAction.delete,
                                          child: Text(
                                            '删除收藏夹',
                                            style: TextStyle(
                                              color: Theme.of(ctx)
                                                  .colorScheme
                                                  .error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: () =>
                                        choose(_FolderAction.open, f.id),
                                  );
                                final source = canMove && current == f.id;
                                final full = stats.selected == addIds.length;
                                final enabled = !source && (!full || canMove);
                                return CheckboxListTile(
                                  title: title,
                                  subtitle: Text(
                                    source
                                        ? '当前收藏夹'
                                        : full
                                        ? '已全部加入'
                                        : '${stats.total} 件作品' +
                                              (stats.selected > 0
                                                  ? ' · 已含 ${stats.selected} 件所选作品'
                                                  : ''),
                                  ),
                                  value:
                                      targets.contains(f.id) ||
                                      (!enabled && full),
                                  onChanged: enabled
                                      ? (v) => update(() {
                                          if (v == true) {
                                            targets.add(f.id);
                                          } else {
                                            targets.remove(f.id);
                                          }
                                        })
                                      : null,
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    if (addIds != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (canMove)
                              FilterChip(
                                label: const Text('从当前夹移出'),
                                selected: move,
                                onSelected: (v) => update(() => move = v),
                              ),
                            FilledButton(
                              onPressed: targets.isEmpty
                                  ? null
                                  : () => choose(_FolderAction.apply),
                              child: Text(
                                '${move ? '移动' : '加入'} ${addIds.length} 件到 ${targets.length} 个夹',
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice.action) {
      case _FolderAction.cover:
        final target = folders.firstWhere((f) => f.id == choice.folder);
        await _manageCover(target.id, target.name);
        if (mounted) await _showFolders();
      case _FolderAction.delete:
        final target = folders.firstWhere((f) => f.id == choice.folder);
        if (!await _confirmChange(
          '删除「${target.name}」？',
          '仅删除此夹和它的归类，不会取消 Pixiv 收藏，也不会影响其他夹。可从「更多 → 收藏夹历史」恢复。',
          '删除',
        ))
          return;
        await _library.deleteFolder(target.id);
        if (!mounted) return;
        if (current == target.id) await _useFolder(null);
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('已删除收藏夹'),
              action: SnackBarAction(
                label: '查看历史',
                onPressed: () {
                  if (mounted) unawaited(_showHistory());
                },
              ),
            ),
          );
      case _FolderAction.rename:
        final folder = folders.firstWhere((f) => f.id == choice.folder);
        final name = await _folderNameDialog(initial: folder.name);
        if (name == null) return;
        await _library.renameFolder(folder.id, name);
        if (mounted && _folder == folder.id) setState(() => _folderName = name);
        if (mounted) await _showFolders();
      case _FolderAction.apply:
        if (move &&
            !await _confirmChange(
              '移动 ${addIds!.length} 件作品？',
              '将从当前夹移出并加入 ${targets.length} 个目标夹。已在目标夹内的作品不会重复加入。',
              '确认移动',
            ))
          return;
        await _library.organize(
          targets,
          addIds!,
          moveFrom: move ? current : null,
        );
        if (!mounted) return;
        setState(() {
          _selection.clear();
          _selecting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已${move ? '移动' : '加入'}到 ${targets.length} 个收藏夹'),
          ),
        );
        if (move || targets.contains(_folder) || _searchScope == unfiledFolder)
          await _loadOrder(keepPosition: true);
      case _FolderAction.open:
        await _useFolder(choice.folder);
      case _FolderAction.create:
        await _createFolder();
      case _FolderAction.smart:
        final id = choice.folder;
        final result =
            await showModalBottomSheet<({String name, TagQuery rule})>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _SmartEditor(
                library: _library,
                name: folders.where((f) => f.id == id).firstOrNull?.name ?? '',
                initial: TagQuery.parse(rules[id] ?? ''),
              ),
            );
        if (!mounted || result == null) return;
        if (id != null)
          await _library.updateSmartFolder(id, result.name, result.rule);
        final target =
            id ?? await _library.createFolder(result.name, rule: result.rule);
        if (mounted) await _useFolder(target);
      case _FolderAction.reorder:
        final order = await Navigator.of(context).push<List<String>>(
          MaterialPageRoute(
            builder: (_) => _BookmarkFolderOrderPage(folders: folders),
          ),
        );
        if (order != null) await _library.reorderFolders(order);
    }
  }

  Future<void> _sortWorks(FolderSort sort) async {
    final id = _folder!;
    try {
      await _library.setFolderSort(id, sort);
      if (!mounted || _folder != id) return;
      _sort = sort;
      await _loadOrder(shuffle: false);
    } catch (_) {
      if (mounted) setState(() => _message = '无法更新夹内排序');
    }
  }

  Future<void> _dragWorks() async {
    final id = _folder!;
    final result = await Navigator.of(context).push<List<int>>(
      MaterialPageRoute(
        builder: (_) => _WorkOrder(library: _library, ids: _orderedIds),
      ),
    );
    if (result == null || !mounted || _folder != id) return;
    try {
      await _library.reorderWorks(id, result);
      if (!mounted || _folder != id) return;
      _sort = FolderSort.original;
      await _loadOrder(shuffle: false);
    } catch (_) {
      if (mounted) setState(() => _message = '收藏夹内容已变化或保存失败，请重新打开收藏夹');
    }
  }

  Future<void> _manageCover(String id, String name) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => _CoverPicker(_library, id, name)),
    );
    if (mounted && changed == true)
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已更新收藏夹封面')));
  }

  Future<void> _duplicates() async {
    try {
      final works = await _library.repeatedWorks();
      if (!mounted) return;
      if (works.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没有作品同时出现在多个普通收藏夹中')));
        return;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => _RepeatedWorks(_library, works)),
      );
      if (changed == true && mounted) {
        await _loadOrder(keepPosition: true);
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('已整理重复作品'),
              action: SnackBarAction(
                label: '查看历史',
                onPressed: () {
                  if (mounted) unawaited(_showHistory());
                },
              ),
            ),
          );
      }
    } catch (_) {
      if (mounted) setState(() => _message = '无法读取收藏夹，请重试');
    }
  }

  Future<void> _cover(int? artwork) async {
    try {
      await _library.setCover(_folder!, artwork);
      if (!mounted) return;
      setState(() {
        _selection.clear();
        _selecting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(artwork == null ? '已恢复自动封面' : '已设置收藏夹封面')),
      );
    } catch (_) {
      if (mounted) setState(() => _message = '无法设置封面，请重新选择');
    }
  }

  Future<String?> _folderNameDialog({String? initial}) async {
    return showDialog<String>(
      context: context,
      builder: (context) {
        var value = initial ?? '';
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(initial == null ? '新建收藏夹' : '重命名收藏夹'),
            content: TextFormField(
              initialValue: initial,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(hintText: '收藏夹名称'),
              onChanged: (input) => update(() => value = input.trim()),
              onFieldSubmitted: (input) {
                if (input.trim().isNotEmpty)
                  Navigator.pop(context, input.trim());
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: value.isEmpty
                    ? null
                    : () => Navigator.pop(context, value),
                child: Text(initial == null ? '新建' : '保存'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _createFolder() async {
    final name = await _folderNameDialog();
    if (!mounted || name == null) return;
    try {
      final folderId = await _library.createFolder(name);
      if (mounted) await _useFolder(folderId);
    } catch (_) {
      if (mounted) setState(() => _message = '无法新建收藏夹，请重试。');
    }
  }

  Future<void> _useFolder(String? folderId) async {
    final folders = folderId == null ? null : await _library.folders();
    if (!mounted) return;
    _smart =
        folderId != null && (await _library.smartRules()).containsKey(folderId);
    if (!mounted) return;
    final mode = folderId == null || folderId == unfiledFolder
        ? FolderSort.original
        : await _library.folderSort(folderId);
    if (!mounted) return;
    _message = null;
    _sort = mode;
    _round = null;
    _folder = folderId;
    _folderName = folderId == unfiledFolder
        ? '未分类收藏'
        : folders?.where((folder) => folder.id == folderId).firstOrNull?.name;
    _selection.clear();
    _selecting = false;
    if (_smart) setState(() => _grouping = true);
    try {
      await _loadOrder(shuffle: false);
    } finally {
      if (mounted && _grouping) setState(() => _grouping = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final end = min(_start + _pageSize, _ids.length);
    if (widget._insight case final selection?) {
      return Scaffold(
        appBar: AppBar(
          title: Text(selection.title, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              tooltip: _shuffled ? '恢复顺序' : '打乱结果',
              icon: Icon(_shuffled ? Icons.undo : Icons.shuffle),
              onPressed: _toggleShuffle,
            ),
          ],
        ),
        body: Column(
          children: [
            if (_message case final message?) Text(message),
            Expanded(child: _buildArtworks()),
            if (_ids.isNotEmpty) _buildPager(end),
          ],
        ),
      );
    }
    final similar = widget._similarSource != null;
    final search = widget._searchOnly && !similar;
    final author = widget._searchAuthor;
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        toolbarHeight: max(
          56.0,
          MediaQuery.textScalerOf(context).scale(42) + 8,
        ),
        title: similar
            ? Text('相似收藏 · ${_ids.length}')
            : author != null
            ? Text(author.name.isEmpty ? '@${author.account}' : author.name)
            : search
            ? TextField(
                controller: _searchInput,
                autofocus: true,
                maxLength: _searchInput.text.startsWith("[") ? null : 256,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: _searchingAuthors ? '作者名、账号或链接' : '作品标题、标签或链接',
                  border: InputBorder.none,
                  counterText: '',
                ),
                onChanged: (input) {
                  if (input.contains(' OR ')) _tagMode = TagMode.any;
                  if (input.isEmpty) _tagMode = TagMode.all;
                  _scheduleSearch(input);
                },
                onSubmitted: (_) => _runSearch(remember: true),
              )
            : _libraryTitle(),
        actions: [
          if (similar)
            IconButton(
              tooltip: _shuffled ? '恢复相似度排序' : '打乱结果',
              icon: Icon(_shuffled ? Icons.undo : Icons.shuffle),
              onPressed: _ids.length > 1 ? _toggleShuffle : null,
            )
          else if (author != null)
            IconButton(
              tooltip: '作者主页',
              onPressed: () => _openAuthor(author),
              icon: const Icon(Icons.person_outline),
            )
          else if (search) ...[
            if (!_searchingAuthors)
              CombineTagsButton(
                local: true,
                folderId: _searchScope,
                preview: (q) => TagMatchPreview(
                  library: _library,
                  rule: q,
                  folderId: _searchScope,
                ),
                initial: TagQuery.parse(_searchInput.text, mode: _tagMode),
                apply: (rule) {
                  _tagMode = rule.mode;
                  _searchFromSuggestion(rule.display);
                },
              ),
            IconButton(
              tooltip: '执行搜索',
              onPressed: () {
                FocusScope.of(context).unfocus();
                unawaited(_runSearch(remember: true));
              },
              icon: const Icon(Icons.search),
            ),
            IconButton(
              tooltip: '清空搜索',
              onPressed: () {
                _tagMode = TagMode.all;
                _searchInput.clear();
                _scheduleSearch('');
              },
              icon: const Icon(Icons.clear),
            ),
          ] else ...[
            if (!_selecting)
              IconButton(
                tooltip: '搜索收藏',
                onPressed: _openSearch,
                icon: const Icon(Icons.search),
              ),
            IconButton(
              tooltip: _selecting ? '退出多选' : '多选',
              onPressed: () => setState(() {
                _selecting = !_selecting;
                _selection.clear();
              }),
              icon: Icon(_selecting ? Icons.close : Icons.checklist),
            ),
            if (_selecting)
              PopupMenuButton<String>(
                tooltip: '批量选择',
                icon: const Icon(Icons.playlist_add_check),
                onSelected: (action) {
                  if (action == 'range') {
                    unawaited(_shuffleWithinRange(select: true));
                    return;
                  }
                  setState(() {
                    switch (action) {
                      case 'page':
                        _selection.addAll(_visibleIds);
                      case 'invert':
                        for (final id in _visibleIds) {
                          if (!_selection.remove(id)) _selection.add(id);
                        }
                      case 'all':
                        _selection.addAll(_ids);
                      case 'clear':
                        _selection.clear();
                    }
                  });
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'page', child: Text('全选本页')),
                  const PopupMenuItem(value: 'invert', child: Text('反选本页')),
                  PopupMenuItem(
                    value: 'range',
                    enabled: _ids.isNotEmpty,
                    child: const Text('按范围选择'),
                  ),
                  PopupMenuItem(
                    value: 'all',
                    child: Text('全选当前列表（${_ids.length}）'),
                  ),
                  const PopupMenuItem(value: 'clear', child: Text('清空选择')),
                ],
              ),
            if (!_selecting)
              PopupMenuButton<_LibraryAction>(
                tooltip: '更多',
                onSelected: (action) {
                  switch (action) {
                    case _LibraryAction.insights:
                      unawaited(_openInsights());
                    case _LibraryAction.filing:
                      unawaited(_openFiling());
                    case _LibraryAction.duplicates:
                      unawaited(_duplicates());
                    case _LibraryAction.sync:
                      unawaited(_syncLatest());
                    case _LibraryAction.completeIndex:
                      unawaited(_buildIndex());
                    case _LibraryAction.export:
                      unawaited(_backup(false));
                    case _LibraryAction.restore:
                      unawaited(_backup(true));
                    case _LibraryAction.snapshots:
                      unawaited(_snapshots());
                    case _LibraryAction.history:
                      unawaited(_showHistory());
                    case _LibraryAction.rescan:
                      unawaited(_buildIndex(refresh: true));
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: _LibraryAction.insights,
                    child: Text('收藏统计与兴趣分析'),
                  ),
                  PopupMenuItem(
                    value: _LibraryAction.filing,
                    enabled: !_indexing && !_syncing,
                    child: const Text('智能辅助整理'),
                  ),
                  PopupMenuItem(
                    value: _LibraryAction.sync,
                    enabled: !_indexing && !_syncing,
                    child: const Text('同步最新'),
                  ),
                  if (!_complete)
                    PopupMenuItem(
                      value: _LibraryAction.completeIndex,
                      enabled: !_indexing && !_syncing,
                      child: const Text('补齐旧收藏'),
                    ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: _LibraryAction.duplicates,
                    child: Text('检查重复作品'),
                  ),
                  PopupMenuItem(
                    value: _LibraryAction.history,
                    enabled: !_indexing && !_syncing,
                    child: const Text('收藏夹历史'),
                  ),
                  if (_complete)
                    PopupMenuItem(
                      value: _LibraryAction.rescan,
                      enabled: !_indexing && !_syncing,
                      child: Text(_refreshPending ? '继续完整重扫' : '完整重扫收藏'),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: _LibraryAction.snapshots,
                    enabled: !_indexing && !_syncing,
                    child: Text(_library.backupFailed ? '自动备份 · 上次失败' : '自动备份'),
                  ),
                  PopupMenuItem(
                    value: _LibraryAction.export,
                    enabled: !_indexing && !_syncing,
                    child: const Text('导出备份'),
                  ),
                  PopupMenuItem(
                    value: _LibraryAction.restore,
                    enabled: !_indexing && !_syncing,
                    child: const Text('导入备份'),
                  ),
                ],
              ),
          ],
        ],
      ),
      body: Column(
        children: [
          if (search && author == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<BookmarkSearchMode>(
                  segments: const [
                    ButtonSegment(
                      value: BookmarkSearchMode.artworks,
                      label: Text('作品'),
                    ),
                    ButtonSegment(
                      value: BookmarkSearchMode.authors,
                      label: Text('作者'),
                    ),
                  ],
                  selected: {_searchMode},
                  onSelectionChanged: (selected) {
                    if (selected.single == _searchMode) return;
                    _searchMode = selected.single;
                    _history = [];
                    _scheduleSearch(_searchInput.text);
                    unawaited(_loadSearchHistory());
                  },
                ),
              ),
            ),
          if (search &&
              author == null &&
              !_searchingAuthors &&
              TagQuery.parse(_searchInput.text).groups.isEmpty &&
              TagQuery.parse(_searchInput.text).terms.length > 1)
            TagModePicker(
              mode: _tagMode,
              onChanged: (mode) {
                _tagMode = mode;
                _scheduleSearch(_searchInput.text);
              },
            ),
          if (search)
            _buildSearchStatus()
          else if (!similar)
            _buildActions()
          else if (_similar?.shared.isNotEmpty == true)
            _similarControls(_similar!),
          if (search && _filtered)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _filters.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _filters = SearchFilters();
                      if (author != null) {
                        _round = null;
                        _shuffled = false;
                        unawaited(_runSearch());
                      } else {
                        _scheduleSearch(_searchInput.text, submit: true);
                      }
                    },
                    child: const Text('清除筛选'),
                  ),
                ],
              ),
            ),
          if (_tagSuggestions.isNotEmpty) _buildTagSuggestions(),
          if (_indexing || _syncing || _searching || _grouping)
            const LinearProgressIndicator(),
          if (_message case final message?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          Expanded(
            child: _grouping
                ? const Center(child: Text('正在整理收藏标签…'))
                : search
                ? _buildSearchResults()
                : _buildArtworks(),
          ),
          if (_ids.isNotEmpty) _buildPager(end),
        ],
      ),
    );
  }

  void _filterSimilar({bool force = false}) {
    final ids = _similar!.matchingSimilar(_requiredTags, multiple: _multiple);
    _orderedIds = ids;
    _ids = _shuffled ? (ids.toList()..shuffle()) : ids;
    _showPage(0, force: force);
  }

  Widget _similarControls(Discovery data) {
    final filtered = _requiredTags.isNotEmpty || _multiple;
    return Row(
      children: [
        if (filtered)
          IconButton(
            tooltip: '清空相似筛选',
            icon: const Icon(Icons.filter_alt_off_outlined),
            onPressed: () => setState(() {
              _requiredTags.clear();
              _multiple = false;
              _filterSimilar();
            }),
          ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              spacing: 8,
              children: [
                if (!filtered) const Text('共同标签'),
                if (data.shared.length >= 2)
                  FilterChip(
                    label: const Text('至少 2 个'),
                    selected: _multiple,
                    onSelected: (v) => setState(() {
                      _multiple = v;
                      _filterSimilar();
                    }),
                  ),
                for (final e in data.shared.entries)
                  FilterChip(
                    label: Text('${e.key} · ${e.value.length}'),
                    selected: _requiredTags.contains(e.key),
                    tooltip: '所选标签需全部匹配',
                    onSelected: (v) => setState(() {
                      if (v) {
                        _requiredTags.add(e.key);
                      } else {
                        _requiredTags.remove(e.key);
                      }
                      _filterSimilar();
                    }),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchStatus() {
    final author = widget._searchAuthor;
    final showCount =
        !_searching &&
        (author != null || _filtered || _searchInput.text.trim().isNotEmpty);
    final theme = Theme.of(context);
    final scope = _searchScope == null ? '全部收藏（含私密）' : (_folderName ?? '当前收藏夹');
    final compact =
        MediaQuery.sizeOf(context).width < 410 ||
        MediaQuery.textScalerOf(context).scale(14) > 16;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showCount)
                  Text(
                    _searchingAuthors
                        ? '${_authors.length} 位作者'
                        : '${_ids.length} 条结果',
                    style: theme.textTheme.labelLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                Tooltip(
                  message: scope,
                  child: Text(
                    scope,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (author == null &&
              !_searchingAuthors &&
              _searchInput.text.trim().isNotEmpty &&
              !_searchInput.text.contains('://') &&
              int.tryParse(_searchInput.text.trim()) == null)
            IconButton(
              tooltip: '标签匹配说明',
              icon: const Icon(Icons.manage_search),
              onPressed: () async {
                final result = await _editMatching(
                  context,
                  _library,
                  TagQuery.parse(_searchQuery),
                );
                if (mounted && result != null) {
                  _tagMode = result.mode;
                  _searchFromSuggestion(result.display);
                }
              },
            ),
          if (!_searchingAuthors)
            IconButton(
              tooltip: _filtered ? '高级筛选 · ${_filters.summary}' : '高级筛选',
              onPressed: _editFilters,
              color: _filtered ? theme.colorScheme.primary : null,
              icon: Icon(_filtered ? Icons.filter_alt : Icons.tune),
            ),
          if (_folder != null)
            TextButton(
              onPressed: () {
                _searchAll = !_searchAll;
                if (author != null) {
                  unawaited(_runSearch());
                } else {
                  _scheduleSearch(_searchInput.text);
                }
              },
              child: Text(_searchAll ? '只搜当前夹' : '搜全部'),
            ),
          if (_ids.length > 1 || _shuffled)
            if (compact)
              IconButton(
                tooltip: _shuffled ? '恢复顺序' : '打乱结果',
                onPressed: _toggleShuffle,
                icon: Icon(_shuffled ? Icons.undo : Icons.shuffle),
              )
            else
              TextButton.icon(
                onPressed: _toggleShuffle,
                icon: Icon(_shuffled ? Icons.undo : Icons.shuffle, size: 18),
                label: Text(_shuffled ? '恢复顺序' : '打乱结果'),
              ),
        ],
      ),
    );
  }

  Widget _emptyState(IconData icon, String title, String hint) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTagSuggestions() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Text('标签建议', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  for (final tag in _tagSuggestions)
                    ActionChip(
                      label: Text(tag),
                      onPressed: () => _useTagSuggestion(tag),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults() {
    if (widget._searchAuthor == null &&
        _searchInput.text.trim().isEmpty &&
        !_filtered) {
      return _buildSearchHistory();
    }
    if (_searching && _orderedIds.isEmpty && _authors.isEmpty) {
      return const Center(child: Text('正在搜索本地收藏…'));
    }
    if (!_searchingAuthors) return _buildArtworks();
    if (_authors.isEmpty) {
      return _emptyState(
        Icons.person_search_outlined,
        '没有匹配的作者',
        '试试作者账号、用户 ID 或个人主页链接',
      );
    }
    return ListView.builder(
      itemCount: _authors.length,
      itemBuilder: (context, index) {
        final author = _authors[index];
        return ListTile(
          leading: const Icon(Icons.person_outline),
          title: Text(author.name.isEmpty ? 'Pixiv ${author.id}' : author.name),
          subtitle: Text(
            author.account.isEmpty ? 'ID ${author.id}' : '@${author.account}',
          ),
          onTap: () {
            unawaited(_rememberSearch());
            _openSearch(author: author);
          },
          trailing: IconButton(
            tooltip: '作者主页',
            icon: const Icon(Icons.open_in_new),
            onPressed: () {
              unawaited(_rememberSearch());
              _openAuthor(author);
            },
          ),
        );
      },
    );
  }

  Widget _buildSearchHistory() {
    if (_history.isEmpty) {
      return _emptyState(
        _searchingAuthors ? Icons.person_search_outlined : Icons.search_rounded,
        _searchingAuthors ? '搜索收藏里的作者' : '搜索收藏作品',
        _searchingAuthors ? '输入作者名、账号或个人主页链接' : '输入标题、标签、作品 ID 或链接，也可以点右上角组合标签',
      );
    }
    return ListView.builder(
      itemCount: _history.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            title: const Text('搜索历史'),
            trailing: TextButton(
              onPressed: _clearSearchHistory,
              child: const Text('清空历史'),
            ),
          );
        }
        final query = _history[index - 1];
        return ListTile(
          leading: const Icon(Icons.history),
          title: Text(query, maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () {
            if (!_searchingAuthors) _tagMode = TagQuery.parse(query).mode;
            _searchFromSuggestion(query);
          },
        );
      },
    );
  }

  String? _searchInputMessage() {
    if (!widget._searchOnly) return null;
    if (widget._similarSource != null && _ids.isEmpty && _message == null)
      return _searching
          ? '正在查找相似收藏…'
          : _requiredTags.isNotEmpty || _multiple
          ? '没有同时符合条件的作品，试试减少筛选标签'
          : '暂无共享相关标签的作品，可先补齐旧收藏';
    if (_message != null) return '';
    return _ids.isEmpty ? '已索引的收藏中没有匹配结果' : '找到的作品暂时无法显示';
  }

  Widget _libraryTitle() {
    final theme = Theme.of(context);
    final title = _folderName ?? '收藏整理';
    if (_selecting)
      return Text(
        '已选 ${_selection.length} 项',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        ValueListenableBuilder<int?>(
          valueListenable: _scanCount,
          builder: (_, count, child) => Text(
            _syncing
                ? '正在同步最新收藏'
                : count != null
                ? '已扫描 $count 条'
                : _folder == null
                ? '已索引 $_indexed 条'
                : '${_smart ? "智能收藏夹 · " : ""}${_orderedIds.length} 件',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _folderOptions() => PopupMenuButton<Object>(
    tooltip: '夹内排序与封面',
    icon: const Icon(Icons.sort_rounded),
    onSelected: (value) {
      if (value is FolderSort) {
        _sortWorks(value);
      } else if (value == 'drag') {
        _dragWorks();
      } else if (value == 'cover') {
        _manageCover(_folder!, _folderName ?? '收藏夹');
      }
    },
    itemBuilder: (_) => [
      for (final sort in FolderSort.values)
        CheckedPopupMenuItem<Object>(
          value: sort,
          checked: sort == _sort,
          child: Text(sort.label),
        ),
      const PopupMenuDivider(),
      if (!_smart && _orderedIds.length > 1)
        const PopupMenuItem<Object>(value: 'drag', child: Text('手动排序')),
      const PopupMenuItem<Object>(value: 'cover', child: Text('设置封面')),
    ],
  );

  Widget _buildActions() {
    final theme = Theme.of(context);
    if (_selecting)
      return SizedBox(
        width: double.infinity,
        child: ColoredBox(
          color: theme.colorScheme.surfaceContainerLow,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: _selection.isEmpty
                      ? null
                      : () => _chooseFolder(addIds: _selection.toList()),
                  child: const Text('加入收藏夹'),
                ),
                if (_selection.length == 1)
                  TextButton.icon(
                    icon: const Icon(Icons.manage_search, size: 18),
                    label: const Text('找相似'),
                    onPressed: () {
                      final source = _selection.single;
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => BookmarkLibraryPage._search(
                            accountId: widget.accountId,
                            visibility: widget.visibility,
                            folder: null,
                            source: source,
                          ),
                        ),
                      );
                    },
                  ),
                if (_realFolder && _selection.length == 1)
                  TextButton.icon(
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: const Text('设为封面'),
                    onPressed: () => _cover(_selection.single),
                  ),
                if (_folder case final folder? when !_smart && _realFolder)
                  TextButton(
                    onPressed: _selection.isEmpty
                        ? null
                        : () async {
                            if (!await _confirmChange(
                              '从此夹移除 ${_selection.length} 件作品？',
                              '保留 Pixiv 收藏和其他收藏夹中的归类，可从收藏夹历史恢复。',
                              '移除',
                            ))
                              return;
                            try {
                              await _library.removeFromFolder(
                                folder,
                                _selection.toList(),
                              );
                              _selection.clear();
                              await _loadOrder(keepPosition: true);
                            } catch (_) {
                              if (mounted)
                                setState(() => _message = '无法移除作品，请重试。');
                            }
                          },
                    child: const Text('从此夹移除'),
                  ),
              ],
            ),
          ),
        ),
      );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, space) {
              final narrow =
                  space.maxWidth < 345 ||
                  MediaQuery.textScalerOf(context).scale(14) > 16;
              final shuffleLabel = _shuffled ? '恢复顺序' : '打乱';
              final shuffleIcon = Icon(
                _shuffled ? Icons.undo_rounded : Icons.shuffle_rounded,
                size: 20,
              );
              final shuffle = _ids.isEmpty && !_shuffled
                  ? null
                  : _toggleShuffle;
              return Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => _chooseFolder(),
                      icon: const Icon(Icons.folder_open_rounded, size: 20),
                      label: const Text(
                        '收藏夹',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (_realFolder) _folderOptions(),
                  if (!_realFolder)
                    IconButton(
                      tooltip: '新建收藏夹',
                      onPressed: _createFolder,
                      icon: const Icon(Icons.create_new_folder_outlined),
                    ),
                  const SizedBox(height: 20, child: VerticalDivider(width: 10)),
                  if (narrow)
                    IconButton(
                      tooltip: shuffleLabel,
                      onPressed: shuffle,
                      icon: shuffleIcon,
                    )
                  else
                    TextButton.icon(
                      onPressed: shuffle,
                      icon: shuffleIcon,
                      label: Text(shuffleLabel),
                    ),
                  if (narrow)
                    IconButton(
                      tooltip: '范围打乱',
                      onPressed: _orderedIds.isEmpty
                          ? null
                          : _shuffleWithinRange,
                      icon: const Icon(Icons.tune_rounded),
                    )
                  else
                    TextButton(
                      onPressed: _orderedIds.isEmpty
                          ? null
                          : _shuffleWithinRange,
                      child: const Text('范围打乱'),
                    ),
                ],
              );
            },
          ),
          if (_shuffleRange case final range?)
            Text(
              '原顺序第 ${range.first}–${range.last} 条 · ${_ids.length} 件',
              style: theme.textTheme.bodySmall,
            ),
          if (_indexing || (!_complete && _folder == null && !_syncing))
            Row(
              children: [
                Expanded(
                  child: Text(
                    _indexing ? '正在补齐旧收藏' : '部分收藏尚未索引',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: _indexing
                      ? (_pauseRequested ? null : _pauseIndex)
                      : () => _buildIndex(),
                  child: Text(_indexing ? '暂停' : '补齐旧收藏'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildArtworks() {
    return FutureBuilder<List<IllustStore>>(
      key: ValueKey((_shuffleRange, widget._searchOnly && _shuffled, _round)),
      future: _visibleArtworks,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Center(child: Text('读取本地索引失败'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final artworks = snapshot.data!;
        if (artworks.isEmpty) {
          if (!_searching &&
              _ids.isEmpty &&
              !_indexing &&
              !_syncing &&
              _message == null) {
            if (widget._searchOnly && widget._similarSource == null)
              return _emptyState(
                Icons.search_off_rounded,
                '没有匹配的作品',
                _filtered
                    ? '试试放宽高级筛选条件，或重置筛选'
                    : _searchScope != null
                    ? '试试搜全部收藏，或减少筛选条件'
                    : '试试缩短关键词，或减少必选标签',
              );
            if (_realFolder)
              return _emptyState(
                _smart
                    ? Icons.auto_awesome_outlined
                    : Icons.folder_open_outlined,
                _smart ? '暂无匹配作品' : '这个收藏夹还是空的',
                _smart ? '可在收藏夹菜单里修改规则，或补齐旧收藏' : '在全部收藏中长按作品，即可加入这个收藏夹',
              );
            if (_folder == unfiledFolder)
              return _emptyState(
                Icons.done_all,
                '暂无未分类作品',
                '这里只显示尚未加入普通收藏夹的已索引作品',
              );
          }
          final searchMessage = _searchInputMessage();
          return Center(
            child: Text(
              searchMessage ??
                  (_shuffleRange != null
                      ? '此范围内没有可显示的作品'
                      : (_folder == null ? '当前没有可显示的收藏' : '此收藏夹没有可显示的作品')),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          );
        }
        final landscape =
            MediaQuery.of(context).orientation == Orientation.landscape;
        final adaptive = landscape
            ? userSetting.hCrossAdapt
            : userSetting.crossAdapt;
        final width = landscape
            ? userSetting.hCrossAdapterWidth
            : userSetting.crossAdapterWidth;
        final fixedColumns = landscape
            ? userSetting.hCrossCount
            : userSetting.crossCount;
        final columns = adaptive
            ? max(
                1,
                (MediaQuery.sizeOf(context).width / width.clamp(50, 2160))
                    .floor(),
              )
            : max(1, fixedColumns);
        final round = _round;
        return NotificationListener<ScrollEndNotification>(
          key: _viewport,
          onNotification: (notification) {
            if (round != null &&
                notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical &&
                !_selecting) {
              _scrollCheckpoint(round);
            }
            return false;
          },
          child: EasyRefresh.builder(
            header: PixezDefault.header(context),
            onRefresh: widget._searchOnly ? _runSearch : _syncLatest,
            childBuilder: (context, physics) => WaterfallFlow.builder(
              key: ValueKey((_folder, _start, _shuffled)),
              physics: VerticalSpeed(
                parent: AlwaysScrollableScrollPhysics(parent: physics),
              ),
              padding: const EdgeInsets.all(5),
              gridDelegate: SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
              ),
              itemCount: artworks.length,
              itemBuilder: (context, index) {
                final artwork = artworks[index];
                final id = artwork.illusts!.id;
                final card = IllustCard(
                  key: ValueKey(id),
                  store: artwork,
                  iStores: artworks,
                  lightingStore: _lighting,
                  onOpen: () {
                    if (widget._searchOnly &&
                        widget._insight == null &&
                        widget._similarSource == null &&
                        widget._searchAuthor == null)
                      unawaited(_rememberSearch());
                    if (round != null) _openedInRound(round, id);
                  },
                  onArtworkChanged: round == null
                      ? null
                      : (work) => _openedInRound(round, work),
                  onLongPress: () => _chooseFolder(addIds: [id]),
                );
                if (!_selecting)
                  return round == null
                      ? card
                      : KeyedSubtree(
                          key: _anchors.putIfAbsent(id, () => GlobalKey()),
                          child: card,
                        );
                return Stack(
                  children: [
                    card,
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggleSelection(id),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Checkbox(
                        value: _selection.contains(id),
                        onChanged: (_) => _toggleSelection(id),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _toggleSelection(int id) {
    setState(() {
      if (!_selection.remove(id)) _selection.add(id);
    });
  }

  Widget _buildPager(int end) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_round case final round?)
            Text(
              '${round.label} · 进度 ${round.cursor}/${round.ids.length}（${(round.cursor * 100 / round.ids.length).floor()}%）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          LinearProgressIndicator(
            value: _round == null
                ? end / _ids.length
                : _round!.cursor / _round!.ids.length,
            minHeight: 2,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: '上一批',
                onPressed: _start == 0
                    ? null
                    : () =>
                          setState(() => _showPage(max(_start - _pageSize, 0))),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: Tooltip(
                  message: '跳转到指定位置',
                  child: TextButton(
                    onPressed: _jump,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '${_start + 1}–$end / ${_ids.length}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '下一批',
                onPressed: end == _ids.length
                    ? null
                    : () => setState(() => _showPage(end)),
                icon: const Icon(Icons.chevron_right),
              ),
              if (widget._similarSource == null && !_selecting)
                TextButton(
                  onPressed: _preparingRound ? null : _rediscover,
                  child: Text(_preparingRound ? '准备中…' : '重温'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FolderThumb extends StatefulWidget {
  const _FolderThumb({
    super.key,
    required this.library,
    required this.id,
    this.smart = false,
    this.details = false,
    this.matchReason,
  });
  final BookmarkLibraryStore library;
  final int? id;
  final bool smart, details;
  final String Function(Illusts)? matchReason;
  @override
  State<_FolderThumb> createState() => _FolderThumbState();
}

class _FolderThumbState extends State<_FolderThumb> {
  late final Future<Uint8List?> picture = widget.library.picture(widget.id!);
  late final Future<Map<int, Illusts>> loaded = widget.library.cachedArtworks([
    if (widget.id != null) widget.id!,
  ]);
  @override
  Widget build(BuildContext context) => (widget.id ?? 0) < 0
      ? FutureBuilder<Uint8List?>(
          future: picture,
          builder: (_, snapshot) => ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(
              dimension: 44,
              child: snapshot.data == null
                  ? const Icon(Icons.photo_outlined)
                  : Image.memory(
                      snapshot.data!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
            ),
          ),
        )
      : FutureBuilder<Map<int, Illusts>>(
          future: loaded,
          builder: (context, snapshot) {
            final work = snapshot.data?[widget.id];
            final visible =
                work != null &&
                work.visible &&
                !work.isMuted &&
                !work.hIsNotAllow() &&
                !work.hateByUser(includeR18Setting: true);
            final url = visible ? work.imageUrls.squareMedium : '';
            final fallback = ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Center(
                child: Icon(
                  widget.smart
                      ? Icons.auto_awesome_outlined
                      : Icons.folder_outlined,
                ),
              ),
            );
            final thumb = ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.square(
                dimension: 44,
                child: url.isEmpty
                    ? fallback
                    : PixivImage(url, fit: BoxFit.cover, placeWidget: fallback),
              ),
            );
            if (!widget.details) return thumb;
            return Row(
              children: [
                thumb,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (visible)
                        Text(
                          work.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Text(
                        'ID ${widget.id}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (visible && widget.matchReason != null)
                        Text(
                          widget.matchReason!(work),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
}

class _WorkOrder extends StatefulWidget {
  const _WorkOrder({required this.library, required this.ids});
  final BookmarkLibraryStore library;
  final List<int> ids;
  @override
  State<_WorkOrder> createState() => _WorkOrderState();
}

class _WorkOrderState extends State<_WorkOrder> {
  late final ids = widget.ids.toList();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('手动排序'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ids),
          child: const Text('保存'),
        ),
      ],
    ),
    body: SafeArea(
      child: ReorderableListView.builder(
        buildDefaultDragHandles: false,
        itemCount: ids.length,
        itemExtent: 68,
        header: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('拖动右侧手柄排序。保存后将更新整个夹的默认顺序。'),
        ),
        itemBuilder: (_, i) => ListTile(
          key: ValueKey(ids[i]),
          leading: Text('${i + 1}'),
          title: _FolderThumb(
            library: widget.library,
            id: ids[i],
            details: true,
          ),
          trailing: ReorderableDragStartListener(
            index: i,
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(Icons.drag_handle),
            ),
          ),
        ),
        onReorderItem: (from, to) =>
            setState(() => ids.insert(to, ids.removeAt(from))),
      ),
    ),
  );
}

class _BookmarkFolderOrderPage extends StatefulWidget {
  const _BookmarkFolderOrderPage({required this.folders});

  final List<BookmarkFolder> folders;

  @override
  State<_BookmarkFolderOrderPage> createState() =>
      _BookmarkFolderOrderPageState();
}

class _BookmarkFolderOrderPageState extends State<_BookmarkFolderOrderPage> {
  late final _folders = widget.folders.toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        title: const Text('调整收藏夹顺序'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              _folders.map((folder) => folder.id).toList(),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ReorderableListView.builder(
          buildDefaultDragHandles: false,
          header: const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('拖动右侧手柄调整顺序'),
          ),
          itemCount: _folders.length,
          itemBuilder: (context, index) {
            final folder = _folders[index];
            return ListTile(
              key: ValueKey(folder.id),
              leading: const Icon(Icons.folder_outlined),
              title: Text(folder.name),
              trailing: ReorderableDragStartListener(
                index: index,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.drag_handle),
                ),
              ),
            );
          },
          onReorderItem: (oldIndex, newIndex) => setState(() {
            _folders.insert(newIndex, _folders.removeAt(oldIndex));
          }),
        ),
      ),
    );
  }
}

class _SmartEditor extends StatefulWidget {
  const _SmartEditor({
    required this.library,
    required this.name,
    required this.initial,
  });
  final BookmarkLibraryStore library;
  final String name;
  final TagQuery initial;
  @override
  State<_SmartEditor> createState() => _SmartEditorState();
}

class _SmartEditorState extends State<_SmartEditor> {
  late final name = TextEditingController(text: widget.name);
  late final input = TextEditingController(
    text: widget.initial.editable.join(' '),
  );
  late TagMode mode = widget.initial.mode;
  Timer? timer;
  List<String> suggestions = [];
  Future<void> recommend() async {
    FocusScope.of(context).unfocus();
    final pending = widget.library.discover();
    final tag = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: FutureBuilder<Discovery>(
          future: pending,
          builder: (_, snapshot) {
            if (snapshot.hasError)
              return const ListTile(title: Text('无法读取收藏标签'));
            final items = snapshot.data?.folders;
            if (items == null)
              return const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              );
            if (items.isEmpty)
              return const ListTile(
                title: Text('暂无新的推荐规则'),
                subtitle: Text('补齐旧收藏后再试，至少两件作品共享标签才会推荐。'),
              );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text('推荐智能收藏夹'),
                  subtitle: Text('按已索引收藏数量排序。点选后可以预览、修改再保存。'),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(items[i].tag),
                      trailing: Text('${items[i].count} 件'),
                      onTap: () => Navigator.pop(ctx, items[i].tag),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (!mounted || tag == null) return;
    if (name.text.trim().isEmpty) name.text = tag;
    input.text = TagQuery.grouped([
      [tag],
    ]).display;
    mode = TagMode.any;
    changed();
  }

  void changed() {
    timer?.cancel();
    final text = input.text;
    setState(
      () =>
          suggestions = aliasSuggestions(text.split(RegExp(r'\s+')).last)
              .toList(),
    );
    if (TagQuery.parse(text).groups.isNotEmpty ||
        text.isEmpty ||
        text.trimRight() != text)
      return;
    timer = Timer(const Duration(milliseconds: 300), () async {
      try {
        final tags = await widget.library.suggestTags(text);
        if (mounted && text == input.text)
          setState(
            () => suggestions = {
              ...suggestions,
              ...tags.where((t) => !t.contains(' ')),
            }.take(8).toList(),
          );
      } catch (_) {
        /* Keep the built-in aliases available while indexing. */
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    name.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rule = TagQuery.parse(input.text, mode: mode);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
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
                    '智能收藏夹',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final result = await showTagGroups(
                      context,
                      rule,
                      local: true,
                      library: widget.library,
                      preview: (q) =>
                          TagMatchPreview(library: widget.library, rule: q),
                    );
                    if (!mounted || result == null) return;
                    mode = result.mode;
                    input.text = result.display;
                    changed();
                  },
                  child: const Text('分组选择'),
                ),
                if (rule.groups.isEmpty)
                  CombineTagsButton(
                    local: true,
                    initial: rule,
                    preview: (q) =>
                        TagMatchPreview(library: widget.library, rule: q),
                    apply: (result) {
                      mode = result.mode;
                      input.text = result.editable.join(' ');
                      changed();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (rule.terms.isEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('根据收藏推荐规则'),
                  onPressed: recommend,
                ),
              ),
            const Text('自动收录已索引的公开和私密收藏。同步后自动更新，不改变原收藏夹。'),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '名称（可选）'),
            ),
            TextField(
              controller: input,
              autofocus: true,
              maxLines: 3,
              minLines: 1,
              onChanged: (_) => changed(),
              decoration: const InputDecoration(
                labelText: '标签用空格分隔，减号排除',
                hintText: 'gbc 夜景 -漫画',
              ),
            ),
            if (suggestions.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    for (final tag in suggestions)
                      ActionChip(
                        label: Text(tag),
                        onPressed: () {
                          completeTag(input, tag);
                          changed();
                        },
                      ),
                  ],
                ),
              ),
            if (rule.groups.isEmpty && rule.terms.length > 1)
              TagModePicker(
                mode: mode,
                onChanged: (v) => setState(() => mode = v),
              ),
            if (rule.terms.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.manage_search),
                  label: const Text('匹配说明与精确标签'),
                  onPressed: () async {
                    final result = await _editMatching(
                      context,
                      widget.library,
                      rule,
                    );
                    if (!mounted || result == null) return;
                    mode = result.mode;
                    input.text = result.editable.join(' ');
                    changed();
                  },
                ),
              ),
            TagMatchPreview(library: widget.library, rule: rule),
            FilledButton(
              onPressed: rule.terms.isEmpty
                  ? null
                  : () => Navigator.pop(context, (
                      name: name.text.trim().isEmpty
                          ? rule.display
                          : name.text.trim(),
                      rule: rule,
                    )),
              child: const Text('保存并查看作品'),
            ),
          ],
        ),
      ),
    );
  }
}

class TagMatchPreview extends StatefulWidget {
  const TagMatchPreview({
    super.key,
    required this.library,
    required this.rule,
    this.folderId,
  });
  final BookmarkLibraryStore library;
  final TagQuery rule;
  final String? folderId;
  @override
  State<TagMatchPreview> createState() => _TagMatchPreviewState();
}

class _TagMatchPreviewState extends State<TagMatchPreview> {
  Timer? delay;
  Future<TagPreviewIndex>? index;
  TagPreviewIndex? ready;
  int? revision;
  List<int>? matches;
  bool failed = false;
  int request = 0;
  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(TagMatchPreview old) {
    super.didUpdateWidget(old);
    final changed =
        widget.folderId != old.folderId ||
        widget.library.accountId != old.library.accountId ||
        widget.library.revision != revision;
    if (changed) index = null;
    if (changed || old.rule.display != widget.rule.display) schedule();
  }

  void schedule() {
    final current = ++request;
    delay?.cancel();
    revision = widget.library.revision;
    failed = false;
    matches = null;
    if (widget.rule.terms.isEmpty) return;
    delay = Timer(const Duration(milliseconds: 180), () async {
      try {
        final data = await (index ??= widget.library.previewIndex(
          folderId: widget.folderId,
        ));
        if (!mounted || request != current) return;
        final ids = data.match(widget.rule);
        setState(() {
          ready = data;
          matches = ids;
        });
      } catch (_) {
        if (!mounted || request != current) return;
        setState(() {
          index = null;
          failed = true;
        });
      }
    });
  }

  @override
  void dispose() {
    delay?.cancel();
    super.dispose();
  }

  void open(List<int> ids) {
    final preview = ready!;
    final rule = widget.rule;
    FocusScope.of(context).unfocus();
    final library = widget.library;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .72,
        child: SafeArea(
          child: Column(
            children: [
              ListTile(
                title: Text('匹配 ${ids.length} 件收藏'),
                subtitle: const Text('仅统计已索引作品，沿用当前屏蔽设置'),
                trailing: IconButton(
                  tooltip: '关闭预览',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: ids.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: _FolderThumb(
                      key: ValueKey(ids[i]),
                      library: library,
                      id: ids[i],
                      matchReason: (work) => preview.reason(rule, work),
                      details: true,
                      smart: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.rule.terms.isEmpty) return const SizedBox.shrink();
    final ids = matches;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              failed
                  ? '暂时无法统计'
                  : ids == null
                  ? '正在统计…'
                  : ids.isEmpty
                  ? '已索引收藏中暂无匹配'
                  : '匹配 ${ids.length} 件收藏',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton(
            onPressed: failed
                ? () => setState(schedule)
                : ids == null || ids.isEmpty
                ? null
                : () => open(ids),
            child: Text(failed ? '重试' : '预览作品'),
          ),
        ],
      ),
    );
  }
}
