import 'package:material_ui/material_ui.dart';

/// ‹ or › beside the count (user) in Single card, Cover flow and the binder: there is more to
/// swipe to, and a tap goes there. Greyed at the first or last.
class StepArrow extends StatelessWidget {
  const StepArrow({super.key, required this.by, required this.index, required this.count, required this.onStep, this.what = 'card'});

  /// -1 or 1.
  final int by;

  /// The card shown, and how many there are.
  final int index, count;
  final ValueChanged<int> onStep;

  /// What a step goes to, for the tooltip.
  final String what;

  static const size = 48.0;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: by < 0 ? 'Previous $what' : 'Next $what',
    icon: Icon(by < 0 ? Icons.chevron_left : Icons.chevron_right),
    onPressed: index + by < 0 || index + by >= count ? null : () => onStep(by),
  );
}
