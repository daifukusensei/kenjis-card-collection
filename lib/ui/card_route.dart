import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

/// A page that cards fly from or to (a collection, Find, the card page), with
/// Android's standard transition, changed in two ways:
///
/// - That one slides a snapshot of each page, taken as it starts, a frame
///   before the flying card is hidden on its page: a second copy of the card
///   slid off with it (user, 0.37.7). Here the snapshot waits for that frame.
/// - Its clock ran while the page was built, so the first frame shown was far
///   into the movement: a pause, then a jump (user, 0.37.9). See
///   [SteadyStart].
class CardRoute<T> extends MaterialPageRoute<T> {
  CardRoute({required super.builder});

  static bool _moving(Animation<double>? a) => a != null && a.value > 0 && a.value < 1;

  /// Read again on every frame of the transition.
  @override
  bool get allowSnapshotting => _moving(animation) || _moving(secondaryAnimation);

  @override
  Widget buildContent(BuildContext context) => _RouteScope(route: this, child: super.buildContent(context));

  /// Done once the page around [context] has opened; at once outside a
  /// [CardRoute]. What would rebuild a page that already shows something waits
  /// for it: the transition slides a snapshot, so the change isn't seen, but it
  /// holds up the flying card.
  static Future<void> opened(BuildContext context) {
    final controller = _opening(context);
    if (controller == null) return Future.value();
    final done = Completer<void>();
    void changed(AnimationStatus status) {
      if (status == AnimationStatus.forward) return;
      controller.removeStatusListener(changed);
      done.complete();
    }

    controller.addStatusListener(changed);
    return done.future;
  }

  /// Whether the page around [context] is sliding in as a snapshot: what
  /// changes on it now is only seen, all at once, when it has opened. False
  /// still in its first frame, before the snapshot is taken.
  static bool slidingIn(BuildContext context) => _moving(_opening(context));

  /// Whether the page around [context] is in its first frame: what it draws
  /// now comes in with the page.
  static bool startingIn(BuildContext context) => _opening(context)?.value == 0;

  static AnimationController? _opening(BuildContext context) {
    final controller = context.getInheritedWidgetOfExactType<_RouteScope>()?.route.controller;
    return controller?.status == AnimationStatus.forward ? controller : null;
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    // The phone's "remove animations": the controller shortens its own.
    if (SemanticsBinding.instance.disableAnimations) return null;
    return SteadyStart(
      from: controller!.value,
      to: forward ? 1 : 0,
      duration: forward ? transitionDuration : reverseTransitionDuration,
    );
  }
}

/// Holds a page's scrolling still while the page opens: the flying card aims at
/// its place on the page, so a scroll meanwhile carried it off screen (user,
/// 0.40.0). A drag still down when the page has opened scrolls from there.
/// Asked on each move, so the page isn't rebuilt when it has opened.
class StillWhileOpening extends ScrollPhysics {
  const StillWhileOpening(this.page, {super.parent});

  /// The page's own context, inside its [CardRoute].
  final BuildContext page;

  bool get _still => page.mounted && CardRoute._opening(page) != null;

  @override
  StillWhileOpening applyTo(ScrollPhysics? ancestor) => StillWhileOpening(page, parent: buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      _still ? 0 : super.applyPhysicsToUserOffset(position, offset);

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) =>
      _still ? null : super.createBallisticSimulation(position, velocity);
}

/// Finds the [CardRoute] around a page, without depending on it.
class _RouteScope extends InheritedWidget {
  const _RouteScope({required this.route, required super.child});

  final CardRoute<Object?> route;

  @override
  bool updateShouldNotify(_RouteScope oldWidget) => false;
}

/// Goes evenly from [from] to [to], [duration] for the whole way from 0 to 1.
/// The first frames, slow while pages are built, each move it by one frame's
/// time at most; after them it follows the clock.
class SteadyStart extends Simulation {
  SteadyStart({required this.from, required this.to, required Duration duration})
    : _seconds = duration.inMicroseconds / Duration.microsecondsPerSecond * (to - from).abs();

  final double from;
  final double to;
  final double _seconds;

  static const _frame = 1 / 60;
  static const _heldFrames = 5;

  int _frames = 0;
  double _clock = 0;
  double _moved = 0;

  void _advance(double time) {
    final step = time - _clock;
    if (step <= 0) return;
    _clock = time;
    _moved += _frames++ < _heldFrames && step > _frame ? _frame : step;
  }

  @override
  double x(double time) {
    _advance(time);
    return isDone(time) ? to : from + (to - from) * _moved / _seconds;
  }

  @override
  double dx(double time) => isDone(time) ? 0 : (to - from) / _seconds;

  @override
  bool isDone(double time) => _moved >= _seconds;
}
