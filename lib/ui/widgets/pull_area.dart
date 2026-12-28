import 'package:material_ui/material_ui.dart';

/// Lets a [RefreshIndicator] see a pull down over a view that doesn't scroll
/// up and down (cover flow, binder, single card): [child] fills a vertical
/// scrollable exactly one screen tall, so it never moves, but a drag down
/// overscrolls it. Its sideways pager still takes sideways swipes.
class PullArea extends StatelessWidget {
  const PullArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(child: child)],
    );
  }
}
