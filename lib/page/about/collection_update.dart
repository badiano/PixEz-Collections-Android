import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pixez/er/collection_release.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/er/updater.dart';

class CollectionUpdate {
  static const _last = 'collections.lastCheck';
  static const _skip = 'collections.skipVersion';
  static bool _checking = false;
  static bool _visible = false;
  static int get _installed => int.parse(Updater.collectionVersion);

  static Future<void> automatic(BuildContext context) async {
    if (Updater.collectionVersion.isEmpty || _checking || _visible) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - (Prefer.getInt(_last) ?? 0);
    if (elapsed >= 0 && elapsed < const Duration(hours: 6).inMilliseconds)
      return;
    _checking = true;
    final client = ReleaseClient();
    try {
      final release = await client.latest(_installed);
      if (release == null || release.version == Prefer.getInt(_skip)) {
        await Prefer.setInt(_last, now);
        return;
      }
      if (!context.mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          _visible)
        return;
      unawaited(Prefer.setInt(_last, now));
      await show(context, release: release);
    } catch (_) {
      // Opening the home feed should still work offline.
    } finally {
      client.close();
      _checking = false;
    }
  }

  static Future<void> show(
    BuildContext context, {
    CollectionRelease? release,
  }) async {
    if (_visible) return;
    _visible = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            CollectionUpdateDialog(installed: _installed, initial: release),
      );
    } finally {
      _visible = false;
    }
  }
}

enum _Stage {
  checking,
  current,
  offered,
  downloading,
  ready,
  installing,
  failed,
}

class CollectionUpdateDialog extends StatefulWidget {
  const CollectionUpdateDialog({
    super.key,
    required this.installed,
    this.initial,
  });
  final int installed;
  final CollectionRelease? initial;
  @override
  State<CollectionUpdateDialog> createState() => _CollectionUpdateDialogState();
}

class _CollectionUpdateDialogState extends State<CollectionUpdateDialog> {
  late CollectionRelease? _release = widget.initial;
  final _client = ReleaseClient();
  static const _installer = MethodChannel('pixez/collections/update');
  _Stage _stage = _Stage.checking;
  double _progress = 0;
  String? _error;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    if (_release != null) {
      _stage = _Stage.offered;
    } else {
      _check();
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _stage = _Stage.checking;
      _error = null;
    });
    try {
      final release = await _client.latest(widget.installed);
      if (!mounted) return;
      setState(() {
        _release = release;
        _stage = release == null ? _Stage.current : _Stage.offered;
      });
    } catch (error) {
      if (mounted)
        setState(() {
          _stage = _Stage.failed;
          _error = error is UpdateRateLimited
              ? '更新清单暂时不可用，GitHub 查询次数也已用完。请稍后再试。'
              : '无法获取更新清单和 GitHub 版本信息，请检查网络后重试。';
        });
    }
  }

  Future<void> _download() async {
    setState(() {
      _stage = _Stage.downloading;
      _progress = 0;
      _error = null;
    });
    try {
      final cache = await getTemporaryDirectory();
      if (!mounted || _cancelled) return;
      await _client.download(_release!, cache, (value) {
        if (mounted) setState(() => _progress = value);
      });
      if (!mounted || _cancelled) return;
      await _install();
    } catch (error) {
      if (mounted && !_cancelled)
        setState(() {
          _stage = _Stage.offered;
          _error = error is FormatException
              ? '安装包校验失败，已丢弃。请重新下载。'
              : '下载中断，请检查网络和剩余空间后重试。';
        });
    }
  }

  Future<void> _install() async {
    setState(() {
      _stage = _Stage.installing;
      _error = null;
    });
    try {
      if (!await Permission.requestInstallPackages.isGranted) {
        if (!mounted || _cancelled) return;
        if (!await Permission.requestInstallPackages.request().isGranted) {
          if (mounted)
            setState(() {
              _stage = _Stage.ready;
              _error = '请允许「PixEz 收藏版」安装应用，再点击继续安装。';
            });
          return;
        }
      }
      if (!mounted || _cancelled) return;
      await _installer.invokeMethod<void>('install', _release!.version);
      if (mounted) setState(() => _stage = _Stage.ready);
    } catch (error) {
      if (!mounted) return;
      final invalid = error is PlatformException && error.code == 'invalid_apk';
      setState(() {
        _stage = invalid ? _Stage.offered : _Stage.ready;
        _error = invalid ? '安装包缺失，或版本、签名不匹配，已停止安装。' : '无法启动安装，请检查系统安装权限后重试。';
      });
    }
  }

  void _close() {
    _cancelled = true;
    _client.close();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final style = Theme.of(context);
    final percent = (_progress * 100).floor();
    final busy = _stage == _Stage.downloading;
    return AlertDialog(
      title: Text(release == null ? '收藏版更新' : '发现新版本 v${release.version}'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '当前版本 v${widget.installed}' +
                (release == null
                    ? ''
                    : '  ·  ${(release.size / 1048576).toStringAsFixed(1)} MB'),
            style: style.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          if (_stage == _Stage.checking) ...[
            const Text('正在检查更新…'),
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ] else if (_stage == _Stage.current)
            const Text('已是最新版本')
          else if (busy || _stage == _Stage.installing) ...[
            Text(
              !busy
                  ? '正在打开系统安装程序…'
                  : percent == 100
                  ? '正在校验安装包…'
                  : '正在下载  $percent%',
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: busy ? _progress : null),
          ] else if (_stage == _Stage.ready && _error == null)
            const Text('安装包已下载，请在系统提示中确认更新。')
          else if (release != null && release.notes.isNotEmpty)
            Text(release.notes, maxLines: 12, overflow: TextOverflow.ellipsis),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: style.colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        if (_stage == _Stage.offered && _error == null)
          TextButton(
            onPressed: () {
              unawaited(
                Prefer.setInt(CollectionUpdate._skip, release!.version),
              );
              _close();
            },
            child: const Text('跳过此版'),
          ),
        TextButton(
          onPressed: _close,
          child: Text(
            busy
                ? '取消下载'
                : _stage == _Stage.offered
                ? '稍后'
                : '关闭',
          ),
        ),
        if (_stage == _Stage.failed)
          FilledButton(onPressed: _check, child: const Text('重试')),
        if (_stage == _Stage.offered)
          FilledButton(onPressed: _download, child: const Text('下载更新')),
        if (_stage == _Stage.ready)
          FilledButton(onPressed: _install, child: const Text('继续安装')),
      ],
    );
  }
}
