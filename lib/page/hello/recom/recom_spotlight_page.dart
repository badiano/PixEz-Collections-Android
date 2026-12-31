import 'package:pixez/component/scroll_speed.dart';
import 'package:pixez/page/hello/recom/feed_preferences.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/feed_progress.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/page/hello/recom/home_topics.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/page/hello/recom/home_recommendations.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/illust.dart';
import 'package:mobx/mobx.dart' show runInAction;
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/hello/recom/recom_user_road.dart';
import 'package:pixez/page/hello/recom/recom_user_store.dart';
import 'package:pixez/page/hello/recom/spotlight_store.dart';
import 'package:pixez/page/soup/soup_page.dart';
import 'package:pixez/page/spotlight/spotlight_page.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

class RecomSpolightPage extends StatelessWidget {
  const RecomSpolightPage({super.key});

  @override
  Widget build(BuildContext context) => Observer(
    builder: (_) {
      final viewer = int.tryParse(accountStore.now?.userId ?? '');
      return _HomeFeed(key: ValueKey(viewer), viewer: viewer);
    },
  );
}

class _HomeFeed extends StatefulWidget {
  const _HomeFeed({super.key, required this.viewer});
  final int? viewer;

  @override
  State<_HomeFeed> createState() => _HomeFeedState();
}

class _HomeFeedState extends State<_HomeFeed>
    with AutomaticKeepAliveClientMixin {
  String get _preference => 'personal_home_${widget.viewer}';
  String get _topicsKey => 'topics_$_preference';
  late TagQuery _topics;
  late bool _personal;
  bool _busy = false;
  int _feedGeneration = 0;

  HomeRecommendations? _personalSource;
  final _comparison = FeedComparison();

  Future<void> _preferences([Illusts? work]) async {
    final source = _personalSource;
    if (source == null) return;
    final applied = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FeedPreferences(
        memory: source.memory,
        comparison: _comparison,
        bookmarkTopics: source.bookmarkTopics,
        viewedTopics: source.viewedTopics,
        resolve: source.concept,
        tags: work?.tags.map((t) => t.name).toList() ?? const [],
      ),
    );
    if (applied != true || !mounted || source != _personalSource) return;
    await source.memory.save();
    if (_busy) await _pendingLoad;
    if (!mounted || source != _personalSource) return;
    if (work == null) {
      await _switchMode(true, refresh: true);
    } else {
      runInAction(
        () => _lightingStore.iStores.removeWhere(
          (item) => item.illusts != null && source.excluded(item.illusts!),
        ),
      );
      setState(() {});
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存，后续推荐使用新偏好')));
    }
  }

  Future<void> _feedback(Illusts work, VoidCallback save) async {
    final source = _personalSource;
    if (source == null) return;
    final memory = source.memory;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('为什么推荐给我'),
              subtitle: Text(source.reason(work)),
            ),
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: const Text('保存作品'),
              onTap: () => Navigator.pop(ctx, 'save'),
            ),
            if (work.tags.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.thumb_up_outlined),
                title: const Text('调整作品标签'),
                onTap: () => Navigator.pop(ctx, 'like'),
              ),
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('不感兴趣，隐藏这件作品'),
              onTap: () => Navigator.pop(ctx, 'hide'),
            ),
            ListTile(
              leading: const Icon(Icons.person_remove_outlined),
              title: Text(
                memory.less.contains(work.user.id) ? '恢复推荐此作者' : '减少推荐此作者',
              ),
              onTap: () => Navigator.pop(ctx, 'less'),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('重置推荐记录与反馈'),
              subtitle: const Text('清除临时偏好和推荐对比，保留收藏、浏览历史、推荐标签和探索比例'),
              onTap: () => Navigator.pop(ctx, 'reset'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null || source != _personalSource) return;
    if (action == 'save') {
      save();
      return;
    }
    if (action == 'like') {
      await _preferences(work);
      return;
    }
    if (action == 'reset') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('清空推荐记录和反馈？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('重置'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted || source != _personalSource) return;
      _comparison.start(reset: true);
      await memory.reset();
    } else {
      final hide = action == 'hide';
      final generation = _feedGeneration;
      final list = _lightingStore.iStores;
      final index = list.indexWhere((s) => s.illusts?.id == work.id);
      final item = index < 0 ? null : list[index];
      final wasReduced = memory.less.contains(work.user.id);
      if (hide) {
        memory.hide(work);
        if (item != null) runInAction(() => list.removeAt(index));
      } else if (wasReduced) {
        memory.restoreAuthor(work.user.id);
      } else {
        memory.reduce(work);
      }
      await memory.save();
      if (!mounted || source != _personalSource) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              hide
                  ? '已隐藏这件作品'
                  : wasReduced
                  ? '已恢复推荐此作者'
                  : '已减少推荐此作者',
            ),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () async {
                if (!mounted || source != _personalSource) return;
                if (hide) {
                  if (!memory.hidden.contains(work.id)) return;
                  memory.restoreWork(work.id);
                  if (item != null &&
                      generation == _feedGeneration &&
                      identical(list, _lightingStore.iStores) &&
                      !source.excluded(work) &&
                      !list.any((s) => s.illusts?.id == work.id)) {
                    runInAction(
                      () => list.insert(min(index, list.length), item),
                    );
                  }
                } else if (wasReduced) {
                  memory.reduce(work);
                } else {
                  memory.restoreAuthor(work.user.id);
                }
                await memory.save();
              },
            ),
          ),
        );
      return;
    }
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已重置推荐记录与反馈')));
  }

  ApiForceSource _source() {
    final viewer = widget.viewer;
    final recommendations = _personal && viewer != null
        ? HomeRecommendations(viewer, _topics, comparison: _comparison)
        : null;
    _personalSource = recommendations;
    return ApiForceSource(
      futureGet:
          recommendations?.fetch ??
          ((force) => apiClient.getRecommend(refresh: force)),
      preparePage: recommendations?.prepare,
      glanceKey: 'recom',
    );
  }

  Future<void>? _pendingLoad;
  Future<void> _load({bool more = false}) async {
    if (_busy || !mounted) return;
    if (!more) _feedGeneration++;
    setState(() => _busy = true);
    try {
      _pendingLoad = more
          ? _lightingStore.fetchNext()
          : _lightingStore.fetch(force: true);
      await _pendingLoad;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseTopics() async {
    final topics = await showModalBottomSheet<TagQuery>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => HomeTopics(initial: _topics),
    );
    if (!mounted || topics == null) return;
    if (_busy) await _pendingLoad;
    if (!mounted) return;
    _topics = topics;
    unawaited(Prefer.setString(_topicsKey, topics.display));
    await _switchMode(true, refresh: true);
  }

  Future<void> _switchMode(bool personal, {bool refresh = false}) async {
    if (_busy || (!refresh && personal == _personal)) return;
    setState(() {
      _personal = personal;
      _lightingStore.source = _source();
      _lightingStore.iStores.clear();
    });
    _easyRefreshController.resetFooter();
    unawaited(Prefer.setBool(_preference, personal));
    await _load();
  }

  late SpotlightStore spotlightStore;
  late LightingStore _lightingStore;
  late RecomUserStore _recomUserStore;
  late StreamSubscription<String> subscription;
  late EasyRefreshController _easyRefreshController;
  late ScrollController _scrollController;

  @override
  void dispose() {
    subscription.cancel();
    _scrollController.dispose();
    _lightingStore.easyRefreshController = null;
    _lightingStore.dispose();
    _easyRefreshController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    _scrollController = ScrollController();
    _easyRefreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    _recomUserStore = RecomUserStore(null);
    spotlightStore = SpotlightStore(null);
    _topics = TagQuery.parse(Prefer.getString(_topicsKey) ?? "");
    _personal = widget.viewer != null && (Prefer.getBool(_preference) ?? true);
    _lightingStore = LightingStore(_source())
      ..easyRefreshController = _easyRefreshController;
    super.initState();
    subscription = topStore.topStream.listen((event) {
      if (event == "100" && _scrollController.hasClients) {
        _scrollController.position.jumpTo(0);
      }
    });
  }

  Future<void> fetchT() async {
    unawaited(spotlightStore.fetch());
    _recomUserStore.fetch();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FeedProgress(
      controller: _scrollController,
      top: MediaQuery.paddingOf(context).top + 12,
      child: buildEasyRefresh(context),
    );
  }

  bool backToTopVisible = false;

  Widget buildEasyRefresh(BuildContext context) {
    return Stack(
      children: [
        NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              elevation: 0.0,
              titleSpacing: 0.0,
              automaticallyImplyLeading: false,
              // backgroundColor: Theme.of(context).canvasColor,
              title: Text(""),
            ),
          ],
          body: ListView(),
        ),
        EasyRefresh.builder(
          controller: _easyRefreshController,
          callLoadOverOffset: Platform.isIOS ? 2 : 5,
          header: PixezDefault.header(context),
          footer: PixezDefault.footer(context),
          onRefresh: () async {
            await fetchT();
          },
          refreshOnStart: true,
          onLoad: () async {
            await _load(more: true);
          },
          childBuilder: (context, physics) =>
              Observer(builder: (context) => _buildWaterFall(context, physics)),
        ),
      ],
    );
  }

  Widget _buildWaterFall(BuildContext context, ScrollPhysics physics) {
    _lightingStore.iStores.removeWhere(
      (element) => element.illusts!.hateByUser(),
    );
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification notification) {
        ScrollMetrics metrics = notification.metrics;
        if (backToTopVisible == metrics.atEdge && mounted) {
          setState(() {
            backToTopVisible = !backToTopVisible;
          });
        }
        return true;
      },
      child: CustomScrollView(
        controller: _scrollController,
        physics: VerticalSpeed(parent: physics),
        slivers: [
          SliverToBoxAdapter(
            child: Container(height: MediaQuery.of(context).padding.top),
          ),
          SliverToBoxAdapter(child: _buildFirstRow(context)),
          SliverToBoxAdapter(child: _buidTagSpotlightRow(context)),
          SliverToBoxAdapter(
            child: _buildSecondRow(context, I18n.of(context).recommend_for_you),
          ),
          if (widget.viewer != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Wrap(
                  spacing: 8,
                  children: [
                    if (_personalSource != null)
                      ActionChip(
                        avatar: const Icon(
                          Icons.dashboard_customize_outlined,
                          size: 18,
                        ),
                        label: Text(
                          '偏好 · ${_personalSource!.memory.styleLabel}',
                        ),
                        onPressed: () => _preferences(),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.tune, size: 18),
                      onPressed: _chooseTopics,
                      label: Text(
                        !_personal || _topics.terms.isEmpty
                            ? '设置推荐标签'
                            : _topics.display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_busy && _lightingStore.iStores.isEmpty)
            const SliverToBoxAdapter(child: LinearProgressIndicator()),
          _buildWaterfall(context, MediaQuery.of(context).orientation),
        ],
      ),
    );
  }

  int _buildSliderValue(BuildContext context, Orientation orientation) {
    final currentValue =
        (orientation == Orientation.portrait
                ? userSetting.crossAdapterWidth
                : userSetting.hCrossAdapterWidth)
            .toDouble();
    var nowAdaptWidth = max(currentValue, 50.0);
    nowAdaptWidth = min(nowAdaptWidth, 2160);
    return max(
      (MediaQuery.of(context).size.width / nowAdaptWidth),
      1.0,
    ).toInt();
  }

  Widget _buildWaterfall(BuildContext context, Orientation orientation) {
    var count = 2;
    if (orientation == Orientation.portrait
        ? userSetting.crossAdapt
        : userSetting.hCrossAdapt) {
      count = _buildSliderValue(context, orientation);
    } else {
      count = (orientation == Orientation.portrait)
          ? userSetting.crossCount
          : userSetting.hCrossCount;
    }
    return _lightingStore.iStores.isNotEmpty
        ? SliverWaterfallFlow(
            gridDelegate: SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
              crossAxisCount: count,
            ),
            delegate: SliverChildBuilderDelegate((
              BuildContext context,
              int index,
            ) {
              final item = _lightingStore.iStores[index];
              return IllustCard(
                key: ValueKey(item.illusts?.id),
                feedback: _personalSource == null
                    ? null
                    : (save) => _feedback(item.illusts!, save),
                lightingStore: _lightingStore,
                store: _lightingStore.iStores[index],
                iStores: _lightingStore.iStores,
              );
            }, childCount: _lightingStore.iStores.length),
          )
        : (_lightingStore.errorMessage?.isNotEmpty == true
              ? SliverToBoxAdapter(
                  child: Container(
                    child: Column(
                      mainAxisSize: MainAxisSize.max,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Container(height: 50),
                        Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(
                            ':(',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            _load();
                          },
                          child: Text(I18n.of(context).retry),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Text(
                            (_lightingStore.errorMessage?.contains("400") ==
                                    true
                                ? '${I18n.of(context).error_400_hint}\n ${_lightingStore.errorMessage}'
                                : '${_lightingStore.errorMessage}'),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : SliverToBoxAdapter(
                  child: _busy || !_personal
                      ? const SizedBox(height: 30)
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            children: [
                              const Text('这批没有符合偏好的新作品'),
                              if (_lightingStore.nextUrl?.isNotEmpty == true)
                                TextButton(
                                  onPressed: () => _load(more: true),
                                  child: const Text('继续加载下一批'),
                                ),
                              TextButton(
                                onPressed: () => _preferences(),
                                child: const Text('调整推荐偏好'),
                              ),
                            ],
                          ),
                        ),
                ));
  }

  Widget _buidTagSpotlightRow(BuildContext context) {
    var expectCardWidget = MediaQuery.of(context).size.width * 0.7;
    expectCardWidget = expectCardWidget > 244 ? 244 : expectCardWidget;
    final expectCardHeight = expectCardWidget * 0.525;
    return Container(
      height: expectCardHeight,
      padding: EdgeInsets.only(left: 0.0),
      child: spotlightStore.articles.isNotEmpty
          ? ListView.builder(
              itemBuilder: (context, index) {
                final spotlight = spotlightStore.articles[index];
                return Card(
                  clipBehavior: Clip.antiAlias,
                  margin: EdgeInsets.symmetric(horizontal: 8.0),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8.0)),
                  ),
                  child: Hero(
                    tag: "spotlight_image_${spotlight.hashCode}",
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (BuildContext context) {
                                return SoupPage(
                                  url: spotlight.articleUrl,
                                  spotlight: spotlight,
                                  heroTag:
                                      'spotlight_image_${spotlight.hashCode}',
                                );
                              },
                            ),
                          );
                        },
                        child: Container(
                          width: expectCardWidget,
                          height: expectCardHeight,
                          decoration: BoxDecoration(
                            image: DecorationImage(
                              fit: BoxFit.cover,
                              image: PixivProvider.url(spotlight.thumbnail),
                            ),
                          ),
                          child: Container(
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.black.withValues(alpha: 0.0),
                                      Colors.black.withValues(alpha: 0.5),
                                    ],
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8.0,
                                    vertical: 8.0,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.max,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          "${spotlight.title}",
                                          maxLines: 2,
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 14,
                                            fontWeight: FontWeight.normal,
                                            // shadows: [
                                            //   Shadow(
                                            //       color: Colors.black,
                                            //       offset: Offset(0.5, 0.5),
                                            //       blurRadius: 1.0)
                                            // ]
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              itemCount: spotlightStore.articles.length,
              scrollDirection: Axis.horizontal,
            )
          : Container(),
    );
  }

  Widget _buildFirstRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 0.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Container(
            child: Padding(
              child: Text(
                I18n.of(context).spotlight,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 24.0,
                  color: Theme.of(context).textTheme.titleLarge!.color,
                ),
              ),
              padding: EdgeInsets.only(left: 20.0, bottom: 10.0),
            ),
          ),
          Padding(
            child: TextButton(
              child: Text(
                I18n.of(context).more,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (BuildContext context) {
                      return SpotLightPage();
                    },
                  ),
                );
              },
            ),
            padding: EdgeInsets.all(8.0),
          ),
        ],
      ),
    );
  }

  Widget _buildSecondRow(BuildContext context, String title) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Padding(
          child: Center(
            child: Text(
              title,
              overflow: TextOverflow.clip,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 24.0),
            ),
          ),
          padding: EdgeInsets.only(left: 20.0),
        ),
        Expanded(child: RecomUserRoad(recomUserStore: _recomUserStore)),
        if (widget.viewer != null)
          PopupMenuButton<bool>(
            enabled: !_busy,
            tooltip: '推荐方式',
            onSelected: _switchMode,
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: true,
                checked: _personal,
                child: const Text('个性化推荐'),
              ),
              CheckedPopupMenuItem(
                value: false,
                checked: !_personal,
                child: const Text('Pixiv 原推荐'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _personal ? '个性化' : '原推荐',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const Icon(Icons.arrow_drop_down, size: 20),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  bool get wantKeepAlive => true;
}
