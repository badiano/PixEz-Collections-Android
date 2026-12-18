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

import 'package:pixez/component/scroll_speed.dart';
import 'dart:math';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/illust_card.dart';
import 'package:pixez/component/pixez_default_header.dart';
import 'package:pixez/component/sort_group.dart';
import 'package:pixez/exts.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/models/recommend.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/picture/illust_store.dart';
import 'package:waterfall_flow/waterfall_flow.dart';

class WorksPage extends StatefulWidget {
  final int id;
  final String portal;
  final LightingStore store;
  final String workType;
  final ValueChanged<String> onWorkTypeChange;
  final int? totalIllusts;
  final int? totalManga;

  const WorksPage({
    Key? key,
    required this.id,
    required this.store,
    required this.portal,
    required this.workType,
    required this.onWorkTypeChange,
    this.totalIllusts,
    this.totalManga,
  }) : super(key: key);

  @override
  _WorksPageState createState() => _WorksPageState();
}

class _WorksPageState extends State<WorksPage> {
  late LightingStore _store;
  late EasyRefreshController _easyRefreshController;
  late String _workType;

  @override
  void initState() {
    _easyRefreshController = EasyRefreshController(
      controlFinishLoad: true,
      controlFinishRefresh: true,
    );
    _store = widget.store;
    _store.easyRefreshController = _easyRefreshController;
    super.initState();
    _store.fetch();
    _workType = widget.workType;
  }

  @override
  void dispose() {
    _easyRefreshController.dispose();
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (_) {
        return _buildContent(context);
      },
    );
  }

  Widget _buildContent(context) {
    return _store.errorMessage != null && _store.iStores.isEmpty
        ? _buildErrorContent(context)
        : _buildWorks(context);
  }

  Widget _buildErrorContent(context) {
    return Container(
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
              _store.fetch(force: true);
            },
            child: Text(I18n.of(context).retry),
          ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Text(
              (_store.errorMessage?.contains("400") == true
                  ? '${I18n.of(context).error_400_hint}\n ${_store.errorMessage}'
                  : '${_store.errorMessage}'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorks(BuildContext context) {
    return SafeArea(
      top: false,
      bottom: false,
      child: Builder(
        builder: (BuildContext context) {
          return EasyRefresh.builder(
            controller: _easyRefreshController,
            onLoad: () {
              _store.fetchNext();
            },
            onRefresh: () {
              _store.fetch(force: true);
            },
            header: PixezDefault.header(
              context,
              position: IndicatorPosition.locator,
              safeArea: false,
            ),
            footer: PixezDefault.footer(
              context,
              position: IndicatorPosition.locator,
            ),
            childBuilder: (context, phy) {
              return Observer(
                builder: (_) {
                  return CustomScrollView(
                    physics: VerticalSpeed(parent: phy),
                    key: PageStorageKey<String>(widget.portal),
                    slivers: [
                      SliverPinnedOverlapInjector(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                          context,
                        ),
                      ),
                      const HeaderLocator.sliver(),
                      SliverPersistentHeader(
                        delegate: SliverChipDelegate(
                          Container(
                            child: Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildSortChip(),
                                  const SizedBox(width: 8),
                                  TextButton.icon(
                                    icon: const Icon(
                                      Icons.find_in_page_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('跳页'),
                                    onPressed: _openPagedWorks,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          height: 52,
                        ),
                        pinned: true,
                      ),
                      if (_store.refreshing && _store.iStores.isEmpty)
                        SliverToBoxAdapter(
                          child: Container(
                            height: 200,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ),
                      SliverWaterfallFlow(
                        gridDelegate: _authorGridDelegate(context),
                        delegate: _buildSliverChildBuilderDelegate(context),
                      ),
                      const FooterLocator.sliver(),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  SliverChildBuilderDelegate _buildSliverChildBuilderDelegate(
    BuildContext context,
  ) {
    _store.iStores.removeWhere(
      (element) => element.illusts!.hateByUser(ai: false),
    );
    return SliverChildBuilderDelegate((BuildContext context, int index) {
      return IllustCard(
        lightingStore: _store,
        store: _store.iStores[index],
        iStores: _store.iStores,
      );
    }, childCount: _store.iStores.length);
  }

  void _openPagedWorks() {
    final type = _workType;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AuthorWorksPages(
          workType: type,
          totalWorks: type == 'manga' ? widget.totalManga : widget.totalIllusts,
          loadPage: (offset) async {
            final response = offset == 0
                ? await apiClient.getUserIllusts(widget.id, type)
                : await apiClient.getUserIllustsOffset(widget.id, type, offset);
            return Recommend.fromJson(response.data as Map<String, dynamic>);
          },
        ),
      ),
    );
  }

  Widget _buildSortChip() {
    return SortGroup(
      onChange: (index) {
        final type = index == 0 ? 'illust' : 'manga';
        setState(() {
          _workType = type;
        });
        widget.onWorkTypeChange(_workType);
        _store.source = ApiForceSource(
          futureGet: (bool e) => apiClient.getUserIllusts(widget.id, type),
        );
        _store.fetch();
      },
      children: [I18n.of(context).illust, I18n.of(context).manga],
      initIndex: _workType == 'illust' ? 0 : 1,
    );
  }
}

SliverWaterfallFlowDelegate _authorGridDelegate(BuildContext context) {
  final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
  final adaptive = portrait ? userSetting.crossAdapt : userSetting.hCrossAdapt;
  final columnWidth = portrait
      ? userSetting.crossAdapterWidth
      : userSetting.hCrossAdapterWidth;
  final fixedCount = portrait
      ? userSetting.crossCount
      : userSetting.hCrossCount;
  final count = adaptive
      ? (MediaQuery.sizeOf(context).width / columnWidth.clamp(50, 2160)).floor()
      : fixedCount;
  return SliverWaterfallFlowDelegateWithFixedCrossAxisCount(
    crossAxisCount: max(1, count),
  );
}

class AuthorWorksPages extends StatefulWidget {
  const AuthorWorksPages({
    super.key,
    required this.workType,
    required this.loadPage,
    this.totalWorks,
  });

  final String workType;
  final Future<Recommend> Function(int offset) loadPage;
  final int? totalWorks;

  @override
  State<AuthorWorksPages> createState() => _AuthorWorksPagesState();
}

class _AuthorWorksPagesState extends State<AuthorWorksPages> {
  final _lighting = LightingStore(
    ApiForceSource(futureGet: (_) => throw StateError('Select an author page')),
  );
  List<IllustStore> _works = [];
  int _page = 1;
  int? _pageSize;
  bool _hasNext = false;
  bool _loading = false;
  String? _error;

  int? get _pageCount {
    final size = _pageSize;
    final total = widget.totalWorks;
    if (!_hasNext) return _page;
    if (size == null || total == null || total <= 0) return null;
    return max(_page + 1, (total + size - 1) ~/ size);
  }

  @override
  void initState() {
    super.initState();
    _load(1, prompt: true);
  }

  @override
  void dispose() {
    _lighting.dispose();
    super.dispose();
  }

  Future<void> _load(int page, {bool prompt = false}) async {
    if (_loading || page < 1 || (page > 1 && _pageSize == null)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.loadPage((page - 1) * (_pageSize ?? 0));
      if (!mounted) return;
      if (page > 1 && result.illusts.isEmpty) {
        setState(() => _error = '这一页没有作品，请尝试较小的页码。');
        return;
      }
      final next = result.nextUrl;
      if (page == 1 && next != null && next.isNotEmpty) {
        final offset = Uri.tryParse(next)?.queryParameters['offset'];
        final size = int.tryParse(offset ?? '');
        _pageSize = size != null && size > 0 ? size : result.illusts.length;
        if (_pageSize == 0) _pageSize = null;
      }
      setState(() {
        _page = page;
        _hasNext = next != null && next.isNotEmpty && _pageSize != null;
        _works = [
          for (final artwork in result.illusts)
            if (!artwork.hateByUser(ai: false))
              IllustStore(artwork.id, artwork),
        ];
      });
    } catch (_) {
      if (mounted) setState(() => _error = '读取作品失败，请重试。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (mounted && prompt && _hasNext) await _jump();
  }

  Future<void> _jump() async {
    final size = _pageSize;
    if (size == null || _loading) return;
    final count = _pageCount;
    // Profile totals can change or include works hidden from this account.
    // Let the response decide whether a requested page is accessible.
    final maxPage = 0x7fffffff ~/ size + 1;
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) {
        int? page;
        return StatefulBuilder(
          builder: (context, update) {
            return AlertDialog(
              title: const Text('跳转作者作品页'),
              content: TextField(
                autofocus: true,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.go,
                decoration: InputDecoration(
                  hintText: count == null ? '输入页码' : '输入页码（约 $count 页）',
                ),
                onChanged: (input) => update(() {
                  final number = int.tryParse(input.trim());
                  page = number != null && number >= 1 && number <= maxPage
                      ? number
                      : null;
                }),
                onSubmitted: (_) {
                  if (page != null) Navigator.pop(context, page);
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: page == null
                      ? null
                      : () => Navigator.pop(context, page),
                  child: const Text('跳转'),
                ),
              ],
            );
          },
        );
      },
    );
    if (mounted && chosen != null && chosen != _page) await _load(chosen);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.workType == 'manga' ? '作者漫画' : '作者插画')),
      body: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '上一页',
                onPressed: _loading || _page == 1
                    ? null
                    : () => _load(_page - 1),
                icon: const Icon(Icons.chevron_left),
              ),
              TextButton(
                onPressed: _loading || _pageSize == null ? null : _jump,
                child: Text('第 $_page 页'),
              ),
              IconButton(
                tooltip: '下一页',
                onPressed: _loading || !_hasNext
                    ? null
                    : () => _load(_page + 1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error case final message?)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
          Expanded(
            child: _works.isEmpty
                ? Center(
                    child: _loading
                        ? const CircularProgressIndicator()
                        : _error == null
                        ? const Text('这一页没有可显示的作品')
                        : TextButton(
                            onPressed: () => _load(_page),
                            child: const Text('重试'),
                          ),
                  )
                : WaterfallFlow.builder(
                    key: ValueKey(_page),
                    gridDelegate: _authorGridDelegate(context),
                    itemCount: _works.length,
                    itemBuilder: (context, index) => IllustCard(
                      key: ValueKey(_works[index].id),
                      lightingStore: _lighting,
                      iStores: _works,
                      store: _works[index],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class SliverPinnedOverlapInjector extends SingleChildRenderObjectWidget {
  const SliverPinnedOverlapInjector({
    required this.handle,
    Key? key,
  }) : super(key: key);

  final SliverOverlapAbsorberHandle handle;

  @override
  RenderSliverPinnedOverlapInjector createRenderObject(BuildContext context) {
    return RenderSliverPinnedOverlapInjector(
      handle: handle,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSliverPinnedOverlapInjector renderObject,
  ) {
    renderObject.handle = handle;
  }
}

class RenderSliverPinnedOverlapInjector extends RenderSliver {
  RenderSliverPinnedOverlapInjector({
    required SliverOverlapAbsorberHandle handle,
  }) : _handle = handle;

  double? _currentLayoutExtent;
  double? _currentMaxExtent;

  SliverOverlapAbsorberHandle get handle => _handle;
  SliverOverlapAbsorberHandle _handle;

  set handle(SliverOverlapAbsorberHandle value) {
    if (handle == value) return;
    if (attached) {
      handle.removeListener(markNeedsLayout);
    }
    _handle = value;
    if (attached) {
      handle.addListener(markNeedsLayout);
      if (handle.layoutExtent != _currentLayoutExtent ||
          handle.scrollExtent != _currentMaxExtent) markNeedsLayout();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    handle.addListener(markNeedsLayout);
    if (handle.layoutExtent != _currentLayoutExtent ||
        handle.scrollExtent != _currentMaxExtent) markNeedsLayout();
  }

  @override
  void detach() {
    handle.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    _currentLayoutExtent = handle.layoutExtent;

    final paintedExtent = min(
      _currentLayoutExtent!,
      constraints.remainingPaintExtent - constraints.overlap,
    );

    geometry = SliverGeometry(
      paintExtent: paintedExtent,
      maxPaintExtent: _currentLayoutExtent!,
      maxScrollObstructionExtent: _currentLayoutExtent!,
      paintOrigin: constraints.overlap,
      scrollExtent: _currentLayoutExtent!,
      layoutExtent: max(0, paintedExtent - constraints.scrollOffset),
      hasVisualOverflow: paintedExtent < _currentLayoutExtent!,
    );
  }
}

class SliverChipDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  double height = 45;

  SliverChipDelegate(this.child, {this.height = 45});

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return child;
  }

  @override
  bool shouldRebuild(SliverChipDelegate oldDelegate) {
    return false;
  }
}
