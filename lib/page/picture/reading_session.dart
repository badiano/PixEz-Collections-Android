import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:pixez/main.dart' show accountStore;
import 'package:pixez/models/illust.dart';
import 'package:pixez/models/illust_persist.dart';

/// Adjacent PageView children can be mounted without ever being selected.
class ArtworkSelection extends InheritedWidget {
  const ArtworkSelection({
    super.key,
    required this.selected,
    required super.child,
  });
  final bool selected;
  @override
  bool updateShouldNotify(ArtworkSelection oldWidget) =>
      selected != oldWidget.selected;
}

Widget trackReading(Illusts? work, Widget child) {
  if (!Platform.isAndroid || work == null || !work.visible || work.isMuted)
    return child;
  return ReadingSession(key: ValueKey(work.id), work: work, child: child);
}

class ReadingSession extends StatefulWidget {
  const ReadingSession({
    super.key,
    required this.work,
    required this.child,
    this.onLevel,
  });
  final Illusts work;
  final Widget child;
  final ValueChanged<int>? onLevel;
  @override
  State<ReadingSession> createState() => _ReadingSessionState();
}

class _ReadingSessionState extends State<ReadingSession>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _seconds = 0;
  bool _selected = false;
  bool _current = false;
  bool _foreground = true;
  bool _started = false;
  final _history = IllustPersistProvider();
  Future<void> _pending = Future.value();
  int? _viewer;
  late int _time;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active =
        context
            .dependOnInheritedWidgetOfExactType<ArtworkSelection>()
            ?.selected ??
        true;
    if (!active && _selected) {
      _seconds = 0;
      _started = false;
    }
    _selected = active;
    _current = ModalRoute.isCurrentOf(context) ?? true;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (!_selected || !_current || !_foreground || _seconds >= 12) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null) return;
    if (!_started) {
      _started = true;
      _record(0);
    }
    // Count complete foreground seconds only. No polling once deep reading is reached.
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _seconds++;
      if (_seconds == 3) _record(1);
      if (_seconds == 12) {
        _record(2);
        timer.cancel();
        _timer = null;
      }
    });
  }

  void _record(int level) {
    if (widget.onLevel != null) {
      widget.onLevel!(level);
      return;
    }
    final work = widget.work;
    final viewer = int.tryParse(accountStore.now?.userId ?? '');
    if (level == 0) {
      _viewer = viewer;
      _time = DateTime.now().millisecondsSinceEpoch;
    } else if (viewer != _viewer) {
      return;
    }
    final started = _time;
    _pending = _pending
        .then((_) async {
          if (level == 0) {
            await _history.open();
            await _history.beginReading(
              IllustPersist(
                illustId: work.id,
                userId: work.user.id,
                pictureUrl: work.imageUrls.squareMedium,
                time: started,
                title: work.title,
                userName: work.user.name,
              ),
              viewer,
              work.tags.map((t) => t.name).toList(),
            );
          } else {
            await _history.promoteReading(work.id, viewer, started, level);
          }
        })
        .catchError((Object _) {
          /* Reading must still work if local history is unavailable. */
        });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
