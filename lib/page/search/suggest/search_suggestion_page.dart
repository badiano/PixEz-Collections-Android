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

import 'package:pixez/page/search/search_order.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:pixez/page/search/tag_controls.dart';
import 'package:pixez/page/search/tag_query.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/page/picture/illust_lighting_page.dart';
import 'package:pixez/page/saucenao/sauce_store.dart';
import 'package:pixez/page/search/result_page.dart';
import 'package:pixez/page/search/suggest/suggestion_store.dart';
import 'package:pixez/page/soup/soup_page.dart';
import 'package:pixez/page/user/users_page.dart';
import 'package:pixez/utils/haptic_util.dart';

class SearchSuggestionPage extends StatefulWidget {
  final String? preword;

  const SearchSuggestionPage({Key? key, this.preword}) : super(key: key);

  @override
  _SearchSuggestionPageState createState() => _SearchSuggestionPageState();
}

class _SearchSuggestionPageState extends State<SearchSuggestionPage> {
  late TextEditingController _filter;
  late SuggestionStore _suggestionStore;
  late SauceStore _sauceStore;
  FocusNode focusNode = FocusNode();
  final tagGroup = <String>[];
  TagMode _mode = TagMode.all;
  TagLexicon _lexicon = const TagLexicon();
  Timer? _timer;
  bool idV = false;

  @override
  void initState() {
    idV = widget.preword != null && int.tryParse(widget.preword!) != null;
    _suggestionStore = SuggestionStore();
    _sauceStore = SauceStore();
    _sauceStore.observableStream.listen((event) {
      if (event != null && _sauceStore.results.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (context) => PageView(
              children: _sauceStore.results
                  .map((element) => IllustLightingPage(id: element))
                  .toList(),
            ),
          ),
        );
      } else {
        BotToast.showText(text: I18n.ofContext().no_result);
      }
    });
    var query = widget.preword ?? '';
    _mode = TagQuery.parse(query).mode;
    searchLexicon().then((lex) {
      if (mounted) setState(() => _lexicon = lex);
    });
    _filter = TextEditingController(text: query);
    if (query.isNotEmpty) _updateSuggestions(query);
    super.initState();
  }

  @override
  void dispose() {
    _timer?.cancel();
    focusNode.dispose();
    _filter.dispose();
    _sauceStore.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        return Scaffold(
          appBar: _buildAppBar(context),
          floatingActionButton: FloatingActionButton(
            onPressed: () async {
              _sauceStore.findImage(context: context);
            },
            child: Icon(Icons.add_photo_alternate),
          ),
          body: Container(
            child: Column(
              children: [
                Container(height: 1, color: Theme.of(context).dividerColor),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Wrap(
                            spacing: 10,
                            children: [
                              for (String i in tagGroup)
                                ActionChip(
                                  label: Text(i),
                                  onPressed: () {
                                    final start = _filter.text.indexOf(i);
                                    if (start != -1)
                                      _filter.selection =
                                          TextSelection.fromPosition(
                                            TextPosition(
                                              offset: start + i.length,
                                            ),
                                          );
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (TagQuery.parse(_filter.text).groups.isEmpty &&
                          TagQuery.parse(_filter.text).terms.length > 1)
                        SliverToBoxAdapter(
                          child: TagModePicker(
                            mode: _mode,
                            onChanged: (value) => setState(() => _mode = value),
                          ),
                        ),
                      for (final alias in {
                        ...aliasSuggestions(
                          _filter.text.split(RegExp(r'\s+')).last,
                        ),
                        ..._lexicon.suggest(
                          _filter.text.split(RegExp(r'\s+')).last,
                        ),
                      })
                        SliverToBoxAdapter(
                          child: ListTile(
                            leading: const Icon(Icons.tag),
                            title: Text(alias),
                            subtitle: Text(
                              _lexicon
                                  .aliases(alias)
                                  .where((label) => label != alias)
                                  .take(2)
                                  .join(' · '),
                            ),
                            onTap: () => _submit(_complete(alias)),
                            trailing: IconButton(
                              tooltip: '添加标签并继续输入',
                              icon: const Icon(Icons.north_west),
                              onPressed: () {
                                completeTag(_filter, alias);
                                onChange(_filter.text);
                                focusNode.requestFocus();
                              },
                            ),
                          ),
                        ),
                      SliverVisibility(
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate((
                            context,
                            index,
                          ) {
                            if (index == 0)
                              return ListTile(
                                title: Text(_filter.text),
                                subtitle: Text(I18n.of(context).illust_id),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (context) => IllustLightingPage(
                                        id: int.tryParse(_filter.text)!,
                                      ),
                                    ),
                                  );
                                },
                              );
                            if (index == 1)
                              return ListTile(
                                title: Text(_filter.text),
                                subtitle: Text(I18n.of(context).painter_id),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (context) => UsersPage(
                                        id: int.tryParse(_filter.text)!,
                                      ),
                                    ),
                                  );
                                },
                              );
                            if (index == 2 && _filter.text.length < 5)
                              return ListTile(
                                title: Text(_filter.text),
                                subtitle: Text("Pixivision Id"),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (context) => SoupPage(
                                        url:
                                            "https://www.pixivision.net/zh/a/${_filter.text.trim()}",
                                        spotlight: null,
                                      ),
                                    ),
                                  );
                                },
                              );
                            return ListTile();
                          }, childCount: 3),
                        ),
                        visible: idV,
                      ),
                      if (_suggestionStore.autoWords != null &&
                          _suggestionStore.autoWords!.tags.isNotEmpty)
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final tags = _suggestionStore.autoWords!.tags;
                              return GestureDetector(
                                onLongPress: () {
                                  HapticUtil.heavy();
                                  Clipboard.setData(
                                    ClipboardData(text: tags[index].name),
                                  );
                                  BotToast.showText(
                                    text: I18n.of(context).copied_to_clipboard,
                                  );
                                },
                                child: ListTile(
                                  onTap: () {
                                    final word = _complete(tags[index].name);
                                    _submit(
                                      word,
                                      tags[index].translated_name ?? '',
                                    );
                                  },
                                  trailing: IconButton(
                                    tooltip: '添加标签并继续输入',
                                    icon: const Icon(Icons.north_west),
                                    onPressed: () {
                                      final text =
                                          _complete(tags[index].name) + ' ';
                                      _filter.value = TextEditingValue(
                                        text: text,
                                        selection: TextSelection.collapsed(
                                          offset: text.length,
                                        ),
                                      );
                                      onChange(text);
                                      focusNode.requestFocus();
                                    },
                                  ),
                                  title: Text(tags[index].name),
                                  subtitle: Text(
                                    tags[index].translated_name ?? "",
                                  ),
                                ),
                              );
                            },
                            childCount: _suggestionStore.autoWords!.tags.length,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  AppBar _buildAppBar(context) {
    return AppBar(
      title: _textField(context, TextInputType.text, focusNode),
      iconTheme: IconThemeData(
        color: Theme.of(context).textTheme.bodyLarge!.color,
      ),
      actions: <Widget>[
        CombineTagsButton(
          initial: TagQuery.parse(_filter.text, mode: _mode),
          apply: (rule) {
            _mode = rule.mode;
            _filter.text = rule.display;
            onChange(_filter.text);
            _submit(_filter.text);
          },
        ),
        IconButton(
          icon: Icon(
            Icons.close,
            color: Theme.of(context).textTheme.bodyLarge!.color,
          ),
          onPressed: () {
            _filter.clear();
            onChange('');
          },
        ),
        IconButton(
          icon: Icon(
            Icons.paste,
            color: Theme.of(context).textTheme.bodyLarge!.color,
          ),
          onPressed: () async {
            try {
              final data = await Clipboard.getData('text/plain');
              if (data != null && data.text != null && data.text!.isNotEmpty) {
                _filter.text = data.text!;
                onChange(data.text!);
              }
            } catch (e) {}
          },
        ),
      ],
    );
  }

  String _complete(String tag) {
    final parts = normalizeSearch(_filter.text).split(' ');
    if (parts.last.startsWith('+') || parts.last.startsWith('-'))
      tag = parts.last[0] + tag;
    parts.last = tag;
    return parts.join(' ');
  }

  void _submit(String input, [String translation = '']) {
    final word = TagQuery.parse(input, mode: _mode).display;
    if (word.isEmpty) return;
    FocusScope.of(context).unfocus();
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => ResultPage(word: word, translatedName: translation),
      ),
    );
  }

  void _updateSuggestions(String query) {
    _timer?.cancel();
    _suggestionStore.clear();
    final word = normalizeSearch(query);
    final tags = word.split(' ');
    tagGroup.clear();
    if (TagQuery.parse(query).groups.isNotEmpty) {
      idV = false;
      return;
    }
    if (tags.length > 1) tagGroup.addAll(tags);
    idV = int.tryParse(word) != null;
    if (word.isEmpty ||
        (idV && word.length > 5) ||
        query.trimRight() != query ||
        word.contains('://'))
      return;
    final term = tags.last.replaceFirst(RegExp(r'^[+-]'), '');
    if (term.isEmpty) return;
    _timer = Timer(const Duration(milliseconds: 220), () {
      _suggestionStore.fetch(term);
    });
  }

  void onChange(String query) {
    final url = Uri.tryParse(query.trim());
    if (url != null && url.scheme == 'https' && url.host.isNotEmpty) {
      Leader.pushWithUri(context, url);
      _filter.clear();
      query = '';
    }
    setState(() {
      if (query.trim().isEmpty) _mode = TagMode.all;
      if (query.contains(' OR ')) _mode = TagMode.any;
      _updateSuggestions(query);
    });
  }

  TextField _textField(
    BuildContext context,
    TextInputType inputType,
    FocusNode node,
  ) {
    return TextField(
      controller: _filter,
      focusNode: node,
      keyboardType: inputType,
      autofocus: true,
      cursorColor: Theme.of(context).iconTheme.color,
      style: Theme.of(context).textTheme.titleMedium!.copyWith(
        color: Theme.of(context).iconTheme.color,
      ),
      onTap: () {
        FocusScope.of(context).requestFocus(node);
      },
      onChanged: (query) {
        onChange(query);
      },
      textInputAction: TextInputAction.search,
      onSubmitted: _submit,
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: I18n.of(context).search_word_or_paste_link,
      ),
    );
  }
}
