import 'dart:ui' as ui;

import 'package:pixez/page/search/artwork_filters.dart';
import 'package:pixez/page/picture/reading_session.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pixez/page/search/alias_page.dart';
import 'package:pixez/component/scroll_speed.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:pixez/page/hello/recom/feed_preferences.dart';
import 'package:pixez/er/prefer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager_dio/flutter_cache_manager_dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:material_ui/material_ui.dart' as pixez_ui;
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/feed_progress.dart';
import 'package:pixez/page/search/search_order.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/page/hello/recom/home_topics.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/page/hello/recom/home_recommendations.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/page/picture/illust_page_navigation.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_page.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';
import 'package:pixez/page/user/works/works_page.dart';
import 'package:pixez/src/generated/i18n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

// Older backups had neither an integrity field nor gallery thumbnails.
String _legacyCopy(Map data, int account) =>
    jsonEncode({...data, 'accountId': account, 'version': 1}..remove('sha256'));

void main() {
  late String temporaryPath;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final root = await databaseFactory.getDatabasesPath();
    temporaryPath =
        '$root/pixez-library-test-${DateTime.now().microsecondsSinceEpoch}';
    await databaseFactory.setDatabasesPath(temporaryPath);
  });

  var cacheReady = false;
  void prepareLibraryImages() {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, (_) async => temporaryPath);
    addTearDown(() => messenger.setMockMethodCallHandler(pathChannel, null));
    if (cacheReady) return;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) =>
            handler.reject(DioException(requestOptions: options)),
      ),
    );
    DioCacheManager.initialize(dio);
    cacheReady = true;
  }

  tearDownAll(() async {
    final path = '$temporaryPath/bookmark_library.db';
    final database = await databaseFactory.openDatabase(path);
    await database.close();
    await databaseFactory.deleteDatabase(path);
  });

  test(
    'advanced search combines inclusive dates, pages, bookmarks and excluded aliases',
    () async {
      final store = BookmarkLibraryStore(3301);
      final filters = SearchFilters()
        ..dates(DateTime(2025, 12, 31), DateTime(2026, 1, 1))
        ..minBookmarks = 100
        ..maxBookmarks = 300
        ..minPages = 2
        ..maxPages = 5
        ..excludedTags = ['gbc', '森林'];
      final copy = SearchFilters.fromJson(jsonDecode(jsonEncode(filters)));
      expect(copy.summary, filters.summary);
      final old = filters.toJson()
        ..remove('from')
        ..remove('through')
        ..remove('exclude');
      expect(SearchFilters.fromJson(old).excludedTags, isEmpty);
      Illusts art(int id) => _artwork(id)
        ..user.id = 42
        ..title = 'GBC 星星'
        ..pageCount = 2
        ..totalBookmarks = 100
        ..createDate = '2025-12-31T00:00:00';
      final batch = [
        art(1),
        art(2)
          ..createDate = '2026-01-01T23:59:59.999'
          ..pageCount = 5
          ..totalBookmarks = 300,
        art(3)..createDate = '2026-01-02T00:00:00',
        art(4)..createDate = '2025-12-30T23:59:59',
        art(5)..tags = [Tags(name: 'ガルクラ')],
        art(6)..tags = [Tags(name: 'woods', translatedName: '森林')],
        art(7)..pageCount = 6,
        art(8)..totalBookmarks = 99,
        art(9)..createDate = '',
        art(10)..totalBookmarks = 301,
        art(11)..pageCount = 1,
      ];
      expect(batch.where((w) => copy.accepts(w, {})).map((w) => w.id), [1, 2]);
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: batch,
      );
      await store.savePage(
        visibility: BookmarkVisibility.private,
        requestedUrl: null,
        nextUrl: null,
        artworks: [art(12)..user.id = 43],
      );
      final folder = await store.createFolder('星星');
      await store.addToFolder(folder, [2, 5, 12]);
      expect(
        await store.filteredArtworkIds('', filters),
        unorderedEquals([1, 2, 12]),
      );
      expect(
        await store.filteredArtworkIds('星星', filters, folderId: folder),
        unorderedEquals([2, 12]),
      );
      expect(
        await store.filteredArtworkIds('', filters, folderId: unfiledFolder),
        [1],
      );
      expect(await store.filteredArtworkIds('', filters, authorId: 42), [1, 2]);
      expect(
        await store.filteredArtworkIds(
          'https://www.pixiv.net/artworks/5',
          filters,
        ),
        isEmpty,
      );
      expect(
        await store.filteredArtworkIds('星星', SearchFilters()),
        await store.searchArtworkIds('星星'),
      );
      expect(await store.filteredArtworkIds('', SearchFilters()), isEmpty);
      filters.maxPages = 1;
      await expectLater(
        store.filteredArtworkIds('', filters),
        throwsFormatException,
      );
    },
  );
  test('advanced filters keep order across SQL chunks', () async {
    final store = BookmarkLibraryStore(3302);
    await store.savePage(
      visibility: BookmarkVisibility.public,
      requestedUrl: null,
      nextUrl: null,
      artworks: [
        for (int i = 1; i <= 713; i++) _artwork(i)..totalBookmarks = i,
      ],
    );
    final ids = await store.filteredArtworkIds(
      '',
      SearchFilters()..minBookmarks = 699,
    );
    expect(ids, [for (int i = 699; i <= 713; i++) i]);
  });

  testWidgets(
    'filter draft, date preset, reset, saved tags and invalid ranges',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await Prefer.init();
      final initial = SearchFilters();
      SearchFilters? result;
      await tester.pumpWidget(
        _navigationApp(
          pixez_ui.Scaffold(
            body: pixez_ui.Builder(
              builder: (context) => pixez_ui.TextButton(
                onPressed: () async {
                  result = await pixez_ui.showModalBottomSheet<SearchFilters>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) =>
                        ArtworkFilters(initial, local: true, viewer: '3303'),
                  );
                },
                child: const pixez_ui.Text('open'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tap('open');
      await tap('近7天');
      final fields = find.byType(pixez_ui.TextFormField);
      await tester.enterText(fields.at(0), '10');
      await tester.enterText(fields.at(1), '3');
      await tester.pump();
      expect(
        tester
            .widget<pixez_ui.FilledButton>(
              find.widgetWithText(pixez_ui.FilledButton, '应用筛选'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(fields.at(1), '12');
      await tester.enterText(
        find.byType(pixez_ui.TextField).last,
        'gbc，天空, Girls Band Cry，',
      );
      await tester.pump();
      await tap('将本页条件存为常用筛选');
      await tap('应用筛选');
      expect(initial.active, isFalse);
      expect(result!.excludedTags, ['gbc', '天空', 'Girls Band Cry']);
      expect(result!.start, isNotNull);
      final summary = result!.summary;
      await tap('open');
      await tap('套用常用');
      await tap('应用筛选');
      expect(result!.summary, summary);
      await tap('open');
      await tap('套用常用');
      await tap('重置');
      await tap('应用筛选');
      expect(result!.active, isFalse);
    },
  );

  testWidgets('only selected foreground detail time counts, then stops', (
    tester,
  ) async {
    final levels = <int>[];
    final work = _artwork(321);
    tester.binding.handleAppLifecycleStateChanged(
      pixez_ui.AppLifecycleState.resumed,
    );
    final selection = pixez_ui.ValueNotifier<bool>(false);
    addTearDown(selection.dispose);
    final view = _navigationApp(
      pixez_ui.ValueListenableBuilder<bool>(
        valueListenable: selection,
        builder: (_, selected, child) => pixez_ui.Scaffold(
          body: ArtworkSelection(
            selected: selected,
            child: ReadingSession(
              work: work,
              onLevel: levels.add,
              child: const pixez_ui.Text('artwork'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(view);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 15));
    expect(levels, isEmpty);
    selection.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(levels, [0]);
    tester.binding.handleAppLifecycleStateChanged(
      pixez_ui.AppLifecycleState.paused,
    );
    await tester.pump(const Duration(seconds: 25));
    expect(levels, [0]);
    tester.binding.handleAppLifecycleStateChanged(
      pixez_ui.AppLifecycleState.resumed,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(levels, [0, 1]);
    final context = tester.element(find.text('artwork'));
    pixez_ui.showDialog<void>(
      context: context,
      builder: (_) => const pixez_ui.AlertDialog(title: pixez_ui.Text('pause')),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    expect(levels, [0, 1]);
    pixez_ui.Navigator.pop(tester.element(find.text('pause')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(minutes: 3));
    expect(levels, [0, 1, 2]);
    selection.value = false;
    await tester.pump();
    selection.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    selection.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 25));
    expect(levels, [0, 1, 2, 0]);
  });

  test(
    'interest tiers favor deliberate views, preserve de-duplication and avoid double counting',
    () {
      final memory = FeedMemory(3201)
        ..fresh = true
        ..hidden.add(15)
        ..less.add(16);
      final profile = HomeInterests()..memory = memory;
      profile.add([
        (id: 14, author: 14, tags: ['收藏']),
      ], bookmarks: true);
      final time = DateTime.now().millisecondsSinceEpoch;
      final tags = ['速览', '浏览', '深读', '收藏', '隐藏', '负反馈'];
      profile.addViews([
        for (final (i, tag) in tags.indexed)
          (
            id: i + 11,
            author: i + 11,
            tags: [tag],
            time: time,
            level: i < 2 ? i : 2,
          ),
      ]);
      expect(profile.viewedTopics, ['深读', '浏览']);
      Illusts art(int id, String tag) => _artwork(id)
        ..isBookmarked = false
        ..user.id = id
        ..tags = [Tags(name: tag)];
      expect(profile.rank([art(11, '速览')], {}, 1), isEmpty);
      final works = [
        for (final (i, tag) in tags.take(4).indexed) art(i + 100, tag),
      ];
      expect(profile.rank(works, {}, 4).map((w) => w.id), [103, 102, 101, 100]);
      memory.useRecent = false;
      expect(profile.rank(works, {}, 4).map((w) => w.id), [103, 100, 101, 102]);
    },
  );

  test(
    'v3 history migration, quick revisits, account isolation and stale timers',
    () async {
      final path = '$temporaryPath/illustpersist.db';
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE illustpersist (id INTEGER PRIMARY KEY, illust_id INTEGER, user_id INTEGER, picture_url TEXT, title TEXT, user_name TEXT, time INTEGER, viewer_id INTEGER, viewed_tags TEXT)',
            );
            await db.insert('illustpersist', {
              'illust_id': 1,
              'time': 123,
              'user_id': 55,
              'viewer_id': 88,
              'viewed_tags': 'legacy',
              'picture_url': '',
            });
          },
        ),
      );
      await db.close();
      final history = IllustPersistProvider();
      await history.open();
      try {
        Future<TimedView> latest(int viewer) async =>
            (await history.timedRecentViews(
              viewer,
              includeLegacy: false,
            )).first;
        Future<void> open(int viewer, int time) => history.beginReading(
          IllustPersist(
            illustId: 2,
            userId: 55,
            pictureUrl: '',
            time: time,
            title: '',
            userName: '',
          ),
          viewer,
          ['sea'],
        );
        expect((await latest(88)).level, 1);
        await open(88, 1000);
        expect((await latest(88)).level, 0);
        await history.promoteReading(2, 88, 1000, 2);
        await open(88, 2000);
        await history.promoteReading(2, 88, 2000, 1);
        expect((await latest(88)).level, 2);
        expect((await latest(88)).time, 1000);
        await open(89, 3000);
        expect((await history.lastReadTimes(88, includeLegacy: false))[2], 2000);
        expect(await history.lastReadTimes(89, includeLegacy: false), {2: 3000});
        expect((await latest(89)).level, 0);
        expect((await latest(88)).level, 2);
        await open(89, 4000);
        await history.promoteReading(2, 89, 3000, 2);
        expect((await latest(89)).level, 0);
        await history.deleteAll();
        await history.promoteReading(2, 89, 4000, 2);
        expect(
          await history.timedRecentViews(89, includeLegacy: false),
          isEmpty,
        );
      } finally {
        await history.close();
        await databaseFactory.deleteDatabase(path);
      }
    },
  );

  test('home reserve is bounded, expires and rechecks feedback', () {
    final memory = FeedMemory(3001);
    final feed = HomeInterests()..memory = memory;
    final reserve = <Illusts>[];
    final candidates = [
      for (var i = 1; i <= 40; i++)
        _artwork(i)
          ..user.id = i
          ..isBookmarked = false,
    ];
    memory
      ..hidden.add(7)
      ..less.add(8)
      ..remember([9]);
    final page = feed.rank(candidates, {}, 2, reserve: reserve);
    final shown = page.map((w) => w.id).toSet();
    expect(reserve, hasLength(24));
    expect(reserve.any((w) => {...shown, 7, 8, 9}.contains(w.id)), isFalse);
    final blocked = reserve.first.id;
    memory.hidden.add(blocked);
    final next = feed.rank(
      [...reserve, ...reserve],
      shown,
      5,
      reserve: reserve,
    );
    expect(next.map((w) => w.id).toSet(), hasLength(5));
    expect(next.any((w) => w.id == blocked || shown.contains(w.id)), isFalse);
    expect(reserve, isEmpty);
  });
  test('compare a fixed two-page feed across versions', () {
    final profile = HomeInterests()..memory = FeedMemory(2900);
    final shown = <int>{};
    final results = <Illusts>[];
    // Same ordered candidates on both versions; twelve spots per page.
    for (var page = 0; page < 2; page++) {
      final works = [
        for (var i = 0; i < 24; i++)
          _artwork(100 * page + i)
            ..isBookmarked = false
            ..user.id = (i == 0 && page == 1) ? 11 : i
            ..tags = [Tags(name: i < 13 ? '蓝天' : '夜景$i')]
            ..totalView = i < 18 ? 50000 : 500
            ..totalBookmarks = i < 18 ? 3000 : 60,
      ];
      final batch = profile.rank(works, shown, 12);
      shown.addAll(batch.map((w) => w.id));
      results.addAll(batch);
    }
    final adjacent = [
      for (var i = 1; i < results.length; i++)
        if (results[i - 1].tags.first.name == results[i].tags.first.name) i,
    ];
    // v28 on this fixture: 4 lower-exposure works, 8 topics, 3 adjacent repeats.
    expect(results.where((w) => w.totalView < 1000).length, greaterThan(4));
    expect(
      results.map((w) => w.tags.first.name).toSet().length,
      greaterThan(8),
    );
    expect(adjacent, isEmpty);
    expect(results, hasLength(24));
    expect(shown, hasLength(24));
  });

  test(
    'elapsed time changes topic priorities but a disabled history cannot boost them',
    () {
      final now = DateTime.utc(2026, 1, 1);
      final prefs = FeedMemory(2901);
      final profile = HomeInterests()..memory = prefs;
      profile.addViews([
        for (var i = 0; i < 8; i++)
          (
            id: 100 + i,
            author: 100 + i,
            tags: ['海'],
            level: 2,
            time: now.subtract(const Duration(days: 35)).millisecondsSinceEpoch,
          ),
        (
          id: 200,
          author: 200,
          tags: ['冬'],
          level: 2,
          time: now.millisecondsSinceEpoch,
        ),
        (
          id: 201,
          author: 201,
          tags: ['过期'],
          level: 2,
          time: now.subtract(const Duration(days: 60)).millisecondsSinceEpoch,
        ),
      ], now: now);
      expect(profile.viewedTopics, ['冬', '海']);
      final works = [
        for (final (i, tag) in ['海', '冬'].indexed)
          _artwork(i)
            ..isBookmarked = false
            ..tags = [Tags(name: tag)],
      ];
      expect(profile.rank(works, {}, 1).single, works.last);
      prefs.useRecent = false;
      expect(profile.rank(works, {}, 1).single, works.first);
      prefs.fresh = true;
      expect(
        profile.rank([_artwork(201)..isBookmarked = false], {}, 1),
        isEmpty,
      );
    },
  );

  test(
    'exploration continues across pages, softens tiny samples and keeps filters',
    () {
      final prefs = FeedMemory(2902)
        ..style = FeedStyle.explore
        ..hidden.add(9);
      final profile = HomeInterests()..memory = prefs;
      Illusts art(int id, int views, int likes) => _artwork(id)
        ..user.id = id
        ..isBookmarked = false
        ..totalView = views
        ..totalBookmarks = likes;
      profile.rank([art(1, 0, 0), art(2, 0, 0)], {}, 2);
      final choice = profile
          .rank(
            [
              art(3, 40000, 2000),
              art(4, 1, 1),
              art(5, 500, 70),
              art(9, 200, 80),
            ],
            {1, 2},
            1,
          )
          .single;
      expect(choice.id, 5);
      expect(profile.reason(choice), contains('探索推荐'));
    },
  );

  test(
    'authors and alias topics are rotated across the page boundary and reset on refresh',
    () {
      final feed = HomeInterests();
      Illusts art(int id, int author, String tag) => _artwork(id)
        ..user.id = author
        ..isBookmarked = false
        ..tags = [Tags(name: tag)];
      feed.rank([art(1, 1, 'gbc')], {}, 1);
      final choices = [art(2, 1, '天空'), art(3, 2, 'ガルクラ'), art(4, 3, '雪')];
      expect(feed.rank(choices, {1}, 1).single.id, 4);
      expect(feed.rank(choices, {}, 1).single.id, 2);
    },
  );

  test(
    'temporary topics expire and never change search or bookmark affinity',
    () {
      final now = DateTime(2030);
      final until = now.add(const Duration(hours: 1));
      final memory = FeedMemory(3701);
      final profile = HomeInterests()..memory = memory;
      final sky = _artwork(1)
        ..isBookmarked = false
        ..tags = [Tags(name: '天空')];
      final band = _artwork(2)
        ..isBookmarked = false
        ..user.id = 2
        ..tags = [Tags(name: 'ガルクラ')];
      final works = [sky, band];
      final affinity = profile.searchAffinity(band);
      memory.temporary['band'] = TopicAdjustment('GBC', true, until);
      expect(profile.rank(works, {}, 1, now: now), [band]);
      expect(profile.reason(band), contains('临时兴趣'));
      expect(profile.searchAffinity(band), affinity);
      expect(profile.rank(works, {}, 1, now: until), [sky]);
      memory.liked.add(tagKey('GBC'));
      memory.temporary['band'] = TopicAdjustment('GBC', false, until);
      expect(profile.rank(works, {}, 2, now: now), [sky, band]);
      expect(profile.reason(band), contains('已降低'));
      expect(profile.rank(works, {}, 1, now: until), [band]);
      expect(memory.liked, {tagKey('GBC')});
      expect(profile.bookmarkTopics, isEmpty);
    },
  );

  test('temporary boosts respect cooldowns, hidden works, muted tags and freshness', () {
    final until = DateTime.now().add(const Duration(days: 1));
    final memory = FeedMemory(3702)
      ..fresh = true
      ..exploration = 50
      ..remember([1])
      ..hidden.add(2)
      ..mutedTags.add('屏蔽');
    memory.temporary['night'] = TopicAdjustment('夜景', true, until);
    memory.temporary['rain'] = TopicAdjustment('雨', false, until);
    final profile = HomeInterests()..memory = memory;
    final works = [
      for (var i = 1; i <= 6; i++)
        _artwork(i)
          ..isBookmarked = i == 4
          ..user.id = i
          ..tags = [
            if (i != 6) Tags(name: '夜', translatedName: '夜景'),
            if (i == 3) Tags(name: '屏蔽'),
            if (i == 5) Tags(name: '雨'),
          ],
    ];
    expect(profile.rank(works, {}, 6).map((w) => w.id), [6, 5]);
    expect(profile.rank(works, {9}, 1).single.id, 6);
    final reserve = <Illusts>[];
    profile.rank(works, {}, 1, reserve: reserve);
    expect(reserve, isEmpty);
  });

  test(
    'exploration budget crosses pages and comparison counts actual card saves',
    () {
      final memory = FeedMemory(3703)..exploration = 25;
      final profile = HomeInterests()..memory = memory;
      final comparison = FeedComparison();
      final works = [
        for (var i = 0; i < 8; i++)
          _artwork(i + 1)
            ..isBookmarked = false
            ..tags = [Tags(name: i.isEven ? 'GBC' : 'ガルクラ'), Tags(name: '漫画')],
      ];
      final first = profile.rank(works, {}, 3);
      comparison.record(first, profile, {1: 100});
      final next = profile.rank(works, first.map((w) => w.id).toSet(), 5);
      comparison.record(next, profile, {});
      expect(comparison.current, (
        count: 8,
        adjacent: 7,
        repeats: 1,
        topics: 1,
        saves: 0,
        exploration: 2,
      ));
      first.first.isBookmarked = true;
      expect(comparison.current.saves, 1);
      first.first.isBookmarked = false;
      expect(comparison.current.saves, 0);
      comparison.start();
      expect(comparison.previous!.count, 8);
      expect(comparison.current.count, 0);
      comparison.record(
        [for (var i = 0; i < 120; i++) _artwork(i)],
        profile,
        {},
      );
      expect(comparison.current.count, 100);
      comparison.start(reset: true);
      expect(comparison.previous, isNull);
      for (var percent = 0; percent <= 50; percent += 5) {
        memory.exploration = percent;
        expect([
          for (var i = 1; i <= 100; i++)
            if (memory.exploreAt(i)) i,
        ], hasLength(percent));
      }
    },
  );

  test('v36 feedback upgrades in place and temporary settings stay private to the account', () async {
    await Prefer.init();
    await Prefer.setString(
      'feed_memory_3704',
      jsonEncode({
        'hidden': [83],
        'liked': ['海'],
        'style': 'focus',
        'useRecent': false,
      }),
    );
    final memory = FeedMemory(3704);
    expect(memory.exploration, isNull);
    expect(memory.exploreAt(12), isTrue);
    expect(memory.temporary, isEmpty);
    memory.exploration = 0;
    final now = DateTime.now();
    memory.temporary['海'] = TopicAdjustment(
      '海',
      false,
      now.add(const Duration(days: 1)),
    );
    memory.temporary['星'] = TopicAdjustment(
      '星',
      true,
      now.subtract(const Duration(days: 1)),
    );
    await memory.save();
    final restored = FeedMemory(3704);
    expect(restored.temporary.keys, ['海']);
    expect(restored.temporary['海']!.more, isFalse);
    expect(restored.exploration, 0);
    expect(restored.styleLabel, '探索 0%');
    expect(restored.hidden, {83});
    expect(restored.liked, {'海'});
    expect(restored.useRecent, isFalse);
    expect(FeedMemory(3705).temporary, isEmpty);
    await restored.reset();
    expect(FeedMemory(3704).temporary, isEmpty);
    expect(FeedMemory(3704).exploration, 0);
  });

  testWidgets(
    'temporary preference editor stages, cancels, applies and removes',
    (tester) async {
      final memory = FeedMemory(3706);
      await tester.pumpWidget(
        _navigationApp(
          pixez_ui.Scaffold(
            body: pixez_ui.Builder(
              builder: (context) => pixez_ui.TextButton(
                onPressed: () => pixez_ui.showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => FeedPreferences(
                    memory: memory,
                    resolve: tagKey,
                    comparison: FeedComparison(),
                  ),
                ),
                child: const pixez_ui.Text('open'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      for (final cancel in [true, false]) {
        await tap('open');
        await tap('自定义');
        await tap('临时偏好');
        await tester.enterText(find.byType(pixez_ui.TextField), 'GBC');
        await tester.pumpAndSettle();
        await tap('少看');
        await tap('7 天');
        await tap('确定');
        expect(memory.temporary, isEmpty);
        await tap(cancel ? '取消' : '应用并刷新');
        expect(memory.temporary.isEmpty, cancel);
        expect(memory.exploration == null, cancel);
      }
      expect(memory.temporary[tagKey('ガルクラ')]!.more, isFalse);
      await tap('open');
      await tap('均衡');
      await tester.ensureVisible(find.byTooltip('取消临时偏好'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('取消临时偏好'));
      await tester.pumpAndSettle();
      await tap('推荐对比');
      expect(find.text('卡片已收藏'), findsOneWidget);
      await tap('应用并刷新');
      expect(memory.temporary, isEmpty);
      expect(memory.exploration, isNull);
    },
  );

  test('discovery interval changes ranking without duplicating candidates', () {
    final memory = FeedMemory(838);
    final profile = HomeInterests(topics: TagQuery.parse('GBC'))
      ..memory = memory;
    final works = [
      for (var i = 1; i <= 6; i++)
        _artwork(i)
          ..isBookmarked = false
          ..tags = [Tags(name: i == 1 ? '冬天' : 'GBC')],
    ];
    for (final item in works) {
      item.user.id = item.id;
    }
    expect(profile.rank(works, {}, 3).map((w) => w.id), [2, 3, 4]);
    memory.style = FeedStyle.explore;
    expect(profile.rank(works, {}, 3).map((w) => w.id), [2, 3, 1]);
    memory.style = FeedStyle.focus;
    expect(profile.rank(works, {}, 3).map((w) => w.id), [2, 3, 4]);
  });

  test('fresh feed and muted aliases never backfill excluded candidates', () {
    final memory = FeedMemory(839)
      ..fresh = true
      ..remember([1]);
    memory.mutedTags.add(tagKey('gbc'));
    final profile = HomeInterests()
      ..memory = memory
      ..add([(id: 2, author: 8, tags: <String>[])], bookmarks: false);
    final works = [
      for (var i = 1; i <= 5; i++)
        _artwork(i)
          ..isBookmarked = false
          ..tags = [
            Tags(
              name: i == 3 ? 'ガルクラ' : '冬天',
              translatedName: i == 4 ? 'Girls Band Cry' : null,
            ),
          ],
    ];
    expect(profile.rank(works, {}, 5), [works.last]);
    expect(profile.rank(works, {5}, 5), isEmpty);
    memory.fresh = false;
    expect(
      profile.rank(works, {}, 5).map((w) => w.id),
      unorderedEquals([1, 2, 5]),
    );
  });

  test('feedback survives restart and restores only selected IDs', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    await Prefer.setString(
      'feed_memory_3101',
      jsonEncode({
        'hidden': [11],
        'less': [12],
      }),
    );
    final memory = FeedMemory(3101);
    final art = _artwork(21)
      ..user.id = 31
      ..user.name = '画师甲';
    memory
      ..hide(art)
      ..reduce(art)
      ..remember([11, 21])
      ..liked.add('sea');
    await memory.save();
    final restored = FeedMemory(3101);
    expect(restored.hiddenTitles[21], 'Artwork 21');
    expect(restored.authorNames[31], '画师甲');
    expect(FeedMemory(3102).hiddenTitles, isEmpty);
    restored
      ..restoreWork(21)
      ..restoreAuthor(31);
    await restored.save();
    final after = FeedMemory(3101);
    expect(after.hidden, {11});
    expect(after.less, {12});
    expect(after.seen.keys, [11]);
    expect(after.hiddenTitles, isEmpty);
    expect(after.authorNames, isEmpty);
    expect(after.liked, {'sea'});
    await memory.reset();
    expect(FeedMemory(3101).authorNames, isEmpty);
    expect(FeedMemory(3101).hiddenTitles, isEmpty);
  });

  testWidgets(
    'feedback selection filters names and IDs and commits only on apply',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await Prefer.init();
      final memory = FeedMemory(3103)
        ..hide(_artwork(55)..title = 'Winter')
        ..hidden.add(73);
      await tester.pumpWidget(
        _navigationApp(
          pixez_ui.Scaffold(
            body: pixez_ui.Builder(
              builder: (context) => pixez_ui.TextButton(
                onPressed: () => pixez_ui.showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      FeedPreferences(memory: memory, resolve: tagKey),
                ),
                child: const pixez_ui.Text('open'),
              ),
            ),
          ),
        ),
      );
      for (final cancel in [true, false]) {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('已隐藏的作品'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('已隐藏的作品'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(pixez_ui.TextField), 'win');
        await tester.pumpAndSettle();
        expect(find.text('ID 73'), findsNothing);
        await tester.tap(find.text('Winter'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(pixez_ui.TextField), '73');
        await tester.pumpAndSettle();
        expect(find.text('ID 73'), findsOneWidget);
        await tester.tap(find.text('选好（1）'));
        await tester.pumpAndSettle();
        expect(memory.hidden, {55, 73});
        await tester.tap(find.text(cancel ? '取消' : '应用并刷新'));
        await tester.pumpAndSettle();
        expect(memory.hidden, cancel ? {55, 73} : {73});
      }
    },
  );

  test('author exact and prefix matches lead and @ favors handles', () async {
    final store = BookmarkLibraryStore(3104);
    Illusts author(int id, String name, String account) => _artwork(310400 + id)
      ..user.id = id
      ..user.name = name
      ..user.account = account;
    await store.savePage(
      visibility: BookmarkVisibility.public,
      requestedUrl: null,
      nextUrl: null,
      artworks: [
        author(1, 'a_mizu', 'aaa'),
        author(2, 'MiZu', 'bbb'),
        author(3, 'Z', 'mizu'),
        author(4, 'MizuArt', 'ccc'),
        author(5, 'B', 'mizu_art'),
      ],
    );
    expect((await store.searchAuthors('mizu')).map((a) => a.id), [
      2,
      3,
      4,
      5,
      1,
    ]);
    expect((await store.searchAuthors('@MIZU')).map((a) => a.id), [
      3,
      2,
      5,
      4,
      1,
    ]);
  });

  testWidgets('feed settings persist per account and support cancellation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await Prefer.init();
    final memory = FeedMemory(840);
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: pixez_ui.Builder(
            builder: (context) => pixez_ui.TextButton(
              onPressed: () => pixez_ui.showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                builder: (_) =>
                    FeedPreferences(memory: memory, resolve: tagKey),
              ),
              child: const pixez_ui.Text('open'),
            ),
          ),
        ),
      ),
    );
    for (final cancel in [true, false]) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('多探索'));
      await tester.tap(find.text('优先看新面孔'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(cancel ? '取消' : '应用并刷新'));
      await tester.pumpAndSettle();
      expect(memory.style, cancel ? FeedStyle.balanced : FeedStyle.explore);
      expect(memory.fresh, !cancel);
    }
    memory.mutedTags.add(tagKey('gbc'));
    await memory.save();
    expect(FeedMemory(840).mutedTags, contains(tagKey('ガルクラ')));
    expect(FeedMemory(840).style, FeedStyle.explore);
    expect(FeedMemory(841).fresh, isFalse);
    await memory.reset();
    expect(FeedMemory(840).mutedTags, isEmpty);
  });

  testWidgets('speed saves, cancels, resets and changes real vertical drags', (
    tester,
  ) async {
    await Prefer.init();
    await tester.pumpWidget(
      _navigationApp(const pixez_ui.Scaffold(body: SpeedSetting())),
    );
    for (final cancel in [true, false]) {
      await tester.tap(find.text('上下滑动速度'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2.0×'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(cancel ? '取消' : '保存'));
      await tester.pumpAndSettle();
      expect(VerticalSpeed.current, cancel ? 1 : 2);
    }
    final controller = pixez_ui.ScrollController(initialScrollOffset: 500);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: EasyRefresh.builder(
            onRefresh: () async {},
            childBuilder: (_, physics) => pixez_ui.ListView.builder(
              controller: controller,
              physics: VerticalSpeed(parent: physics),
              itemExtent: 50,
              itemCount: 200,
              itemBuilder: (_, i) => pixez_ui.Text('row $i'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(const pixez_ui.Offset(200, 400));
    await finger.moveBy(const pixez_ui.Offset(0, -50));
    await tester.pump();
    final origin = controller.offset;
    await finger.moveBy(const pixez_ui.Offset(0, -60));
    await tester.pump();
    expect(controller.offset - origin, closeTo(120, 0.1));
    await finger.moveBy(const pixez_ui.Offset(0, 40));
    await tester.pump();
    expect(controller.offset - origin, closeTo(40, 0.1));
    await finger.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _navigationApp(const pixez_ui.Scaffold(body: SpeedSetting())),
    );
    await tester.tap(find.text('上下滑动速度'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(VerticalSpeed.current, 1);
  });

  test('speed keeps edge pull and horizontal distance unchanged', () {
    pixez_ui.FixedScrollMetrics metrics(
      double pixels,
      pixez_ui.AxisDirection axis,
    ) => pixez_ui.FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 600,
      pixels: pixels,
      viewportDimension: 200,
      axisDirection: axis,
      devicePixelRatio: 1,
    );
    const physics = VerticalSpeed(preview: 3);
    expect(
      physics.applyPhysicsToUserOffset(
        metrics(0, pixez_ui.AxisDirection.down),
        30,
      ),
      30,
    );
    expect(
      physics.applyPhysicsToUserOffset(
        metrics(500, pixez_ui.AxisDirection.right),
        30,
      ),
      30,
    );
    expect(
      physics.applyPhysicsToUserOffset(
        metrics(600, pixez_ui.AxisDirection.down),
        -30,
      ),
      -30,
    );
    expect(
      const VerticalSpeed(preview: .5).applyPhysicsToUserOffset(
        metrics(300, pixez_ui.AxisDirection.down),
        -30,
      ),
      -15,
    );
  });

  test('profile separates and merges aliases and respects recent switch', () {
    final memory = FeedMemory(1919);
    final profile = HomeInterests()
      ..memory = memory
      ..add([
        (id: 1, author: 10, tags: ['GBC', 'ガルクラ', '漫画']),
      ], bookmarks: true)
      ..add([
        (id: 2, author: 20, tags: ['夜景']),
      ], bookmarks: false);
    expect(profile.bookmarkTopics, ['GBC']);
    expect(profile.viewedTopics, ['夜景']);
    final a = _artwork(31)
      ..isBookmarked = false
      ..tags = [Tags(name: '海')];
    final b = _artwork(32)
      ..isBookmarked = false
      ..tags = [Tags(name: '夜景')];
    expect(profile.rank([a, b], {}, 1), [b]);
    memory.useRecent = false;
    expect(profile.rank([a, b], {}, 1), [a]);
    memory.mutedTags.add(tagKey('夜景'));
    expect(profile.rank([a, b], {}, 2), [a]);
  });

  test('similarly rated results rotate topics across authors', () {
    final profile = HomeInterests();
    final works = [
      for (var i = 0; i < 3; i++)
        _artwork(100 + i)
          ..isBookmarked = false
          ..user.id = i
          ..tags = [
            Tags(name: ['gbc', 'ガルクラ', '夜景'][i]),
          ],
    ];
    expect(profile.rank(works, {}, 3).map((w) => w.id), [100, 102, 101]);
  });

  testWidgets('tag picker groups aliases and saves only explicit choices', (
    tester,
  ) async {
    final memory = FeedMemory(842);
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: pixez_ui.Builder(
            builder: (context) => pixez_ui.TextButton(
              onPressed: () => pixez_ui.showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                builder: (_) => FeedPreferences(
                  memory: memory,
                  resolve: tagKey,
                  tags: const ['gbc', 'ガルクラ', '夜景'],
                ),
              ),
              child: const pixez_ui.Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('默认'), findsNWidgets(2));
    await tester.tap(find.text('默认').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('不推荐').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存偏好'));
    await tester.pumpAndSettle();
    expect(memory.mutedTags, {tagKey('gbc')});
    expect(memory.liked, isEmpty);
  });

  test(
    'smart tags match exact concepts, translations, initials and updated index',
    () async {
      final store = BookmarkLibraryStore(808);
      final labels = [
        'GBC',
        'gbc',
        'Girlsbandcry',
        'girlsbandcry',
        'Girls Band Cry',
        'ＧＢＣ',
        'Girls_Band_Cry',
        'ガールズバンドクライ',
        '少女乐队的呐喊',
        'ガルクラ',
        'GBCextra',
        'Alpha Beta Cosmos',
        'abc',
      ];
      final works = [
        for (final (i, name) in labels.indexed)
          _artwork(100 + i)..tags = [Tags(name: name)],
      ];
      works.first.tags.addAll([Tags(name: '夜景'), Tags(name: 'GirlsBandCry')]);
      works.add(
        _artwork(120)
          ..tags = [Tags(name: '新表記', translatedName: 'Girls Band Cry')],
      );
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: works,
      );
      final id = await store.createFolder('乐队', rule: TagQuery.parse('gbc'));
      expect(await store.folderArtworkIds(id), [
        for (var i = 100; i < 110; i++) i,
        120,
      ]);
      expect(await store.searchArtworkIds('夜景', folderId: id), [100]);
      await store.prependArtworks(BookmarkVisibility.private, [
        _artwork(199)..tags = [Tags(name: 'GBC')],
      ]);
      expect(await store.folderArtworkIds(id), contains(199));
      await store.updateSmartFolder(id, '夜', TagQuery.parse('gbc 夜景'));
      expect(await store.folderArtworkIds(id), [100]);
      await store.updateSmartFolder(id, '合集', TagQuery.parse('abc OR 夜景'));
      expect(await store.folderArtworkIds(id), [100, 111, 112]);
      final backup = jsonDecode(await store.exportBackup());
      expect(backup['folders'][0]['rule'], 'abc OR 夜景');
      expect(await BookmarkLibraryStore(809).folderArtworkIds(id), isEmpty);
      expect(
        inferInitials(['Alpha Beta Cosmos', 'Another Big Castle']),
        isEmpty,
      );
    },
  );

  test(
    'full library profile, cross-refresh penalty and negative feedback',
    () async {
      final store = BookmarkLibraryStore(810);
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          for (var i = 1; i <= 420; i++)
            _artwork(i)..tags = [Tags(name: i == 420 ? 'gbc' : '冬天')],
        ],
      );
      final profile = buildLongTerm(await store.recommendationRows());
      expect(profile.saved(420), isTrue);
      final feed = HomeInterests()..history = profile;
      final a = _artwork(901)
        ..isBookmarked = false
        ..tags = [Tags(name: 'ガルクラ')];
      final b = _artwork(902)
        ..isBookmarked = false
        ..tags = [Tags(name: '无关')];
      expect(feed.rank([b, a], {}, 2).first, a);
      final memory = FeedMemory(810)..remember([901]);
      feed.memory = memory;
      expect(feed.rank([b, a], {}, 2).first, b);
      memory.hidden.add(901);
      expect(feed.rank([a, b], {}, 2), [b]);
    },
  );

  test(
    'translated labels connect other works even when translations are missing',
    () async {
      final store = BookmarkLibraryStore(811);
      await store.prependArtworks(BookmarkVisibility.public, [
        _artwork(1)
          ..tags = [Tags(name: '空色の音', translatedName: 'Sky Blue Sound')],
        _artwork(2)..tags = [Tags(name: '空色の音')],
        _artwork(3)..tags = [Tags(name: 'skybluesound')],
        _artwork(4)..tags = [Tags(name: 'SBS')],
        _artwork(5)..tags = [Tags(name: '音')],
      ]);
      final folder = await store.createFolder('空', rule: TagQuery.parse('sbs'));
      expect(await store.folderArtworkIds(folder), [1, 2, 3, 4]);
      await store.updateSmartFolder(folder, '空', TagQuery.parse('空色の音'));
      expect(await store.folderArtworkIds(folder), [1, 2, 3, 4]);
    },
  );

  test('depth stops at ten pages or immediately after changed query', () async {
    final first = Recommend(illusts: [_artwork(1)], nextUrl: '2');
    var calls = 0;
    Future<Recommend> next(String cursor) async {
      calls++;
      final id = int.parse(cursor);
      return Recommend(illusts: [_artwork(id)], nextUrl: (id + 1).toString());
    }

    final results = await searchWindow(first, next, pages: 10);
    expect(results.illusts.length, 10);
    expect(results.nextUrl, '11');
    expect(calls, 9);
    calls = 0;
    final changed = await searchWindow(
      first,
      next,
      pages: 10,
      active: () => calls < 2,
    );
    expect(changed.nextUrl, '4');
    expect(calls, 2);
  });

  test('personal search keeps coverage and exactness before preferences', () {
    final memory = FeedMemory(2020)..liked.add('forest');
    final profile = HomeInterests()..memory = memory;
    final works = [
      for (final item in ['sky', 'forest', 'sea'])
        _artwork(item.length)
          ..isBookmarked = false
          ..tags = [Tags(name: 'cat'), Tags(name: item)],
    ];
    final partial = _artwork(77)
      ..isBookmarked = false
      ..tags = [Tags(name: 'catgirl'), Tags(name: 'forest')];
    final ranked = orderSearchPage(
      [partial, ...works],
      'cat',
      SearchOrder.personal,
      affinity: profile.searchAffinity,
    );
    expect(ranked.first, works[1]);
    expect(ranked.last, partial);
    expect(
      orderSearchPage(
        works,
        'cat',
        SearchOrder.original,
        affinity: profile.searchAffinity,
      ),
      works,
    );
  });

  test(
    'alias changes propagate to folders, local and remote search and profiles',
    () async {
      final store = BookmarkLibraryStore(2021);
      await store.prependArtworks(BookmarkVisibility.public, [
        _artwork(11)..tags = [Tags(name: '星空乐队')],
        _artwork(12)..tags = [Tags(name: '星空バンド')],
        _artwork(13)..tags = [Tags(name: 'SBextra')],
      ]);
      final folder = await store.createFolder('星', rule: TagQuery.parse('SB'));
      expect(await store.folderArtworkIds(folder), isEmpty);
      await store.dictionary();
      await store.saveAliases([
        ['星空乐队', '星空バンド', 'SB'],
      ]);
      final lex = await store.dictionary();
      expect(lex.resolve('sb'), lex.resolve('星空バンド'));
      expect(TagQuery.parse('SB').remote(lex), contains('星空バンド'));
      expect(await store.folderArtworkIds(folder), unorderedEquals([11, 12]));
      expect(await store.searchArtworkIds('sb'), unorderedEquals([11, 12]));
      expect(await store.suggestTags('sb'), contains('星空乐队'));
      final profile = await HomeRecommendations.longTerm(store);
      expect(profile.concept('sb'), profile.concept('星空乐队'));
      final backup = jsonDecode(await store.exportBackup());
      final target = BookmarkLibraryStore(2022);
      expect(await target.customAliases(), isEmpty);
      await target.importBackup(_legacyCopy(backup, 2022));
      expect(await target.customAliases(), await store.customAliases());
      await target.saveAliases([
        ['Other', 'SB'],
      ]);
      await target.importBackup(_legacyCopy(backup, 2022));
      expect((await target.customAliases()).single.first, 'Other');
      await expectLater(
        store.saveAliases([
          ['one', 'SB'],
          ['two', 'sb'],
        ]),
        throwsFormatException,
      );
      await store.saveAliases([]);
      expect(await store.folderArtworkIds(folder), isEmpty);
      expect((await store.dictionary()).resolve('SB'), 'sb');
    },
  );

  testWidgets('dictionary editor saves a group and filters it by alias', (
    tester,
  ) async {
    final library = BookmarkLibraryStore(2023);
    await tester.runAsync(() async {
      await tester.pumpWidget(_navigationApp(AliasPage(library: library)));
      await _waitFor(tester, find.text('新建别名组'));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建别名组'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(pixez_ui.TextFormField),
      '星空乐队,StarryBand',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('保存'));
      await _waitFor(tester, find.text('星空乐队'));
    });
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(pixez_ui.TextField), 'star');
    await tester.pump();
    expect(find.text('星空乐队'), findsOneWidget);
    await tester.enterText(find.byType(pixez_ui.TextField), 'other');
    await tester.pump();
    expect(find.text('没有匹配的别名'), findsOneWidget);
  });

  test(
    'search windows combine three pages, deduplicate, and preserve retry cursor',
    () async {
      final first = Recommend(illusts: [_artwork(1)], nextUrl: '2');
      final combined = await searchWindow(first, (cursor) async {
        final n = int.parse(cursor);
        return Recommend(
          illusts: [_artwork(n - 1), _artwork(n)..totalBookmarks = n * 500],
          nextUrl: (n + 1).toString(),
        );
      });
      expect(combined.nextUrl, '4');
      expect(combined.illusts.map((i) => i.id), [1, 2, 3]);
      expect(
        orderSearchPage(combined.illusts, 'a', SearchOrder.bookmarks).first.id,
        3,
      );
      final retry = await searchWindow(
        first,
        (_) async => throw StateError('offline'),
      );
      expect(retry.nextUrl, '2');
      expect(retry.illusts.single.id, 1);
      final loop = await searchWindow(first, (_) async => first);
      expect(loop.nextUrl, isNull);
    },
  );

  testWidgets('choose multiple suggestions then combine with a second group', (
    tester,
  ) async {
    TagQuery? result;
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: CombineTagsButton(
            local: true,
            initial: TagQuery.parse(''),
            apply: (v) => result = v,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('组合标签'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分组选择'));
    await tester.pumpAndSettle();
    Future<void> pick(String word) async {
      await tester.enterText(find.byType(pixez_ui.TextField).last, word);
      await tester.pump();
      await tester.tap(find.widgetWithText(pixez_ui.FilterChip, word).first);
      await tester.pumpAndSettle();
    }

    await pick('夜景');
    await pick('星空');
    await tester.tap(find.byTooltip('添加一组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部匹配 AND'));
    await tester.pumpAndSettle();
    await pick('吉他');
    await tester.tap(find.text('应用分组'));
    await tester.pumpAndSettle();
    expect(result?.display, '[夜景 OR 星空] AND [吉他]');
  });

  test(
    'expanded suggestions and grouped tag search keep scope and exact matching',
    () async {
      final store = BookmarkLibraryStore(22802);
      await store.prependArtworks(BookmarkVisibility.public, [
        for (var i = 1; i <= 70; i++) _artwork(i)..tags = [Tags(name: '星空$i')],
      ]);
      expect(await store.suggestTags('星空'), hasLength(8));
      expect(await store.suggestTags('星空', limit: 60), hasLength(60));
      final rule = TagQuery.grouped([
        ['星空1', '星空2'],
        ['星空3'],
      ]);
      expect(await store.searchArtworkIds(rule.display), [1, 2, 3]);
      final folder = await store.createFolder('A');
      await store.addToFolder(folder, [1, 2, 50]);
      expect(await store.searchArtworkIds(rule.display, folderId: folder), [
        1,
        2,
      ]);
      expect(
        await store.searchArtworkIds(rule.display, folderId: unfiledFolder),
        [3],
      );
      final smart = await store.createFolder('B', rule: rule);
      final backup = jsonDecode(await store.exportBackup());
      final other = BookmarkLibraryStore(22803);
      await other.importBackup(_legacyCopy(backup, 22803));
      expect((await other.smartRules())[smart], rule.display);
    },
  );

  test(
    'preview matches saved rules, aliases and scope across visibility',
    () async {
      final db = BookmarkLibraryStore(2401);
      await db.prependArtworks(BookmarkVisibility.public, [
        _artwork(1)..tags = [Tags(name: 'ガルクラ'), Tags(name: '吉他')],
        _artwork(2)..tags = [Tags(name: 'GBC')],
        _artwork(3)..tags = [Tags(name: '吉他'), Tags(name: '夜景')],
      ]);
      await db.prependArtworks(BookmarkVisibility.private, [
        _artwork(2)..tags = [Tags(name: '吉他')],
        _artwork(4)..tags = [Tags(name: '夜景')],
      ]);
      final folder = await db.createFolder('测试');
      await db.addToFolder(folder, [3, 1]);
      for (final scope in [null, folder, unfiledFolder]) {
        final preview = await db.previewIndex(folderId: scope);
        for (final word in [
          '[gbc OR 夜景] AND [吉他]',
          '[夜景] OR [GBC] -吉他',
          '[吉他 OR 夜景] +gbc',
          '[星空]',
        ]) {
          expect(
            preview.match(TagQuery.parse(word)),
            await db.searchArtworkIds(word, folderId: scope),
          );
        }
        expect(
          preview.match(TagQuery.parse('[gbc] AND [吉他]')),
          isNot(contains(2)),
        );
      }
    },
  );

  testWidgets('preview follows rapid edits and opens without saving', (
    tester,
  ) async {
    final db = BookmarkLibraryStore(2402);
    await tester.runAsync(() async {
      await db.prependArtworks(BookmarkVisibility.public, [
        _artwork(81)
          ..isMuted = true
          ..tags = [Tags(name: '星空')],
      ]);
      Future<void> show(String text) async {
        await tester.pumpWidget(
          _navigationApp(
            pixez_ui.Scaffold(
              body: TagMatchPreview(library: db, rule: TagQuery.parse(text)),
            ),
          ),
        );
      }

      await show('[雨]');
      await show('[星空]');
      await _waitFor(tester, find.text('匹配 1 件收藏'));
      await tester.tap(find.text('预览作品'));
      await _waitFor(tester, find.text('ID 81'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      await show('[雨]');
      await _waitFor(tester, find.text('已索引收藏中暂无匹配'));
      expect(await db.folders(), isEmpty);
    });
  });

  test(
    'unseen works take priority over repeated topics even for a single author',
    () {
      final memory = FeedMemory(2500)..remember([1]);
      final profile = HomeInterests(topics: TagQuery.parse('gbc'))
        ..memory = memory;
      final works = [
        for (var i = 1; i <= 14; i++)
          _artwork(i)
            ..isBookmarked = false
            ..tags = [Tags(name: i == 1 ? 'gbc' : '夜景')],
      ];
      works.first.user.id = 432;
      expect(profile.rank(works, {}, 13).map((w) => w.id), isNot(contains(1)));
      expect(profile.rank(works, {}, 14).last.id, 1);
      memory.fresh = true;
      expect(profile.rank(works, {}, 14), hasLength(13));
    },
  );

  test(
    'tag suggestions count unique works within scope and honor exact matches',
    () async {
      final store = BookmarkLibraryStore(2501);
      final works = [
        for (var i = 1; i <= 7; i++)
          _artwork(i)
            ..tags = [
              Tags(
                name: i == 1
                    ? '星'
                    : i < 4
                    ? '星空'
                    : '星空摄影',
              ),
            ],
      ];
      await store.prependArtworks(BookmarkVisibility.public, works);
      await store.prependArtworks(BookmarkVisibility.private, [
        works[1],
        works[2],
      ]);
      expect(await store.suggestTags('星'), ['星', '星空摄影', '星空']);
      final id = await store.createFolder('测试');
      await store.addToFolder(id, [2, 3, 4]);
      expect(await store.suggestTags('星', folderId: id), ['星空', '星空摄影']);
    },
  );

  testWidgets('saved rules are scoped, restorable and removable', (
    tester,
  ) async {
    const word = '[星 OR 月] AND [夜] +海 -雨';
    String? applied;
    Future<void> show(String viewer, bool local) async {
      await tester.pumpWidget(
        _navigationApp(
          pixez_ui.Scaffold(
            body: SavedTagBar(
              viewer: viewer,
              local: local,
              rule: TagQuery.parse(word),
              apply: (v) => applied = v.display,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show('2501', true);
    await tester.tap(find.text('保存条件'));
    await tester.pumpAndSettle();
    expect(find.text('已保存'), findsOneWidget);
    await show('2501', false);
    expect(find.text('常用条件 (0)'), findsOneWidget);
    await show('2502', true);
    expect(find.text('常用条件 (0)'), findsOneWidget);
    await show('2501', true);
    await tester.tap(find.text('常用条件 (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(word));
    await tester.pumpAndSettle();
    expect(applied, word);
    await tester.tap(find.text('常用条件 (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移除常用条件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(find.text('常用条件 (0)'), findsOneWidget);
  });

  test(
    'discovery merges aliases, avoids duplicate smart rules and prioritizes rare tags',
    () async {
      final db = BookmarkLibraryStore(2601);
      final seed = _artwork(1)
        ..tags = [Tags(name: 'GBC'), Tags(name: '蓝天'), Tags(name: '漫画')];
      await db.prependArtworks(BookmarkVisibility.public, [
        seed,
        _artwork(2)..tags = [Tags(name: 'ガルクラ')],
        _artwork(3)..tags = [Tags(name: '漫画')],
        for (int i = 4; i < 9; i++) _artwork(i)..tags = [Tags(name: '蓝天')],
      ]);
      await db.prependArtworks(BookmarkVisibility.private, [
        seed,
        _artwork(9)..tags = [Tags(name: 'GirlsBandCry'), Tags(name: '蓝天')],
      ]);
      final d = await db.discover();
      expect(d.folders.map((f) => f.count), [7, 3]);
      final matches = await db.discover(source: 1);
      final ids = matches.similar;
      expect(matches.shared.length, 2);
      expect(matches.matchingSimilar({}, multiple: true), [9]);
      expect(matches.matchingSimilar(matches.shared.keys.toSet()), [9]);
      expect(matches.matchingSimilar({'蓝天'}), [9, 8, 7, 6, 5, 4]);
      expect(matches.matchingSimilar({'未知'}), isEmpty);
      expect(matches.matchingSimilar({}), ids);
      expect(ids.take(2), [9, 2]);
      expect(ids, hasLength(7));
      expect(ids, isNot(contains(1)));
      expect(ids, isNot(contains(3)));
      expect((await db.discover(source: 999)).similar, isEmpty);
      await db.createFolder('乐队', rule: TagQuery.parse('gbc'));
      expect((await db.discover()).folders.single.tag, '蓝天');
      expect((await BookmarkLibraryStore(2602).discover()).folders, isEmpty);
    },
  );

  test(
    'local snapshots rotate, deduplicate writes, and merge without replacing newer folders',
    () async {
      final db = BookmarkLibraryStore(2610);
      await db.saveSnapshot();
      expect(await db.snapshots(), isEmpty);
      final id = await db.createFolder('test');
      for (var i = 1; i <= 9; i++) {
        await db.addToFolder(id, [i]);
        await db.saveSnapshot();
      }
      final times = await db.snapshots();
      expect(times, hasLength(7));
      await Future.wait([db.saveSnapshot(), db.saveSnapshot()]);
      expect(await db.snapshots(), times);
      final copy = await db.readSnapshot(times.last);
      expect((jsonDecode(copy)['folders'][0]['artworkIds'] as List), [1, 2, 3]);
      final other = BookmarkLibraryStore(2611);
      expect(await other.snapshots(), isEmpty);
      expect(() => other.previewBackup(copy), throwsFormatException);
      await db.removeFromFolder(id, [1]);
      await db.addToFolder(id, [12]);
      await db.importBackup(copy);
      expect(await db.folderArtworkIds(id), containsAll([1, 9, 12]));
    },
  );

  test('group rules round trip and keep alternatives together', () async {
    final store = BookmarkLibraryStore(22801);
    final works = [
      _artwork(1)..tags = [Tags(name: 'ガルクラ'), Tags(name: '吉他')],
      _artwork(2)..tags = [Tags(name: '孤独摇滚'), Tags(name: '夜景')],
      _artwork(3)..tags = [Tags(name: 'GBC')],
      _artwork(4)..tags = [Tags(name: '吉他')],
    ];
    await store.prependArtworks(BookmarkVisibility.public, works);
    final groups = [
      ['gbc', '孤独摇滚'],
      ['吉他', '夜景'],
    ];
    final q = TagQuery.grouped(groups);
    expect(TagQuery.parse(q.display).mode, TagMode.any);
    final folder = await store.createFolder('多组', rule: q);
    expect(await store.folderArtworkIds(folder), [1, 2, 3, 4]);
    final all = TagQuery.grouped(groups, mode: TagMode.all);
    expect(TagQuery.parse(all.display).groups, groups);
    await store.updateSmartFolder(folder, '交集', all);
    expect(await store.folderArtworkIds(folder), [1, 2]);
    expect(await store.searchArtworkIds(all.display), [1, 2]);
    expect(
      orderSearchPage(
        works,
        all.display,
        SearchOrder.original,
      ).map((w) => w.id),
      [1, 2],
    );
    expect(all.pixiv, contains(' ) ( 吉他 OR 夜景 )'));
    expect(works.where((w) => all.matches(w)).map((w) => w.id), [1, 2]);
    expect(
      TagQuery.parse('[花(春) OR 海] AND [夏] +雨 -云').display,
      '[花(春) OR 海] AND [夏] +雨 -云',
    );
  });

  test('v36 exact tags stay scoped across search, preview and saved rules', () async {
    final db = BookmarkLibraryStore(3601);
    final works = [
      _artwork(1)..tags = [Tags(name: 'gbc'), Tags(name: '雨')],
      _artwork(2)..tags = [Tags(name: 'ガールズバンドクライ'), Tags(name: '雨')],
      _artwork(3)..tags = [Tags(name: '楽隊', translatedName: 'GBC'), Tags(name: '雨')],
      _artwork(4)..tags = [Tags(name: 'GBCextra'), Tags(name: '雨')],
      _artwork(5)..tags = [Tags(name: 'GBC'), Tags(name: '雨'), Tags(name: '漫画')],
      _artwork(6)..tags = [Tags(name: 'GBC')],
    ];
    await db.prependArtworks(BookmarkVisibility.public, works);
    final preview = await db.previewIndex();
    for (final label in ['GBC', 'Girls Band Cry', 'ガールズバンドクライ']) {
      expect(preview.match(TagQuery.parse(label)), [1, 2, 3, 5, 6]);
      expect(await db.searchArtworkIds(label), [1, 2, 3, 5, 6]);
    }
    for (final rule in ['=GBC +雨 -漫画', '[=GBC OR 星] AND [雨] -漫画']) {
      final query = TagQuery.parse(rule);
      expect(query.pixiv, isNot(contains('=')));
      expect(query.pixiv, isNot(contains('ガルクラ')));
      expect(preview.match(query), [1, 3]);
      expect(preview.reason(query, works[2]), contains('译名 GBC'));
      expect(await db.searchArtworkIds(rule), [1, 3]);
      final folder = await db.createFolder(rule, rule: query);
      expect(await db.folderArtworkIds(folder), [1, 3]);
      expect(orderSearchPage(works, rule, SearchOrder.original).map((w) => w.id), [1, 3]);
      expect(works.where(query.matches).map((w) => w.id), [1, 3]);
    }
    expect(await db.searchArtworkIds('雨 -=GBC'), [2, 4]);
    expect(preview.match(TagQuery.parse('[雨] -=GBC')), [2, 4]);
    expect(TagQuery.parse('=GBC =ガルクラ').terms, hasLength(2));
    final file = await db.exportBackup();
    expect((await db.reviewBackup(file)).hasAdditions, isFalse);
  });

  test('literal tags bypass account aliases and titles after restore', () async {
    final db = BookmarkLibraryStore(3602);
    await db.saveAliases([['星空', '夜空']]);
    await db.prependArtworks(BookmarkVisibility.public, [
      _artwork(1)..tags = [Tags(name: '星空')],
      _artwork(2)..tags = [Tags(name: '夜空')],
      _artwork(3)..title = '星空',
    ]);
    expect(await db.searchArtworkIds('星空'), [1, 2, 3]);
    expect(await db.searchArtworkIds('=星空'), [1]);
    final folder = await db.createFolder('精确', rule: TagQuery.parse('=星空'));
    final file = await db.exportBackup();
    await db.deleteFolder(folder);
    await db.importBackup(file);
    expect(await db.folderArtworkIds(folder), [1]);
    expect((await db.smartRules())[folder], '=星空');
    expect(await db.customAliases(), [['星空', '夜空']]);
  });

  test('ambiguous initials and translations explain why expansion stops', () {
    final rows = [
      {'tag_labels':'Red Blue Day\nRain Before Dawn\n春\n秋',
       'tag_pairs':'[["春","季节"],["秋","季节"]]'},
    ];
    final lex = buildTagLexicon(rows);
    expect(lex.explain('RBD'), contains('歧义'));
    expect(lex.explain('季节'), contains('歧义'));
    expect(lex.resolve('RBD'), isNot(lex.resolve('Rain Before Dawn')));
    final custom = buildTagLexicon(rows, [['RBD', 'RainBeforeDawn']]);
    expect(custom.explain('RBD'), contains('自定义词典'));
    expect(custom.explain('RBD'), isNot(contains('歧义')));
    expect(custom.explain('gbc'), contains('内置别名'));
  });

  testWidgets('tag matching editor preserves groups, must and exclusions', (tester) async {
    final rule = TagQuery.parse('[GBC OR 星] AND [雨] +猫 -漫画');
    await tester.pumpWidget(_navigationApp(TagMatchingDialog(rule, const TagLexicon())));
    await tester.tap(find.text('GBC'));
    await tester.pumpAndSettle();
    expect(find.text('[=GBC OR 星] AND [雨] +猫 -漫画'), findsOneWidget);
    await tester.tap(find.text('GBC'));
    await tester.pumpAndSettle();
    expect(find.text(rule.display), findsOneWidget);
  });

  test(
    'combined tags work across folders, local keyword search and online exact ranking',
    () async {
      final store = BookmarkLibraryStore(1500);
      final works = [
        _artwork(1)..tags = [Tags(name: 'ガルクラ'), Tags(name: '吉他')],
        _artwork(2)..tags = [Tags(name: '孤独摇滚'), Tags(name: '吉他')],
        _artwork(3)
          ..tags = [Tags(name: 'gbc'), Tags(name: '吉他'), Tags(name: '漫画')],
        _artwork(4)..tags = [Tags(name: 'gbc')],
        _artwork(5)..tags = [Tags(name: 'GBCextra'), Tags(name: '吉他')],
      ];
      await store.prependArtworks(BookmarkVisibility.public, works);
      const input = 'gbc OR 孤独摇滚 +吉他 -漫画';
      final q = TagQuery.parse(input);
      expect(q.display, input);
      expect(q.pixiv, contains(' ) 吉他 -漫画'));
      final id = await store.createFolder('test', rule: q);
      expect(await store.folderArtworkIds(id), [1, 2]);
      expect(await store.searchArtworkIds(input), [1, 2]);
      expect(
        orderSearchPage(works, input, SearchOrder.exact).map((w) => w.id),
        [1, 2],
      );
    },
  );

  test(
    'learned aliases reach suggestions, query expansion and ranking and stay scoped',
    () async {
      final store = BookmarkLibraryStore(1501);
      final works = [
        _artwork(1)
          ..tags = [Tags(name: '空色の音', translatedName: 'Sky Blue Sound')],
        _artwork(2)..tags = [Tags(name: '空色の音')],
        _artwork(3)..tags = [Tags(name: 'SBS')],
      ];
      await store.prependArtworks(BookmarkVisibility.public, works);
      final lex = await store.dictionary();
      expect(TagQuery.parse('sbs').remote(lex), contains('空色の音'));
      expect(lex.suggest('sb'), contains('空色の音'));
      expect(await store.searchArtworkIds('sbs'), [1, 2, 3]);
      expect(await store.suggestTags('sbs'), contains('空色の音'));
      expect(
        orderSearchPage(works, 'sbs', SearchOrder.exact, lexicon: lex),
        works,
      );
      expect((await BookmarkLibraryStore(1502).dictionary()).links, isEmpty);
      await store.prependArtworks(BookmarkVisibility.private, [
        _artwork(42)..tags = [Tags(name: 'Sea Blue Sky')],
      ]);
      expect((await store.dictionary()).links.containsKey('sbs'), isFalse);
    },
  );

  test('filter preset preserves boundaries and viewing scope', () {
    final filters = SearchFilters()
      ..minPages = 5
      ..maxPages = 10
      ..minBookmarks = 300
      ..maxBookmarks = 400
      ..kind = 'illust'
      ..shape = '横图'
      ..hd = true
      ..hideSaved = true
      ..hideSeen = true
      ..following = true;
    final restored = SearchFilters.fromJson(jsonDecode(jsonEncode(filters)));
    final work = _artwork(1)
      ..width = 1920
      ..height = 1080
      ..pageCount = 5
      ..totalBookmarks = 400
      ..isBookmarked = false
      ..user.isFollowed = true;
    expect(restored.accepts(work, {}), isTrue);
    expect(restored.accepts(work, {1}), isFalse);
    work.pageCount = 11;
    expect(restored.accepts(work, {}), isFalse);
    restored.maxPages = 4;
    expect(restored.valid, isFalse);
  });
  testWidgets('tag combination panel keeps any, must, and negative fields', (
    tester,
  ) async {
    TagQuery? result;
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: CombineTagsButton(
            local: true,
            initial: TagQuery.parse('gbc OR 夜景 +吉他 -漫画'),
            apply: (value) => result = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('组合标签'));
    await tester.pumpAndSettle();
    expect(find.byType(pixez_ui.TextField), findsNWidgets(3));
    await tester.tap(find.text('应用组合'));
    await tester.pumpAndSettle();
    expect(result!.display, 'gbc OR 夜景 +吉他 -漫画');
  });
  test(
    'topic aliases form a single group and affect ranking without filtering',
    () {
      final all = TagQuery.parse('gbc GirlsBandCry 夜景');
      final any = TagQuery.parse('GBC OR 夜景');
      expect(all.terms, ['gbc', '夜景']);
      expect(all.pixiv, contains('GirlsBandCry'));
      expect(all.pixiv, endsWith(' ) 夜景'));
      expect(any.pixiv, contains(' OR 夜景 )'));
      expect(aliasSuggestions('gb'), contains('ガールズバンドクライ'));
      final series = _artwork(30)
        ..isBookmarked = false
        ..tags = [Tags(name: 'Girls Band Cry')];
      final both = _artwork(31)
        ..isBookmarked = false
        ..tags = [Tags(name: 'ガルクラ'), Tags(name: '夜景')];
      final other = _artwork(32)..isBookmarked = false;
      expect(any.matches(series), isTrue);
      expect(all.matches(series), isFalse);
      expect(all.matches(both), isTrue);
      expect(HomeInterests(topics: all).rank([other, series, both], {}, 3), [
        both,
        other,
        series,
      ]);
      expect(TagQuery.parse(any.display).mode, TagMode.any);
      expect(
        orderSearchPage([other, series], 'gbc', SearchOrder.relevance).first,
        series,
      );
    },
  );

  test('bookmark search supports aliases and both multi-tag modes', () async {
    final store = BookmarkLibraryStore(210);
    await store.savePage(
      visibility: BookmarkVisibility.public,
      requestedUrl: null,
      nextUrl: null,
      artworks: [
        _artwork(11)..tags = [Tags(name: 'GirlsBandCry')],
        _artwork(12)..tags = [Tags(name: '夜景')],
        _artwork(13)..tags = [Tags(name: 'ガールズバンドクライ'), Tags(name: '夜景')],
        _artwork(14)..tags = [Tags(name: 'other')],
      ],
    );
    expect(await store.searchArtworkIds('gbc'), [11, 13]);
    expect(await store.searchArtworkIds('gbc 夜景'), [13]);
    expect(await store.searchArtworkIds('gbc OR 夜景'), [11, 12, 13]);
    expect(await store.suggestTags('gbc'), contains('GirlsBandCry'));
    expect(await store.suggestTags('gb'), contains('ガールズバンドクライ'));
  });

  testWidgets('home topic sheet completes tags and returns the selected mode', (
    tester,
  ) async {
    TagQuery? result;
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: pixez_ui.Builder(
            builder: (context) => pixez_ui.TextButton(
              onPressed: () async {
                result = await pixez_ui.showModalBottomSheet<TagQuery>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) =>
                      const HomeTopics(initial: TagQuery([], TagMode.all)),
                );
              },
              child: const pixez_ui.Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(pixez_ui.TextField), 'gb');
    await tester.pump();
    await tester.tap(find.text('ガールズバンドクライ'));
    await tester.pump();
    final field = tester.widget<pixez_ui.TextField>(
      find.byType(pixez_ui.TextField),
    );
    expect(field.controller!.text, 'ガールズバンドクライ ');
    await tester.enterText(find.byType(pixez_ui.TextField), 'ガールズバンドクライ 夜景 ');
    await tester.pump();
    await tester.tap(find.text('任一匹配 OR'));
    await tester.pump();
    await tester.tap(find.text('应用并刷新'));
    await tester.pumpAndSettle();
    expect(result!.mode, TagMode.any);
    expect(result!.terms, ['ガールズバンドクライ', '夜景']);
  });

  test(
    'home ranks bookmarks above views and avoids duplicates and author runs',
    () {
      final profile = HomeInterests()
        ..add([
          (id: 100, author: 7, tags: ['sea']),
        ], bookmarks: true)
        ..add([
          (id: 101, author: 8, tags: ['winter']),
        ], bookmarks: false);
      Illusts candidate(int id, int author, String tag) => _artwork(id)
        ..isBookmarked = false
        ..user.id = author
        ..tags = [Tags(name: tag)];
      final savedMatch = candidate(1, 7, 'Sea');
      final second = candidate(2, 7, 'sea');
      final viewedMatch = candidate(3, 8, 'winter');
      final unrelated = candidate(4, 9, 'sky');
      final ranked = profile.rank(
        [
          unrelated,
          viewedMatch,
          savedMatch,
          second,
          savedMatch,
          candidate(100, 7, 'sea'),
          candidate(101, 8, 'winter'),
          candidate(9, 7, 'sea'),
          _artwork(10),
        ],
        {9},
        12,
      );
      expect(ranked.map((item) => item.id), [1, 3, 2, 4, 101]);
      expect(profile.rank([unrelated, savedMatch], {}, 1), [savedMatch]);
    },
  );

  test(
    'home upgrades existing history and isolates new views by account',
    () async {
      final path = '$temporaryPath/illustpersist.db';
      final legacy = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE illustpersist (id INTEGER PRIMARY KEY, illust_id INTEGER, user_id INTEGER, picture_url TEXT, title TEXT, user_name TEXT, time INTEGER)',
            );
            await db.insert('illustpersist', {
              'illust_id': 1,
              'user_id': 22,
              'time': 1,
              'picture_url': '',
            });
          },
        ),
      );
      await legacy.close();
      final history = IllustPersistProvider();
      await history.open();
      await history.insert(
        IllustPersist(
          illustId: 2,
          userId: 33,
          pictureUrl: '',
          time: 2,
          title: '',
          userName: '',
        ),
        viewer: 45,
        tags: ['sea', 'blue'],
      );
      final views = await history.recentViews(45, includeLegacy: true);
      expect(views.map((view) => view.id), [2, 1]);
      expect(
        (await history.timedRecentViews(45, includeLegacy: true)).first.time,
        2,
      );
      expect(views.first.tags, ['sea', 'blue']);
      expect(await history.recentViews(46, includeLegacy: false), isEmpty);
      await history.deleteAll();
      expect(await history.recentViews(45, includeLegacy: true), isEmpty);
      await history.close();
      await databaseFactory.deleteDatabase(path);
    },
  );

  test('native search ranks coverage, exact translations and bookmarks', () {
    expect(normalizeSearch('  sea　 blue  '), 'sea blue');
    final partial = _artwork(1)
      ..tags = [Tags(name: 'seaside')]
      ..totalBookmarks = 1000;
    final exact = _artwork(2)..tags = [Tags(name: '海', translatedName: 'Sea')];
    final both = _artwork(3)
      ..title = 'blue sky'
      ..tags = [Tags(name: 'sea')];
    final page = [partial, exact, both];
    expect(orderSearchPage(page, 'sea blue', SearchOrder.relevance), [
      both,
      exact,
      partial,
    ]);
    expect(
      orderSearchPage(page, 'sea blue', SearchOrder.bookmarks).first,
      partial,
    );
    expect(orderSearchPage(page, 'sea blue', SearchOrder.original), [
      partial,
      exact,
      both,
    ]);
  });

  testWidgets('feed progress jumps while hidden and fades after dragging', (
    tester,
  ) async {
    final controller = pixez_ui.ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _navigationApp(
        pixez_ui.Scaffold(
          body: FeedProgress(
            controller: controller,
            child: pixez_ui.ListView.builder(
              controller: controller,
              itemCount: 100,
              itemExtent: 100,
              itemBuilder: (_, index) => pixez_ui.Text('Item $index'),
            ),
          ),
        ),
      ),
    );
    final zone = find.byKey(const pixez_ui.ValueKey('feed-tap-zone'));
    final handle = find.byKey(const pixez_ui.ValueKey('feed-handle'));
    await tester.tapAt(tester.getCenter(zone));
    await tester.pumpAndSettle();
    expect(
      controller.offset,
      closeTo(controller.position.maxScrollExtent / 2, 1),
    );
    final before = controller.offset;
    await tester.drag(handle, const pixez_ui.Offset(0, 100));
    await tester.pump();
    expect(controller.offset, greaterThan(before));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 250));
    expect(handle.hitTestable(), findsNothing);
    await tester.tapAt(tester.getTopLeft(zone) + const pixez_ui.Offset(15, 12));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    await tester.pumpWidget(const pixez_ui.SizedBox());
  });

  testWidgets(
    'left edge jumps by tap even when the 160-page handle is hidden',
    (tester) async {
      await tester.binding.setSurfaceSize(const pixez_ui.Size(393, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final artwork = _artwork(900)
        ..pageCount = 160
        ..metaPages = List.generate(160, (_) => MetaPages(imageUrls: null));
      final controller = pixez_ui.ScrollController(keepScrollOffset: false);
      final view = pixez_ui.GlobalKey<IllustPaginatedViewState>();
      final builtPages = <int>{};
      var artworkTaps = 0;
      await tester.pumpWidget(
        _navigationApp(
          pixez_ui.Scaffold(
            appBar: pixez_ui.AppBar(
              actions: [
                pixez_ui.IconButton(
                  icon: const pixez_ui.Icon(pixez_ui.Icons.grid_view_outlined),
                  onPressed: () => view.currentState!.showThumbnails(),
                ),
              ],
            ),
            body: IllustPaginatedView(
              key: view,
              illust: artwork,
              controller: controller,
              pageBuilder: (context, index) {
                builtPages.add(index);
                return pixez_ui.InkWell(
                  onTap: () => artworkTaps++,
                  child: pixez_ui.SizedBox(
                    height: (340 + (index % 4) * 120).toDouble(),
                    child: pixez_ui.Text('作品页 ${index + 1}'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final handle = find.byKey(const pixez_ui.ValueKey('illust-page-handle'));
      final fade = find.ancestor(
        of: handle,
        matching: find.byType(pixez_ui.AnimatedOpacity),
      );
      expect(tester.widget<pixez_ui.AnimatedOpacity>(fade).opacity, 0);
      expect(handle.hitTestable(), findsNothing);

      controller.jumpTo(80);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.widget<pixez_ui.AnimatedOpacity>(fade).opacity, 1);
      expect(tester.getCenter(handle).dx, lessThan(36));
      final line = find.descendant(
        of: handle,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is pixez_ui.Container &&
              widget.decoration is pixez_ui.BoxDecoration &&
              (widget.decoration as pixez_ui.BoxDecoration).gradient != null,
        ),
      );
      expect(tester.getSize(line).height, 40);
      final gradient =
          (tester.widget<pixez_ui.Container>(line).decoration
                  as pixez_ui.BoxDecoration)
              .gradient!;
      expect(gradient.colors.first.a, 0);
      expect(gradient.colors.last.a, 0);

      final travel =
          tester.getSize(find.byType(IllustPaginatedView)).height -
          56 -
          54 -
          48;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(pixez_ui.Offset(0, travel * 129 / 159));
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.widget<pixez_ui.AnimatedOpacity>(fade).opacity, 1);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('作品页 130'), findsOneWidget);
      expect(builtPages.length, lessThan(20));
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(tester.widget<pixez_ui.AnimatedOpacity>(fade).opacity, 0);
      expect(handle.hitTestable(), findsNothing);
      await tester.drag(
        find.byType(pixez_ui.CustomScrollView),
        const pixez_ui.Offset(0, 500),
      );
      await tester.pumpAndSettle();
      expect(find.text('作品页 129'), findsOneWidget);

      await tester.tap(find.byIcon(pixez_ui.Icons.grid_view_outlined));
      await tester.pumpAndSettle();
      final grid = tester.widget<pixez_ui.GridView>(
        find.byType(pixez_ui.GridView),
      );
      final columns =
          grid.gridDelegate
              as pixez_ui.SliverGridDelegateWithFixedCrossAxisCount;
      expect(columns.crossAxisCount, 3);
      await tester.tap(find.text('7'));
      await tester.pumpAndSettle();
      expect(find.text('作品页 7'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(tester.widget<pixez_ui.AnimatedOpacity>(fade).opacity, 0);
      final zone = tester.getRect(
        find.byKey(const pixez_ui.ValueKey('illust-page-tap-zone')),
      );
      await tester.tapAt(
        pixez_ui.Offset(
          zone.center.dx,
          zone.top + 24 + (zone.height - 48) * 89 / 159,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('作品页 90'), findsOneWidget);
      expect(artworkTaps, 0);

      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      final offsetBeforeScroll = controller.offset;
      await tester.dragFrom(
        pixez_ui.Offset(zone.center.dx, zone.top + 140),
        const pixez_ui.Offset(0, -110),
      );
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(offsetBeforeScroll));
      expect(artworkTaps, 0);
      await tester.tapAt(pixez_ui.Offset(110, zone.top + 140));
      await tester.pumpAndSettle();
      expect(artworkTaps, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const pixez_ui.SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'author jumps use the API page size and keep the previous page on an empty result',
    (tester) async {
      final previous = muteStore.banAIIllust;
      muteStore.banAIIllust = true;
      addTearDown(() => muteStore.banAIIllust = previous);
      final offsets = <int>[];
      await tester.pumpWidget(
        _navigationApp(
          AuthorWorksPages(
            workType: 'illust',
            totalWorks: 400,
            loadPage: (offset) async {
              offsets.add(offset);
              return Recommend(
                illusts: offset > 400
                    ? []
                    : [_artwork(offset + 1)..illustAIType = 2],
                nextUrl: offset > 400
                    ? null
                    : 'https://app-api.pixiv.net/v1/user/illusts?offset=${offset + 25}',
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(pixez_ui.TextField), '12');
      await tester.pump();
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(offsets, [0, 275]);
      expect(find.text('第 12 页'), findsOneWidget);
      await tester.tap(find.byTooltip('上一页'));
      await tester.pumpAndSettle();
      expect(offsets.last, 250);
      await tester.tap(find.text('第 11 页'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(pixez_ui.TextField), '99');
      await tester.pump();
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(offsets.last, 2450);
      expect(find.text('第 11 页'), findsOneWidget);
      expect(find.text('这一页没有作品，请尝试较小的页码。'), findsOneWidget);
    },
  );

  test(
    'backup restores order and folders; refresh promotes only on completion',
    () async {
      const visibility = BookmarkVisibility.public;
      final store = BookmarkLibraryStore(123);
      final ids = List<int>.generate(12000, (index) => 20000 - index);
      await store.importBackup(
        jsonEncode({
          'version': 1,
          'accountId': 123,
          'folders': [
            {
              'id': 'folder-1',
              'name': '旧收藏',
              'artworkIds': [20000, 19000],
            },
          ],
          'index': {
            'public': ids,
            'private': [777],
          },
          'cursors': {'public': null, 'private': null},
        }),
      );
      expect(await store.indexedCount(visibility), 12000);
      expect(await store.artworkIds(visibility, offset: 5999, limit: 3), [
        14001,
        14000,
        13999,
      ]);
      expect(await store.folderArtworkIds('folder-1'), [20000, 19000]);

      expect(
        await store.savePage(
          visibility: visibility,
          requestedUrl: null,
          nextUrl: 'second-page',
          artworks: [_artwork(24000)],
          refresh: true,
        ),
        isTrue,
      );
      expect(await store.artworkIds(visibility, limit: 1), [20000]);
      expect(
        (await store.cursor(visibility, refresh: true)).nextUrl,
        'second-page',
      );
      expect(
        await store.savePage(
          visibility: visibility,
          requestedUrl: 'second-page',
          nextUrl: null,
          artworks: [_artwork(24000), _artwork(23000)],
          refresh: true,
        ),
        isTrue,
      );

      expect(await store.artworkIds(visibility), [24000, 23000]);
      expect(await store.artworkIds(BookmarkVisibility.private), [777]);
      expect(await store.folderArtworkIds('folder-1'), [20000, 19000]);
      expect(
        (await store.cachedArtworks([23000]))[23000]?.title,
        'Artwork 23000',
      );
      final backup =
          jsonDecode(await store.exportBackup()) as Map<String, dynamic>;
      expect(backup['index']['public'], [24000, 23000]);
      expect(backup['cursors'], {'public': null, 'private': null});
      expect(backup['folders'][0]['artworkIds'], [20000, 19000]);
      expect(await BookmarkLibraryStore(124).artworkIds(visibility), isEmpty);
    },
  );

  test(
    'new bookmarks precede a partial index without resetting its cursor',
    () async {
      final store = BookmarkLibraryStore(125);
      const scope = BookmarkVisibility.public;
      await store.savePage(
        visibility: scope,
        requestedUrl: null,
        nextUrl: 'older',
        artworks: [_artwork(30), _artwork(29)],
      );
      await store.prependArtworks(scope, [
        _artwork(32),
        _artwork(31),
        _artwork(30),
      ]);
      expect((await store.cursor(scope)).nextUrl, 'older');
      await store.savePage(
        visibility: scope,
        requestedUrl: 'older',
        nextUrl: null,
        artworks: [_artwork(29), _artwork(28)],
      );
      expect(await store.artworkIds(scope), [32, 31, 30, 29, 28]);
      expect((await store.cursor(scope)).complete, isTrue);
    },
  );

  test('manual folder order persists and restores from a backup', () async {
    final store = BookmarkLibraryStore(127);
    final first = await store.createFolder('甲');
    final second = await store.createFolder('乙');
    final third = await store.createFolder('丙');
    await store.addToFolder(first, [555]);
    await store.reorderFolders([third, first, second]);
    expect(
      (await BookmarkLibraryStore(127).folders()).map((folder) => folder.name),
      ['丙', '甲', '乙'],
    );

    final backup =
        jsonDecode(await store.exportBackup()) as Map<String, dynamic>;
    final restored = BookmarkLibraryStore(128);
    await restored.importBackup(_legacyCopy(backup, 128));
    expect((await restored.folders()).map((folder) => folder.name), [
      '丙',
      '甲',
      '乙',
    ]);
    expect(await restored.folderArtworkIds(first), [555]);
  });

  test(
    'bookmark search separates artwork and author matches and backfills tags',
    () async {
      const account = 129;
      final store = BookmarkLibraryStore(account);
      final first = _artwork(800101)
        ..title = '雪夜'
        ..user.id = 81
        ..user.name = 'MiZu'
        ..user.account = 'mizu_pixiv'
        ..tags = [Tags(name: '冬景', translatedName: '冬天')];
      final second = _artwork(800102)
        ..title = '私密雪夜'
        ..user.id = 82
        ..user.name = '雪人'
        ..tags = [Tags(name: '冬景限定')];
      final third = _artwork(800103)..user = first.user;
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [first, third],
      );
      await store.savePage(
        visibility: BookmarkVisibility.private,
        requestedUrl: null,
        nextUrl: null,
        artworks: [second],
      );
      final folder = await store.createFolder('冬天');
      await store.addToFolder(folder, [first.id]);
      final db = await databaseFactory.openDatabase(
        '$temporaryPath/bookmark_library.db',
      );
      await db.update(
        'bookmark_index',
        {
          'search_text': '雪夜\nmizu\nmizu_pixiv\n冬景\n冬天',
          'author_id': null,
          'author_text': null,
          'tag_labels': null,
        },
        where: 'account_id = ? AND artwork_id = ?',
        whereArgs: [account, first.id],
      );

      expect((await store.searchArtworkIds('雪夜')).toSet(), {
        first.id,
        second.id,
      });
      expect(await store.searchArtworkIds('mizu'), isEmpty);
      expect(await store.searchArtworkIds('冬天'), [first.id]);
      expect(
        await store.searchArtworkIds('冬景'),
        unorderedEquals([first.id, second.id]),
      );
      expect(await store.searchArtworkIds('雪夜', folderId: folder), [first.id]);
      const mizu = (id: 81, name: 'MiZu', account: 'mizu_pixiv');
      expect(await store.searchAuthors('@mizu_pixiv'), [mizu]);
      expect(await store.searchAuthors('mizu'), [mizu]);
      expect(await store.searchAuthors('https://www.pixiv.net/en/users/81'), [
        mizu,
      ]);
      expect(await store.searchAuthors('雪夜'), isEmpty);
      expect(await store.searchAuthors('82', folderId: folder), isEmpty);
      expect(await store.authorArtworkIds(81), [first.id, third.id]);
      expect(await store.authorArtworkIds(81, folderId: folder), [first.id]);
      expect(await store.suggestTags('冬景'), ['冬景', '冬景限定']);
      expect(await store.suggestTags('雪夜 冬', folderId: folder), ['冬天', '冬景']);
      expect(await store.suggestTags('雪'), isEmpty);
      expect(
        await store.searchArtworkIds(
          'https://www.pixiv.net/en/artworks/800102?foo=bar',
        ),
        [second.id],
      );
      expect(await store.searchArtworkIds('800102', folderId: folder), isEmpty);
      expect(
        await store.searchArtworkIds(
          'pixiv.net/member_illust.php?mode=medium&illust_id=800101',
        ),
        [first.id],
      );
      expect(await BookmarkLibraryStore(130).searchArtworkIds('雪夜'), isEmpty);
      expect(await BookmarkLibraryStore(130).suggestTags('冬'), isEmpty);
    },
  );

  test('search history persists per account and per search mode', () async {
    final store = BookmarkLibraryStore(131);
    const artwork = BookmarkSearchMode.artworks;
    const author = BookmarkSearchMode.authors;
    await store.rememberSearch(artwork, ' 雪景 ');
    await store.rememberSearch(artwork, '冬天');
    await store.rememberSearch(artwork, '雪景');
    await store.rememberSearch(author, '雪人');
    expect(await BookmarkLibraryStore(131).searchHistory(artwork), [
      '雪景',
      '冬天',
    ]);
    expect(await store.searchHistory(author), ['雪人']);
    expect(await BookmarkLibraryStore(132).searchHistory(artwork), isEmpty);
    await store.clearSearchHistory(artwork);
    expect(await store.searchHistory(artwork), isEmpty);
    expect(await store.searchHistory(author), ['雪人']);
  });

  test(
    'organize 1201 works in multiple folders and retain other memberships',
    () async {
      final db = BookmarkLibraryStore(9017);
      final a = await db.createFolder('A');
      final b = await db.createFolder('B');
      final c = await db.createFolder('C');
      final ids = List.generate(1201, (i) => i + 1);
      await db.organize({a, b}, ids);
      await db.organize({a, b}, [1, 1, 2]);
      expect((await db.folderCounts([...ids, 1]))[b], (
        total: 1201,
        selected: 1201,
      ));
      await db.organize({b, c}, ids.take(1001), moveFrom: a);
      final counts = await db.folderCounts([1, 1201]);
      expect(counts[a], (total: 200, selected: 1));
      expect(counts[b], (total: 1201, selected: 2));
      expect(counts[c], (total: 1001, selected: 1));
      await db.renameFolder(b, '  新名称 ');
      expect((await db.folders())[1], (id: b, name: '新名称'));
      expect((await db.folderArtworkIds(b)).length, 1201);
    },
  );

  test(
    'invalid, foreign or automatic destinations cannot remove originals',
    () async {
      final db = BookmarkLibraryStore(9018);
      final a = await db.createFolder('A');
      final b = await db.createFolder('B');
      final smart = await db.createFolder('S', rule: TagQuery.parse('gbc'));
      final other = BookmarkLibraryStore(9019);
      final foreign = await other.createFolder('F');
      await db.addToFolder(a, [1, 2]);
      for (final bad in [smart, foreign, 'missing']) {
        await expectLater(
          db.organize({b, bad}, [1], moveFrom: a),
          throwsStateError,
        );
      }
      await expectLater(
        db.organize({a}, [1], moveFrom: a),
        throwsArgumentError,
      );
      await expectLater(other.renameFolder(a, 'changed'), throwsStateError);
      expect(await db.folderArtworkIds(a), unorderedEquals([1, 2]));
      expect(await db.folderArtworkIds(b), isEmpty);
      expect(await other.folderCounts([1]), isEmpty);
    },
  );

  test(
    'undo deletion and a restore without rolling back Pixiv index',
    () async {
      final db = BookmarkLibraryStore(1801);
      final a = await db.createFolder('A');
      final b = await db.createFolder('B', rule: TagQuery.parse('gbc'));
      await db.addToFolder(a, [3, 1, 9]);
      await db.reorderFolders([b, a]);
      await db.deleteFolder(a);
      final saved = (await db.history()).first;
      expect(saved.items, 3);
      expect(saved.folders, 2);
      await db.updateSmartFolder(b, 'C', TagQuery.parse('夜景'));
      await db.prependArtworks(BookmarkVisibility.public, [
        _artwork(9)..tags = [Tags(name: 'ガルクラ')],
      ]);
      await db.restoreFolders(saved.id);
      expect((await db.folders()).map((f) => f.name), ['B', 'A']);
      expect(await db.folderArtworkIds(a), [3, 1, 9]);
      expect(await db.folderArtworkIds(b), [9]);
      await db.restoreFolders((await db.history()).first.id);
      expect((await db.folders()).single.name, 'C');
      expect(await db.folderArtworkIds(b), isEmpty);
      expect(await db.artworkIds(BookmarkVisibility.public), [9]);
    },
  );

  test(
    'snapshots are atomic, scoped, bounded and oldest is restorable',
    () async {
      final db = BookmarkLibraryStore(1802);
      final other = BookmarkLibraryStore(1803);
      final a = await db.createFolder('original');
      await db.addToFolder(a, [10, 20]);
      for (var i = 0; i < 11; i++) {
        await db.renameFolder(a, 'name$i');
      }
      final rows = await db.history();
      expect(rows.length, 10);
      await expectLater(other.restoreFolders(rows.last.id), throwsStateError);
      expect(await other.history(), isEmpty);
      await expectLater(
        db.organize({'missing'}, [10], moveFrom: a),
        throwsStateError,
      );
      expect((await db.history()).first.id, rows.first.id);
      await db.restoreFolders(rows.last.id);
      expect((await db.folders()).single.name, 'name0');
      expect(await db.folderArtworkIds(a), [10, 20]);
      await expectLater(db.restoreFolders(rows.last.id), throwsStateError);
      expect((await db.history()).length, 10);
    },
  );

  test(
    'preview validates account and cursor without changing local data',
    () async {
      final db = BookmarkLibraryStore(1804);
      final a = await db.createFolder('Manual');
      await db.createFolder('Auto', rule: TagQuery.parse('GBC'));
      await db.addToFolder(a, [7]);
      final contents = await db.exportBackup();
      await db.removeFromFolder(a, [7]);
      final before = (await db.history()).first.id;
      expect(db.previewBackup(contents), (
        manual: 1,
        smart: 1,
        public: 0,
        private: 0,
      ));
      expect(
        () => BookmarkLibraryStore(1805).previewBackup(contents),
        throwsFormatException,
      );
      final broken = jsonDecode(contents);
      broken['cursors']['private'] = 'invalid';
      expect(() => db.previewBackup(jsonEncode(broken)), throwsFormatException);
      expect((await db.history()).first.id, before);
      await db.importBackup(contents);
      expect(await db.folderArtworkIds(a), [7]);
      await db.restoreFolders((await db.history()).first.id);
      expect(await db.folderArtworkIds(a), isEmpty);
    },
  );

  test(
    'unfiled works ignore smart membership but honor manual folders and searches',
    () async {
      final db = BookmarkLibraryStore(2101);
      for (final scope in BookmarkVisibility.values) {
        await db.prependArtworks(scope, [
          _artwork(scope == BookmarkVisibility.public ? 1 : 2)
            ..tags = [Tags(name: '冬景')]
            ..user.name = '雪人',
        ]);
      }
      final smart = await db.createFolder('冬', rule: TagQuery.parse('冬景'));
      expect(await db.folderArtworkIds(smart), hasLength(2));
      final id = await db.createFolder('A');
      await db.addToFolder(id, [1]);
      expect(await db.folderArtworkIds(unfiledFolder), [2]);
      expect(await db.searchArtworkIds('冬景', folderId: unfiledFolder), [2]);
      expect(await db.searchArtworkIds('1', folderId: unfiledFolder), isEmpty);
      expect(
        await db.searchAuthors('雪人', folderId: unfiledFolder),
        hasLength(1),
      );
      await db.removeFromFolder(id, [1]);
      expect(await db.folderArtworkIds(unfiledFolder), hasLength(2));
    },
  );
  test(
    'duplicate preview excludes smart folders, preserves at least one folder and rolls back stale edits',
    () async {
      final db = BookmarkLibraryStore(3401);
      final a = await db.createFolder('A');
      final b = await db.createFolder('B');
      final c = await db.createFolder('C');
      final smart = await db.createFolder('自动', rule: TagQuery.parse('风景'));
      await db.prependArtworks(BookmarkVisibility.private, [
        for (final id in [1, 2, 3]) _artwork(id)..tags = [Tags(name: '风景')],
      ]);
      expect(await db.folderArtworkIds(smart), hasLength(3));
      await db.organize({a, b}, [1, 2]);
      await db.addToFolder(c, [1, 3]);
      await db.setCover(b, 1);
      final preview = await db.repeatedWorks();
      expect(preview.keys, [2, 1]);
      expect(preview[1]!.map((e) => e.id), unorderedEquals([a, b, c]));
      expect(await BookmarkLibraryStore(3402).repeatedWorks(), isEmpty);
      await expectLater(
        db.resolveRepeated(preview, {1: <String>{}}),
        throwsStateError,
      );
      await expectLater(
        db.resolveRepeated(preview, {
          1: {smart},
        }),
        throwsStateError,
      );
      await db.addToFolder(c, [2]);
      await expectLater(
        db.resolveRepeated(preview, {
          1: {a},
          2: {a},
        }),
        throwsStateError,
      );
      expect(await db.folderArtworkIds(b), [1, 2]);
      await db.resolveRepeated(await db.repeatedWorks(), {
        1: {a, c},
        2: {b},
      });
      expect(await db.folderArtworkIds(a), [1]);
      expect(await db.folderArtworkIds(b), [2]);
      expect(await db.folderArtworkIds(c), [1, 3]);
      expect((await db.folderCovers())[b], 2);
      expect(await db.folderArtworkIds(smart), hasLength(3));
      expect(await db.artworkIds(BookmarkVisibility.private), hasLength(3));
      final undo = (await db.history()).first;
      expect(undo.action, '整理重复作品');
      await db.restoreFolders(undo.id);
      expect((await db.repeatedWorks()).keys, [2, 1]);
      expect((await db.folderCovers())[b], 1);
    },
  );
  test(
    'bulk duplicate cleanup handles multiple chunks and one history snapshot',
    () async {
      final db = BookmarkLibraryStore(3403);
      final a = await db.createFolder('A');
      final b = await db.createFolder('B');
      final ids = List.generate(1201, (i) => i + 1);
      await db.organize({a, b}, ids);
      final preview = await db.repeatedWorks();
      await db.resolveRepeated(preview, {
        for (final id in ids) id: {a},
      });
      expect(await db.folderArtworkIds(a), ids);
      expect(await db.folderArtworkIds(b), isEmpty);
      await db.restoreFolders((await db.history()).first.id);
      expect(await db.folderArtworkIds(b), ids);
    },
  );
  testWidgets('replacement is opt-in for each conflicting cover', (tester) async {
    final review = await tester.runAsync(() async {
      final db = BookmarkLibraryStore(3504);
      final folder = await db.createFolder('封面选择');
      await db.addToFolder(folder, [31, 32]);
      await db.setCover(folder, 31);
      final file = await db.exportBackup();
      await db.setCover(folder, 32);
      return db.reviewBackup(file);
    });
    await tester.pumpWidget(pixez_ui.MaterialApp(home: BackupDialog(review!)));
    final check = find.byType(pixez_ui.CheckboxListTile);
    await tester.ensureVisible(check);
    expect(tester.widget<pixez_ui.CheckboxListTile>(check).value, isFalse);
    expect(find.text('作品 31'), findsOneWidget);
    expect(find.text('作品 32'), findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(find.text('合并并替换 1 个封面'), findsOneWidget);
  });

  test('corruption and foreign accounts are rejected before any writes', () async {
    final db = BookmarkLibraryStore(3501);
    await db.createFolder('before');
    final original = await db.exportBackup();
    final history = await db.history();
    await expectLater(db.importBackup(original.replaceFirst('before', 'after')),
        throwsFormatException);
    await expectLater(BookmarkLibraryStore(3502).importBackup(original),
        throwsFormatException);
    final data = jsonDecode(original) as Map<String, dynamic>;
    data.remove('sha256');
    data['folders'][0]['thumbnail'] = base64Encode([1, 2, 3]);
    data['sha256'] = sha256.convert(utf8.encode(jsonEncode(data))).toString();
    await expectLater(db.importBackup(jsonEncode(data)), throwsFormatException);
    expect(await db.exportBackup(), original);
    expect(await db.history(), history);
  });

  test('merge keeps a partial index even without a cursor', () async {
    final db = BookmarkLibraryStore(3503);
    await db.prependArtworks(BookmarkVisibility.public, [_artwork(11)]);
    final data = jsonDecode(await db.exportBackup());
    data['index']['public'] = [12, 11];
    data['index']['private'] = [13];
    final preview = await db.reviewBackup(_legacyCopy(data, 3503));
    expect(preview.restoreIndex, {'private'});
    await db.applyBackup(preview);
    final result = jsonDecode(await db.exportBackup());
    expect(result['index']['public'], [11]);
    expect(result['index']['private'], [13]);
  });

  testWidgets(
    'gallery thumbnail survives portable export, snapshots, merge and undo',
    (tester) async {
      await tester.runAsync(() async {
        final db = BookmarkLibraryStore(3404);
        final a = await db.createFolder('本机封面');
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawColor(const ui.Color(0xff387550), ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(60, 90);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        picture.dispose();
        image.dispose();
        final bytes = await makeFolderThumbnail(data!.buffer.asUint8List());
        final codec = await ui.instantiateImageCodec(bytes);
        final decoded = (await codec.getNextFrame()).image;
        expect([decoded.width, decoded.height], [256, 256]);
        decoded.dispose();
        codec.dispose();
        await db.setPicture(a, bytes);
        final id = (await db.folderCovers())[a]!;
        expect(id, isNegative);
        expect(await db.picture(id), bytes);
        expect(await BookmarkLibraryStore(3405).picture(id), isNull);
        final full = await db.exportBackup();
        final json = jsonDecode(full);
        expect(json['folders'][0].containsKey('cover'), isFalse);
        expect(json['folders'][0]['thumbnail'], base64Encode(bytes));
        expect(json['version'], 2);
        final stripped = await omitBackupPictures(full);
        expect(stripped, await db.exportBackup(includePictures: false));
        expect(stripped, isNot(contains(base64Encode(bytes))));
        await db.saveSnapshot();
        final saved = await db.readSnapshot((await db.snapshots()).first);
        expect(saved, full);
        await db.deleteFolder(a);
        final review = await db.reviewBackup(saved);
        expect(review.newIds, {a});
        expect(review.addedCovers, 1);
        expect(review.pictures, 1);
        expect(review.verified, isTrue);
        await db.applyBackup(review);
        final restored = (await db.folderCovers())[a]!;
        expect(restored, isNot(id));
        expect(await db.picture(restored), bytes);
        final history = await db.history();
        await db.importBackup(full);
        expect((await db.folderCovers())[a], restored);
        expect(await db.history(), history);
        await db.addToFolder(a, [123]);
        await db.setCover(a, 123);
        final conflict = await db.reviewBackup(full);
        expect(conflict.conflicts.single.localId, 123);
        expect(conflict.conflicts.single.incomingImage, bytes);
        await db.importBackup(full);
        expect((await db.folderCovers())[a], 123);
        await db.applyBackup(conflict, replaceCovers: {a});
        final updated = (await db.folderCovers())[a]!;
        expect(await db.picture(updated), bytes);
        await expectLater(
          db.applyBackup(conflict, replaceCovers: {a}),
          throwsFormatException,
        );
        await db.restoreFolders((await db.history()).first.id);
        expect((await db.folderCovers())[a], 123);
        await db.setCover(a, null);
        await db.importBackup(full);
        final beforeClear = (await db.folderCovers())[a]!;
        await db.setCover(a, null);
        expect((await db.folderCovers())[a], 123);
        await db.restoreFolders((await db.history()).first.id);
        expect((await db.folderCovers())[a], beforeClear);
        await db.setCover(a, null);
        for (int i = 0; i < 11; i++) await db.renameFolder(a, '本机$i');
        expect(await db.picture(id), isNull);
      });
    },
  );
  test(
    'folder order and covers survive history and portable backups',
    () async {
      final db = BookmarkLibraryStore(2102);
      await db.prependArtworks(BookmarkVisibility.public, [
        _artwork(1)..totalBookmarks = 50,
        _artwork(2)..pageCount = 99,
      ]);
      final id = await db.createFolder('A');
      await db.addToFolder(id, [2, 1]);
      expect((await db.folderCovers())[id], 2);
      await db.setCover(id, 1);
      await db.setFolderSort(id, FolderSort.popular);
      expect(await db.folderArtworkIds(id), [1, 2]);
      await db.setFolderSort(id, FolderSort.pages);
      expect(await db.folderArtworkIds(id), [2, 1]);
      await db.reorderWorks(id, [1, 2]);
      await expectLater(db.reorderWorks(id, [1]), throwsStateError);
      await db.restoreFolders((await db.history()).first.id);
      expect(await db.folderSort(id), FolderSort.pages);
      final data = jsonDecode(await db.exportBackup());
      final other = BookmarkLibraryStore(2103);
      await other.importBackup(_legacyCopy(data, 2103));
      expect(await other.folderSort(id), FolderSort.pages);
      expect((await other.folderCovers())[id], 1);
      await db.removeFromFolder(id, [1]);
      expect((await db.folderCovers())[id], 2);
    },
  );

  test(
    'rediscovery keeps order across scope changes and rejects stale progress',
    () async {
      final db = BookmarkLibraryStore(3801);
      final round = LibraryRound('first', [9, 7, 8, 4, 2]);
      final old = await db.saveRound('a', round);
      round.moveTo(round.ids, 3);
      await db.saveCursor(old, round.cursor);
      final restored = (await BookmarkLibraryStore(3801).rounds('a'))[false]!;
      final current = restored.remainingScope([44, 2, 9, 8, 4]);
      expect(current, [9, 8, 4, 2]);
      expect(current[restored.resumeOffset(current)], 4);
      expect(await db.rounds('b'), isEmpty);
      expect(await BookmarkLibraryStore(3802).rounds('a'), isEmpty);
      await db.saveRound('a', LibraryRound('second', [2, 8]));
      await db.saveCursor(old, 1);
      expect((await db.rounds('a'))[false]!.cursor, 0);
      await db.clearRounds('a');
      expect(await db.rounds('a'), isEmpty);
    },
  );

  test(
    'daily picks stay fixed, rotate, and avoid recent batches across midnight',
    () async {
      final db = BookmarkLibraryStore(3803);
      final now = DateTime(2027, 3, 1, 23, 59);
      final tomorrow = now.add(const Duration(minutes: 2));
      final ids = List.generate(130, (i) => i + 1);
      final first = await db.makeRound(
        ids,
        ShuffleStyle.random,
        dailySize: 30,
        now: now,
      );
      expect(first.ids, hasLength(30));
      await db.saveRound('a', first);
      await db.saveCursor(first.savedId!, 20);
      await db.saveRound('a', LibraryRound('shuffle', ids, date: now));
      final saved = await db.rounds('a', now: now);
      expect(saved[true]!.ids, first.ids);
      expect(saved[true]!.cursor, 20);
      expect(saved[false]!.cursor, 0);
      final second = await db.makeRound(
        ids,
        ShuffleStyle.random,
        dailySize: 50,
        now: now,
        previous: first.ids,
      );
      expect(second.ids.toSet().intersection(first.ids.toSet()), isEmpty);
      await db.saveRound('a', second);
      expect((await db.rounds('a', now: tomorrow)).keys, [false]);
      final third = await db.makeRound(
        ids,
        ShuffleStyle.random,
        dailySize: 100,
        now: tomorrow,
      );
      expect(third.ids, hasLength(100));
      expect(third.ids.toSet(), hasLength(100));
      expect(
        third.ids.take(50).toSet().intersection({...first.ids, ...second.ids}),
        isEmpty,
      );
    },
  );

  test(
    'rediscovery respects exclusions, indexed age, alias topics and authors',
    () async {
      final db = BookmarkLibraryStore(3804);
      final now = DateTime(2027, 1, 20);
      final views = {
        1: now.millisecondsSinceEpoch,
        2: now.subtract(const Duration(days: 60)).millisecondsSinceEpoch,
      };
      final ids = [1, 2, 3, 4, 5, 6];
      await db.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          for (final id in ids)
            _artwork(id)
              ..user.id = id % 2 + 1
              ..tags = [
                Tags(
                  name: id.isEven
                      ? '海'
                      : id == 1
                      ? 'GBC'
                      : 'ガルクラ',
                ),
              ],
        ],
      );
      final rested = await db.makeRound(
        ids,
        ShuffleStyle.rested,
        views: views,
        now: now,
      );
      expect(rested.ids.last, 1);
      expect(rested.ids[4], 2);
      for (final days in [7, 30, 90]) {
        final filtered = await db.makeRound(
          ids,
          ShuffleStyle.random,
          views: views,
          now: now,
          avoidDays: days,
        );
        expect(
          filtered.ids,
          unorderedEquals(days == 90 ? ids.skip(2) : ids.skip(1)),
        );
      }
      final old = await db.makeRound(ids, ShuffleStyle.older);
      expect(old.ids, ids.reversed.toList());
      for (final mode in [ShuffleStyle.topics, ShuffleStyle.authors]) {
        final round = await db.makeRound(ids, mode);
        expect(round.ids, unorderedEquals(ids));
        for (int i = 1; i < ids.length; i++) {
          expect(round.ids[i].isEven, isNot(round.ids[i - 1].isEven));
        }
      }
    },
  );

  test(
    'statistics deduplicate visibility, manual folders, authors and aliases',
    () async {
      final store = BookmarkLibraryStore(3901);
      final now = DateTime(2027, 1, 10);
      final views = {
        1: now.millisecondsSinceEpoch,
        2: now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
        3: now.subtract(const Duration(days: 60)).millisecondsSinceEpoch,
        5: now.add(const Duration(days: 1)).millisecondsSinceEpoch,
        99: now.millisecondsSinceEpoch,
      };
      final a = _artwork(1)
        ..user.name = '同名'
        ..tags = [
          Tags(name: 'ガルクラ', translatedName: 'Girls Band Cry'),
          Tags(name: 'GBC'),
        ];
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          a,
          _artwork(2)
            ..user.name = '同名'
            ..tags = [Tags(name: 'GBC')],
          _artwork(3)
            ..user.id = 2
            ..user.name = '同名'
            ..tags = [Tags(name: '星空', translatedName: 'starry sky')],
        ],
      );
      await store.savePage(
        visibility: BookmarkVisibility.private,
        requestedUrl: null,
        nextUrl: 'next',
        artworks: [
          a,
          _artwork(4)
            ..user.id = 3
            ..tags = [Tags(name: '夜空')],
          _artwork(5)..user.id = 3,
        ],
      );
      await store.savePage(
        visibility: BookmarkVisibility.public,
        refresh: true,
        requestedUrl: null,
        nextUrl: 'in-progress',
        artworks: [_artwork(99)],
      );
      await store.saveAliases([
        ['星空', '夜空'],
      ]);
      await store.addToFolder(await store.createFolder('a'), [1, 99]);
      await store.addToFolder(await store.createFolder('b'), [1]);
      await store.createFolder('自动', rule: TagQuery.parse('GBC'));
      final before = await store.exportBackup();
      final stats = await store.insights(
        visibility: null,
        views: views,
        now: now,
      );
      expect(stats.ids, unorderedEquals([1, 2, 3, 4, 5]));
      expect(stats.counts, {'public': 3, 'private': 3});
      expect(stats.incomplete, ['private']);
      expect(stats.authors, hasLength(3));
      expect(stats.tags, hasLength(2));
      expect(
        stats.tags.singleWhere((r) => r.label == '星空').ids,
        unorderedEquals([3, 4]),
      );
      expect(stats.filed, [1]);
      expect(stats.unfiled, unorderedEquals([2, 3, 4, 5]));
      expect(stats.recent, unorderedEquals([1, 2]));
      expect(stats.older, [3]);
      expect(stats.unknown, unorderedEquals([4, 5]));
      expect(stats.tagged, 4);
      expect(stats.recentTagged, 2);
      expect(
        stats.difference(
          stats.changes.singleWhere((r) => r.key == tagKey('GBC')),
        ),
        .5,
      );
      expect(
        stats.difference(stats.changes.singleWhere((r) => r.label == '星空')),
        -.5,
      );
      final weekly = await store.insights(
        visibility: BookmarkVisibility.public,
        views: views,
        days: 7,
        now: now,
      );
      expect(weekly.ids, [1, 2, 3]);
      expect(weekly.recent, [1]);
      expect(weekly.incomplete, isEmpty);
      final private = await store.insights(
        visibility: BookmarkVisibility.private,
        views: views,
        days: 90,
        now: now,
      );
      expect(private.ids, [1, 4, 5]);
      expect(
        (await BookmarkLibraryStore(
          3902,
        ).insights(visibility: null, views: views)).ids,
        isEmpty,
      );
      expect(await store.exportBackup(), before);
    },
  );

  test(
    'statistics include ID-only restores without inferring interests',
    () async {
      final store = BookmarkLibraryStore(3903);
      await store.importBackup(
        jsonEncode({
          'accountId': 3903,
          'version': 1,
          'folders': [],
          'cursors': {},
          'index': {
            'public': [51, 52],
            'private': [],
          },
        }),
      );
      final stats = await store.insights(visibility: null, views: null);
      expect(stats.ids, [51, 52]);
      expect(stats.missingAuthors, 2);
      expect(stats.authors, isEmpty);
      expect(stats.tags, isEmpty);
      expect(stats.historyAvailable, isFalse);
      expect(stats.changes, isEmpty);
      expect(stats.unfiled, stats.ids);
    },
  );

  test(
    'filing learns scoped tags, authors and folder names with one undo',
    () async {
      final store = BookmarkLibraryStore(4001);
      Illusts work(int id, int author, List<String> tags) => _artwork(id)
        ..user.id = author
        ..user.name = '绘师$author'
        ..tags = tags.map((t) => Tags(name: t)).toList();
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          work(1, 10, ['GBC', '原创']),
          work(2, 10, ['ガルクラ']),
          work(3, 11, ['Girls Band Cry', '夜空', '星空', '原创']),
          work(4, 10, ['星空', '原创']),
          work(5, 12, ['夜空', '海边', '原创']),
          work(6, 13, ['原创']),
        ],
      );
      await store.savePage(
        visibility: BookmarkVisibility.private,
        requestedUrl: null,
        nextUrl: 'more',
        artworks: [
          work(3, 11, ['GBC', '星空']),
          work(7, 10, ['GBC', '星空']),
        ],
      );
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: 'staging',
        refresh: true,
        artworks: [
          work(8, 10, ['GBC']),
        ],
      );
      await store.saveAliases([
        ['星空', '夜空'],
      ]);
      final music = await store.createFolder('音乐');
      final sea = await store.createFolder('海边');
      final smart = await store.createFolder('自动', rule: TagQuery.parse('星空'));
      await store.addToFolder(music, [1, 2]);
      expect(await store.folderArtworkIds(smart), contains(3));
      final before = await store.history();
      final plan = await store.filingPlan(BookmarkVisibility.public);
      expect(plan.unfiled, 4);
      expect(plan.incomplete, isFalse);
      expect(plan.groups, hasLength(3));
      final known = plan.groups.singleWhere((g) => g.folderId == music);
      expect(known.ids, unorderedEquals([3, 4]));
      expect(known.reason(3), contains('标签'));
      expect(known.reason(4), contains('画师'));
      final beach = plan.groups.singleWhere((g) => g.folderId == sea);
      expect(beach.ids, [5]);
      final stars = plan.groups.singleWhere((g) => g.create);
      expect(stars.name, '星空');
      expect(plan.search('夜空'), [stars]);
      expect(stars.ids, [3, 4, 5]);
      final all = await store.filingPlan(null);
      expect(all.unfiled, 5);
      expect(all.incomplete, isTrue);
      expect(
        all.groups.singleWhere((g) => g.name == '星空').ids,
        unorderedEquals([3, 4, 5, 7]),
      );
      expect(
        (await store.filingPlan(BookmarkVisibility.private)).groups,
        isEmpty,
      );
      expect(
        (await BookmarkLibraryStore(4002).filingPlan(null)).groups,
        isEmpty,
      );
      expect(await store.history(), before);
      await expectLater(
        BookmarkLibraryStore(4002).applyFiling(plan, {
          known: {3},
        }),
        throwsArgumentError,
      );
      await expectLater(
        store.applyFiling(plan, {
          known: {5},
        }),
        throwsArgumentError,
      );
      await store.applyFiling(plan, {
        known: {3},
        stars: {3, 4},
      });
      expect(await store.folderArtworkIds(music), [1, 2, 3]);
      expect(await store.folderArtworkIds((await store.folders()).last.id), [
        3,
        4,
      ]);
      expect(await store.folderArtworkIds(sea), isEmpty);
      expect(await store.folderArtworkIds(smart), contains(3));
      final history = await store.history();
      expect(history.length, before.length + 1);
      await store.restoreFolders(history.first.id);
      expect(await store.folderArtworkIds(music), [1, 2]);
      expect((await store.folders()).map((f) => f.id), [music, sea, smart]);
    },
  );

  test(
    'filing rejects stale selections atomically before creating folders',
    () async {
      final store = BookmarkLibraryStore(4003);
      await store.savePage(
        visibility: BookmarkVisibility.public,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          for (int i = 1; i <= 3; i++)
            _artwork(i)..tags = [Tags(name: '雪景'), Tags(name: '小镇')],
        ],
      );
      final folder = await store.createFolder('雪景');
      final plan = await store.filingPlan(null);
      final fresh = plan.groups.singleWhere((g) => g.create);
      final known = plan.groups.singleWhere((g) => !g.create);
      await store.renameFolder(folder, '冬日');
      await expectLater(
        store.applyFiling(plan, {
          fresh: {2},
          known: {1},
        }),
        throwsStateError,
      );
      await store.addToFolder(folder, [2]);
      final before = await store.history();
      await expectLater(
        store.applyFiling(plan, {
          fresh: {1, 2},
        }),
        throwsStateError,
      );
      expect(await store.history(), before);
      expect(await store.folderArtworkIds(folder), [2]);
      expect(await store.folders(), hasLength(1));
      await store.createFolder('小镇');
      await expectLater(
        store.applyFiling(plan, {
          fresh: {3},
        }),
        throwsStateError,
      );
      expect(await store.folders(), hasLength(2));
    },
  );

  testWidgets('filing preview can be edited and cancelled before committing', (
    tester,
  ) async {
    const scope = BookmarkVisibility.public;
    final store = BookmarkLibraryStore(4004);
    prepareLibraryImages();
    await tester.binding.setSurfaceSize(const pixez_ui.Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> animate() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.runAsync(() async {
      const url = 'https://example.com/collection-test.png';
      await store.savePage(
        visibility: scope,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          for (final id in [701, 702, 703])
            _artwork(id)
              ..tags = [Tags(name: '山谷')]
              ..imageUrls = ImageUrls(squareMedium: url, medium: url, large: url),
        ],
      );
      await tester.pumpWidget(_navigationApp(
        const BookmarkLibraryPage(accountId: 4004, visibility: scope),
      ));
      await _waitFor(tester, find.byType(IllustCard));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byTooltip('更多').first);
      await animate();
      await tester.tap(find.text('智能辅助整理'));
      await _waitFor(tester, find.text('建议新建普通夹'));
      await animate();
      expect(find.text('已选 0 件 · 0 条归类'), findsOneWidget);
      await tester.tap(find.byType(pixez_ui.Checkbox).first);
      await animate();
      await tester.tap(find.text('山谷'));
      await animate();
      await _waitFor(tester, find.text('ID 701'));
      await tester.tap(find.text('ID 701'));
      await animate();
      await tester.tap(find.text('完成选择'));
      await animate();
      expect(find.text('已选 2 件 · 2 条归类'), findsOneWidget);
      await tester.tap(find.text('预览归类'));
      await animate();
      expect(find.text('新建 · 山谷'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await animate();
      expect(find.text('已选 2 件 · 2 条归类'), findsOneWidget);
      await tester.tap(find.text('预览归类'));
      await animate();
      await tester.tap(find.text('应用归类'));
      await animate();
      await tester.tap(find.text('取消'));
      await animate();
      expect(await store.folders(), isEmpty);
      await tester.tap(find.text('应用归类'));
      await animate();
      await tester.tap(find.text('确认整理'));
      await _waitFor(tester, find.text('查看历史'));
      final folder = (await store.folders()).single;
      expect(await store.folderArtworkIds(folder.id), [702, 703]);
      await tester.pump(const Duration(seconds: 6));
      await animate();
    });
  });

  testWidgets('PixEz library supports range shuffle, search and folders', (
    tester,
  ) async {
    const scope = BookmarkVisibility.public;
    final store = BookmarkLibraryStore(126);
    prepareLibraryImages();
    await tester.binding.setSurfaceSize(const pixez_ui.Size(393, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      final tall = _artwork(555)
        ..height = 260
        ..user.name = 'MiZu'
        ..user.account = 'mizu_pixiv'
        ..tags = [Tags(name: '冬景')];
      tall.width = 100;
      final url = 'https://example.com/collection-test.png';
      tall.imageUrls = ImageUrls(squareMedium: url, medium: url, large: url);
      await store.savePage(
        visibility: scope,
        requestedUrl: null,
        nextUrl: null,
        artworks: [
          tall,
          _artwork(556)
            ..imageUrls = tall.imageUrls
            ..user = tall.user
            ..tags = tall.tags,
          for (final id in [557, 558])
            _artwork(id)
              ..imageUrls = tall.imageUrls
              ..tags = [Tags(name: '海岸')]
              ..user.id = id,
        ],
      );
      await tester.pumpWidget(
        pixez_ui.MaterialApp(
          theme: pixez_ui.ThemeData(
            useMaterial3: true,
            splashFactory: pixez_ui.InkRipple.splashFactory,
          ),
          locale: const pixez_ui.Locale('zh'),
          localizationsDelegates: [
            AppLocalizations.delegate,
            ...pixez_ui.GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const BookmarkLibraryPage(accountId: 126, visibility: scope),
        ),
      );
      await _waitFor(tester, find.byType(IllustCard));
    });
    expect(find.byType(WaterfallFlow), findsOneWidget);
    expect(tester.takeException(), isNull);

    expect(find.text('收藏夹'), findsOneWidget);
    expect(find.byTooltip('跳转到指定位置'), findsOneWidget);
    await tester.binding.setSurfaceSize(const pixez_ui.Size(320, 640));
    await tester.pump();
    expect(find.byTooltip('范围打乱'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const pixez_ui.Size(393, 800));
    await tester.pump();
    await tester.tap(find.byTooltip('多选'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已选 0 项'), findsOneWidget);
    expect(find.text('范围打乱'), findsNothing);
    Future<void> batchChoice(String title) async {
      await tester.tap(find.byTooltip('批量选择'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await batchChoice('全选本页');
    expect(find.text('已选 4 项'), findsOneWidget);
    await batchChoice('反选本页');
    expect(find.text('已选 0 项'), findsOneWidget);
    await batchChoice('按范围选择');
    await tester.enterText(find.byType(pixez_ui.TextFormField).first, '3');
    await tester.pump();
    await tester.tap(find.text('加入选择'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已选 2 项'), findsOneWidget);
    await batchChoice('清空选择');
    await tester.tap(find.byType(pixez_ui.Checkbox).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('找相似'));
      await _waitFor(tester, find.text('相似收藏 · 1'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await _waitFor(tester, find.byType(IllustCard));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(IllustCard), findsOneWidget);
    await tester.tap(find.text('冬景 · 1'));
    await tester.pump();
    expect(find.byTooltip('清空相似筛选'), findsOneWidget);
    await tester.tap(find.byTooltip('清空相似筛选'));
    await tester.pump();
    expect(find.byTooltip('清空相似筛选'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('退出多选'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      for (
        var n = 0;
        n < 100 &&
            find
                .byWidgetPredicate(
                  (w) =>
                      w is pixez_ui.LinearProgressIndicator && w.value == null,
                )
                .evaluate()
                .isNotEmpty;
        n++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.tap(find.byTooltip('更多').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      final history = IllustPersistProvider();
      await history.open();
      await history.beginReading(
        IllustPersist(
          illustId: 555,
          userId: 1,
          pictureUrl: '',
          time: DateTime.now().millisecondsSinceEpoch,
          title: '',
          userName: '',
        ),
        126,
        ['冬景'],
      );
      await tester.tap(find.text('收藏统计与兴趣分析'));
      await _waitFor(tester, find.text('已索引作品'));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('私密'));
      await _waitFor(tester, find.text('当前范围还没有已索引的收藏。'));
      await tester.tap(find.text('全部'));
      await _waitFor(tester, find.text('收藏夹覆盖率'));
      await tester.tap(find.text('近 7 天'));
      await _waitFor(tester, find.text('近 7 天打开过'));
      await tester.drag(find.byType(pixez_ui.CustomScrollView).last, const pixez_ui.Offset(0, -480));
      await tester.pumpAndSettle();
      expect(find.text('+50.0 个百分点'), findsOneWidget);
      await tester.ensureVisible(find.text('近期').first);
      await tester.tap(find.text('近期').first);
      await _waitFor(tester, find.byType(IllustCard));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('近 7 天 · 冬景'), findsOneWidget);
      expect(find.byType(IllustCard), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await _waitFor(tester, find.text('兴趣变化'));
      await tester.drag(find.byType(pixez_ui.CustomScrollView).last, const pixez_ui.Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('未分类'));
      await _waitFor(tester, find.byType(IllustCard));
    });
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('重温'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await _waitFor(tester, find.text('收藏夹覆盖率'));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('更多').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('自动备份'));
      await _waitFor(tester, find.text('查看与合并'));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    const channel = MethodChannel('com.perol.dev/saf');
    String? exported;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'createFile') return 'content://test/backup';
      if (call.method == 'writeUri')
        exported = utf8.decode((call.arguments['data'] as List).cast<int>());
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.runAsync(() async {
      final expected = await store.readSnapshot(
        (await store.snapshots()).first,
      );
      await tester.tap(find.byTooltip('导出此快照').first);
      await _waitFor(tester, find.text('已导出备份'));
      expect(exported, expected);
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('更多').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('自动备份'));
      await _waitFor(tester, find.text('查看与合并'));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('查看与合并').first);
      await _waitFor(tester, find.text('合并备份？'));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.runAsync(() async {
      final a = await store.createFolder('Alpha');
      final b = await store.createFolder('Beta');
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(IllustCard).first),
      );
      await Future<void>.delayed(const Duration(milliseconds: 650));
      await gesture.up();
      await _waitFor(tester, find.text('Alpha'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Alpha'));
      await tester.pump();
      await tester.enterText(find.byType(pixez_ui.TextField), 'bet');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Alpha'), findsNothing);
      await tester.tap(find.text('Beta'));
      await tester.pump();
      await tester.tap(find.text('加入 1 件到 2 个夹'));
      await _waitFor(tester, find.text('已加入到 2 个收藏夹'));
      expect(await store.folderArtworkIds(a), [555]);
      expect(await store.folderArtworkIds(b), [555]);
    });
    await tester.pump(const Duration(milliseconds: 500));
    final firstCard = find.byType(IllustCard).first;
    List<int> visibleIds() => tester
        .widget<IllustCard>(firstCard)
        .iStores!
        .map((store) => store.illusts!.id)
        .toList();
    expect(visibleIds(), [555, 556, 557, 558]);

    await tester.tap(find.byTooltip('更多').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() async {
      await tester.tap(find.text('检查重复作品'));
      await _waitFor(tester, find.text('重复作品 · 1'));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.widgetWithText(pixez_ui.FilterChip, 'Beta'));
    await tester.pump();
    await tester.tap(find.text('应用整理 · 移除 1 条归类'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() async {
      expect((await store.repeatedWorks())[555], hasLength(2));
    });
    await tester.tap(find.text('重置'));
    await tester.pump();
    await tester.tap(find.text('批量选择保留夹'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(pixez_ui.ListTile, 'Alpha').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('应用整理 · 移除 1 条归类'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() async {
      await tester.tap(find.text('确认整理'));
      await _waitFor(tester, find.text('已整理重复作品'));
      expect(await store.repeatedWorks(), isEmpty);
      final folders = await store.folders();
      expect(
        await store.folderArtworkIds(
          folders.firstWhere((f) => f.name == 'Alpha').id,
        ),
        [555],
      );
      expect(
        await store.folderArtworkIds(
          folders.firstWhere((f) => f.name == 'Beta').id,
        ),
        isEmpty,
      );
    });
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('范围打乱'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final fields = find.byType(pixez_ui.TextFormField);
    final shuffle = find.widgetWithText(pixez_ui.TextButton, '打乱此范围');
    await tester.enterText(fields.first, '4');
    await tester.enterText(fields.last, '3');
    await tester.pump();
    expect(tester.widget<pixez_ui.TextButton>(shuffle).onPressed, isNull);
    await tester.enterText(fields.first, '2');
    await tester.pump();
    expect(tester.widget<pixez_ui.TextButton>(shuffle).onPressed, isNotNull);
    await tester.runAsync(() async {
      await tester.tap(shuffle);
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(556)));
    });
    await tester.pump(const Duration(milliseconds: 350));
    expect(visibleIds(), unorderedEquals([556, 557]));
    expect(find.text('原顺序第 2–3 条 · 2 件'), findsOneWidget);
    expect(find.text('1–2 / 2'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('恢复顺序'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(555)));
    });
    expect(visibleIds(), [555, 556, 557, 558]);

    pixez_ui.ScaffoldMessenger.of(tester.element(find.text('重温'))).clearSnackBars();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('重温'));
      await _waitFor(tester, find.text('收藏重温'));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('范围打乱 · 2–3'), findsOneWidget);
    await tester.tap(find.text('作者均衡'));
    await tester.ensureVisible(find.text('生成今日重温'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('生成今日重温'));
      await _waitFor(tester, find.textContaining('每日重温 · 作者均衡'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(555)));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleIds(), unorderedEquals([555,556,557,558]));
    final dailyOrder=visibleIds().toList();
    await tester.runAsync(() async {
      final firstCard=tester.widget<IllustCard>(find.byType(IllustCard).first);
      firstCard.onArtworkChanged!(dailyOrder[1]);
      await tester.pump();
      await tester.tap(find.text('恢复顺序'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(555)));
      await tester.tap(find.text('重温'));
      await _waitFor(tester,find.text('继续第 3 件 · 共 4 件'));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() async {
      await tester.tap(find.text('继续第 3 件 · 共 4 件'));
      await _waitFor(tester,find.text('3–4 / 4'));
      await _waitFor(tester,find.byType(IllustCard));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(visibleIds(), dailyOrder.skip(2).toList());
    await tester.runAsync(() async {
      await tester.tap(find.text('恢复顺序'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(555)));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('搜索收藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byTooltip('高级筛选'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(pixez_ui.TextField).last, '冬景，');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('应用筛选'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(557)));
    });
    expect(visibleIds(), [557, 558]);
    await tester.tap(find.text('清除筛选'));
    await tester.pump();
    expect(find.byTooltip('高级筛选'), findsOneWidget);
    await tester.enterText(find.byType(pixez_ui.TextField), 'artwork 555');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _waitFor(tester, find.text('1 条结果'));
    });
    expect(find.text('全部收藏（含私密）'), findsOneWidget);
    final tag = find.widgetWithText(pixez_ui.ActionChip, '冬景');
    await tester.enterText(find.byType(pixez_ui.TextField), '冬');
    await tester.runAsync(() async {
      await _waitFor(tester, tag);
      await tester.tap(tag);
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(556)));
    });
    expect(visibleIds(), [555, 556]);
    expect(tag, findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(pixez_ui.TextButton, '打乱结果'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(556)));
    });
    expect(visibleIds(), unorderedEquals([555, 556]));
    expect(find.text('恢复顺序'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(find.widgetWithText(pixez_ui.ListTile, '冬景'), findsOneWidget);
    await tester.tap(find.text('作者'));
    await tester.pump();
    expect(find.widgetWithText(pixez_ui.ListTile, '冬景'), findsNothing);
    await tester.enterText(find.byType(pixez_ui.TextField), '@mizu_pixiv');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _waitFor(tester, find.text('1 位作者'));
      await tester.tap(find.text('MiZu'));
      await _waitFor(tester, find.byKey(const pixez_ui.ValueKey(556)));
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(visibleIds(), [555, 556]);
    expect(find.text('打乱结果'), findsOneWidget);
    final authorBar = find.widgetWithText(pixez_ui.AppBar, 'MiZu');
    expect(
      find.descendant(of: authorBar, matching: find.byTooltip('作者主页')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: authorBar,
        matching: find.byType(pixez_ui.BackButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('1 位作者'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(
      find.widgetWithText(pixez_ui.ListTile, '@mizu_pixiv'),
      findsOneWidget,
    );

    final searchBar = find.ancestor(
      of: find.byType(pixez_ui.TextField),
      matching: find.byType(pixez_ui.AppBar),
    );
    await tester.tap(
      find.descendant(
        of: searchBar,
        matching: find.byType(pixez_ui.BackButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.tap(find.byTooltip('新建收藏夹'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(pixez_ui.TextField), '测试收藏夹');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('新建'));
      await _waitFor(tester, find.text('测试收藏夹'));
      expect((await store.folders()).last.name, '测试收藏夹');
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    await tester.runAsync(() async {
      await _waitFor(tester, find.text('这个收藏夹还是空的'));
      expect(find.byTooltip('夹内排序与封面'), findsOneWidget);
      await tester.tap(find.byTooltip('夹内排序与封面'));
      await _waitFor(tester, find.text('设置封面'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await store.createFolder('第二个收藏夹');
      await tester.tap(find.text('收藏夹'));
      await _waitFor(tester, find.text('调整收藏夹顺序'));
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('调整收藏夹顺序'));
      await _waitFor(tester, find.byType(pixez_ui.ReorderableListView));
    });
    await tester.pumpAndSettle();
    final list = tester.widget<pixez_ui.ReorderableListView>(
      find.byType(pixez_ui.ReorderableListView),
    );
    expect(find.byIcon(pixez_ui.Icons.drag_handle), findsNWidgets(4));
    list.onReorderItem!(3, 0);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('保存'));
      await _waitFor(tester, find.text('测试收藏夹'));
      expect((await store.folders()).first.name, '第二个收藏夹');
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多').first);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('收藏夹历史'));
      await _waitFor(tester, find.text('调整顺序前'));
    });
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('调整顺序前'));
    await tester.pumpAndSettle();
    expect(find.text('确认恢复'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      expect((await store.folders()).first.name, '第二个收藏夹');
    });
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      const url = 'https://example.com/collection-test.png';
      final library = BookmarkLibraryStore(3805);
      await library.savePage(visibility: scope, requestedUrl: null, nextUrl: null, artworks: [
        for (var i=1; i<=50; i++) _artwork(i)
          ..imageUrls = ImageUrls(squareMedium: url, medium: url, large: url),
      ]);
      await tester.pumpWidget(_navigationApp(const BookmarkLibraryPage(
          key: pixez_ui.ValueKey('round-scroll'), accountId: 3805, visibility: scope)));
      await _waitFor(tester,find.byType(IllustCard));
      await tester.tap(find.text('打乱'));
      await _waitFor(tester,find.textContaining('进度 0/50'));
      await _waitFor(tester,find.byType(IllustCard));
      await tester.drag(find.byType(WaterfallFlow),const pixez_ui.Offset(0,-1000));
      for(var i=0;i<30;i++){
        await tester.pump(const Duration(milliseconds:100));
      }
      expect(find.textContaining('进度 0/50'), findsNothing);
      final key=Rediscovery.scopeKey(['bookmarks','public']);
      expect((await library.rounds(key))[false]!.cursor, greaterThan(0));
      await tester.tap(find.byTooltip('下一批'));
      await _waitFor(tester,find.textContaining('进度 40/50'));
      expect((await library.rounds(key))[false]!.cursor,40);
    });
    expect(tester.takeException(), isNull);
  });
}

pixez_ui.MaterialApp _navigationApp(pixez_ui.Widget home) =>
    pixez_ui.MaterialApp(
      theme: pixez_ui.ThemeData(
        splashFactory: pixez_ui.InkRipple.splashFactory,
      ),
      locale: const pixez_ui.Locale('zh'),
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...pixez_ui.GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (finder.evaluate().isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(finder, findsOneWidget);
}

Illusts _artwork(int id) => Illusts(
  id: id,
  title: 'Artwork $id',
  type: 'illust',
  imageUrls: ImageUrls(squareMedium: '', medium: '', large: ''),
  caption: '',
  restrict: 0,
  user: User(
    id: 1,
    name: '',
    account: '',
    profileImageUrls: ProfileImageUrls(medium: ''),
  ),
  tags: [],
  tools: [],
  createDate: '',
  pageCount: 1,
  width: 1,
  height: 1,
  sanityLevel: 0,
  xRestrict: 0,
  metaPages: [],
  totalView: 0,
  totalBookmarks: 0,
  isBookmarked: true,
  visible: true,
  isMuted: false,
  illustAIType: 0,
  totalComments: null,
);
