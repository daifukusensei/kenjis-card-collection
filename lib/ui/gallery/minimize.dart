import 'package:material_ui/material_ui.dart';

/// Glides between a view with its text and badges (t = 1) and minimized
/// (t = 0): every view closes and opens them with the same motion.
/// Starts at rest, so a page or tile scrolled into view doesn't animate.
class MinimizeGlide extends StatelessWidget {
  const MinimizeGlide({super.key, required this.minimized, required this.builder, this.child});

  final bool minimized;
  final ValueWidgetBuilder<double> builder;
  final Widget? child;

  static const duration = Duration(milliseconds: 350);
  static const curve = Curves.easeInOutCubicEmphasized;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(end: minimized ? 0 : 1),
    duration: duration,
    curve: curve,
    builder: builder,
    child: child,
  );
}

/// [child] closing towards its top edge and fading out while minimized; not
/// built at all once closed.
class MinimizeAway extends StatelessWidget {
  const MinimizeAway({super.key, required this.minimized, required this.child});

  final bool minimized;
  final Widget child;

  @override
  Widget build(BuildContext context) => MinimizeGlide(
    minimized: minimized,
    builder: (context, t, child) => t == 0
        ? const SizedBox(width: double.infinity)
        : ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: Opacity(opacity: t, child: child),
            ),
          ),
    child: child,
  );
}

/// Glides to its child's new size with [MinimizeGlide]'s motion: the Display
/// options sheet and List's text (user, 0.39.1, 0.39.2).
class GlideSize extends StatelessWidget {
  const GlideSize({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    // AnimatedSize cuts only its child, not the old one [SwapFade] still shows.
    child: AnimatedSize(
      duration: MinimizeGlide.duration,
      curve: MinimizeGlide.curve,
      alignment: Alignment.topCenter,
      child: child,
    ),
  );
}

/// Fades a [child] with a new key in over the old one, which takes no room and
/// no taps meanwhile. [through]: the old one is gone before the new one comes
/// (Material's fade through), for text that would be read double.
class SwapFade extends StatelessWidget {
  const SwapFade({super.key, this.through = false, required this.child});

  final bool through;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MinimizeGlide.duration,
    switchInCurve: through ? const Interval(0.3, 1) : Curves.linear,
    switchOutCurve: through ? const Interval(0.7, 1) : Curves.linear,
    layoutBuilder: (current, previous) => Stack(
      // The old one may be taller: [GlideSize] around it cuts it as it closes.
      clipBehavior: Clip.none,
      children: [
        for (final old in previous)
          Positioned(key: old.key, top: 0, left: 0, right: 0, child: IgnorePointer(child: old)),
        ?current,
      ],
    ),
    child: child,
  );
}

/// A line whose [text] changes with a fade. Null keeps the last one, for a line
/// that is closing. Give it the card's id as key: another card's text is no
/// change.
class SwapText extends StatefulWidget {
  const SwapText(this.text, {super.key, required this.builder});

  final String? text;
  final Widget Function(String text) builder;

  @override
  State<SwapText> createState() => _SwapTextState();
}

class _SwapTextState extends State<SwapText> {
  String _last = '';

  @override
  Widget build(BuildContext context) {
    _last = widget.text ?? _last;
    return SwapFade(through: true, child: KeyedSubtree(key: ValueKey(_last), child: widget.builder(_last)));
  }
}
