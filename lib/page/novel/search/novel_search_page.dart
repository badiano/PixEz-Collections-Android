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

import 'package:dio/dio.dart';
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/main.dart';
import 'package:pixez/models/tags.dart';
import 'package:pixez/models/trend_tags.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/search/novel_result_page.dart';
import 'package:pixez/page/novel/series/novel_series_page.dart';
import 'package:pixez/page/novel/user/novel_users_page.dart';
import 'package:pixez/page/novel/viewer/novel_viewer.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';

class NovelSearchPage extends StatefulWidget {
  final String? initialQuery;

  const NovelSearchPage({Key? key, this.initialQuery}) : super(key: key);

  @override
  _NovelSearchPageState createState() => _NovelSearchPageState();
}

class _NovelSearchPageState extends State<NovelSearchPage> {
  late TextEditingController _textEditingController;
  List<TrendTags> _tags = [];

  @override
  void initState() {
    tagHistoryStore.fetch();
    _textEditingController = TextEditingController(
      text: widget.initialQuery ?? '',
    );
    super.initState();
    fetch();
  }

  fetch() async {
    try {
      Response response = await apiClient.getNovelTrendTags();
      TrendingTag trendingTag = TrendingTag.fromJson(response.data);
      setState(() {
        _tags = trendingTag.trend_tags;
      });
    } catch (e) {
      LPrinter.d(e);
    }
  }

  @override
  void dispose() {
    _textEditingController.dispose();
    super.dispose();
  }

  int? _id;
  late TagMode _mode = TagQuery.parse(widget.initialQuery ?? '').mode;

  void _submit() {
    final word = TagQuery.parse(
      _textEditingController.text,
      mode: _mode,
    ).display;
    if (word.isEmpty) return;
    Leader.push(context, NovelResultPage(word: word));
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        return Container(
          child: CustomScrollView(
            slivers: [
              SliverAppBar(
                title: TextField(
                  cursorColor: Theme.of(context).iconTheme.color,
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(
                    color: Theme.of(context).iconTheme.color,
                  ),
                  controller: _textEditingController,
                  onChanged: (v) => setState(() {
                    _id = int.tryParse(v);
                    if (v.contains(' OR ')) _mode = TagMode.any;
                    if (v.isEmpty) _mode = TagMode.all;
                  }),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _submit(),
                ),
                actions: [
                  CombineTagsButton(
                    initial: TagQuery.parse(
                      _textEditingController.text,
                      mode: _mode,
                    ),
                    apply: (rule) {
                      setState(() {
                        _mode = rule.mode;
                        _textEditingController.text = rule.display;
                        _id = null;
                      });
                      _submit();
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.search),
                    onPressed: _submit,
                  ),
                ],
              ),
              if (TagQuery.parse(_textEditingController.text).groups.isEmpty &&
                  TagQuery.parse(_textEditingController.text).terms.length > 1)
                SliverToBoxAdapter(
                  child: TagModePicker(
                    mode: _mode,
                    onChanged: (mode) => setState(() => _mode = mode),
                  ),
                ),
              SliverToBoxAdapter(
                child: TagSuggestions(
                  input: _textEditingController.text,
                  onPick: (tag) =>
                      setState(() => completeTag(_textEditingController, tag)),
                ),
              ),
              if (_id != null)
                SliverList(
                  delegate: SliverChildListDelegate([
                    InkWell(
                      onTap: () {
                        Leader.push(context, NovelViewerPage(id: _id!));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("$_id"),
                            Text(
                              "Novel Id",
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1),
                    InkWell(
                      onTap: () {
                        Leader.push(context, NovelSeriesPage(_id!));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("$_id"),
                            Text(
                              "Series Id",
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1),
                    InkWell(
                      onTap: () {
                        Leader.push(context, NovelUsersPage(id: _id!));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16.0,
                          vertical: 8.0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("$_id"),
                            Text(
                              "Author Id",
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ]),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Wrap(
                    children: [
                      for (var f in tagHistoryStore.tags.where(
                        (element) => element.type == 1,
                      ))
                        buildActionChip(f, context),
                    ],
                    runSpacing: 0.0,
                    spacing: 3.0,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Observer(
                  builder: (context) {
                    if (tagHistoryStore.tags
                        .where((element) => element.type == 1)
                        .isNotEmpty)
                      return InkWell(
                        onTap: () {
                          tagHistoryStore.deleteAll();
                        },
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 18.0,
                                  color: Theme.of(
                                    context,
                                  ).textTheme.bodySmall!.color,
                                ),
                                Text(
                                  I18n.of(context).clear_search_tag_history,
                                  style: Theme.of(context).textTheme.bodyMedium!
                                      .copyWith(
                                        color: Theme.of(
                                          context,
                                        ).textTheme.bodySmall!.color,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    return Container();
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 4,
                  ),
                  child: Text(
                    I18n.of(context).recommand_tag,
                    style: TextStyle(
                      fontSize: 16.0,
                      color: Theme.of(context).textTheme.titleLarge!.color,
                    ),
                  ),
                ),
              ),
              if (_tags.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.all(2.0),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final tag = _tags[index];
                      return _buildTagItem(context, tag);
                    }, childCount: _tags.length),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTagItem(BuildContext context, TrendTags tag) {
    return Padding(
      padding: const EdgeInsets.all(1.0),
      child: GestureDetector(
        onLongPress: () {
          Leader.push(context, IllustLightingPage(id: tag.illust.id));
        },
        child: InkWell(
          onTap: () {
            Leader.push(context, NovelResultPage(word: (tag.tag)));
          },
          child: Stack(
            children: [
              PixivImage(tag.illust.imageUrls.squareMedium),
              Container(color: Colors.black.withValues(alpha: 0.3)),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(4.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        "#${tag.tag}",
                        style: TextStyle(color: Colors.white, fontSize: 14),
                        textAlign: TextAlign.center,
                      ),
                      if (tag.translatedName != null &&
                          tag.translatedName!.isNotEmpty)
                        Text(
                          "${tag.translatedName}",
                          style: TextStyle(color: Colors.white, fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildActionChip(TagsPersist f, BuildContext context) {
    return InkWell(
      onLongPress: () {
        showDialog(
          context: context,
          builder: (context) {
            return AlertDialog(
              title: Text('${I18n.of(context).delete}?'),
              actions: [
                TextButton(
                  onPressed: () {
                    tagHistoryStore.delete(f.id!);
                    Navigator.of(context).pop();
                  },
                  child: Text(I18n.of(context).ok),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                  },
                  child: Text(I18n.of(context).cancel),
                ),
              ],
            );
          },
        );
      },
      onTap: () {
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (context) =>
                NovelResultPage(word: f.name, translatedName: f.translatedName),
          ),
        );
      },
      child: Chip(
        padding: EdgeInsets.all(0.0),
        label: Text(f.name, style: TextStyle(fontSize: 12.0)),
      ),
    );
  }
}
