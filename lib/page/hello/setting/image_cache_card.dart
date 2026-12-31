import 'dart:io';

import 'package:flutter_cache_manager_dio/flutter_cache_manager_dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

// Count only the file service's image directory. Never walk the whole temp
// directory or follow links to user data.
Future<int> imageDiskBytes(Directory temp) async {
  final dir = Directory('${temp.path}/${DioCacheManager.key}');
  if (await FileSystemEntity.type(dir.path, followLinks: false) !=
      FileSystemEntityType.directory)
    return 0;
  var total = 0;
  await for (final file in dir.list(followLinks: false)) {
    if (file is File) {
      try {
        total += await file.length();
      } on PathNotFoundException {
        // Cache eviction can race with the scan.
      }
    }
  }
  return total;
}

class ImageCacheCard extends StatefulWidget {
  const ImageCacheCard({super.key});

  @override
  State<ImageCacheCard> createState() => _ImageCacheCardState();
}

class _ImageCacheCardState extends State<ImageCacheCard> {
  bool busy = false;
  int? disk;
  String? error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({bool clearDisk = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (clearDisk) await DioCacheManager.instance.emptyCache();
      disk = await imageDiskBytes(await getTemporaryDirectory());
    } catch (_) {
      disk = null;
      error = '无法完成图片缓存操作，请稍后重试。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _clearDisk() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清理磁盘图片缓存？'),
        content: const Text('再次浏览时可能需要联网下载图片。不会清除收藏夹、索引、相册封面、历史或备份。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('清理图片'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _refresh(clearDisk: true);
  }

  String _mib(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MiB';

  @override
  Widget build(BuildContext context) {
    final memory = PaintingBinding.instance.imageCache;
    return Card(
      margin: const EdgeInsets.all(8),
      child: Column(
        children: [
          ListTile(
            title: const Text('图片缓存'),
            subtitle: Text(
              error ??
                  '内存 ${_mib(memory.currentSizeBytes)} / ${_mib(memory.maximumSizeBytes)}，不含正在显示的图片。\n磁盘 ${busy
                      ? "统计中…"
                      : disk == null
                      ? "未知"
                      : _mib(disk!)}，清理后会按需重新下载。',
            ),
            trailing: IconButton(
              tooltip: '重新统计',
              onPressed: busy ? null : () => _refresh(),
              icon: const Icon(Icons.refresh),
            ),
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: busy ? null : () => setState(memory.clear),
                child: const Text('释放图片内存'),
              ),
              TextButton(
                onPressed: busy ? null : _clearDisk,
                child: const Text('清理磁盘图片'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
