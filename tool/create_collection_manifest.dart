import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:pixez/er/collection_release.dart';

// Run before publishing. Attach collections.json and the APK to the same release.
Future<void> main(List<String> args) async {
  final version = int.parse(args[0]);
  final apk = File(args[1]);
  final name = 'PixEz-Collections-v$version-arm64.apk';
  if (apk.uri.pathSegments.last != name)
    throw ArgumentError('Unexpected APK name');
  final data = {
    'draft': false,
    'prerelease': false,
    'tag_name': 'v$version',
    'body': await File(args[2]).readAsString(),
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'browser_download_url':
            'https://github.com/badiano/PixEz-Collections-Android/releases/download/v$version/$name',
        'size': await apk.length(),
        'digest': 'sha256:${await sha256.bind(apk.openRead()).first}',
      },
    ],
  };
  if (CollectionRelease.parse(data, 0)?.version != version)
    throw const FormatException();
  await File.fromUri(
    apk.parent.uri.resolve('collections.json'),
  ).writeAsString(jsonEncode(data));
}
