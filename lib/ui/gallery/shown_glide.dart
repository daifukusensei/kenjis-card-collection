import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import 'minimize.dart';

/// How far each detail is out: 1 shown, 0 gone, between while it glides.
class ShownAmounts {
  const ShownAmounts._(this._from, this._to, this._t);

  final Set<CardDetail> _to;
  final Map<CardDetail?, double> _from;
  final double _t;

  double _at(CardDetail? key, bool on) {
    final to = on ? 1.0 : 0.0, from = _from[key] ?? to;
    return from + (to - from) * _t;
  }

  double call(CardDetail d) => _at(d, _to.contains(d));

  /// 0 once nothing is shown at all.
  double get any => _at(null, _to.isNotEmpty);

  /// The most of [a] and [b], for a line they share.
  double either(CardDetail a, CardDetail b) => this(a) > this(b) ? this(a) : this(b);
}

/// Rebuilds as details come and go, each with [MinimizeGlide]'s motion.
/// Starts at rest.
class ShownGlide extends StatefulWidget {
  const ShownGlide({super.key, required this.shown, required this.builder});

  final Set<CardDetail> shown;
  final Widget Function(BuildContext context, ShownAmounts t) builder;

  @override
  State<ShownGlide> createState() => _ShownGlideState();
}

class _ShownGlideState extends State<ShownGlide> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: MinimizeGlide.duration, value: 1);
  Map<CardDetail?, double> _from = const {};

  ShownAmounts _amounts(Set<CardDetail> to) =>
      ShownAmounts._(_from, to, MinimizeGlide.curve.transform(_controller.value));

  @override
  void didUpdateWidget(ShownGlide old) {
    super.didUpdateWidget(old);
    if (setEquals(old.shown, widget.shown)) return;
    final now = _amounts(old.shown);
    _from = {null: now.any, for (final d in CardDetail.values) d: now(d)};
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => widget.builder(context, _amounts(widget.shown)),
  );
}

/// [child] as far out as [t]: closing towards its top edge and fading; not
/// built at 0.
class Unfolded extends StatelessWidget {
  const Unfolded(this.t, {super.key, required this.child});

  final double t;
  final Widget child;

  @override
  Widget build(BuildContext context) => t == 0
      ? const SizedBox(width: double.infinity)
      : ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(opacity: t, child: child),
          ),
        );
}

/// The same sideways: [child], at the end of a line, closing towards that end.
class UnfoldedAcross extends StatelessWidget {
  const UnfoldedAcross(this.t, {super.key, required this.child});

  final double t;
  final Widget child;

  @override
  Widget build(BuildContext context) => t == 0
      ? const SizedBox.shrink()
      : ClipRect(
          child: Align(
            alignment: Alignment.centerRight,
            widthFactor: t,
            heightFactor: 1,
            child: Opacity(opacity: t, child: child),
          ),
        );
}
