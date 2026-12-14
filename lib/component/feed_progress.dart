import 'dart:async';

import 'package:material_ui/material_ui.dart';

class ScrollProgressMarker extends StatelessWidget {
  const ScrollProgressMarker({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: 2,
          height: 40,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                colors.onSurface.withValues(alpha: 0),
                colors.onSurface.withValues(alpha: 0.36),
                colors.onSurface.withValues(alpha: 0),
              ],
            ),
          ),
        ),
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primary.withValues(alpha: 0.52),
            border: Border.all(color: colors.surface.withValues(alpha: 0.65)),
          ),
        ),
      ],
    );
  }
}

/// The feed grows as more results load. Only jump within the current extent.
class FeedProgress extends StatefulWidget {
  const FeedProgress({
    super.key,
    required this.controller,
    required this.child,
    this.top = 48,
  });

  final ScrollController controller;
  final Widget child;
  final double top;

  @override
  State<FeedProgress> createState() => _FeedProgressState();
}

class _FeedProgressState extends State<FeedProgress> {
  Timer? _timer;
  bool _visible = false;
  double? _drag;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_show);
  }

  @override
  void didUpdateWidget(FeedProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_show);
      widget.controller.addListener(_show);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_show);
    super.dispose();
  }

  ScrollPosition? get _position {
    if (widget.controller.positions.length != 1) return null;
    final position = widget.controller.position;
    if (!position.hasContentDimensions ||
        position.maxScrollExtent <= 0 ||
        !position.maxScrollExtent.isFinite)
      return null;
    return position;
  }

  void _show() {
    if (_drag != null || _position == null) return;
    if (!_visible) setState(() => _visible = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), () {
      if (mounted && _drag == null) setState(() => _visible = false);
    });
  }

  void _jump(double progress) {
    final position = _position;
    if (position == null) return;
    position.jumpTo(position.maxScrollExtent * progress.clamp(0.0, 1.0));
    _show();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          left: 4,
          width: 30,
          top: widget.top,
          bottom: MediaQuery.paddingOf(context).bottom + 16,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final travel = constraints.maxHeight - 48;
              if (travel <= 0) return const SizedBox.shrink();
              return Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !_visible,
                      child: AnimatedOpacity(
                        opacity: _visible ? 1 : 0,
                        duration: Duration(milliseconds: _visible ? 110 : 220),
                        child: ListenableBuilder(
                          listenable: widget.controller,
                          builder: (context, _) {
                            final position = _position;
                            if (position == null)
                              return const SizedBox.shrink();
                            final progress =
                                _drag ??
                                (position.pixels / position.maxScrollExtent)
                                    .clamp(0.0, 1.0);
                            return Align(
                              alignment: Alignment(0, progress * 2 - 1),
                              child: SizedBox(
                                width: 30,
                                height: 48,
                                child: GestureDetector(
                                  key: const ValueKey('feed-handle'),
                                  behavior: HitTestBehavior.opaque,
                                  onVerticalDragStart: (_) {
                                    _timer?.cancel();
                                    setState(() => _drag = progress);
                                  },
                                  onVerticalDragUpdate: (event) {
                                    final target =
                                        ((_drag ?? progress) +
                                                event.delta.dy / travel)
                                            .clamp(0.0, 1.0);
                                    setState(() => _drag = target);
                                    _jump(target);
                                  },
                                  onVerticalDragEnd: (_) => _finishDrag(),
                                  onVerticalDragCancel: _finishDrag,
                                  child: const ScrollProgressMarker(),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: GestureDetector(
                      key: const ValueKey('feed-tap-zone'),
                      behavior: HitTestBehavior.translucent,
                      excludeFromSemantics: true,
                      onTapUp: (event) =>
                          _jump((event.localPosition.dy - 24) / travel),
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

  void _finishDrag() {
    setState(() => _drag = null);
    _show();
  }
}
