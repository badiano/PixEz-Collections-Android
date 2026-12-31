import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/browsing_benchmark.dart';
import 'package:pixez/component/thumbnail_trial.dart';
import 'package:pixez/page/hello/setting/image_cache_card.dart';

const baseline = (resize: false, directional: false);

void main() {
  tearDown(() => thumbnailMode.value = baseline);

  test('cache measurement excludes adjacent data and nested folders', () async {
    final root = await Directory.systemTemp.createTemp('pixez_cache_');
    addTearDown(() => root.delete(recursive: true));
    final backup = File('${root.path}/backup.json');
    await backup.writeAsString('preserve');
    expect(await imageDiskBytes(root), 0);
    final images = await Directory('${root.path}/dioCache').create();
    await File('${images.path}/one').writeAsBytes([1, 2, 3]);
    final nested = await Directory('${images.path}/extra').create();
    await File('${nested.path}/cover').writeAsString('cover');
    expect(await imageDiskBytes(root), 3);
    expect(await backup.readAsString(), 'preserve');
  });

  test('budget follows refresh rate and counts either pipeline stage once', () {
    for (final hz in [60.0, 120.0]) {
      final run = BrowseRun('首页', '首次打开', hz, baseline);
      final t = run.start;
      run.frame(t - 1, 30000, 30000);
      run.frame(t, 9000, 2000);
      run.frame(t + 1, 100, 19000);
      run.frame(t + 2, 20000, 21000);
      run.frame(t + 3, 7000, 7000);
      run.end = t + 4;
      run.frame(t + 4, 20000, 19000);
      expect(run.frames, 4);
      expect(run.slow, hz == 60 ? 2 : 3);
    }
  });

  test('CSV excludes URLs, ignores late requests and separates runs', () {
    final run = BrowseRun('搜索结果', '缓存命中', 90, baseline);
    for (final path in ['private/1', 'private/2', 'private/1']) {
      run.request(path);
    }
    run.stop();
    run.request('private/3');
    expect(run.requests, 3);
    expect(run.repeats, 1);
    expect(run.csv, isNot(contains('private')));
    expect(
      run.group,
      isNot(
        BrowseRun('搜索结果', '缓存命中', 90, (resize: true, directional: false)).group,
      ),
    );
    expect(median([32, 10, 16]), '16.0');
    expect(median([20, 11]), '15.5');
    expect(median([]), '—');
  });

  test('decode width is in physical pixels with stable size buckets', () {
    expect(thumbnailWidth(150, 2.5), 384);
    expect(thumbnailWidth(151, 2.5), 384);
    expect(thumbnailWidth(150, 1), 160);
    expect(thumbnailWidth(double.infinity, 3), isNull);
    expect(thumbnailWidth(0, 2), isNull);
  });

  testWidgets('resize toggles without needing to recreate a card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(devicePixelRatio: 2),
        child: Center(
          child: SizedBox(
            width: 150,
            height: 100,
            child: TrialThumbnail(
              builder: (width) => SizedBox(key: ValueKey(width)),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey<int?>(null)), findsOneWidget);
    thumbnailMode.value = (resize: true, directional: false);
    await tester.pump();
    expect(find.byKey(const ValueKey<int?>(320)), findsOneWidget);
    thumbnailMode.value = baseline;
    await tester.pump();
    expect(find.byKey(const ValueKey<int?>(null)), findsOneWidget);
  });

  for (final action in ['forward', 'reverse', 'jump', 'dispose']) {
    testWidgets('viewport gate handles $action before deferred work', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      thumbnailMode.value = (resize: false, directional: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              height: 300,
              width: 200,
              child: ListView.builder(
                controller: controller,
                itemExtent: 100,
                itemCount: 40,
                itemBuilder: (_, index) =>
                    TrialThumbnail(builder: (_) => Text('card-$index')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      Finder card(int i) => find.text('card-$i', skipOffstage: false);
      expect(card(0), findsOneWidget);
      expect(card(2), findsOneWidget);
      expect(card(3), findsNothing);
      controller.jumpTo(60);
      await tester.pump();
      await tester.pump();
      expect(card(3), findsOneWidget);
      expect(card(4), findsNothing);
      if (action == 'reverse') controller.jumpTo(30);
      if (action == 'jump') controller.jumpTo(2500);
      if (action == 'dispose') await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(card(4), action == 'forward' ? findsOneWidget : findsNothing);
      if (action == 'jump') expect(card(25), findsOneWidget);
    });
  }

  testWidgets('panel arms on next touch and drains before exporting', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => BrowsePanel(child: child!),
        home: const Scaffold(body: Center(child: Text('content'))),
      ),
    );
    await tester.tap(find.text('性能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('准备记录'));
    await tester.pumpAndSettle();
    expect(BrowseRun.active, isNull);
    await tester.tap(find.text('content'));
    await tester.pump();
    expect(BrowseRun.active, isNotNull);
    await tester.tap(find.text('首屏'));
    await tester.pump();
    expect(BrowseRun.active!.visibleMs, isNotNull);
    await tester.tap(find.text('结束'));
    await tester.pump();
    expect(BrowseRun.active, isNull);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.textContaining('复制全部 1'), findsOneWidget);
  });

  testWidgets('drag does not arm a run and backgrounding discards samples', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => BrowsePanel(child: child!),
        home: const Scaffold(body: Center(child: Text('content'))),
      ),
    );
    final button = find.text('性能');
    final before = tester.getCenter(button);
    await tester.drag(button, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(tester.getCenter(button).dy, greaterThan(before.dy));
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('按显示宽度解码缩略图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('准备记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('content'));
    await tester.pump();
    expect(BrowseRun.active!.mode.resize, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(BrowseRun.active, isNull);
    expect(find.textContaining('复制全部'), findsNothing);
  });
}
