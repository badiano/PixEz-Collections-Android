import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';
import 'dart:ui' show FrameTiming, FramePhase;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/thumbnail_trial.dart';

class BrowseRun {
  BrowseRun(this.scene, this.action, this.hz, this.mode);
  static BrowseRun? active;
  final String scene, action;
  final double hz;
  final ThumbnailMode mode;
  final int start = dev.Timeline.now;
  int? end, visibleMs;
  int peakRss = 0,
      peakCache = 0,
      frames = 0,
      slow = 0,
      requests = 0,
      repeats = 0;
  final _seen = <String>{};

  String get group => '$scene,$action,$hz,${mode.resize},${mode.directional}';
  double get slowPercent => frames == 0 ? 0 : slow * 100 / frames;
  void request(String url) {
    if (end != null) return;
    requests++;
    if (!_seen.add(url)) repeats++;
  }

  void frame(int timestamp, int build, int raster) {
    if (timestamp < start || (end != null && timestamp >= end!)) return;
    frames++;
    if (max(build, raster) > 1000000 / hz) slow++;
  }

  void timings(List<FrameTiming> batch) {
    for (final f in batch) {
      frame(
        f.timestampInMicroseconds(FramePhase.vsyncStart),
        f.buildDuration.inMicroseconds,
        f.rasterDuration.inMicroseconds,
      );
    }
  }

  void sample() {
    peakRss = max(peakRss, ProcessInfo.currentRss);
    peakCache = max(
      peakCache,
      PaintingBinding.instance.imageCache.currentSizeBytes,
    );
  }

  void stop() {
    end = dev.Timeline.now;
    _seen.clear();
  }

  String get csv =>
      '$group,${(end! - start) ~/ 1000},${visibleMs ?? ""},$frames,$slow,${slowPercent.toStringAsFixed(2)},$peakRss,$peakCache,$requests,$repeats';
}

String median(Iterable<num> values) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return '—';
  final mid = sorted.length ~/ 2;
  return ((sorted[mid] + sorted[(sorted.length - 1) ~/ 2]) / 2).toStringAsFixed(
    1,
  );
}

class BrowsePanel extends StatefulWidget {
  const BrowsePanel({super.key, required this.child});
  final Widget child;
  @override
  State<BrowsePanel> createState() => _BrowsePanelState();
}

class _BrowsePanelState extends State<BrowsePanel> with WidgetsBindingObserver {
  static const scenes = ['首页', '收藏瀑布流', '搜索结果', '百页作品'];
  static const actions = ['首次打开', '缓存命中', '快速滑动', '来回翻页'];
  final runs = <BrowseRun>[];
  String scene = scenes.first, action = actions.first;
  bool open = false, armed = false, copied = false;
  double buttonY = 52;
  BrowseRun? run;
  Timer? sampler, drain;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        (armed || (run != null && run!.end == null))) {
      _reset();
      setState(() => open = true);
    }
  }

  void _reset() {
    sampler?.cancel();
    drain?.cancel();
    if (run != null) {
      SchedulerBinding.instance.removeTimingsCallback(run!.timings);
    }
    BrowseRun.active = run = null;
    armed = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reset();
    super.dispose();
  }

  void _start(PointerDownEvent event) {
    if (!armed) return;
    final hz = View.of(context).display.refreshRate;
    final sample = BrowseRun(
      scene,
      action,
      hz > 0 ? hz : 60,
      thumbnailMode.value,
    );
    dev.Timeline.instantSync('PixEz begin', arguments: {'case': sample.group});
    BrowseRun.active = run = sample;
    SchedulerBinding.instance.addTimingsCallback(sample.timings);
    sample.sample();
    sampler = Timer.periodic(const Duration(milliseconds: 250), (_) {
      sample.sample();
      if (dev.Timeline.now - sample.start >= 60000000) _stop();
    });
    setState(() => armed = false);
  }

  void _stop() {
    final r = run!;
    sampler?.cancel();
    r.sample();
    r.stop();
    BrowseRun.active = null;
    dev.Timeline.instantSync('PixEz end');
    // Engine timings arrive in batches. Count only frames inside this run.
    drain = Timer(const Duration(milliseconds: 1200), () {
      runs.add(r);
      _reset();
      setState(() => open = true);
    });
    setState(() {});
  }

  Widget _choices(
    List<String> list,
    String selected,
    ValueChanged<String> change,
  ) => Wrap(
    spacing: 6,
    children: [
      for (final item in list)
        ChoiceChip(
          label: Text(item),
          selected: item == selected,
          onSelected: (_) => setState(() => change(item)),
        ),
    ],
  );

  Widget _summary(BrowseRun last) {
    final group = runs
        .where((r) => r.group == last.group && r.frames > 0)
        .toList();
    return Text(
      '上次 · ${last.scene} / ${last.action} · ${last.hz} Hz\n'
      '解码${last.mode.resize ? "开" : "关"} · 方向预取${last.mode.directional ? "开" : "关"}\n'
      '${last.frames} 帧，慢帧 ${last.slow} · 请求 ${last.requests}，重复 ${last.repeats}\n'
      '同组 ${group.length} 次有效记录的中位数\n'
      '首屏手动标记 ${median(group.map((r) => r.visibleMs).whereType<int>())} ms · 慢帧 ${median(group.map((r) => r.slowPercent))}%\n'
      '峰值 RSS ${median(group.map((r) => r.peakRss / 1048576))} MiB · 重复 ${median(group.map((r) => r.repeats))} 次',
    );
  }

  Widget _panel() {
    final mode = thumbnailMode.value;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '浏览性能对照',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              onPressed: () => setState(() => open = false),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        _choices(scenes, scene, (v) => scene = v),
        _choices(actions, action, (v) => action = v),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('按显示宽度解码缩略图'),
          value: mode.resize,
          onChanged: (v) => setState(
            () => thumbnailMode.value = (
              resize: v,
              directional: mode.directional,
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('优先屏内，沿滑动方向预取'),
          value: mode.directional,
          onChanged: (v) => setState(
            () => thumbnailMode.value = (resize: mode.resize, directional: v),
          ),
        ),
        const Text(
          '全关为 v34 加载策略。准备后，下一次触屏开始计时。看到首屏作品时可点「首屏」，60 秒自动结束。切后台会取消本轮。',
        ),
        FilledButton(
          onPressed: () => setState(() {
            open = copied = false;
            armed = true;
          }),
          child: const Text('准备记录'),
        ),
        if (runs.isNotEmpty) ...[
          _summary(runs.last),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(
                  text: [
                    'scene,action,hz,resize,directional,duration_ms,manual_visible_ms,frames,slow_frames,slow_pct,peak_rss_bytes,peak_image_cache_bytes,requests,repeats',
                    ...runs.map((r) => r.csv),
                  ].join('\n'),
                ),
              );
              if (mounted) setState(() => copied = true);
            },
            child: Text(copied ? '已复制' : '复制全部 ${runs.length} 条 CSV'),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final limit = max(
      0.0,
      MediaQuery.sizeOf(context).height - padding.vertical - 56,
    );
    final offset = buttonY.clamp(0.0, limit);
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(onPointerDown: _start, child: widget.child),
        ),
        if (open) ...[
          ModalBarrier(
            dismissible: true,
            onDismiss: () => setState(() => open = false),
            color: Colors.black38,
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Card(child: _panel()),
              ),
            ),
          ),
        ] else
          Positioned(
            right: 4,
            top: padding.top + offset,
            child: GestureDetector(
              onVerticalDragUpdate: (event) => setState(() {
                buttonY = (buttonY + event.delta.dy).clamp(0.0, limit);
              }),
              child: Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (run == null)
                      TextButton(
                        onPressed: () => setState(() {
                          armed = false;
                          open = true;
                        }),
                        child: Text(armed ? '待测 · 取消' : '性能'),
                      )
                    else if (run!.end != null)
                      const Padding(
                        padding: EdgeInsets.all(10),
                        child: Text('汇总中'),
                      )
                    else ...[
                      if (run!.visibleMs == null)
                        TextButton(
                          onPressed: () => setState(
                            () => run!.visibleMs =
                                (dev.Timeline.now - run!.start) ~/ 1000,
                          ),
                          child: const Text('首屏'),
                        ),
                      TextButton(onPressed: _stop, child: const Text('结束')),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
