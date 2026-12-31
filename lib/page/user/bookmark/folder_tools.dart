part of 'bookmark_library_page.dart';

// Keep a small square preview only, without the source path or photo metadata.
Future<Uint8List> makeFolderThumbnail(Uint8List input) async {
  final codec = await ui.instantiateImageCodec(
    input,
    targetWidth: 512,
    allowUpscaling: false,
  );
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final side = min(image.width, image.height).toDouble();
      canvas.drawImageRect(
        image,
        ui.Rect.fromLTWH(
          (image.width - side) / 2,
          (image.height - side) / 2,
          side,
          side,
        ),
        const ui.Rect.fromLTWH(0, 0, 256, 256),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      final picture = recorder.endRecording();
      try {
        final square = await picture.toImage(256, 256);
        try {
          final data = await square.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw const FormatException();
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          square.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class _CoverPicker extends StatefulWidget {
  const _CoverPicker(this.library, this.folder, this.name);
  final BookmarkLibraryStore library;
  final String folder, name;
  @override
  State<_CoverPicker> createState() => _CoverPickerState();
}

class _CoverPickerState extends State<_CoverPicker> {
  late final Future<List<int>> items = widget.library.folderArtworkIds(
    widget.folder,
  );
  late Future<List<int>> results = items;
  late final Future<Map<String, int>> covers = widget.library.folderCovers();
  Timer? timer;
  bool busy = false;
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void search(String text) {
    timer?.cancel();
    timer = Timer(const Duration(milliseconds: 250), () {
      final query = text.trim();
      setState(
        () => results = query.isEmpty
            ? items
            : widget.library.searchArtworkIds(query, folderId: widget.folder),
      );
    });
  }

  Future<void> save({int? id, bool gallery = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (gallery) {
        final file = await picker.ImagePicker().pickImage(
          source: picker.ImageSource.gallery,
          maxHeight: 1024,
          maxWidth: 1024,
          requestFullMetadata: false,
        );
        if (file == null || !mounted) return;
        final bytes = await makeFolderThumbnail(await file.readAsBytes());
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('使用这张封面？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.memory(bytes, width: 180, height: 180),
                  ),
                  const SizedBox(height: 12),
                  const Text('保存 256 × 256 方形缩略图，不保存相册原图。自动快照会包含缩略图，手动导出时可排除。更换后旧图可能仍在历史和快照中。'),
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
                child: const Text('设为封面'),
              ),
            ],
          ),
        );
        if (!mounted || ok != true) return;
        await widget.library.setPicture(widget.folder, bytes);
      } else {
        await widget.library.setCover(widget.folder, id);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('封面保存失败，请检查图片或重新打开收藏夹')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('管理封面')),
    body: SafeArea(
      child: Column(
        children: [
          FutureBuilder<Map<String, int>>(
            future: covers,
            builder: (_, snapshot) {
              final current = snapshot.data?[widget.folder];
              return ListTile(
                leading: _FolderThumb(
                  key: ValueKey(current),
                  library: widget.library,
                  id: current,
                ),
                title: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  current == null
                      ? '暂无封面'
                      : current < 0
                      ? '相册封面'
                      : '当前封面 · ID $current',
                ),
              );
            },
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: busy ? null : () => save(gallery: true),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('从相册选择'),
              ),
              TextButton(
                onPressed: busy ? null : () => save(),
                child: const Text('恢复自动封面'),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              onChanged: search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索夹内标题、标签或作品 ID',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const Text('点选夹内作品即可设为封面'),
          Expanded(
            child: FutureBuilder<List<int>>(
              future: results,
              builder: (_, snapshot) {
                if (snapshot.hasError)
                  return const Center(child: Text('无法读取收藏夹'));
                if (snapshot.connectionState != ConnectionState.done)
                  return const Center(child: CircularProgressIndicator());
                final ids = snapshot.data!;
                if (ids.isEmpty) return const Center(child: Text('没有可选作品'));
                return ListView.builder(
                  key: ObjectKey(ids),
                  itemCount: ids.length,
                  itemBuilder: (_, i) => ListTile(
                    title: _FolderThumb(
                      key: ValueKey(ids[i]),
                      library: widget.library,
                      id: ids[i],
                      details: true,
                    ),
                    onTap: busy ? null : () => save(id: ids[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _RepeatedWorks extends StatefulWidget {
  const _RepeatedWorks(this.library, this.works);
  final BookmarkLibraryStore library;
  final Map<int, List<BookmarkFolder>> works;
  @override
  State<_RepeatedWorks> createState() => _RepeatedWorksState();
}

class _RepeatedWorksState extends State<_RepeatedWorks> {
  final changes = <int, Set<String>>{};
  String query = '';
  bool pendingOnly = false;
  bool saving = false;
  late final folders = {
    for (final row in widget.works.values)
      for (final folder in row) folder.id: folder.name,
  };
  List<int> get visible => [
    for (final e in widget.works.entries)
      if ((!pendingOnly || changes.containsKey(e.key)) &&
          (query.isEmpty ||
              e.key.toString().contains(query) ||
              e.value.any((f) => f.name.toLowerCase().contains(query))))
        e.key,
  ];
  int get removals => changes.entries.fold(
    0,
    (n, e) => n + widget.works[e.key]!.length - e.value.length,
  );
  void toggle(int id, String folder) {
    final options = widget.works[id]!;
    final keep = changes[id] ?? options.map((f) => f.id).toSet();
    if (keep.length == 1 && keep.contains(folder)) return;
    setState(() {
      if (!keep.remove(folder)) keep.add(folder);
      if (keep.length == options.length) {
        changes.remove(id);
      } else {
        changes[id] = keep;
      }
    });
  }

  Future<void> batch(List<int> ids) async {
    final counts = <String, int>{};
    for (final id in ids) {
      for (final f in widget.works[id]!) {
        counts[f.id] = (counts[f.id] ?? 0) + 1;
      }
    }
    final keys = counts.keys.toList();
    final target = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('批量仅保留在指定夹'),
              subtitle: Text('仅对当前结果中已在该夹的作品生效，覆盖这些作品的待处理选择。确认前可逐件调整。'),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: keys.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(folders[keys[i]]!),
                  trailing: Text('${counts[keys[i]]} 件'),
                  onTap: () => Navigator.pop(ctx, keys[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    setState(() {
      for (final id in ids) {
        if (widget.works[id]!.any((f) => f.id == target))
          changes[id] = {target};
      }
    });
  }

  Future<void> apply() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('整理 ${changes.length} 件作品？'),
        content: Text(
          '将移除 $removals 条普通收藏夹归类，保留勾选的归类。不取消 Pixiv 收藏，不修改智能夹。可从收藏夹历史恢复。',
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
    if (ok != true || !mounted) return;
    setState(() => saving = true);
    try {
      await widget.library.resolveRepeated(widget.works, changes);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('收藏夹内容已变化或保存失败，请重新检查')));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = visible;
    return Scaffold(
      appBar: AppBar(
        title: Text('重复作品 · ${widget.works.length}'),
        actions: [
          TextButton(
            onPressed: saving || changes.isEmpty
                ? null
                : () => setState(() {
                    changes.clear();
                    pendingOnly = false;
                  }),
            child: const Text('重置'),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: saving || changes.isEmpty ? null : apply,
              child: Text(saving ? '正在整理…' : '应用整理 · 移除 $removals 条归类'),
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '作品 ID 或普通收藏夹名称',
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: Text('待处理 ${changes.length}'),
                  selected: pendingOnly,
                  onSelected: (v) => setState(() => pendingOnly = v),
                ),
                TextButton(
                  onPressed: saving || ids.isEmpty ? null : () => batch(ids),
                  child: const Text('批量选择保留夹'),
                ),
              ],
            ),
            const Text('勾选要保留的收藏夹，每件至少保留一个'),
            Expanded(
              child: ids.isEmpty
                  ? const Center(child: Text('没有符合条件的作品'))
                  : ListView.builder(
                      itemCount: ids.length,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemBuilder: (_, i) {
                        final id = ids[i];
                        final keep = changes[id];
                        return Card(
                          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _FolderThumb(
                                  key: ValueKey(id),
                                  library: widget.library,
                                  id: id,
                                  details: true,
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  children: [
                                    for (final f in widget.works[id]!)
                                      FilterChip(
                                        label: Text(
                                          f.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        selected: keep?.contains(f.id) ?? true,
                                        onSelected:
                                            saving ||
                                                (keep?.length == 1 &&
                                                    keep!.contains(f.id))
                                            ? null
                                            : (_) => toggle(id, f.id),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
