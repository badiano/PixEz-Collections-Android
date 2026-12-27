import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:pixez/er/collection_release.dart';
import 'package:pixez/page/about/collection_update.dart';

const bytes = [1, 2, 3, 4, 5];
Map<String, dynamic> metadata() => {
  'tag_name': 'v14',
  'draft': false,
  'prerelease': false,
  'body': '改进收藏搜索',
  'assets': [
    {'name': 'sources.zip'},
    {
      'name': 'PixEz-Collections-v14-arm64.apk',
      'state': 'uploaded',
      'browser_download_url':
          'https://github.com/badiano/PixEz-Collections-Android/releases/download/v14/PixEz-Collections-v14-arm64.apk',
      'digest': 'sha256:${sha256.convert(bytes)}',
      'size': 5,
    },
  ],
};

void main() {
  test(
    'manifest handles upgrade and current checks without REST quota',
    () async {
      final calls = <String>[];
      final client = ReleaseClient(
        readMetadata: (uri) async {
          calls.add(uri.toString());
          if (uri.host == 'api.github.com') throw UpdateRateLimited();
          return metadata();
        },
      );
      addTearDown(client.close);
      expect((await client.latest(13))?.version, 14);
      expect(await client.latest(14), isNull);
      expect(await client.latest(15), isNull);
      expect(calls, [releaseManifest, releaseManifest, releaseManifest]);
      expect(client.usedManifest, isTrue);
    },
  );
  test(
    'missing, invalid and draft manifests fall back to stable metadata',
    () async {
      for (final mode in ['missing', 'digest', 'draft', 'host']) {
        final calls = <String>[];
        final client = ReleaseClient(
          readMetadata: (uri) async {
            calls.add(uri.toString());
            if (uri.toString() == releaseApi) return metadata();
            if (mode == 'missing') throw const HttpException('404');
            final data = metadata();
            if (mode == 'draft') data['draft'] = true;
            if (mode == 'digest') data['assets'][1]['digest'] = 'bad';
            if (mode == 'host')
              data['assets'][1]['browser_download_url'] =
                  'https://example.org/malicious.apk';
            return data;
          },
        );
        addTearDown(client.close);
        expect(
          (await client.latest(13))?.hash,
          sha256.convert(bytes).toString(),
        );
        expect(client.usedManifest, isFalse);
        expect(calls, [releaseManifest, releaseApi]);
      }
    },
  );
  test('both channels failing is not reported as already up to date', () async {
    final client = ReleaseClient(
      readMetadata: (uri) async {
        if (uri.toString() == releaseApi) throw UpdateRateLimited();
        throw const HttpException('404');
      },
    );
    addTearDown(client.close);
    await expectLater(client.latest(13), throwsA(isA<UpdateRateLimited>()));
  });
  test('closing a check prevents fallback requests', () async {
    late ReleaseClient client;
    var calls = 0;
    client = ReleaseClient(
      readMetadata: (uri) async {
        calls++;
        client.close();
        throw const HttpException('cancelled');
      },
    );
    await expectLater(client.latest(13), throwsA(isA<HttpException>()));
    expect(calls, 1);
  });
  final next = CollectionRelease.parse(metadata(), 13)!;
  test(
    'only newer stable releases notify, version comparisons are numeric',
    () {
      expect(next.version, 14);
      expect(CollectionRelease.parse(metadata(), 9), isNotNull);
      expect(CollectionRelease.parse(metadata(), 14), isNull);
      expect(CollectionRelease.parse(metadata(), 15), isNull);
      for (final flag in ['draft', 'prerelease']) {
        expect(CollectionRelease.parse(metadata()..[flag] = true, 13), isNull);
      }
    },
  );
  test('requires the matching APK, trusted URL, size and SHA-256', () {
    for (final entry in <String, dynamic>{
      'size': 0,
      'digest': 'sha256:bad',
      'browser_download_url': 'https://example.org/app.apk',
      'name': 'fake.apk',
    }.entries) {
      final data = metadata();
      data['assets'][1][entry.key] = entry.value;
      expect(() => CollectionRelease.parse(data, 13), throwsA(anything));
    }
    expect(
      trustedAssetUri(
        Uri.parse('https://release-assets.githubusercontent.com/a'),
      ),
      isTrue,
    );
    for (final url in [
      'http://github.com/a',
      'https://github.com.example.org/',
      'https://github.com:9999/test',
    ]) {
      expect(trustedAssetUri(Uri.parse(url)), isFalse);
    }
  });
  test('download reports progress and only persists verified files', () async {
    final temp = await Directory.systemTemp.createTemp('collection-test');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/update.apk');
    final progress = <double>[];
    await saveApk(
      Stream.fromIterable([
        [1, 2],
        [3, 4, 5],
      ]),
      file,
      next,
      progress.add,
      () => false,
    );
    expect(progress, [0.4, 1.0]);
    expect(await file.readAsBytes(), bytes);
    expect(await validApk(file, next), isTrue);
  });
  test(
    'incomplete, oversized, cancelled and modified files are discarded',
    () async {
      final temp = await Directory.systemTemp.createTemp('collection-test');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/update.apk');
      for (final chunk in [
        [1],
        [1, 2, 3, 4, 5, 6],
        [1, 2, 3, 4, 9],
        bytes,
      ]) {
        await expectLater(
          saveApk(
            Stream.value(chunk),
            file,
            next,
            (_) {},
            () => chunk == bytes,
          ),
          throwsA(anything),
        );
        expect(await temp.list().isEmpty, isTrue);
      }
    },
  );
  testWidgets('update offer displays version and notes and can be dismissed', (
    tester,
  ) async {
    await tester.pumpWidget(
      ui.MaterialApp(
        theme: ui.ThemeData(splashFactory: ui.InkRipple.splashFactory),
        home: ui.Scaffold(
          body: ui.Builder(
            builder: (context) => ui.TextButton(
              onPressed: () => ui.showDialog<void>(
                context: context,
                builder: (_) =>
                    CollectionUpdateDialog(installed: 13, initial: next),
              ),
              child: const ui.Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v14'), findsOneWidget);
    expect(find.text('改进收藏搜索'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('下载更新'), findsNothing);
  });
}
