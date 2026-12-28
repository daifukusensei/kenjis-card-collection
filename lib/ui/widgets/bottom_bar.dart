import 'package:material_ui/material_ui.dart';

import '../tour/tour.dart';

/// Material 3's docked toolbar at the bottom of Home, a collection, the card
/// page, the full-screen picture, the scan result and its photo page
/// (the user's pick of host-render mock-ups; replaces the floating
/// bars there were before). Full width, [height] tall, flat on
/// the bottom edge in the surface-container tone. Pages end at it
/// ([space]): nothing scrolls under it, so it never hides.
///
/// Motion (user, 0.26.12: fade only): it is one bar for every page. While a
/// page with the bar opens or closes over another with it, the bar stays put
/// and only its buttons change: the old ones fade out, then the new ones fade
/// in ([BarEntry]). Opening onto, or coming back to, a page with the bar from
/// one without it (Settings, Find), the bar comes and goes with its page in
/// Android's page transition, which fades the page (user, 0.27.3: no fade
/// of its own, that finished after the page).
class BottomBar extends StatelessWidget {
  const BottomBar({super.key, required this.children});

  /// Ready-made buttons, in equal shares.
  final List<Widget> children;

  /// Material 3's docked toolbar height.
  static const height = 64.0;

  /// Bottom padding a page needs for its end to sit just above the bar.
  static const space = height + 8;

  /// Space between buttons, and at the bar's sides.
  static const inset = 8.0;

  @override
  Widget build(BuildContext context) => place(BarRow(buttons: children, flexes: [for (final _ in children) 1]));

  /// Icon and text buttons for [actions], filled for the primary one, tonal
  /// otherwise. Shares follow the labels (icon and padding count as about 7
  /// letters), so a long label like "New collection" stays whole.
  /// [spots]: what the tour points at, by label; [leaving]: what leads away
  /// from it, on a page it leaves free ([TourBlock]).
  static Widget actions(List<BarAction> actions, {Key? key, Map<String, TourSpot> spots = const {}, Set<String> leaving = const {}}) => BarRow(
    key: key,
    buttons: [
      for (final a in actions)
        TourTarget(
          spots[a.label],
          child: _blocked(
            leaving.contains(a.label),
            Tooltip(
              message: a.tip,
              child: (a.primary ? FilledButton.icon : FilledButton.tonalIcon)(
                key: a.key,
                onPressed: a.onTap,
                icon: Icon(a.icon),
                label: BarLabel(a.label),
              ),
            ),
          ),
        ),
    ],
    flexes: [for (final a in actions) a.label.length + 7],
  );

  static Widget _blocked(bool block, Widget button) => block ? TourBlock(child: button) : button;

  /// The bar around [row], at the bottom of the page's [Stack] (put it last).
  static Widget place(Widget row) => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    // No fade of its own: it comes and goes with its page, in the page's
    // own transition (user, 0.27.3: a fade on top finished after the page).
    child: Hero(
      tag: _heroTag,
      // Straight, not Material's arc: the bar doesn't move.
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      flightShuttleBuilder: _changeButtons,
      child: _BarBox(row: row),
    ),
  );

  static const _heroTag = 'bottom-bar';

  /// What the bar shows while a page with it opens or closes over another
  /// with it: the old buttons fade out over the first 30 %, then the new
  /// ones fade in.
  static Widget _changeButtons(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext from,
    BuildContext to,
  ) {
    final a = ((from.widget as Hero).child as _BarBox).row;
    final b = ((to.widget as Hero).child as _BarBox).row;
    // Pushing, [animation] runs 0 → 1; popping, 1 → 0 with [from] the page
    // leaving: [progress] runs 0 → 1 either way, towards [b].
    final Animation<double> progress = direction == HeroFlightDirection.push ? animation : ReverseAnimation(animation);
    return _BarBox(
      row: IgnorePointer(
        child: Stack(
          alignment: Alignment.center,
          children: [
            FadeTransition(opacity: ReverseAnimation(progress.drive(CurveTween(curve: const Interval(0, 0.3)))), child: a),
            BarEntry(animation: progress.drive(CurveTween(curve: const Interval(0.3, 1))), child: b),
          ],
        ),
      ),
    );
  }
}

/// One labelled action for [BottomBar.actions].
/// A null [onTap] shows the button disabled.
typedef BarAction = ({IconData icon, String label, String tip, VoidCallback? onTap, bool primary, Key? key});

/// The bar itself: full width, [BottomBar.height] tall, the surface-container
/// tone (the title bar's when content scrolls under it).
class _BarBox extends StatelessWidget {
  const _BarBox({required this.row});

  final Widget row;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('bottom-bar'),
        height: BottomBar.height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: BottomBar.inset),
          child: Center(child: row),
        ),
      ),
    ),
  );
}

/// How far the bar's buttons below have faded in (0 → 1) while a page
/// change swaps them ([BottomBar._changeButtons]).
class BarEntry extends InheritedWidget {
  const BarEntry({super.key, required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(BarEntry old) => old.animation != animation;
}

/// The bar's buttons spread across it at shares [flexes], [BottomBar.inset]
/// apart; a label shrinks ([BarLabel]) only when they don't fit. Fades in as
/// a [BarEntry] above says.
class BarRow extends StatelessWidget {
  const BarRow({super.key, required this.buttons, required this.flexes});

  final List<Widget> buttons;
  final List<int> flexes;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final (i, b) in buttons.indexed) ...[
          if (i > 0) const SizedBox(width: BottomBar.inset),
          Flexible(flex: flexes[i], child: b),
        ],
      ],
    );
    final entry = context.dependOnInheritedWidgetOfExactType<BarEntry>()?.animation;
    if (entry == null) return row;
    return AnimatedBuilder(
      animation: entry,
      builder: (context, child) => IgnorePointer(
        ignoring: entry.value < 1,
        child: Opacity(opacity: Curves.easeOut.transform(entry.value), child: child),
      ),
      child: row,
    );
  }
}

/// A bar label on one line, whole: smaller where it doesn't fit (narrow
/// phone, large font) rather than wrapped mid-word or cut.
class BarLabel extends StatelessWidget {
  const BarLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));
}
