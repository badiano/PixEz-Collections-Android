part of 'bookmark_library_page.dart';

class BackupDialog extends StatefulWidget {
  const BackupDialog(this.review, {super.key});
  final BackupReview review;
  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  final selected = <String>{};

  Widget _cover(String label, int? id, Uint8List? bytes) => Expanded(
    child: Column(
      children: [
        Text(label),
        if (bytes != null)
          Image.memory(bytes, width: 56, height: 56)
        else
          Text(id != null && id > 0 ? '作品 $id' : '相册封面'),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final r = widget.review;
    return AlertDialog(
      title: const Text('合并备份？'),
      content: SizedBox(
        width: 400,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(r.verified ? '文件校验通过' : '旧版备份，无校验值和相册封面'),
            Text('普通夹 ${r.manual} 个 · 智能夹 ${r.smart} 个 · 相册封面 ${r.pictures} 张'),
            const Divider(),
            Text(
              '新增 ${r.newIds.length} 个收藏夹，补入 ${r.addedItems} 条作品归类、${r.addedCovers} 个封面。',
            ),
            Text('词典新增 ${r.addedAliases} 组，跳过 ${r.skippedAliases} 组重复或冲突的别名。'),
            for (final scope in ['public', 'private'])
              Text(
                '${scope == "public" ? "公开" : "私密"}索引 · 备份 ${r.indexCount(scope)} 件 · ${r.restoreIndex.contains(scope) ? "恢复" : "不更改"}',
              ),
            if (r.differences.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('收藏夹差异（${r.differences.length}）'),
                children: [
                  for (final line in r.differences)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(line),
                    ),
                ],
              ),
            if (r.conflicts.isNotEmpty) ...[
              const Divider(),
              const Text('默认保留本机封面。勾选要用备份替换的收藏夹。'),
              for (final c in r.conflicts)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.name),
                  subtitle: Row(
                    children: [
                      _cover('本机', c.localId, c.localImage),
                      _cover('备份', c.incomingId, c.incomingImage),
                    ],
                  ),
                  value: selected.contains(c.id),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      selected.add(c.id);
                    } else {
                      selected.remove(c.id);
                    }
                  }),
                ),
            ],
            const Divider(),
            const Text('保留本机名称、规则和排序。收藏夹历史可撤销封面和归类更改，无法撤销索引和词典。'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, selected),
          child: Text(
            selected.isEmpty ? '合并备份' : '合并并替换 ${selected.length} 个封面',
          ),
        ),
      ],
    );
  }
}
