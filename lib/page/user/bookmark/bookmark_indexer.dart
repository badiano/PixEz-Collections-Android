import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/network/api_client.dart';

import 'bookmark_library_store.dart';

class BookmarkIndexer {
  BookmarkIndexer(this.store);

  final BookmarkLibraryStore store;
  bool _stopped = false;
  bool _running = false;

  void stop() => _stopped = true;

  Future<bool> syncLatest(BookmarkVisibility visibility) async {
    if (_running || !_isCurrentAccount) return false;
    _running = true;
    _stopped = false;
    try {
      final cursor = await store.cursor(visibility);
      if (_stopped || !_isCurrentAccount) return false;
      var page = await _fetch(visibility, null);
      if (_stopped || !_isCurrentAccount) return false;
      if (!cursor.complete && cursor.nextUrl == null) {
        return await store.savePage(
          visibility: visibility,
          requestedUrl: null,
          nextUrl: page.nextUrl,
          artworks: page.illusts,
        );
      }

      final recent = <int, Illusts>{};
      final urls = <String>{};
      while (true) {
        final indexed = await store.indexedArtworkIds(
          visibility,
          page.illusts.map((artwork) => artwork.id).toList(),
        );
        if (_stopped || !_isCurrentAccount) return false;
        for (final artwork in page.illusts) {
          if (indexed.contains(artwork.id)) {
            await store.prependArtworks(visibility, recent.values.toList());
            return recent.isNotEmpty;
          }
          recent[artwork.id] = artwork;
        }
        final next = page.nextUrl;
        if (next == null) {
          await store.prependArtworks(visibility, recent.values.toList());
          return recent.isNotEmpty;
        }
        if (!urls.add(next)) throw StateError('Repeated bookmark cursor.');
        page = await _fetch(visibility, next);
        if (_stopped || !_isCurrentAccount) return false;
      }
    } finally {
      _running = false;
    }
  }

  Future<Recommend> _fetch(
    BookmarkVisibility visibility,
    String? nextUrl,
  ) async {
    final response = nextUrl == null
        ? await apiClient.getBookmarksIllust(
            store.accountId,
            visibility.name,
            null,
            refresh: true,
          )
        : await apiClient.getNext(nextUrl);
    return Recommend.fromJson(response.data as Map<String, dynamic>);
  }

  Future<void> index(
    BookmarkVisibility visibility, {
    required Future<void> Function() onPageSaved,
    bool refresh = false,
  }) async {
    if (_running) return;
    _running = true;
    _stopped = false;
    final seen = <String>{};
    try {
      while (!_stopped && _isCurrentAccount) {
        final cursor = await store.cursor(visibility, refresh: refresh);
        if (cursor.complete || _stopped || !_isCurrentAccount) return;

        final page = await _fetch(visibility, cursor.nextUrl);
        if (!_isCurrentAccount) return;
        final next = page.nextUrl;
        if (next != null && !seen.add(next)) {
          throw StateError('Pixiv returned a repeated bookmark page cursor.');
        }
        final saved = await store.savePage(
          visibility: visibility,
          requestedUrl: cursor.nextUrl,
          nextUrl: next,
          artworks: page.illusts,
          refresh: refresh,
        );
        if (saved && next == null) return;
        if (saved && !_stopped && _isCurrentAccount) await onPageSaved();
      }
    } finally {
      _running = false;
    }
  }

  bool get _isCurrentAccount =>
      accountStore.now?.userId == store.accountId.toString();
}
