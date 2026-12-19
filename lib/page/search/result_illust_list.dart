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
import 'dart:convert';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, LengthLimitingTextInputFormatter;
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/models/illust_persist.dart';
import 'package:pixez/models/recommend.dart';

import 'package:bot_toast/bot_toast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/lighting/lighting_page.dart';
import 'package:pixez/lighting/lighting_store.dart';
import 'package:pixez/main.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/search/result_illust_store.dart';
import 'package:pixez/page/search/search_order.dart';
import 'package:pixez/page/user/bookmark/bookmark_library_store.dart';
import 'package:pixez/page/hello/recom/home_recommendations.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:pixez/page/search/suggest/search_suggestion_page.dart';

enum UgoiraFilter { all, onlyUgoira, noUgoira }

enum SearchDatePreset { none, day1, week1, month1, month6, year1, custom }

class ResultIllustList extends StatefulWidget {
  final String word;

  const ResultIllustList({Key? key, required this.word}) : super(key: key);

  @override
  _ResultIllustListState createState() => _ResultIllustListState();
}

class _ResultIllustListState extends State<ResultIllustList> {
  late ResultIllustStore resultIllustStore;
  late ApiForceSource futureGet;
  late ScrollController _scrollController;
  late StreamSubscription<String> listen;
  final sort = [
    "date_desc",
    "date_asc",
    "popular_desc",
    "popular_male_desc",
    "popular_female_desc",
  ];
  static List<String> search_target = [
    "partial_match_for_tags",
    "exact_match_for_tags",
    "title_and_caption",
  ];
  String searchTarget = search_target[0];
  String selectSort = "date_desc";
  int searchAIType = 0;
  UgoiraFilter ugoiraFilter = UgoiraFilter.all;
  int selectStarNum = 0;
  List<int> starNum = [
    0,
    100,
    250,
    500,
    1000,
    5000,
    7500,
    10000,
    20000,
    30000,
    50000,
    100000,
  ];
  List<List<int>> premiumStarNum = [
    [],
    [10000],
    [50000, 99999],
    [10000, 49999],
    [5000, 9999],
    [1000, 4999],
    [500, 999],
    [300, 499],
    [100, 299],
    [50, 99],
    [30, 49],
    [10, 29],
  ];
  List<int> _bookmarkNumList = [];
  bool recordRememberCurrentSelection = false;
  bool inited = false;
  int _depth = 3;
  int _generation = 0;
  SearchOrder _order = SearchOrder.relevance;
  SearchFilters _filters = SearchFilters();

  @override
  void initState() {
    _scrollController = ScrollController();
    checkInit();
    super.initState();
    listen = topStore.topStream.listen((event) {
      if (event == "401" && _scrollController.hasClients) {
        _scrollController.position.jumpTo(0);
      }
    });
  }

  checkInit() async {
    final prefix = 'illust_search_result_';
    final searchAIKey = '${prefix}_search_ai_type';
    final searchTargetKey = '${prefix}_search_target';
    final searchSortKey = '${prefix}_search_sort';
    final ugoiraFilterKey = '${prefix}_ugoira_filter';
    final recordRememberCurrentSelectionKey =
        'illust_search_result_record_remember_current_selection';
    recordRememberCurrentSelection =
        Prefer.getBool(recordRememberCurrentSelectionKey) ?? false;
    if (recordRememberCurrentSelection) {
      if (mounted) {
        setState(() {
          searchTarget = Prefer.getString(searchTargetKey) ?? search_target[0];
          selectSort = Prefer.getString(searchSortKey) ?? "date_desc";
          _order = SearchOrder.original;
          searchAIType = Prefer.getInt(searchAIKey) ?? 0;
          ugoiraFilter = UgoiraFilter
              .values[Prefer.getInt(ugoiraFilterKey) ?? UgoiraFilter.all.index];
        });
      }
    }
    setState(() {
      _changeQueryParams();
      inited = true;
    });
  }

  record() async {
    final prefix = 'illust_search_result_';
    final searchAIKey = '${prefix}_search_ai_type';
    final searchTargetKey = '${prefix}_search_target';
    final searchSortKey = '${prefix}_search_sort';
    final ugoiraFilterKey = '${prefix}_ugoira_filter';
    await Prefer.setString(searchTargetKey, searchTarget);
    await Prefer.setString(searchSortKey, selectSort);
    await Prefer.setInt(searchAIKey, searchAIType);
    await Prefer.setInt(ugoiraFilterKey, ugoiraFilter.index);
  }

  @override
  void dispose() {
    listen.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) =>
                            SearchSuggestionPage(preword: widget.word),
                      ),
                    );
                  },
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: 16.0),
                      child: Text(
                        widget.word,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.left,
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: 8.0,
                    bottom: 8.0,
                    right: 8.0,
                  ),
                  child: Row(
                    children: [
                      _buildDateRangeButton(),
                      if (accountStore.now?.isPremium == 1)
                        Padding(
                          padding: const EdgeInsets.all(4.0),
                          child: _buildPremiumStar(),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(4.0),
                        child: _buildStar(),
                      ),
                      InkWell(
                        child: Padding(
                          padding: const EdgeInsets.all(4.0),
                          child: Icon(Icons.filter_alt_outlined),
                        ),
                        onTap: () {
                          _buildShowBottomSheet(context);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  PopupMenuButton<SearchOrder>(
                    initialValue: _order,
                    tooltip: '选择排序方式',
                    onSelected: (value) => setState(() {
                      _order = value;
                      if (value == SearchOrder.exact)
                        searchTarget = search_target[1];
                      else if (searchTarget == search_target[1])
                        searchTarget = search_target.first;
                      if (value == SearchOrder.newest) selectSort = 'date_desc';
                      _changeQueryParams();
                    }),
                    itemBuilder: (_) => [
                      for (final order in SearchOrder.values)
                        CheckedPopupMenuItem(
                          value: order,
                          checked: order == _order,
                          child: Text(order.label),
                        ),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.sort, size: 18),
                      label: Text(_order.label),
                    ),
                  ),
                  FilterChip(
                    selected: _filters.active,
                    showCheckmark: false,
                    avatar: const Icon(Icons.tune, size: 18),
                    label: Text(_filters.active ? '已筛选' : '作品筛选'),
                    onSelected: (_) async {
                      final filters = await showModalBottomSheet<SearchFilters>(
                        context: context,
                        isScrollControlled: true,
                        showDragHandle: true,
                        builder: (_) => _ArtworkFilters(_filters),
                      );
                      if (filters != null && mounted)
                        setState(() {
                          _filters = filters;
                          if (filters.kind.isNotEmpty)
                            ugoiraFilter = UgoiraFilter.all;
                          _changeQueryParams();
                        });
                    },
                  ),
                  if (_filters.active)
                    ActionChip(
                      label: const Text('清除筛选'),
                      onPressed: () => setState(() {
                        _filters = SearchFilters();
                        _changeQueryParams();
                      }),
                    ),
                  if (_order != SearchOrder.original &&
                      _order != SearchOrder.newest)
                    PopupMenuButton<int>(
                      tooltip: '搜索深度',
                      initialValue: _depth,
                      onSelected: (value) => setState(() {
                        _depth = value;
                        _changeQueryParams();
                      }),
                      itemBuilder: (_) => [
                        for (final n in [1, 3, 6, 10])
                          CheckedPopupMenuItem(
                            value: n,
                            checked: n == _depth,
                            child: Text(
                              n == 1
                                  ? '快速 · 1 页'
                                  : n == 3
                                  ? '标准 · 最多 3 页'
                                  : '深度 · 最多 $n 页',
                            ),
                          ),
                      ],
                      child: Chip(
                        avatar: const Icon(Icons.layers_outlined, size: 18),
                        label: Text('每批最多 $_depth 页'),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: !inited
                ? Container()
                : LightingList(
                    key: ObjectKey(futureGet),
                    source: futureGet,
                    empty: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_off, size: 36),
                        const SizedBox(height: 8),
                        const Text('当前条件下没有可显示的作品'),
                        TextButton(
                          onPressed: () => setState(() {
                            if (_order == SearchOrder.exact)
                              _order = SearchOrder.relevance;
                            searchTarget = searchTarget == search_target[2]
                                ? search_target.first
                                : search_target[2];
                            _changeQueryParams();
                          }),
                          child: Text(
                            searchTarget == search_target[2]
                                ? '改搜标签'
                                : '改搜标题和简介',
                          ),
                        ),
                      ],
                    ),
                    scrollController: _scrollController,
                    filter: (illust) {
                      return switch (ugoiraFilter) {
                        UgoiraFilter.all => true,
                        UgoiraFilter.onlyUgoira => illust.type == 'ugoira',
                        UgoiraFilter.noUgoira => illust.type != 'ugoira',
                      };
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _getDatePresetLabel(BuildContext context, SearchDatePreset preset) {
    return switch (preset) {
      SearchDatePreset.none => I18n.of(context).date_preset_none,
      SearchDatePreset.day1 => I18n.of(context).date_preset_1day,
      SearchDatePreset.week1 => I18n.of(context).date_preset_1week,
      SearchDatePreset.month1 => I18n.of(context).date_preset_1month,
      SearchDatePreset.month6 => I18n.of(context).date_preset_6months,
      SearchDatePreset.year1 => I18n.of(context).date_preset_1year,
      SearchDatePreset.custom => I18n.of(context).date_preset_custom,
    };
  }

  Widget _buildDateRangeButton() {
    return PopupMenuButton<SearchDatePreset>(
      child: Padding(
        padding: const EdgeInsets.all(4.0),
        child: Icon(
          Icons.date_range,
          color: _dateTimeRange != null
              ? Theme.of(context).colorScheme.primary
              : null,
        ),
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16.0)),
      ),
      onSelected: (preset) {
        if (preset == SearchDatePreset.custom) {
          _buildShowDateRange(context);
          return;
        }
        final now = DateTime.now();
        setState(() {
          _dateTimeRange = switch (preset) {
            SearchDatePreset.none => null,
            SearchDatePreset.day1 => DateTimeRange(
              start: now.subtract(const Duration(days: 1)),
              end: now,
            ),
            SearchDatePreset.week1 => DateTimeRange(
              start: now.subtract(const Duration(days: 7)),
              end: now,
            ),
            SearchDatePreset.month1 => DateTimeRange(
              start: now.subtract(const Duration(days: 30)),
              end: now,
            ),
            SearchDatePreset.month6 => DateTimeRange(
              start: now.subtract(const Duration(days: 180)),
              end: now,
            ),
            SearchDatePreset.year1 => DateTimeRange(
              start: now.subtract(const Duration(days: 365)),
              end: now,
            ),
            SearchDatePreset.custom => _dateTimeRange,
          };
        });
        _changeQueryParams();
      },
      itemBuilder: (context) {
        return SearchDatePreset.values.map((preset) {
          return PopupMenuItem<SearchDatePreset>(
            value: preset,
            child: Text(_getDatePresetLabel(context, preset)),
          );
        }).toList();
      },
    );
  }

  DateTimeRange? _dateTimeRange;

  Future _buildShowDateRange(BuildContext context) async {
    DateTimeRange? dateTimeRange = await showDateRangePicker(
      context: context,
      initialDateRange: _dateTimeRange,
      firstDate: DateTime(2007, 8),
      lastDate: DateTime.now(),
    );
    if (dateTimeRange != null) {
      _dateTimeRange = dateTimeRange;
      setState(() {
        _changeQueryParams();
      });
    }
  }

  void _changeQueryParams() {
    final query = normalizeSearch(widget.word);
    final rule = TagQuery.parse(query);
    final generation = ++_generation;
    final depth = _depth;
    HomeInterests? profile;
    final order = _order;
    final target = searchTarget;
    final tagSearch = target != search_target[2];
    final filters = _filters;
    final sort = selectSort;
    final star = _starValue;
    final dates = _dateTimeRange;
    final bounds = _bookmarkNumList;
    final ai = searchAIType;
    final viewer = int.tryParse(accountStore.now?.userId ?? '');
    final seen = <int>{};
    var lexicon = const TagLexicon();
    final interests = <String>{};
    final multi = order != SearchOrder.original && order != SearchOrder.newest;
    futureGet = ApiForceSource(
      expandPage: multi && depth > 1
          ? (first) => searchWindow(
              first,
              (cursor) async =>
                  Recommend.fromJson((await apiClient.getNext(cursor)).data),
              pages: depth,
              active: () => mounted && generation == _generation,
            )
          : null,
      orderPage: (page) => orderSearchPage(
        page.where((work) => filters.accepts(work, seen)).toList(),
        query,
        order,
        lexicon: lexicon,
        interests: interests,
        affinity: profile?.searchAffinity,
        tagSearch: tagSearch,
      ),
      futureGet: (force) async {
        seen.clear();
        interests.clear();
        if (tagSearch) lexicon = await searchLexicon();
        if (viewer != null && order == SearchOrder.personal) {
          profile = HomeInterests()
            ..memory = FeedMemory(viewer)
            ..links = lexicon.links;
          try {
            profile!.history = await HomeRecommendations.longTerm(
              BookmarkLibraryStore(viewer),
            ).timeout(const Duration(seconds: 3));
          } catch (_) {
            /* A cold library can still rank by recent interests. */
          }
        }
        if (viewer != null &&
            (filters.hideSeen ||
                order == SearchOrder.relevance ||
                profile?.memory?.useRecent == true)) {
          try {
            final history = IllustPersistProvider();
            await history.open();
            final legacy = accountStore.accounts.length == 1;
            if (filters.hideSeen)
              seen.addAll(
                await history.viewedIds(viewer, includeLegacy: legacy),
              );
            if (order == SearchOrder.relevance ||
                profile?.memory?.useRecent == true) {
              final recent = await history.recentViews(
                viewer,
                includeLegacy: legacy,
              );
              profile?.add(recent, bookmarks: false);
              interests.addAll(
                recent.take(60).expand((row) => row.tags).map(lexicon.resolve),
              );
            }
          } catch (_) {
            if (filters.hideSeen) rethrow;
          }
        }
        final searchWord = tagSearch ? rule.remote(lexicon) : query;
        return apiClient.getSearchIllust(
          star == 0 ? searchWord : '$searchWord ${star}users入り',
          search_target: target,
          sort: sort,
          start_date: dates?.start,
          end_date: dates?.end,
          bookmark_num: bounds,
          search_ai_type: ai,
        );
      },
    );
  }

  void _buildShowBottomSheet(BuildContext context) {
    var resultIllustSortWidget = ResultIllustSortWidget(
      searchAIType: searchAIType,
      selectSort: selectSort,
      searchTarget: searchTarget,
      ugoiraFilter: ugoiraFilter,
      onPremium: () {
        setState(() {
          _order = SearchOrder.original;
          futureGet = ApiForceSource(
            futureGet: (bool e) => apiClient.getPopularPreview(widget.word),
          );
        });
      },
      onApply: () {
        setState(() {
          _changeQueryParams();
        });
      },
      onSateChange:
          ({
            required bool recordRememberCurrentSelection,
            required int searchAIType,
            required String searchTarget,
            required String selectSort,
            required UgoiraFilter ugoiraFilter,
          }) {
            setState(() {
              this.searchAIType = searchAIType;
              if (_order == SearchOrder.exact &&
                  searchTarget != search_target[1])
                _order = SearchOrder.relevance;
              this.searchTarget = searchTarget;
              if (this.selectSort != selectSort) _order = SearchOrder.original;
              this.selectSort = selectSort;
              if (ugoiraFilter != UgoiraFilter.all) _filters.kind = "";
              this.ugoiraFilter = ugoiraFilter;
              this.recordRememberCurrentSelection =
                  recordRememberCurrentSelection;
            });
            if (recordRememberCurrentSelection) {
              record();
            }
          },
    );
    // showDialog(context: context, builder: (context) => resultIllustSortWidget);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(8.0)),
      ),
      builder: (context) {
        return resultIllustSortWidget;
      },
    );
  }

  int _starValue = 0;

  Widget _buildPremiumStar() {
    return PopupMenuButton<List<int>>(
      initialValue: _bookmarkNumList,
      child: Icon(Icons.format_list_numbered),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16.0)),
      ),
      itemBuilder: (context) {
        return premiumStarNum.map((List<int> value) {
          if (value.isEmpty) {
            return PopupMenuItem(
              value: value,
              child: Text(I18n.of(context).default_title),
              onTap: () {
                setState(() {
                  _bookmarkNumList = value;
                  _changeQueryParams();
                });
              },
            );
          } else {
            final minStr = value.elementAtOrNull(1) == null
                ? ">${value.elementAtOrNull(0) ?? ''}"
                : "${value.elementAtOrNull(0) ?? ''}";
            final maxStr = value.elementAtOrNull(1) == null
                ? ""
                : "〜${value.elementAtOrNull(1)}";

            return PopupMenuItem(
              value: value,
              child: Text("${minStr}${maxStr}"),
              onTap: () {
                setState(() {
                  _bookmarkNumList = value;
                  _changeQueryParams();
                });
              },
            );
          }
        }).toList();
      },
    );
  }

  Widget _buildStar() {
    return PopupMenuButton(
      initialValue: _starValue,
      child: Icon(Icons.sort),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(16.0)),
      ),
      itemBuilder: (context) {
        return starNum.map((int value) {
          if (value > 0) {
            return PopupMenuItem(
              value: value,
              child: Text("${value} users入り"),
              onTap: () {
                setState(() {
                  _starValue = value;
                  _changeQueryParams();
                });
              },
            );
          } else {
            return PopupMenuItem(
              value: value,
              child: Text("Default"),
              onTap: () {
                setState(() {
                  _starValue = value;
                  _changeQueryParams();
                });
              },
            );
          }
        }).toList();
      },
    );
  }
}

class ResultIllustSortWidget extends StatefulWidget {
  final int searchAIType;
  final String selectSort;
  final String searchTarget;
  final UgoiraFilter ugoiraFilter;
  final Function onPremium;
  final Function onApply;
  final Function({
    required String searchTarget,
    required String selectSort,
    required int searchAIType,
    required UgoiraFilter ugoiraFilter,
    required bool recordRememberCurrentSelection,
  })
  onSateChange;
  const ResultIllustSortWidget({
    super.key,
    required this.searchAIType,
    required this.selectSort,
    required this.searchTarget,
    required this.ugoiraFilter,
    required this.onPremium,
    required this.onApply,
    required this.onSateChange,
  });

  @override
  State<ResultIllustSortWidget> createState() => _ResultIllustSortWidgetState();
}

class _ResultIllustSortWidgetState extends State<ResultIllustSortWidget> {
  late int searchAIType = widget.searchAIType;
  late String selectSort = widget.selectSort;
  late String searchTarget = widget.searchTarget;
  late UgoiraFilter ugoiraFilter = widget.ugoiraFilter;
  final sort = [
    "date_desc",
    "date_asc",
    "popular_desc",
    "popular_male_desc",
    "popular_female_desc",
  ];
  static List<String> search_target = [
    "partial_match_for_tags",
    "exact_match_for_tags",
    "title_and_caption",
  ];
  bool recordRememberCurrentSelection = false;
  final rememberKey = 'illust_search_result_record_remember_current_selection';
  @override
  void initState() {
    super.initState();
    initMethod();
  }

  initMethod() async {
    if (mounted) {
      setState(() {
        recordRememberCurrentSelection = Prefer.getBool(rememberKey) ?? false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final searchTargetMap = {
      0: I18n.of(context).partial_match_for_tag,
      1: I18n.of(context).exact_match_for_tag,
      2: I18n.of(context).title_and_caption,
    };
    final selectSortMap = {
      0: I18n.of(context).date_desc,
      1: I18n.of(context).date_asc,
      2: I18n.of(context).popular_desc,
      if (accountStore.now != null && accountStore.now!.isPremium == 1) ...{
        3: I18n.of(context).popular_male_desc,
        4: I18n.of(context).popular_female_desc,
      },
    };
    final ugoiraFilterMap = {
      UgoiraFilter.all: I18n.of(context).all,
      UgoiraFilter.onlyUgoira: I18n.of(context).ugoira_only,
      UgoiraFilter.noUgoira: I18n.of(context).ugoira_none,
    };
    return SafeArea(
      child: Container(
        width: MediaQuery.of(context).size.width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  TextButton(
                    onPressed: () {},
                    child: Text(
                      I18n.of(context).filter,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      widget.onSateChange(
                        searchTarget: searchTarget,
                        selectSort: selectSort,
                        searchAIType: searchAIType,
                        ugoiraFilter: ugoiraFilter,
                        recordRememberCurrentSelection:
                            recordRememberCurrentSelection,
                      );
                      widget.onApply();
                      Navigator.of(context).pop();
                    },
                    child: Text(
                      I18n.of(context).apply,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(8.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, data) in searchTargetMap.entries.indexed)
                      _buildTargetItem(index, data, context),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(8.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, data) in selectSortMap.entries.indexed)
                      _buildSortItem(index, context, data),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    for (final entry in ugoiraFilterMap.entries)
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              ugoiraFilter = entry.key;
                            });
                          },
                          child: Container(
                            margin: EdgeInsets.symmetric(horizontal: 4.0),
                            padding: EdgeInsets.symmetric(vertical: 8.0),
                            decoration: ugoiraFilter == entry.key
                                ? BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(8.0),
                                  )
                                : null,
                            child: Text(
                              entry.value,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SwitchListTile(
                value: searchAIType != 1,
                onChanged: (v) {
                  setState(() {
                    searchAIType = !v ? 1 : 0;
                  });
                },
                title: Text(I18n.of(context).ai_generated),
              ),
              SwitchListTile(
                value: recordRememberCurrentSelection,
                onChanged: (v) async {
                  await Prefer.setBool(rememberKey, v);
                  setState(() {
                    recordRememberCurrentSelection = v;
                  });
                },
                title: Text(I18n.of(context).remember_current_selections),
              ),
              Container(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSortItem(
    int index,
    BuildContext context,
    MapEntry<int, String> data,
  ) {
    return GestureDetector(
      onTap: () {
        if (accountStore.now != null && index == 2) {
          if (accountStore.now!.isPremium == 0) {
            BotToast.showText(text: 'not premium');
            widget.onPremium();
            Navigator.of(context).pop();
            return;
          }
        }
        setState(() {
          selectSort = sort[index];
        });
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: EdgeInsets.only(bottom: 8.0),
        child: Text(data.value),
        decoration: selectSort == sort[index]
            ? BoxDecoration(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8.0),
              )
            : null,
        padding: const EdgeInsets.only(
          top: 10.0,
          bottom: 10.0,
          left: 8,
          right: 8,
        ),
        alignment: Alignment.centerLeft,
      ),
    );
  }

  Widget _buildTargetItem(
    int index,
    MapEntry<int, String> data,
    BuildContext context,
  ) {
    return GestureDetector(
      onTap: () {
        setState(() {
          searchTarget = search_target[index];
        });
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: EdgeInsets.only(bottom: 8.0),
        child: Text(data.value),
        decoration: search_target.indexOf(searchTarget) == index
            ? BoxDecoration(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8.0),
              )
            : null,
        padding: const EdgeInsets.only(
          top: 10.0,
          bottom: 10.0,
          left: 8,
          right: 8,
        ),
        alignment: Alignment.centerLeft,
      ),
    );
  }
}

class _ArtworkFilters extends StatefulWidget {
  const _ArtworkFilters(this.initial);
  final SearchFilters initial;
  @override
  State<_ArtworkFilters> createState() => _ArtworkFiltersState();
}

class _ArtworkFiltersState extends State<_ArtworkFilters> {
  late SearchFilters f = SearchFilters.fromJson(widget.initial.toJson());
  String get _preset => 'artwork_filters_${accountStore.now?.userId}';
  bool save = false;
  int revision = 0;
  Widget number(String label, int value, void Function(int) update) => Expanded(
    child: TextFormField(
      key: ValueKey('$revision$label'),
      initialValue: value == 0 ? '' : value.toString(),
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(8),
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: '不限',
        border: const OutlineInputBorder(),
      ),
      onChanged: (text) => setState(() => update(int.tryParse(text) ?? 0)),
    ),
  );
  Widget toggle(String label, bool value, void Function(bool) update) =>
      FilterChip(
        label: Text(label),
        selected: value,
        onSelected: (v) => setState(() => update(v)),
      );
  Widget choices(
    Map<String, String> options,
    String selected,
    void Function(String) update,
  ) => Wrap(
    spacing: 8,
    children: [
      for (final pair in options.entries)
        ChoiceChip(
          showCheckmark: false,
          label: Text(pair.value),
          selected: selected == pair.key,
          onSelected: (_) => setState(() => update(pair.key)),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final preset = Prefer.getString(_preset);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          18,
          0,
          18,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '作品筛选',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (preset != null)
                  TextButton(
                    onPressed: () => setState(() {
                      revision++;
                      f = SearchFilters.fromJson(jsonDecode(preset));
                    }),
                    child: const Text('套用常用'),
                  ),
                TextButton(
                  onPressed: () => setState(() {
                    revision++;
                    f = SearchFilters();
                    save = false;
                  }),
                  child: const Text('重置'),
                ),
              ],
            ),
            choices(
              {'': '全部类型', 'illust': '插画', 'manga': '漫画', 'ugoira': '动图'},
              f.kind,
              (v) => f.kind = v,
            ),
            choices(
              {'': '全部方向', '横图': '横图', '竖图': '竖图', '方图': '方图'},
              f.shape,
              (v) => f.shape = v,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                number('最少页数', f.minPages, (v) => f.minPages = v),
                const SizedBox(width: 12),
                number('最多页数', f.maxPages, (v) => f.maxPages = v),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                number('最低收藏量', f.minBookmarks, (v) => f.minBookmarks = v),
                const SizedBox(width: 12),
                number('最高收藏量', f.maxBookmarks, (v) => f.maxBookmarks = v),
              ],
            ),
            if (!f.valid)
              Text(
                '上限不能低于下限',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                toggle('短边 ≥ 1080px', f.hd, (v) => f.hd = v),
                toggle('隐藏已收藏', f.hideSaved, (v) => f.hideSaved = v),
                toggle('隐藏已浏览', f.hideSeen, (v) => f.hideSeen = v),
                toggle('只看已关注', f.following, (v) => f.following = v),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('将本页条件存为常用筛选'),
              value: save,
              onChanged: (v) => setState(() => save = v ?? false),
            ),
            Text(
              '在已获取的作品中筛选。日期、AI 作品等条件仍可在上方调整。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: !f.valid
                  ? null
                  : () async {
                      if (save)
                        await Prefer.setString(_preset, jsonEncode(f.toJson()));
                      if (context.mounted) Navigator.pop(context, f);
                    },
              child: const Text('应用筛选'),
            ),
          ],
        ),
      ),
    );
  }
}
