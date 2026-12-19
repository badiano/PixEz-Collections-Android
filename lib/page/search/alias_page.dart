import 'package:material_ui/material_ui.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';
import 'package:pixez/component/scroll_speed.dart';

class AliasPage extends StatefulWidget {
  const AliasPage({super.key, required this.library});
  final BookmarkLibraryStore library;
  @override
  State<AliasPage> createState() => _AliasPageState();
}

class _AliasPageState extends State<AliasPage> {
  List<List<String>>? groups;
  bool failed = false, busy = false;
  String filter = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await widget.library.customAliases();
      if (mounted) setState(() => groups = rows);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> save(List<List<String>> next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.library.saveAliases(next);
      if (mounted) setState(() => groups = next);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([int? index]) async {
    var text = index == null ? '' : groups![index].join('\n');
    String? error;
    final result = await showDialog<List<List<String>>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(index == null ? '新建别名组' : '编辑别名组'),
          content: SingleChildScrollView(
            child: TextFormField(
              autofocus: true,
              minLines: 3,
              maxLines: 10,
              initialValue: text,
              decoration: InputDecoration(
                hintText: '星空乐队\nStarryBand\n星空バンド',
                helperText: '每行一个标签，首行是主标签。也可用逗号分隔。',
                helperMaxLines: 3,
                errorMaxLines: 3,
                errorText: error,
              ),
              onChanged: (v) => text = v,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final names = text
                    .split(RegExp(r'[\n,，]'))
                    .map((t) => t.trim())
                    .where((t) => t.isNotEmpty)
                    .toList();
                final next = [...groups!];
                if (index == null) {
                  next.add(names);
                } else {
                  next[index] = names;
                }
                try {
                  Navigator.pop(
                    ctx,
                    BookmarkLibraryStore.validateAliases(next),
                  );
                } on FormatException catch (e) {
                  update(() => error = e.message);
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (mounted && result != null) await save(result);
  }

  Future<void> remove(int i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${groups![i].first}」别名组？'),
        content: const Text('使用该别名的智能收藏夹会按剩余规则重新计算。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (mounted && ok == true) await save([...groups!]..removeAt(i));
  }

  @override
  Widget build(BuildContext context) {
    final visible = groups?.indexed
        .where((e) => e.$2.any((name) => name.toLowerCase().contains(filter)))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('标签词典')),
      floatingActionButton: visible == null
          ? null
          : FloatingActionButton.extended(
              onPressed: busy ? null : () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('新建别名组'),
            ),
      body: visible == null
          ? Center(
              child: failed
                  ? TextButton(onPressed: load, child: const Text('加载失败，重试'))
                  : const CircularProgressIndicator(),
            )
          : ListView.builder(
              physics: const VerticalSpeed(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
              itemCount: visible.length + 1,
              itemBuilder: (ctx, i) {
                if (i == 0)
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '把同一主题的缩写、译名和全称放在一组。用于作品和小说的标签搜索、收藏搜索、智能收藏夹与推荐。',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '词典按账号保存在本机。在线搜索或设置推荐标签时，相关别名会随查询发送给 Pixiv。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: '查找主标签或别名',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) =>
                            setState(() => filter = v.trim().toLowerCase()),
                      ),
                      if (visible.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Text(filter.isEmpty ? '还没有自定义别名组' : '没有匹配的别名'),
                        ),
                    ],
                  );
                final (id, names) = visible[i - 1];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(names.first),
                  subtitle: Text(names.skip(1).join(' · ')),
                  onTap: busy ? null : () => edit(id),
                  trailing: IconButton(
                    tooltip: '删除别名组',
                    onPressed: busy ? null : () => remove(id),
                    icon: const Icon(Icons.delete_outline),
                  ),
                );
              },
            ),
    );
  }
}
