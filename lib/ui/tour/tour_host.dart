import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'tour.dart';

/// Every step of the tour, in order.
enum TourStep {
  newCollection,
  openCollection,
  addCard,
  takePhoto,
  typeName,
  noMatch,
  closerLook,
  checkAndAdd,
  goBack,
  firstCard,
  displayOptions,
  tryView,
  holdCard,
  moveOrRemove,
  allSet,
}

/// Where a tip goes by preference; the other sides follow when there is no
/// room (landscape, large text).
enum _Side { above, below }

/// The step now: what is outlined, what may be tapped, where the tip goes.
class _Now {
  const _Now(this.step, {this.ring, this.anchor, this.side = _Side.below, this.open, this.theme, this.settled = true});

  final TourStep step;
  final Rect? ring;

  /// The tip goes beside this, not over it.
  final Rect? anchor;
  final _Side side;

  /// The only places that take taps; null: the whole page does.
  final List<Rect>? open;
  final ThemeData? theme;
  final bool settled;

  @override
  bool operator ==(Object other) =>
      other is _Now &&
      other.step == step &&
      other.ring == ring &&
      other.anchor == anchor &&
      other.side == side &&
      other.theme == theme &&
      other.settled == settled &&
      listEquals(other.open, open);

  @override
  int get hashCode => Object.hash(step, ring, anchor, side, settled);
}

/// Draws the first-run tour over the whole app: a tip in the look
/// of Material 3's rich tooltip and an outline around what to tap. The user
/// does each step on the real app; taps that lead away are ignored, and the
/// tip pulses.
class TourHost extends ConsumerStatefulWidget {
  const TourHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<TourHost> createState() => _TourHostState();
}

class _TourHostState extends ConsumerState<TourHost> with SingleTickerProviderStateMixin {
  _Now? _now;

  /// The tip shows once its page and place have stopped moving, then follows.
  bool _shown = false;
  bool _watching = false;

  /// One pulse: a flash of the outline, so it runs with Android's animations
  /// off too.
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final ValueNotifier<int> _ignored;

  @override
  void initState() {
    super.initState();
    _ignored = ref.read(tourProvider.notifier).ignored..addListener(_onIgnored);
    ref.listenManual(tourProvider, (_, tour) {
      if (tour == null) {
        if (_now != null) setState(() => _now = null);
      } else {
        _watch();
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _ignored.removeListener(_onIgnored);
    _pulse.dispose();
    super.dispose();
  }

  void _onIgnored() => _pulse.forward(from: 0);

  /// Looks again after every frame drawn while a tour runs; asks for none
  /// itself.
  void _watch() {
    if (_watching) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!mounted || ref.read(tourProvider) == null) return;
      _look();
      _watch();
    });
  }

  void _look() {
    final now = _resolve(ref.read(tourProvider)!);
    final still = now == _now;
    final shown = now != null && now.settled && (still || (_shown && now.step == _now?.step));
    if (still && shown == _shown) return;
    setState(() {
      _now = now;
      _shown = shown;
    });
  }

  // ---- which step ----

  _Now? _resolve(Tour tour) {
    final media = MediaQuery.of(context);
    final screen = Offset.zero & media.size;
    final here = [
      for (final t in TourTargetState.all)
        if (t.here) t,
    ];
    TourTargetState? spot(TourSpot s) => here.where((t) => t.spot == s).firstOrNull;
    final notifier = ref.read(tourProvider.notifier);

    if (!tour.looked && (spot(TourSpot.fullScreen) ?? spot(TourSpot.addDialog)) != null) notifier.looked();

    final toolbar = Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight;
    final barEnd = media.padding.top + toolbar;
    final back = Rect.fromCircle(center: Offset(media.padding.left + 28, media.padding.top + toolbar / 2), radius: 24);

    _Now at(
      TourStep step,
      TourTargetState on, {
      Rect? ring,
      Rect? anchor,
      _Side side = _Side.below,
      List<Rect>? open,
    }) => _Now(
      step,
      ring: ring,
      anchor: anchor ?? ring,
      side: side,
      open: open == null ? null : [...open, ?spot(TourSpot.message)?.rect],
      theme: Theme.of(on.context),
      settled: on.settled,
    );

    // The Display options sheet.
    if (spot(TourSpot.displaySheet) case final sheet?) {
      if (tour.phase != TourPhase.look || tour.sheet) return null;
      final rect = sheet.rect;
      return at(
        TourStep.tryView,
        sheet,
        ring: spot(TourSpot.views)?.rect,
        // Its drag handle too.
        anchor: rect == null ? null : Rect.fromLTRB(rect.left, rect.top - 48, rect.right, rect.bottom),
        side: _Side.above,
      );
    }

    // Home.
    if (spot(TourSpot.newCollection) case final button?) {
      final rows = [
        for (final t in here)
          if (t.spot == TourSpot.collectionRow) ?t.rect,
      ]..sort((a, b) => a.top.compareTo(b.top));
      final row = rows.where((r) => r.top >= barEnd - 1).firstOrNull ?? rows.firstOrNull;
      if (row != null) {
        return at(
          TourStep.openCollection,
          button,
          ring: row.deflate(4),
          // Not its drag handle or its ⋮.
          open: [Rect.fromLTRB(row.left + 72, row.top, row.right - 64, row.bottom)],
        );
      }
      final rect = button.rect;
      return at(TourStep.newCollection, button, ring: rect, side: _Side.above, open: [?rect]);
    }

    // A collection, cards selected.
    if (spot(TourSpot.moveOrCopy) case final move?) {
      if (tour.phase == TourPhase.end) return _allSet(move, here, barEnd, screen, back, at);
      if (tour.phase != TourPhase.select) return null;
      final both = _union([spot(TourSpot.remove)?.rect, move.rect]);
      // Only told: the one card just added stays.
      return at(TourStep.moveOrRemove, move, ring: both, side: _Side.above, open: [back]);
    }

    // A collection.
    if (spot(TourSpot.displayOptions) case final options?) {
      final empty = spot(TourSpot.emptyCollection) != null;
      final card = _card(here, barEnd, screen);
      final buttons = [spot(TourSpot.find)?.rect, spot(TourSpot.scan)?.rect].nonNulls.toList();
      if (empty || (tour.phase == TourPhase.add && !tour.added && card != null)) {
        return at(TourStep.addCard, options, ring: _union(buttons), side: _Side.above, open: [...buttons, back]);
      }
      switch (tour.phase) {
        case TourPhase.add:
          return card == null ? null : at(TourStep.firstCard, options, ring: card, open: [back]);
        case TourPhase.look:
          final rect = options.rect;
          return at(TourStep.displayOptions, options, ring: rect, open: [?rect, back]);
        case TourPhase.select:
          // A view without pictures (List's table): any row.
          return at(
            TourStep.holdCard,
            options,
            ring: card,
            open: [card ?? Rect.fromLTRB(0, barEnd, screen.right, screen.bottom - 96), back],
          );
        case TourPhase.end:
          return _allSet(options, here, barEnd, screen, back, at);
      }
    }

    if (tour.phase != TourPhase.add) return null;

    // The ways to add a card.
    if (spot(TourSpot.shutter) case final shutter?) {
      if (tour.added) return _goBack(shutter, back, at);
      return at(
        TourStep.takePhoto,
        shutter,
        ring: shutter.rect,
        anchor: spot(TourSpot.scanFrame)?.rect,
        side: _Side.above,
      );
    }
    if (spot(TourSpot.searchByName) case final search?) {
      return at(TourStep.noMatch, search, ring: search.rect, side: _Side.above);
    }
    if (spot(TourSpot.findField) case final field?) {
      if (tour.added) return _goBack(field, back, at);
      final hint = spot(TourSpot.findHint);
      if (hint == null) return null; // Typing, or the results.
      return at(TourStep.typeName, field, ring: field.rect, anchor: _union([field.rect, hint.rect]));
    }
    if (spot(TourSpot.add) case final add?) {
      if (tour.added) return _goBack(add, back, at);
      final picture = [
        for (final t in here)
          if (t.spot == TourSpot.picture) ?t.rect,
      ].where((r) => r.top >= barEnd - 1 && r.left >= -1 && r.right <= screen.right + 1).firstOrNull;
      if (!tour.looked && picture != null) return at(TourStep.closerLook, add, ring: picture);
      final rect = add.rect;
      // Over the strip of matches, which the user may need.
      return at(
        TourStep.checkAndAdd,
        add,
        ring: rect,
        anchor: _union([rect, spot(TourSpot.matchStrip)?.rect]),
        side: _Side.above,
      );
    }
    return null;
  }

  /// Under the place of the "Added …" message. Only back: no second card (user).
  _Now _goBack(TourTargetState on, Rect back, _At at) => at(
    TourStep.goBack,
    on,
    ring: back,
    anchor: Rect.fromLTRB(back.left, back.top, back.right, back.bottom + 64),
    open: [back],
  );

  _Now _allSet(TourTargetState on, List<TourTargetState> here, double top, Rect screen, Rect back, _At at) =>
      at(TourStep.allSet, on, ring: _card(here, top, screen), open: [back]);

  /// The card to point at: whole on screen, the largest (Cover flow's middle
  /// one), then the first.
  Rect? _card(List<TourTargetState> here, double top, Rect screen) {
    final area = Rect.fromLTRB(-1, top - 1, screen.right + 1, screen.bottom);
    Rect? best;
    for (final t in here) {
      if (t.spot != TourSpot.card) continue;
      final r = t.rect;
      if (r == null || r.isEmpty || !area.contains(r.topLeft) || !area.contains(r.bottomRight)) continue;
      if (best == null) {
        best = r;
        continue;
      }
      final more = r.width * r.height - best.width * best.height;
      final before = (r.top - best.top).abs() > 1 ? r.top < best.top : r.left < best.left;
      if (more > 4 || (more >= -4 && before)) best = r;
    }
    return best;
  }

  static Rect? _union(Iterable<Rect?> rects) {
    final all = rects.nonNulls;
    return all.isEmpty ? null : all.reduce((a, b) => a.expandToInclude(b));
  }

  // ---- what it says ----

  ({String title, String text, String? count}) _words(TourStep step, Tour tour) {
    // Repeated with collections there: no "New collection" step.
    String part1(int n) => tour.repeat ? '${n - 1} of 6' : '$n of 7';
    String part2(int n) => '$n of 4';
    bool here(TourSpot s) => TourTargetState.all.any((t) => t.here && t.spot == s);
    return switch (step) {
      TourStep.newCollection => (
        title: 'Start with a collection',
        text: 'It works like a binder: it holds your cards. Make your first one.',
        count: part1(1),
      ),
      TourStep.openCollection when tour.added || tour.phase != TourPhase.add => (
        title: 'Open your collection',
        text: 'Tap it to see your cards.',
        count: null,
      ),
      TourStep.openCollection => (
        title: 'Open your collection',
        text: tour.repeat ? 'Tap it to see and add cards.' : 'Tap it to add your first card.',
        count: part1(2),
      ),
      TourStep.addCard => (
        title: tour.repeat ? 'Add a card' : 'Add your first card',
        text: 'Scan it with the camera, or Find it by name.',
        count: tour.phase == TourPhase.add ? part1(3) : null,
      ),
      TourStep.takePhoto => (
        title: 'Take a photo of the card',
        text: 'Fit it in the frame, then tap the camera button.',
        count: part1(4),
      ),
      TourStep.typeName => (
        title: 'Type the card’s name',
        text: 'Then tap your card in the results.',
        count: part1(4),
      ),
      TourStep.noMatch => (
        title: 'No match this time',
        text: 'Search by the card’s name instead, or scan it again in better light.',
        count: part1(4),
      ),
      TourStep.closerLook => (
        title: 'Take a closer look',
        text: 'Tap the picture to see it full screen. Pinch to zoom, swipe down to close.',
        count: part1(5),
      ),
      TourStep.checkAndAdd => (
        title: 'Check the card, then add it',
        text: here(TourSpot.matchStrip)
            ? 'Not the right one? Pick yours in the row below. If the picture, set and number match, tap Add.'
            : 'Compare the picture, set and number. If they match, tap Add.',
        count: part1(6),
      ),
      TourStep.goBack => (
        title: 'It’s in your collection',
        text: 'Go back to see it.',
        count: part1(7),
      ),
      TourStep.firstCard => (
        title: tour.repeat ? 'There it is!' : 'Your first card!',
        text: 'That’s all you need to start. Next: change how your cards look, and move or remove them.',
        count: null,
      ),
      TourStep.displayOptions => (
        title: 'Make it yours',
        text: 'Choose how this collection looks. Each collection keeps its own view.',
        count: part2(1),
      ),
      TourStep.tryView => (
        title: 'Try a view',
        text: 'Your cards change as you tap. Below are sizes, details and sort order. Swipe down to close.',
        count: part2(2),
      ),
      TourStep.holdCard => (
        title: 'Touch and hold a card',
        text: 'That selects it. Then tap more cards to select them too.',
        count: part2(3),
      ),
      TourStep.moveOrRemove => (
        title: 'Move, copy or remove',
        text: 'Move or copy sends the selected cards to another collection, or a new one. Remove takes them out of this one.',
        count: part2(4),
      ),
      TourStep.allSet => (title: 'You’re all set', text: 'Repeat this tour any time from Settings.', count: null),
    };
  }

  List<(String, VoidCallback)> _buttons(TourStep step, Tour tour) {
    final t = ref.read(tourProvider.notifier);
    final skip = ('Skip tour', t.finish);
    return switch (step) {
      TourStep.firstCard => [('Done', t.finish), ('Show me', () => t.goTo(TourPhase.look))],
      TourStep.moveOrRemove => [('Done', () => t.goTo(TourPhase.end))],
      TourStep.allSet => [('OK', t.finish)],
      _ => [skip],
    };
  }

  // ---- drawing ----

  @override
  Widget build(BuildContext context) {
    final tour = ref.watch(tourProvider);
    final now = tour == null ? null : _now;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (now?.open case final open?)
          // Taps only: what TalkBack activates goes through, and the tour
          // finds its step on whatever page that opens.
          _Gate(open: open, onIgnored: () => _ignored.value++),
        if (tour != null)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [for (final p in previous) IgnorePointer(child: p), ?current]),
            child: now == null || !_shown ? const SizedBox.shrink() : _tip(now, tour),
          ),
      ],
    );
  }

  Widget _tip(_Now now, Tour tour) {
    final theme = now.theme ?? Theme.of(context);
    final scheme = theme.colorScheme;
    final words = _words(now.step, tour);
    final media = MediaQuery.of(context);
    final room = EdgeInsets.fromLTRB(
      media.padding.left + 16,
      media.padding.top + 8,
      media.padding.right + 16,
      math.max(media.padding.bottom, media.viewInsets.bottom) + 8,
    );
    final muted = scheme.onSurfaceVariant;
    return Theme(
      key: ValueKey(now.step),
      data: theme,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, tip) {
          final pulse = math.sin(_pulse.value * math.pi);
          return Stack(
            fit: StackFit.expand,
            children: [
              if (now.ring case final ring?)
                IgnorePointer(child: CustomPaint(painter: _Outline(ring, scheme.primary, 3 + 4 * pulse))),
              CustomSingleChildLayout(
                delegate: _Beside(anchor: now.anchor, side: now.side, room: room),
                child: Transform.scale(
                  scale: media.disableAnimations ? 1 : 1 + 0.03 * pulse,
                  child: tip,
                ),
              ),
            ],
          );
        },
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          liveRegion: true,
          child: Material(
            key: const ValueKey('tour-tip'),
            color: scheme.surfaceContainerHigh,
            elevation: 3,
            borderRadius: BorderRadius.circular(12),
            // Scrolls only where a large font leaves too little height.
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(words.title, style: theme.textTheme.titleSmall!.copyWith(color: scheme.onSurface)),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(words.text, style: theme.textTheme.bodyMedium!.copyWith(color: muted)),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(words.count ?? '', style: theme.textTheme.labelMedium!.copyWith(color: muted)),
                      ),
                      for (final (label, onTap) in _buttons(now.step, tour))
                        TextButton(onPressed: onTap, child: Text(label)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _At = _Now Function(
  TourStep step,
  TourTargetState on, {
  Rect? ring,
  Rect? anchor,
  _Side side,
  List<Rect>? open,
});

class _Outline extends CustomPainter {
  const _Outline(this.target, this.color, this.width);

  final Rect target;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final r = target.inflate(4);
    // Buttons are pills; cards and rows have small corners.
    final corner = r.height > 90 || (r.height > 60 && r.width > 120) ? 12.0 : r.height / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, Radius.circular(corner)),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
  }

  @override
  bool shouldRepaint(_Outline old) => old.target != target || old.color != color || old.width != width;
}

/// Puts the tip on [side] of [anchor], else on the other, else left or right
/// of it; with no room anywhere, at the edge away from it.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside({required this.anchor, required this.side, required this.room});

  final Rect? anchor;
  final _Side side;

  /// Kept free: Android's bars, the keyboard, a margin.
  final EdgeInsets room;

  static const _gap = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) {
    final free = room.deflateSize(box.biggest);
    final widest = box.maxWidth > box.maxHeight ? 280.0 : 344.0;
    final width = math.min(widest, free.width);
    return BoxConstraints(minWidth: width, maxWidth: width, maxHeight: math.max(0, free.height));
  }

  @override
  Offset getPositionForChild(Size size, Size tip) {
    final free = room.deflateRect(Offset.zero & size);
    final a = anchor;
    if (a == null) return Offset(free.center.dx - tip.width / 2, free.center.dy - tip.height / 2);
    double within(double v, double lo, double hi) => v.clamp(lo, math.max(lo, hi));
    final x = within(a.center.dx - tip.width / 2, free.left, free.right - tip.width);
    final y = within(a.center.dy - tip.height / 2, free.top, free.bottom - tip.height);
    final above = a.top - _gap - tip.height, below = a.bottom + _gap;
    final fitsAbove = above >= free.top, fitsBelow = below + tip.height <= free.bottom;
    if (side == _Side.above && fitsAbove) return Offset(x, above);
    if (fitsBelow) return Offset(x, below);
    if (fitsAbove) return Offset(x, above);
    if (a.right + _gap + tip.width <= free.right) return Offset(a.right + _gap, y);
    if (a.left - _gap - tip.width >= free.left) return Offset(a.left - _gap - tip.width, y);
    return Offset(x, a.center.dy > free.center.dy ? free.top : math.max(free.top, free.bottom - tip.height));
  }

  @override
  bool shouldRelayout(_Beside old) => old.anchor != anchor || old.side != side || old.room != room;
}

/// Takes every tap outside [open], so what is under it doesn't.
class _Gate extends LeafRenderObjectWidget {
  const _Gate({required this.open, required this.onIgnored});

  final List<Rect> open;
  final VoidCallback onIgnored;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGate(open, onIgnored);

  @override
  void updateRenderObject(BuildContext context, _RenderGate gate) => gate
    ..open = open
    ..onIgnored = onIgnored;
}

class _RenderGate extends RenderBox {
  _RenderGate(this.open, this.onIgnored);

  List<Rect> open;
  VoidCallback onIgnored;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => !open.any((r) => r.contains(position));

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onIgnored();
  }
}
