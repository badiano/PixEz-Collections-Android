import 'package:material_ui/material_ui.dart';
import 'package:pixez/er/prefer.dart';

class VerticalSpeed extends ScrollPhysics {
  const VerticalSpeed({super.parent, this.preview});
  final double? preview;
  static const key = 'vertical_drag_tenths';
  static double get current => (Prefer.getInt(key) ?? 10).clamp(5, 30) / 10;

  @override
  VerticalSpeed applyTo(ScrollPhysics? ancestor) =>
      VerticalSpeed(parent: buildParent(ancestor), preview: preview);

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    // Refresh physics handles the edge drag. Scale only the distance
    // inside the content, preserving the overscroll part of each drag.
    if (position.axis != Axis.vertical || position.outOfRange || offset == 0)
      return super.applyPhysicsToUserOffset(position, offset);
    final speed = preview ?? current;
    if (speed == 1) return super.applyPhysicsToUserOffset(position, offset);
    final room = offset > 0 ? position.extentBefore : position.extentAfter;
    final scaled = offset.abs() * speed;
    final delta = scaled <= room
        ? scaled
        : room + (offset.abs() - room / speed);
    return super.applyPhysicsToUserOffset(position, offset.sign * delta);
  }
}

class SpeedSetting extends StatefulWidget {
  const SpeedSetting({super.key});
  @override
  State<SpeedSetting> createState() => _SpeedSettingState();
}

class _SpeedSettingState extends State<SpeedSetting> {
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.swap_vert),
    title: const Text('上下滑动速度'),
    trailing: Text('${VerticalSpeed.current.toStringAsFixed(1)}×'),
    onTap: () async {
      var speed = VerticalSpeed.current;
      final result = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '上下滑动速度 · ${speed.toStringAsFixed(1)}×',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('调节手指上下拖动时的移动距离。松手后的惯性和横向翻页不变。'),
                  Slider(
                    min: .5,
                    max: 3,
                    divisions: 25,
                    value: speed,
                    onChanged: (v) =>
                        update(() => speed = (v * 10).round() / 10),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final v in [.5, 1.0, 1.5, 2.0, 3.0])
                        ChoiceChip(
                          showCheckmark: false,
                          label: Text('${v.toStringAsFixed(1)}×'),
                          selected: speed == v,
                          onSelected: (_) => update(() => speed = v),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      height: 155,
                      child: ListView.builder(
                        key: ValueKey(speed),
                        primary: false,
                        physics: VerticalSpeed(preview: speed),
                        itemExtent: 48,
                        itemCount: 80,
                        itemBuilder: (_, i) => ColoredBox(
                          color: i.isEven
                              ? Theme.of(
                                  ctx,
                                ).colorScheme.surfaceContainerHighest
                              : Theme.of(ctx).colorScheme.surfaceContainerLow,
                          child: Center(child: Text('${i + 1}  ·  在这里上下试滑')),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => update(() => speed = 1),
                        child: const Text('恢复默认'),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            Navigator.pop(ctx, (speed * 10).round()),
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (result == null) return;
      await Prefer.setInt(VerticalSpeed.key, result);
      if (mounted) setState(() {});
    },
  );
}
