import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

const browsingTrial = bool.fromEnvironment('PIXEZ_BENCH');
typedef ThumbnailMode = ({bool resize, bool directional});
final thumbnailMode = ValueNotifier<ThumbnailMode>((
  resize: false,
  directional: false,
));

// Round up to share decoded images across small layout variations.
int? thumbnailWidth(double width, double pixelRatio) {
  final pixels = width * pixelRatio;
  if (!pixels.isFinite || pixels <= 0) return null;
  return (pixels / 32).ceil() * 32;
}

class TrialThumbnail extends StatelessWidget {
  const TrialThumbnail({super.key, required this.builder});
  final Widget Function(int?) builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: thumbnailMode,
    builder: (context, mode, _) {
      Widget image() => mode.resize
          ? LayoutBuilder(
              builder: (context, constraints) => builder(
                thumbnailWidth(
                  constraints.maxWidth,
                  MediaQuery.devicePixelRatioOf(context),
                ),
              ),
            )
          : builder(null);
      return mode.directional ? _ViewportGate(child: image()) : image();
    },
  );
}

// Only admit existing sliver children. Do not issue a second precache request
// or touch reading history. Already admitted images stay mounted on reversal.
class _ViewportGate extends StatefulWidget {
  const _ViewportGate({required this.child});
  final Widget child;

  @override
  State<_ViewportGate> createState() => _ViewportGateState();
}

class _ViewportGateState extends State<_ViewportGate> {
  ScrollPosition? _position;
  Timer? _pending;
  bool _scheduled = false;
  bool _admitted = false;
  double? _previous;
  int _direction = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_admitted) return;
    final next = Scrollable.maybeOf(context)?.position;
    if (_position == next) return;
    _detach();
    _position = next;
    _previous = next != null && next.hasPixels ? next.pixels : null;
    _direction = 0;
    next?.addListener(_scroll);
    _schedule();
  }

  void _scroll() {
    final now = _position!.pixels;
    final delta = now - (_previous ?? now);
    _previous = now;
    if (delta != 0) {
      if (delta.sign != _direction ||
          delta.abs() > _position!.viewportDimension / 2) {
        _pending?.cancel();
        _pending = null;
      }
      _direction = delta.sign.toInt();
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled || _admitted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && !_admitted) _check();
    });
  }

  void _check({bool delayed = false}) {
    final box = context.findRenderObject();
    final position = _position;
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        position == null) {
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null || position.axisDirection != AxisDirection.down) {
      _admit();
      return;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final bottom = top + box.size.height;
    final extent = position.viewportDimension;
    if (bottom > 0 && top < extent) {
      _admit();
      return;
    }
    final distance = _direction < 0 ? -bottom : top - extent;
    if (_direction == 0 || distance < 0 || distance > extent * .2) {
      _pending?.cancel();
      _pending = null;
    } else if (delayed) {
      _admit();
    } else {
      _pending ??= Timer(const Duration(milliseconds: 85), () {
        _pending = null;
        if (mounted && !_admitted) _check(delayed: true);
      });
    }
  }

  void _detach() {
    _position?.removeListener(_scroll);
    _pending?.cancel();
    _pending = null;
  }

  void _admit() {
    _detach();
    setState(() => _admitted = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_admitted || _position == null) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        MediaQuery.sizeOf(context);
        _schedule();
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return widget.child;
        }
        return const SizedBox.expand();
      },
    );
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }
}
