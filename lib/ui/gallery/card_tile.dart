import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import '../prices/price_widgets.dart';
import '../widgets/card_image.dart';
import '../widgets/quantity_badge.dart';
import '../card_detail_screen.dart';
import 'minimize.dart';

/// Cards picked by touch and hold in every view (grid, list and binder since
/// single and cover flow since 0.16.0), for a
/// move, copy or removal of several at once. While any is picked, a
/// tap picks or drops a card instead of opening it.
class CardSelection {
  const CardSelection({required this.ids, required this.onToggle});

  /// Owned row ids.
  final Set<int> ids;
  final void Function(OwnedCard card) onToggle;

  bool get active => ids.isNotEmpty;
  bool contains(OwnedCard card) => ids.contains(card.id);

  /// Every variant of a card together, in every view.
  bool containsAll(CardGroup card) => card.rows.every(contains);
  void toggleAll(CardGroup card) {
    final all = containsAll(card);
    for (final c in card.rows) {
      if (contains(c) == all) onToggle(c);
    }
  }

  /// A tap on a card: picks or drops it while selecting, otherwise [open].
  void tapAll(CardGroup card, VoidCallback open) => active ? toggleAll(card) : open();
}

/// Tile [i] of [cards] in the grid or binder, a card with all its variants:
/// opens its card page, or picks cards with [selection].
Widget galleryTile(
  BuildContext context, {
  required List<CardGroup> cards,
  required int i,
  required int cacheWidth,
  CardSelection? selection,
  ValueChanged<int>? onShown,
  Set<CardDetail> shown = const {CardDetail.variant, CardDetail.price},
}) {
  final group = cards[i], card = group.first;
  void open() => openCardPage(context, card, browse: [for (final g in cards) g.first], onShown: onShown);
  return CardTile(
    card: card,
    badges: group,
    cacheWidth: cacheWidth,
    shown: shown,
    onTap: selection == null ? open : () => selection.tapAll(group, open),
    onLongPress: selection == null ? null : () => selection.toggleAll(group),
    selected: selection != null && selection.active ? selection.containsAll(group) : null,
  );
}

/// Sets "5 of 11" apart from the details above it (user).
const countGap = 12.0;

/// The first line under a card's name in Single card, Cover flow and List: its
/// set, number and rarity, as far as [shown]; null with neither.
String? setLine(CardGroup card, Set<CardDetail> shown) {
  final c = card.first;
  final set = shown.contains(CardDetail.set), rarity = shown.contains(CardDetail.rarity);
  if (!set && !rarity) return null;
  return [
    if (set) ...[c.setName, c.numberLabel],
    if (rarity) ?c.rarity,
    // Several variants: [VariantSummary] is the second line.
    if (card.rows.length > 1) c.ref.language.code,
  ].join(' · ');
}

/// The second line, of a card in one variant (the count only above one).
String variantLine(CardGroup card) {
  final c = card.first;
  return [c.variant.label, c.ref.language.code, if (c.quantity > 1) '×${c.quantity}'].join(' · ');
}

/// Hero tag shared by every view, the card page and the full-screen picture.
String heroTag(OwnedCard card) => 'owned-${card.id}';

/// A card picture that opens its card page on tap,
/// with badges for the copies owned (when more than one) and the price.
class CardTile extends StatefulWidget {
  const CardTile({
    super.key,
    required this.card,
    required this.onTap,
    this.cacheWidth,
    this.badges,
    this.shown = const {CardDetail.variant, CardDetail.price},
    this.onLongPress,
    this.selected,
  });

  final OwnedCard card;
  final VoidCallback onTap;
  final int? cacheWidth;

  /// The card the badges count and price, every variant together; none
  /// without it.
  final CardGroup? badges;

  /// Which badges: copies and price; the others fade out.
  final Set<CardDetail> shown;
  final VoidCallback? onLongPress;

  /// Null outside selection mode; else whether this card is picked (a tint
  /// and a tick on it, an empty circle on the others).
  final bool? selected;

  @override
  State<CardTile> createState() => _CardTileState();
}

class _CardTileState extends State<CardTile> with SingleTickerProviderStateMixin {
  /// The badges wait for the picture and fade in with it (user, 0.19.1:
  /// badges first, pictures after, looked jarring at launch).
  bool _shown = false;
  bool _instantly = false;

  /// They go as the card flies to its page, and fade in once it is back
  /// (user, 0.37.12: they were there before the card).
  late final _beside = AnimationController(vsync: this, duration: CardImage.fadeIn, value: 1);
  late final _besideFade = CurvedAnimation(parent: _beside, curve: Curves.easeOut);

  @override
  void dispose() {
    _besideFade.dispose();
    _beside.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final group = widget.badges;
    final selected = widget.selected;
    Widget badge(Widget child, CardDetail detail) => FadeTransition(opacity: _besideFade, child: AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: _instantly ? Duration.zero : CardImage.fadeIn,
      curve: Curves.easeOut,
      child: MinimizeGlide(
        minimized: !widget.shown.contains(detail),
        builder: (_, t, child) => t == 0 ? const SizedBox.shrink() : Opacity(opacity: t, child: child),
        child: child,
      ),
    ));
    return Semantics(
      button: true,
      label: '${card.ref.name} ${card.numberLabel}',
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(
          children: [
            CardHero(
              tag: heroTag(card),
              card: card.ref,
              face: CardFace.ofOwned(card),
              cacheWidth: widget.cacheWidth,
              beside: group == null ? null : _beside,
              onShown: group == null
                  ? null
                  : ({required instantly}) => setState(() {
                      _shown = true;
                      _instantly = instantly;
                    }),
            ),
            if (group != null)
              Positioned.fill(
                child: _Scaled(
                  child: Stack(
                    children: [
                      if (group.copies > 1)
                        Positioned(right: 2, top: 2, child: badge(QuantityBadge(group.copies), CardDetail.variant)),
                      // A long price range shrinks to the card's width.
                      Positioned(
                        left: 2,
                        right: 2,
                        bottom: 2,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          heightFactor: 1,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: badge(PriceBadge(card: group), CardDetail.price),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (selected case final on?) Positioned.fill(child: PickedOverlay(selected: on)),
          ],
        ),
      ),
    );
  }
}

/// The badges' layer, as large as the card is: the same share of it at every
/// size of Grid and Binder, gliding with it (user, 0.40.0). As designed on
/// Grid's Medium; no smaller than still reads on Small and pinched further.
class _Scaled extends StatelessWidget {
  const _Scaled({required this.child});

  final Widget child;

  static const designed = 96.0, least = 0.85, most = 2.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = (box.maxWidth / designed).clamp(least, most);
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox(width: box.maxWidth / scale, height: box.maxHeight / scale, child: child),
      );
    },
  );
}

/// Decode width for a tile [logicalWidth] wide: sharp but not full size.
int decodeWidth(BuildContext context, double logicalWidth) =>
    (logicalWidth * MediaQuery.devicePixelRatioOf(context)).ceil();

/// What selection mode lays over a card in every view: a tint and border
/// when picked, and the tick (or empty circle) top left.
class PickedOverlay extends StatelessWidget {
  const PickedOverlay({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Stack(
      children: [
        if (selected)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.35),
                border: Border.all(color: primary, width: 3),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        // Top left, where Material puts a selected tile's tick (user).
        Positioned(left: 4, top: 4, child: SelectionMark(selected: selected)),
      ],
    );
  }
}

/// The tick (or empty circle) on a card in selection mode.
class SelectionMark extends StatelessWidget {
  const SelectionMark({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? scheme.primary : scheme.surface.withValues(alpha: 0.8),
      ),
      child: Icon(
        selected ? Icons.check_circle : Icons.radio_button_unchecked,
        size: 24,
        color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
      ),
    );
  }
}

/// Scrolls [scroll] so the span [start]..[start] + [extent] shows, centred,
/// unless it already shows whole. A jump: the gallery is under the card page
/// while it moves to the card swiped to (user, 0.20.3). [covered] is the
/// viewport's bottom under a floating bar: not counted as showing.
void revealInScroll(ScrollController scroll, {required double start, required double extent, double covered = 0}) {
  if (!scroll.hasClients || scroll.positions.length != 1) return;
  final p = scroll.position;
  if (!p.hasContentDimensions) return;
  final seen = p.viewportDimension - covered;
  if (start >= p.pixels && start + extent <= p.pixels + seen) return;
  scroll.jumpTo((start + extent / 2 - seen / 2).clamp(p.minScrollExtent, p.maxScrollExtent));
}

