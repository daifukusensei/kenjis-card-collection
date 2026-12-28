import 'package:material_ui/material_ui.dart';

import 'bottom_bar.dart';

/// Home's and a collection's [BottomBar] under [body]: [row] holds
/// the buttons; a [row] with a new key cross-fades in (300 ms, as the
/// picture's photo bar), the old one untappable while it goes
/// (selecting in a collection). The body's scrollables leave
/// [BottomBar.space] at their end ([endSpace]); paged views keep the bar's
/// height free.
class ScreenBar extends StatelessWidget {
  const ScreenBar({super.key, required this.body, required this.row});

  final Widget body;

  /// Give it a key: a new key cross-fades.
  final Widget row;

  static const change = Duration(milliseconds: 300);

  /// Scroll physics for the body's scrollables: they take a drag even when
  /// everything fits, so a short list can still be pulled down to update.
  static const physics = AlwaysScrollableScrollPhysics();

  /// [builder] with the space a scrollable leaves at its end for the bar.
  static Widget endSpace({required Widget Function(BuildContext context, double space) builder}) =>
      Builder(builder: (context) => builder(context, BottomBar.space));

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      body,
      BottomBar.place(
        KeyedSubtree(
          key: const ValueKey('screen-bar'),
          child: AnimatedSwitcher(
            duration: change,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.center,
              children: [
                for (final p in previous) IgnorePointer(child: p),
                ?current,
              ],
            ),
            child: row,
          ),
        ),
      ),
    ],
  );
}
