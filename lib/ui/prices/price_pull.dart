import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../prices/price_providers.dart';

/// Pull down to update a collection's prices. While a pulled
/// update runs the page dims and a bar fills along the title bar, whose
/// line counts "Updating 5/12" (user, 0.26.5: the pill under the spinner
/// is gone). A tap on the dim or Back stops it: prices
/// already fetched stay, the page is back at once, never blocked.
class PricePull extends ConsumerWidget {
  const PricePull({
    super.key,
    required this.collectionId,
    required this.child,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  final int collectionId;
  final Widget child;
  final ScrollNotificationPredicate notificationPredicate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(priceRefreshProvider(collectionId));
    final notifier = ref.read(priceRefreshProvider(collectionId).notifier);
    return UpdatePull(
      onRefresh: () => notifier.refresh(force: true),
      onStop: notifier.stop,
      done: state.done,
      total: state.total,
      notificationPredicate: notificationPredicate,
      child: child,
    );
  }
}

/// The pull, the dim and a bar filling with [done] of [total] (0: not
/// known yet) for any page: a collection ([PricePull]), Home (every
/// collection), a card page. The count is in the page's title line, none
/// under the spinner (user, 0.26.5).
class UpdatePull extends StatefulWidget {
  const UpdatePull({
    super.key,
    required this.onRefresh,
    required this.onStop,
    this.done = 0,
    this.total = 0,
    this.notificationPredicate = defaultScrollNotificationPredicate,
    required this.child,
  });

  final Future<void> Function() onRefresh;

  /// The user stopped it: ask for nothing more (answers on the way may
  /// still be saved).
  final VoidCallback onStop;
  final int done, total;
  final ScrollNotificationPredicate notificationPredicate;
  final Widget child;

  @override
  State<UpdatePull> createState() => _UpdatePullState();
}

class _UpdatePullState extends State<UpdatePull> with SingleTickerProviderStateMixin {
  /// The dim, pill and bar fade in and out together (user, 0.26.3: the dim
  /// jumped in). Built only while [_fade] is not dismissed.
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 250))
    ..addStatusListener((status) {
      if (status == AnimationStatus.dismissed && mounted) setState(() {});
    });

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _show(bool on) {
    setState(() => _pulling = on);
    on ? _fade.forward() : _fade.reverse();
  }

  /// A pulled update is running (an automatic one on opening doesn't dim).
  bool _pulling = false;


  /// Ends the pull's wait when the user stops it: the spinner goes with
  /// the dim, not after the cards still being asked.
  Completer<void>? _stopped;

  Future<void> _refresh() async {
    final stopped = _stopped = Completer<void>();
    _show(true);
    await Future.any([widget.onRefresh(), stopped.future]);
    if (mounted && identical(stopped, _stopped)) _show(false);
  }

  void _stop() {
    if (!_pulling) return;
    widget.onStop();
    _stopped?.complete();
    _stopped = null;
    _show(false);
  }

  @override
  Widget build(BuildContext context) {
    final (done, total) = (widget.done, widget.total);
    final scheme = Theme.of(context).colorScheme;
    final progress = total == 0 ? null : done / total;
    Widget shown(Widget child) => IgnorePointer(child: FadeTransition(opacity: _fade, child: child));

    return PopScope(
      canPop: !_pulling,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stop();
      },
      child: RefreshIndicator(
        notificationPredicate: widget.notificationPredicate,
        onRefresh: _refresh,
        child: Stack(
          children: [
            widget.child,
            if (!_fade.isDismissed) ...[
              // Under the spinner (RefreshIndicator draws it over its
              // child). Takes every touch while shown: a tap stops.
              Positioned.fill(
                child: Semantics(
                  button: true,
                  label: 'Stop updating prices',
                  // Only while it runs: one that ended before its first
                  // frame never fades, and would block the page unseen.
                  child: IgnorePointer(
                    ignoring: !_pulling,
                    child: GestureDetector(
                    key: const ValueKey('price-pull-dim'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _stop,
                    child: shown(ColoredBox(color: scheme.scrim.withValues(alpha: 0.38))),
                  ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                // Never left running unseen (indeterminate) once the pull is over.
                child: shown(LinearProgressIndicator(value: _pulling ? progress : progress ?? 0, minHeight: 4)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
