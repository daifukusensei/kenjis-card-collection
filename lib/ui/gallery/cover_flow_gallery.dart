import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import '../prices/price_widgets.dart';
import '../widgets/card_image.dart';
import 'caption_line.dart';
import 'card_tile.dart';
import 'minimize.dart';
import 'shown_glide.dart';
import 'step_arrow.dart';
import 'variant_summary.dart';
import '../card_detail_screen.dart';

/// Early-iPod "album art" cover flow: the centre card faces you, the others
/// stand angled on both sides with a reflection on a dark floor. Swipe or
/// fling to browse, tap a side card to bring it to the centre. A tap on the
/// centre card (or its caption) opens its card page (user 0.18.7:
/// no more turning cards over).
class CoverFlowGallery extends ConsumerStatefulWidget {
  const CoverFlowGallery({super.key, required this.cards, this.selection, this.bottomSpace = 0, this.shown = const {CardDetail.name, CardDetail.set, CardDetail.rarity, CardDetail.variant, CardDetail.price, CardDetail.page}});

  /// The caption's lines; empty: only the cards, larger.
  final Set<CardDetail> shown;

  /// Kept free of cards and caption at the bottom (the floating bar), while
  /// the floor runs on under it.
  final double bottomSpace;

  final List<OwnedCard> cards;

  /// Touch and hold the centre card picks it (user 0.16.0); while
  /// selecting, a tap on it (or its caption) picks or drops it, side cards
  /// still step, and every card shows the grid's tint and tick.
  final CardSelection? selection;

  /// Side cards turn this far (radians, ~57°).
  static const sideAngle = 1.0;

  /// Centre to first side card, and between further side cards, as fractions
  /// of the card width. 0.62/0.2 felt cramped (user, 0.2.0); 0.72/0.3 good but
  /// wanted a little more room (0.2.2); 0.8/0.36 still flowed too quickly
  /// (user, 0.5.1).
  static const nearGap = 0.9;
  static const farGap = 0.45;

  /// Portrait: the centre card's share of the width (0.42 until 0.9.5 left half
  /// the height empty; user picked 0.62 over 0.54 and 0.70), and a closer
  /// first side card so it still shows beside the larger card.
  static const portraitWidth = 0.62;
  static const portraitNearGap = 0.8;

  /// The same while minimized: larger, in the room the text leaves (user's
  /// pick over keeping its size).
  static const minimizedPortraitWidth = 0.70;

  /// Perspective strength, divided by the card width: side cards are
  /// foreshortened the same whatever the card or screen size.
  static const perspective = 0.235;

  /// Finger travel that moves one card, as a fraction of the card width.
  /// 0.2 (the visual gap) moved ~5 cards per card-width swipe: far too fast;
  /// 0.6 still a little quick (user, 0.5.1).
  static const dragPerCard = 0.8;

  /// Fling momentum is scaled by this before choosing where to stop
  /// (0.45 until 0.5.1: flings went too far).
  static const flingDamping = 0.3;

  /// Time to bring a tapped side card to the centre.
  static const tapMove = Duration(milliseconds: 450);

  /// Cards drawn on each side of the centre.
  static const visibleSide = 5;

  @override
  ConsumerState<CoverFlowGallery> createState() => _CoverFlowGalleryState();
}

/// Height of the name-and-details caption under the centre card.
const coverFlowCaptionHeight = 104.0 + countGap;

/// The same in landscape, where the details share one line.
const coverFlowLandscapeCaptionHeight = 84.0 + _landscapeCountGap;
const _landscapeCountGap = 8.0;


/// Card size and vertical layout for a [width] × [height] area, all in
/// proportion to it so phones and tablets look alike. Portrait: the card takes
/// a fixed share of the width (less if the height runs out), with a tall
/// reflection, and card, reflection and caption are centred as one block.
/// Landscape: the card fills the height left after the caption, with a short
/// reflection. [nearGap] is the centre-to-first-side-card distance in card
/// widths: closer in portrait, so the side cards still show beside a large card.
({
  double cardWidth,
  double cardHeight,
  double centreY,
  double reflection,
  double captionTop,
  double nearGap,
})
coverFlowLayout(double width, double height, {double caption = coverFlowCaptionHeight, double portraitWidth = CoverFlowGallery.portraitWidth}) {
  const margin = 8.0;
  if (width <= height) {
    const reflection = 0.42, gap = 8.0;
    final cardHeight = math.min(
      width * portraitWidth * 88 / 63,
      (height - caption - gap - 2 * margin) / (1 + reflection),
    );
    final block = cardHeight * (1 + reflection) + gap + caption;
    final top = (height - block) / 2;
    return (
      cardWidth: cardHeight * 63 / 88,
      cardHeight: cardHeight,
      centreY: top + cardHeight / 2,
      reflection: reflection,
      captionTop: top + cardHeight * (1 + reflection) + gap,
      nearGap: CoverFlowGallery.portraitNearGap,
    );
  }
  const reflection = 0.12;
  final cardHeight = math.min(
    (height - caption - 2 * margin) / (1 + reflection),
    width * 0.30 * 88 / 63,
  );
  final centreY = margin + cardHeight / 2;
  return (
    cardWidth: cardHeight * 63 / 88,
    cardHeight: cardHeight,
    centreY: centreY,
    reflection: reflection,
    captionTop: centreY + cardHeight * (0.5 + reflection) + 4,
    nearGap: CoverFlowGallery.nearGap,
  );
}

/// Where card [index] sits for scroll [position]: horizontal offset from the
/// centre, Y rotation and scale. Pure, so it is unit-tested.
({double dx, double angle, double scale}) coverFlowPlacement({
  required int index,
  required double position,
  required double cardWidth,
  double nearGap = CoverFlowGallery.nearGap,
}) {
  final d = index - position;
  final a = d.abs();
  final near = math.min(a, 1.0);
  final far = math.max(a - 1, 0.0);
  final dx =
      d.sign *
      (near * cardWidth * nearGap +
          far * cardWidth * CoverFlowGallery.farGap);
  return (
    dx: dx,
    angle: -d.sign * near * CoverFlowGallery.sideAngle,
    scale: 1 - 0.12 * near,
  );
}

class _CoverFlowGalleryState extends ConsumerState<CoverFlowGallery> {
  /// Every card once, with all its variants.
  late List<CardGroup> _groups = groupByCard(widget.cards);
  late List<OwnedCard> _cards = [for (final g in _groups) g.first];

  /// The centre card's variants line, if it has one.
  final _summary = GlobalKey<VariantSummaryState>();

  void _step(int by) =>
      _pages?.animateToPage(_centre + by, duration: CoverFlowGallery.tapMove, curve: Curves.easeOutCubic);

  @override
  void didUpdateWidget(CoverFlowGallery old) {
    super.didUpdateWidget(old);
    _groups = groupByCard(widget.cards);
    _cards = [for (final g in _groups) g.first];
  }

  PageController? _pages;

  double _viewportFraction = 0;
  int _centre = 0;

  /// Reflection height as a fraction of the card height (from the layout).
  double _reflection = 0.42;

  /// Distance to the first side card in card widths (from the layout).
  double _nearGap = CoverFlowGallery.nearGap;

  /// Caption height at the phone's text size.
  double _captionHeight = coverFlowCaptionHeight;

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  PageController _controllerFor(double fraction) {
    if (_pages == null || (fraction - _viewportFraction).abs() > 0.001) {
      final old = _pages;
      _pages = PageController(viewportFraction: fraction, initialPage: _centre);
      _viewportFraction = fraction;
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    }
    return _pages!;
  }

  void _showCard(int i) {
    final c = _pages;
    if (c != null && c.hasClients && c.positions.length == 1) {
      c.jumpToPage(i);
    }
    if (mounted) setState(() => _centre = i);
  }

  double get _position {
    final c = _pages;
    if (c == null || !c.hasClients || c.positions.length != 1) {
      return _centre.toDouble();
    }
    return c.page ?? _centre.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return ShownGlide(shown: widget.shown, builder: _build);
  }

  /// [t]: how far out each of the caption's lines is, so the cards glide.
  Widget _build(BuildContext context, ShownAmounts t) {
    final text = t.any;
    final cards = _cards;
    if (_centre >= cards.length) _centre = cards.length - 1;
    return LayoutBuilder(
      builder: (context, box) {
        final landscape = box.maxWidth > box.maxHeight - widget.bottomSpace;
        // Landscape: the count as far down as it goes, on the bar (user).
        final height = box.maxHeight - widget.bottomSpace + (landscape ? 6 : 0);
        final style = Theme.of(context).textTheme;
        final line = lineHeight(context, style.bodyMedium!);
        final title = lineHeight(context, style.titleLarge!);
        final count = (landscape ? _landscapeCountGap : countGap) + lineHeight(context, style.bodySmall!);
        final whole = title + line * (landscape ? 2 : 3) + count;
        // Landscape: the set and the variant share a line.
        final about = t.either(CardDetail.set, CardDetail.rarity), variant = t(CardDetail.variant);
        _captionHeight =
            title * t(CardDetail.name) +
            line * ((landscape ? math.max(about, variant) : about + variant) + t(CardDetail.price)) +
            count * t(CardDetail.page);
        // The app root keeps the navigation bar's inset free (systemBarFit).
        ({double cardWidth, double cardHeight, double centreY, double reflection, double captionTop, double nearGap})
        layoutAt(double text, double caption) => coverFlowLayout(
          box.maxWidth,
          height,
          caption: caption,
          portraitWidth: lerpDouble(CoverFlowGallery.minimizedPortraitWidth, CoverFlowGallery.portraitWidth, text)!,
        );
        final layout = layoutAt(text, _captionHeight);
        final cardWidth = layout.cardWidth;
        final cardHeight = layout.cardHeight;
        _reflection = layout.reflection;
        _nearGap = layout.nearGap;
        // One swipe step moves one side-card spacing. Measured with all the text
        // on: the pager stays the same while text comes and goes.
        final controller = _controllerFor(
          (layoutAt(1, whole).cardWidth * CoverFlowGallery.dragPerCard / box.maxWidth).clamp(
            0.05,
            1.0,
          ),
        );
        final itemExtent = box.maxWidth * _viewportFraction;
        final centreY = layout.centreY;
        final decode = decodeWidth(context, math.max(layoutAt(0, 0).cardWidth, layoutAt(1, 0).cardWidth));
        // The iPod's black floor in a dark app; in a light one the same
        // fall of light in the theme's surfaces (user, 0.19.7).
        final scheme = Theme.of(context).colorScheme;
        final floor = Theme.of(context).brightness == Brightness.dark
            ? const [Color(0xFF000000), Color(0xFF1C1C22), Color(0xFF000000)]
            : [scheme.surfaceContainerHighest, scheme.surface, scheme.surfaceContainerHighest];
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: floor,
              stops: const [0, 0.55, 1],
            ),
          ),
          child: Stack(
            children: [
              AnimatedBuilder(
                // With the pager, new for a new controller (rotating): kept,
                // the pager moved it while both were being built.
                key: ObjectKey(controller),
                animation: controller,
                builder: (context, _) {
                  final pos = _position;
                  final first = math.max(
                    0,
                    pos.floor() - CoverFlowGallery.visibleSide,
                  );
                  final last = math.min(
                    cards.length - 1,
                    pos.ceil() + CoverFlowGallery.visibleSide,
                  );
                  final order = [
                    for (var i = first; i <= last; i++) i,
                  ]..sort((a, b) => (b - pos).abs().compareTo((a - pos).abs()));
                  return Stack(
                    children: [
                      for (final i in order)
                        _placed(
                          cards[i],
                          i,
                          pos,
                          box.maxWidth,
                          centreY,
                          cardWidth,
                          cardHeight,
                          decode,
                        ),
                    ],
                  );
                },
              ),
              // Invisible pager on top: gives swipe/fling physics and snapping.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPressStart: widget.selection == null
                      ? null
                      : (d) {
                          if (_hitsCaption(d.localPosition, layout.captionTop) ||
                              _hitsCentre(d.localPosition, box.maxWidth, centreY, cardWidth, cardHeight)) {
                            widget.selection!.toggleAll(_groups[_centre]);
                          }
                        },
                  onTapUp: (d) => _onTap(
                    d.localPosition,
                    box.maxWidth,
                    centreY,
                    cardWidth,
                    cardHeight,
                    layout.captionTop,
                  ),
                  child: PageView.builder(
                    key: ObjectKey(controller),
                    controller: controller,
                    pageSnapping: false,
                    physics: CoverFlowPhysics(itemExtent: itemExtent),
                    itemCount: cards.length,
                    onPageChanged: (i) => setState(() => _centre = i),
                    itemBuilder: (_, _) => const SizedBox.expand(),
                  ),
                ),
              ),
              if (text > 0)
                Positioned(
                  left: 16,
                  right: 16,
                  top: layout.captionTop,
                  child: IgnorePointer(
                    child: _caption(_groups[_centre], t, landscape: landscape),
                  ),
                ),
              // Over the pager, level with the count and taking no height of
              // their own.
              if (t(CardDetail.page) > 0)
                for (final by in [-1, 1])
                  Positioned(
                    left: box.maxWidth / 2 + by * 60 - StepArrow.size / 2,
                    top:
                        layout.captionTop +
                        _captionHeight -
                        (lineHeight(context, style.bodySmall!) + StepArrow.size) / 2,
                    child: Opacity(
                      opacity: t(CardDetail.page),
                      child: StepArrow(by: by, index: _centre, count: cards.length, onStep: _step),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }

  Widget _placed(
    OwnedCard card,
    int index,
    double pos,
    double width,
    double centreY,
    double cardWidth,
    double cardHeight,
    int decode,
  ) {
    final p = coverFlowPlacement(
      index: index,
      position: pos,
      cardWidth: cardWidth,
      nearGap: _nearGap,
    );
    final transform = Matrix4.identity()
      ..setEntry(3, 2, CoverFlowGallery.perspective / cardWidth)
      ..translateByDouble(p.dx, 0, 0, 1)
      ..rotateY(p.angle)
      ..scaleByDouble(p.scale, p.scale, 1, 1);
    final image = CardImage(card: card.ref, face: CardFace.ofOwned(card), cacheWidth: decode);
    final isCentre = index == _centre;
    final selection = widget.selection;
    // Keyed by card: the stack is re-sorted by distance every frame, and
    // without a key a slot handed to another card showed its old card's
    // image for a frame (the "card shown twice" flash, user 0.5.1).
    return Positioned(
      key: ValueKey(card.ref.key),
      left: width / 2 - cardWidth / 2,
      top: centreY - cardHeight / 2,
      width: cardWidth,
      height: cardHeight * (1 + _reflection),
      child: Transform(
        // Rotate about the card's centre, not the card-plus-reflection box.
        alignment: Alignment(0, -1 + 2 * (0.5 / (1 + _reflection))),
        transform: transform,
        child: Column(
          children: [
            SizedBox(
              height: cardHeight,
              // Always a Hero, enabled only for the centre card: swapping the
              // wrapper rebuilt the image when the centre changed.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CardHero(tag: heroTag(card), card: card.ref, face: CardFace.ofOwned(card), cacheWidth: decode, enabled: isCentre),
                  // On the card, not its reflection.
                  if (selection != null && selection.active) PickedOverlay(selected: selection.containsAll(_groups[index])),
                ],
              ),
            ),
            const SizedBox(height: 2),
            // Reflection: flipped, fading into the floor.
            SizedBox(
              height: cardHeight * _reflection - 2,
              child: ClipRect(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x55FFFFFF), Color(0x00FFFFFF)],
                  ).createShader(r),
                  child: Transform.flip(
                    flipY: true,
                    child: OverflowBox(
                      alignment: Alignment.bottomCenter,
                      maxHeight: cardHeight,
                      child: SizedBox(height: cardHeight, width: cardWidth, child: image),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _hitsCentre(
    Offset at,
    double width,
    double centreY,
    double cardWidth,
    double cardHeight,
  ) =>
      (at.dx - width / 2).abs() <= cardWidth / 2 &&
      (at.dy - centreY).abs() <= cardHeight / 2;

  void _onTap(
    Offset at,
    double width,
    double centreY,
    double cardWidth,
    double cardHeight,
    double captionTop,
  ) {
    // The caption under the centre card opens it too (user, 0.6.2).
    if (_hitsCaption(at, captionTop) ||
        _hitsCentre(at, width, centreY, cardWidth, cardHeight)) {
      final card = _cards[_centre];
      final selection = widget.selection;
      if (!(selection?.active ?? false) && _hitsSummary(at)) return _summary.currentState!.open();
      // Centres the card swiped to on its card page (user, 0.20.3).
      void open() => openCardPage(context, card, browse: _cards, onShown: _showCard);
      selection == null ? open() : selection.tapAll(_groups[_centre], open);
      return;
    }
    // Side card: step towards it, further for cards further out.
    final dx = at.dx - width / 2;
    final beyond = dx.abs() - cardWidth * 0.5;
    final steps =
        1 +
        math.max(
          0,
          (beyond - cardWidth * (_nearGap - 0.5)) ~/
              (cardWidth * CoverFlowGallery.farGap),
        );
    final target = (_centre + dx.sign.toInt() * steps)
        .clamp(0, _cards.length - 1)
        .toInt();
    _pages?.animateToPage(
      target,
      duration: CoverFlowGallery.tapMove,
      curve: Curves.easeOutCubic,
    );
  }

  /// The caption's band (name and details, [_captionHeight] tall).
  bool _hitsCaption(Offset at, double captionTop) =>
      widget.shown.isNotEmpty && at.dy >= captionTop && at.dy <= captionTop + _captionHeight;

  /// Whether [at] is on the centre card's variants line, which opens its
  /// breakdown. The pager lies over the caption, so swipes work on it too.
  bool _hitsSummary(Offset at) {
    final line = _summary.currentContext?.findRenderObject() as RenderBox?;
    final self = context.findRenderObject() as RenderBox?;
    if (line == null || self == null) return false;
    return (line.localToGlobal(Offset.zero, ancestor: self) & line.size).contains(at);
  }

  /// The same lines as Single card's.
  Widget _caption(CardGroup card, ShownAmounts t, {required bool landscape}) {
    final theme = Theme.of(context), shown = widget.shown;
    final about = t.either(CardDetail.set, CardDetail.rarity), variant = t(CardDetail.variant);
    final set = setLine(card, shown), several = card.rows.length > 1;
    Widget line(String s, [TextStyle? style]) => CaptionLine(
      s,
      style: style ?? theme.textTheme.bodyMedium!.copyWith(color: theme.colorScheme.onSurface),
    );
    // One line in landscape.
    final withVariant = shown.contains(CardDetail.variant);
    final joined = [?set, if (withVariant) variantLine(card)].join(' · ');
    Widget swap(String? s) => SwapText(s, key: ValueKey(card.first.id), builder: line);
    return Column(
      children: [
        Unfolded(t(CardDetail.name), child: line(card.first.ref.name, theme.textTheme.titleLarge)),
        if (landscape)
          Unfolded(
            math.max(about, variant),
            child: several && withVariant
                ? VariantSummary(key: _summary, card: card, lead: set)
                : swap(joined.isEmpty ? null : joined),
          )
        else ...[
          Unfolded(about, child: swap(set)),
          Unfolded(variant, child: several ? VariantSummary(key: _summary, card: card) : line(variantLine(card))),
        ],
        Unfolded(t(CardDetail.price), child: OwnedPriceLine(card: card)),
        Unfolded(
          t(CardDetail.page),
          child: Padding(
            padding: EdgeInsets.only(top: landscape ? _landscapeCountGap : countGap),
            child: line('${_centre + 1} of ${_cards.length}', theme.textTheme.bodySmall),
          ),
        ),
      ],
    );
  }
}

/// Momentum scrolling that always comes to rest on a card: a damped friction
/// fling picks the stop, rounded to the nearest card, then a spring settles
/// there. Replaces PageView's one-page-per-fling snapping.
class CoverFlowPhysics extends ScrollPhysics {
  const CoverFlowPhysics({required this.itemExtent, super.parent});

  final double itemExtent;

  @override
  CoverFlowPhysics applyTo(ScrollPhysics? ancestor) =>
      CoverFlowPhysics(itemExtent: itemExtent, parent: buildParent(ancestor));

  /// Where a fling at [velocity] from [pixels] stops, on a card boundary.
  static double restingPlace({
    required double pixels,
    required double velocity,
    required double itemExtent,
    required double min,
    required double max,
  }) {
    final v = velocity * CoverFlowGallery.flingDamping;
    final end = v.abs() < 50
        ? pixels
        : FrictionSimulation(0.135, pixels, v).finalX;
    final snapped = (end / itemExtent).round() * itemExtent;
    return snapped.clamp(min, max);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange || itemExtent <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }
    final target = restingPlace(
      pixels: position.pixels,
      velocity: velocity,
      itemExtent: itemExtent,
      min: position.minScrollExtent,
      max: position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < toleranceFor(position).distance) {
      return null;
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity * CoverFlowGallery.flingDamping,
      tolerance: toleranceFor(position),
    );
  }
}
