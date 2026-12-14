import 'dart:io';
import 'package:pixez/er/collection_release.dart';

/// Smoke test the same anonymous GitHub requests and verification used on Android.
Future<void> main(List<String> args) async {
  final expected = int.parse(args.single);
  final cache = await Directory.systemTemp.createTemp('pixez-release-');
  final client = ReleaseClient();
  try {
    final latest = await client.latest(expected - 1);
    if (latest == null || latest.version != expected) {
      throw StateError('Unexpected release');
    }
    if (await client.latest(expected) != null) {
      throw StateError('Current version triggered an update');
    }
    final file = await client.download(latest, cache, (_) {});
    stdout.writeln(
      'Verified v$expected: ${await file.length()} bytes, SHA-256 ${latest.hash}',
    );
  } finally {
    client.close();
    await cache.delete(recursive: true);
  }
}
