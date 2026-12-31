import 'package:pixez/component/scroll_speed.dart';
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixez/component/pixiv_image.dart';
import 'package:pixez/component/feed_progress.dart';
import 'package:pixez/models/illust.dart';

const _pageHandleHeight = 48.0;

class IllustPaginatedView extends StatefulWidget {
  const IllustPaginatedView({
    super.key,
    required this.illust,
    required this.controller,
    required this.pageBuilder,
    this.leading,
    this.trailing = const [],
  });

  final Illusts illust;
  final ScrollController controller;
  final IndexedWidgetBuilder pageBuilder;
  final Widget? leading;
  final List<Widget> trailing;

  static bool supports(Illusts? data) =>
      data != null && data.type != 'ugoira' && data.metaPages.length > 1;

  @override
  State<IllustPaginatedView> createState() => IllustPaginatedViewState();
}

class IllustPaginatedViewState extends State<IllustPaginatedView> {
  static const _centerKey = ValueKey('illust-pages');
  final _viewport = GlobalKey();
  final _pageKeys = <int, GlobalKey>{};
  final _currentPage = ValueNotifier(0);
  final _handleVisible = ValueNotifier(false);
  Timer? _hideHandleTimer;
  bool _draggingHandle = false;
  bool _showHandlePending = false;
  int _anchor = 0;
  int _scrollRevision = 0;
  bool _readingPosition = false;

  int get _length => widget.illust.metaPages.length;

  @override
  void didUpdateWidget(covariant IllustPaginatedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.illust.id != widget.illust.id || _anchor >= _length) {
      _anchor = 0;
      _scrollRevision++;
      _pageKeys.clear();
      _draggingHandle = false;
      _hideHandleAfterIdle();
      _scheduleRead();
    }
  }

  @override
  void dispose() {
    _hideHandleTimer?.cancel();
    _handleVisible.dispose();
    _currentPage.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notice) {
    if (notice.depth != 0) return false;
    _scheduleRead();
    if (notice is ScrollStartNotification ||
        notice is ScrollUpdateNotification ||
        notice is OverscrollNotification) {
      _hideHandleTimer?.cancel();
      if (!_handleVisible.value && !_showHandlePending) {
        _showHandlePending = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showHandlePending = false;
          if (mounted) _handleVisible.value = true;
        });
      }
    } else if (notice is ScrollEndNotification) {
      _hideHandleAfterIdle();
    }
    return false;
  }

  void _hideHandleAfterIdle() {
    _hideHandleTimer?.cancel();
    if (_draggingHandle) return;
    _hideHandleTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted && !_draggingHandle) _handleVisible.value = false;
    });
  }

  void _handleDragChanged(bool dragging) {
    _draggingHandle = dragging;
    if (dragging) {
      _hideHandleTimer?.cancel();
      _handleVisible.value = true;
    } else {
      _hideHandleAfterIdle();
    }
  }

  Future<void> showThumbnails() async {
    final illust = widget.illust;
    final index = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => _IllustThumbnailPage(
          illust: illust,
          currentPage: _currentPage.value,
        ),
      ),
    );
    if (mounted && widget.illust.id == illust.id && index != null)
      _jumpTo(index);
  }

  void _jumpTo(int index) {
    if (index < 0 || index >= _length) return;
    // Anchor the lazy viewport at the requested page. Pages on either side
    // stay lazy and keep their natural heights as images load.
    setState(() {
      _anchor = index;
      _scrollRevision++;
    });
    _currentPage.value = index;
  }

  void _scheduleRead() {
    if (_readingPosition) return;
    _readingPosition = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readingPosition = false;
      if (!mounted) return;
      final viewport = _viewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return;
      const readingLine = 1.0;
      int? closest;
      var closestDistance = double.infinity;
      for (final entry in _pageKeys.entries) {
        final box = entry.value.currentContext?.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final bottom = top + box.size.height;
        final distance = readingLine < top
            ? top - readingLine
            : readingLine >= bottom
            ? readingLine - bottom + 0.01
            : 0.0;
        if (distance < closestDistance) {
          closest = entry.key;
          closestDistance = distance;
        }
      }
      if (closest != null) _currentPage.value = closest;
    });
  }

  Widget _pages({required int count, required int Function(int) pageAt}) {
    return SliverList.builder(
      itemCount: count,
      itemBuilder: (context, slot) {
        final index = pageAt(slot);
        return KeyedSubtree(
          key: _pageKeys.putIfAbsent(index, GlobalKey.new),
          child: widget.pageBuilder(context, index),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final leading = widget.leading;
    final padding = MediaQuery.paddingOf(context);
    return Stack(
      key: _viewport,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notice) {
            if (notice.depth == 0) _scheduleRead();
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: CustomScrollView(
              physics: const VerticalSpeed(),
              key: ValueKey(_scrollRevision),
              controller: widget.controller,
              center: _centerKey,
              slivers: [
                if (_anchor > 0) ...[
                  if (leading != null) leading,
                  _pages(
                    count: _anchor,
                    pageAt: (index) => _anchor - index - 1,
                  ),
                ],
                SliverMainAxisGroup(
                  key: _centerKey,
                  slivers: [
                    if (_anchor == 0 && leading != null) leading,
                    _pages(
                      count: _length - _anchor,
                      pageAt: (index) => _anchor + index,
                    ),
                  ],
                ),
                ...widget.trailing,
              ],
            ),
          ),
        ),
        Positioned(
          left: padding.left + 2,
          top: padding.top + 56,
          bottom: padding.bottom + 54,
          width: 36,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final travel = constraints.maxHeight - _pageHandleHeight;
              if (travel <= 0) return const SizedBox.shrink();
              return Stack(
                children: [
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _handleVisible,
                      child: _IllustPageHandle(
                        page: _currentPage,
                        length: _length,
                        onJump: _jumpTo,
                        onDragChanged: _handleDragChanged,
                      ),
                      builder: (context, visible, child) => IgnorePointer(
                        ignoring: !visible,
                        child: AnimatedOpacity(
                          opacity: visible ? 1 : 0,
                          duration: Duration(milliseconds: visible ? 110 : 220),
                          child: ExcludeSemantics(
                            excluding: !visible,
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 4,
                    top: 0,
                    bottom: 0,
                    width: 28,
                    // Only taps are claimed here. A vertical drag can still
                    // reach the scroll view or the visible handle behind it.
                    child: GestureDetector(
                      key: const ValueKey('illust-page-tap-zone'),
                      behavior: HitTestBehavior.translucent,
                      excludeFromSemantics: true,
                      onTapUp: (details) {
                        final progress =
                            ((details.localPosition.dy -
                                        _pageHandleHeight / 2) /
                                    travel)
                                .clamp(0.0, 1.0);
                        _jumpTo((progress * (_length - 1)).round());
                        _handleVisible.value = true;
                        _hideHandleAfterIdle();
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _IllustPageHandle extends StatefulWidget {
  const _IllustPageHandle({
    required this.page,
    required this.length,
    required this.onJump,
    required this.onDragChanged,
  });

  final ValueNotifier<int> page;
  final int length;
  final ValueChanged<int> onJump;
  final ValueChanged<bool> onDragChanged;

  @override
  State<_IllustPageHandle> createState() => _IllustPageHandleState();
}

class _IllustPageHandleState extends State<_IllustPageHandle> {
  double? _dragProgress;

  void _endDrag({required bool jump}) {
    final progress = _dragProgress;
    if (progress == null) return;
    setState(() => _dragProgress = null);
    if (jump) widget.onJump((progress * (widget.length - 1)).round());
    widget.onDragChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final travel = constraints.maxHeight - _pageHandleHeight;
        if (travel <= 0) return const SizedBox.shrink();
        final lastPage = widget.length - 1;
        return ValueListenableBuilder<int>(
          valueListenable: widget.page,
          child: const ScrollProgressMarker(),
          builder: (context, current, marker) {
            final progress =
                _dragProgress ?? current.clamp(0, lastPage) / lastPage;
            final selected = (progress * lastPage).round();
            String pageLabel(int index) =>
                '第 ${index + 1} 页，共 ${widget.length} 页';
            return Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: travel * progress,
                  height: _pageHandleHeight,
                  child: Semantics(
                    label: '快速翻页',
                    value: pageLabel(selected),
                    increasedValue: selected == lastPage
                        ? null
                        : pageLabel(selected + 1),
                    decreasedValue: selected == 0
                        ? null
                        : pageLabel(selected - 1),
                    onIncrease: selected == lastPage
                        ? null
                        : () => widget.onJump(selected + 1),
                    onDecrease: selected == 0
                        ? null
                        : () => widget.onJump(selected - 1),
                    child: GestureDetector(
                      key: const ValueKey('illust-page-handle'),
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onVerticalDragStart: (_) {
                        setState(() => _dragProgress = progress);
                        widget.onDragChanged(true);
                      },
                      onVerticalDragUpdate: (details) {
                        setState(
                          () => _dragProgress =
                              ((_dragProgress ?? progress) +
                                      details.delta.dy / travel)
                                  .clamp(0.0, 1.0),
                        );
                      },
                      onVerticalDragEnd: (_) => _endDrag(jump: true),
                      onVerticalDragCancel: () => _endDrag(jump: false),
                      child: marker,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _IllustThumbnailPage extends StatelessWidget {
  const _IllustThumbnailPage({required this.illust, required this.currentPage});

  final Illusts illust;
  final int currentPage;

  @override
  Widget build(BuildContext context) {
    final pages = illust.metaPages;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('页面预览 · ${pages.length} 页')),
      body: GridView.builder(
        physics: const VerticalSpeed(),
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
        ),
        itemCount: pages.length,
        itemBuilder: (context, index) {
          final urls = pages[index].imageUrls;
          final url = urls?.squareMedium ?? '';
          final thumbnailUrl = url.isEmpty ? urls?.medium : url;
          final selected = index == currentPage;
          return Material(
            color: colors.surfaceContainerHighest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: selected
                  ? BorderSide(color: colors.primary, width: 2)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.pop(context, index),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
                    PixivImage(thumbnailUrl, thumbnail: true, fit: BoxFit.contain, fade: false),
                  Positioned(
                    bottom: 4,
                    right: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          '${index + 1}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
