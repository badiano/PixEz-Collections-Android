import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

const _repo = 'badiano/PixEz-Collections-Android';
const releaseApi = 'https://api.github.com/repos/$_repo/releases/latest';

const releaseManifest =
    'https://github.com/$_repo/releases/latest/download/collections.json';

class CollectionRelease {
  final int version;
  final String notes;
  final int size;
  final String hash;
  final Uri url;
  const CollectionRelease._(
    this.version,
    this.notes,
    this.size,
    this.hash,
    this.url,
  );

  static CollectionRelease? parse(Map<String, dynamic> json, int installed) {
    if (json['draft'] != false || json['prerelease'] != false) return null;
    final match = RegExp(
      r'^v([1-9][0-9]{0,8})$',
    ).firstMatch(json['tag_name'] as String);
    if (match == null) throw const FormatException();
    final version = int.parse(match[1]!);
    if (version <= installed) return null;
    final name = 'PixEz-Collections-v$version-arm64.apk';
    final asset = (json['assets'] as List).singleWhere(
      (a) => a['name'] == name && a['state'] == 'uploaded',
    );
    final url = Uri.https(
      'github.com',
      '/$_repo/releases/download/v$version/$name',
    );
    final size = asset['size'] as int;
    final digest = asset['digest'] as String;
    if (asset['browser_download_url'] != url.toString() ||
        size <= 0 ||
        size > 150 * 1024 * 1024 ||
        !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException();
    }
    final notes = (json['body'] as String? ?? '').split('SHA-256').first.trim();
    return CollectionRelease._(version, notes, size, digest.substring(7), url);
  }
}

bool trustedAssetUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    const {
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
      'github-releases.githubusercontent.com',
    }.contains(uri.host);

class UpdateRateLimited implements Exception {}

class ReleaseClient {
  ReleaseClient({Future<Map<String, dynamic>> Function(Uri)? readMetadata})
    : _reader = readMetadata;
  final Future<Map<String, dynamic>> Function(Uri)? _reader;
  bool usedManifest = false;

  final HttpClient _http = HttpClient()
    ..userAgent = 'PixEz-Collections-Android'
    ..connectionTimeout = const Duration(seconds: 12);
  bool _closed = false;

  void close() {
    _closed = true;
    _http.close(force: true);
  }

  Future<HttpClientResponse> _get(Uri url, {bool asset = false}) async {
    for (var hop = 0; hop < 5; hop++) {
      if (asset && !trustedAssetUri(url)) throw const FormatException();
      final request = await _http
          .getUrl(url)
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set(
        'Accept',
        asset ? 'application/octet-stream' : 'application/vnd.github+json',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode == 200) return response;
      final location = response.headers.value('location');
      if (!asset || !response.isRedirect || location == null) {
        unawaited(response.drain<void>().catchError((Object _) {}));
        if (response.statusCode == 429 ||
            (response.statusCode == 403 &&
                (response.headers.value('x-ratelimit-remaining') == '0' ||
                    response.headers.value('retry-after') != null))) {
          throw UpdateRateLimited();
        }
        throw HttpException('GitHub HTTP ${response.statusCode}');
      }
      await response.drain<void>().timeout(const Duration(seconds: 10));
      url = url.resolve(location);
    }
    throw const HttpException('Too many redirects');
  }

  Future<Map<String, dynamic>> _read(Uri uri) async {
    final response = await _get(uri, asset: uri.host == 'github.com');
    var size = 0;
    final data = response.map((chunk) {
      size += chunk.length;
      if (size > 512 * 1024) throw const FormatException();
      return chunk;
    });
    final body = await utf8.decoder.bind(data).join();
    return jsonDecode(body) as Map<String, dynamic>;
  }

  Future<CollectionRelease?> latest(int installed) async {
    final read = _reader ?? _read;
    usedManifest = false;
    // Release attachments do not consume the anonymous REST quota.
    // Validate the entire attachment even when it claims we are current.
    try {
      final data = await read(
        Uri.parse(releaseManifest),
      ).timeout(const Duration(seconds: 10));
      final release = CollectionRelease.parse(data, 0);
      if (release == null) throw const FormatException();
      usedManifest = true;
      return release.version > installed ? release : null;
    } catch (_) {
      if (_closed) rethrow;
    }
    final data = await read(
      Uri.parse(releaseApi),
    ).timeout(const Duration(seconds: 15));
    return CollectionRelease.parse(data, installed);
  }

  Future<File> download(
    CollectionRelease release,
    Directory cache,
    void Function(double) progress,
  ) async {
    final directory = Directory('${cache.path}/collection-updates');
    await directory.create(recursive: true);
    final file = File('${directory.path}/update.apk');
    if (await file.exists() && await validApk(file, release)) return file;
    if (await file.exists()) await file.delete();
    final response = await _get(release.url, asset: true);
    if (response.contentLength >= 0 && response.contentLength != release.size) {
      throw const FormatException();
    }
    return saveApk(
      response.timeout(const Duration(seconds: 30)),
      file,
      release,
      progress,
      () => _closed,
    );
  }
}

Future<bool> validApk(File file, CollectionRelease release) async {
  if (await file.length() != release.size) return false;
  final path = file.path;
  final hash = await Isolate.run(
    () async => (await sha256.bind(File(path).openRead()).first).toString(),
  );
  return release.hash == hash;
}

Future<File> saveApk(
  Stream<List<int>> data,
  File destination,
  CollectionRelease release,
  void Function(double) progress,
  bool Function() cancelled,
) async {
  final part = File('${destination.path}.part');
  var received = 0;
  var previous = -1;
  try {
    final writer = part.openWrite();
    try {
      await writer.addStream(
        data.map((chunk) {
          if (cancelled()) throw const HttpException('Cancelled');
          received += chunk.length;
          if (received > release.size) throw const FormatException();
          final percent = received * 100 ~/ release.size;
          if (previous != percent) {
            previous = percent;
            progress(received / release.size);
          }
          return chunk;
        }),
      );
    } finally {
      await writer.close();
    }
    if (cancelled() || !await validApk(part, release) || cancelled()) {
      throw const FormatException();
    }
    return await part.rename(destination.path);
  } finally {
    if (await part.exists()) await part.delete();
  }
}
