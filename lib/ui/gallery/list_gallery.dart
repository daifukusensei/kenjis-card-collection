import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import '../prices/price_widgets.dart';
import 'card_tile.dart';
import 'minimize.dart';
import 'shown_glide.dart';
import 'variant_summary.dart';
import '../card_detail_screen.dart';
import '../widgets/bottom_bar.dart';
import '../widgets/screen_bar.dart';

/// Rows with details, each card once with all its variants.
class ListGallery extends StatefulWidget {
  const ListGallery({super.key, required this.cards, this.selection, this.shown = const {CardDetail.set, CardDetail.rarity, CardDetail.variant, CardDetail.price}, this.size = ListSize.medium});

  final List<OwnedCard> cards;

  /// Touch and hold picks cards.
  final CardSelection? selection;

  /// Beside the picture and the name.
  final Set<CardDetail> shown;
  final ListSize size;

  @override
  State<ListGallery> createState() => _ListGalleryState();
}

class _ListGalleryState extends State<ListGallery> with SingleTickerProviderStateMixin {
  /// Runs while rows glide to another size.
  late final _resizing = AnimationController(vsync: this, duration: MinimizeGlide.duration)
    ..addStatusListener((_) => setState(() {}));

  final _scroll = ScrollController();

  /// Row heights seen so far, divider included, by card id: a name or
  /// details that wrap make a taller row.
  final _heights = <int, double>{};

  late List<CardGroup> _cards = groupByCard(widget.cards);

  @override
  void didUpdateWidget(ListGallery old) {
    super.didUpdateWidget(old);
    _cards = groupByCard(widget.cards);
    // Rows are taller or shorter now; those built measure themselves again.
    if (old.size != widget.size || !setEquals(old.shown, widget.shown)) _heights.clear();
    if (old.size != widget.size) _resizing.forward(from: 0);
  }

  @override
  void dispose() {
    _resizing.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls to card [i], swiped to on its card page (user, 0.20.3). Rows
  /// never laid out count as the average of those that were.
  void _show(int i) {
    final cards = [for (final g in _cards) g.first];
    final average = _heights.isEmpty ? 73.0 : _heights.values.reduce((a, b) => a + b) / _heights.length;
    var start = 0.0;
    for (var j = 0; j < i && j < cards.length; j++) {
      start += _heights[cards[j].id] ?? average;
    }
    revealInScroll(
      _scroll,
      start: start,
      extent: _heights[cards[i].id] ?? average,
      covered: BottomBar.space,
    );
  }

  @override
  Widget build(BuildContext context) {
    final table = widget.size == ListSize.details;
    // The same tree either way, so the list keeps its scroll position.
    return Column(children: [
      GlideSize(
        child: SwapFade(
          child: table
              ? Column(
                  key: const ValueKey('header'),
                  children: [_TableHeader(shown: widget.shown), const Divider(height: 1)],
                )
              : const SizedBox(key: ValueKey('none'), width: double.infinity),
        ),
      ),
      Expanded(key: const ValueKey('rows'), child: _rows(context)),
    ]);
  }

  Widget _rows(BuildContext context) {
    return ScreenBar.endSpace(builder: (context, space) => ListView.builder(
      controller: _scroll,
      physics: ScreenBar.physics,
      // No rows kept above the top one while sizes glide: growing, they would
      // push the cards in view down.
      scrollCacheExtent: _resizing.isAnimating ? const ScrollCacheExtent.pixels(0) : null,
      // The last row scrolls above the floating bar, or to the bottom while
      // the bar is hidden.
      padding: EdgeInsets.only(bottom: space),
      itemCount: _cards.length,
      itemBuilder: (context, i) {
        final group = _cards[i], card = group.first;
        final selection = widget.selection;
        void open() => openCardPage(context, card, browse: [for (final g in _cards) g.first], onShown: _show);
        return _Measured(
          onHeight: (h) => _heights[card.id] = h,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i > 0) const Divider(height: 1),
              ListCardRow(
                card: group,
                onTap: selection == null ? open : () => selection.tapAll(group, open),
                onLongPress: selection == null ? null : () => selection.toggleAll(group),
                selected: selection != null && selection.active ? selection.containsAll(group) : null,
                shown: widget.shown,
                size: widget.size,
              ),
            ],
          ),
        );
      },
    ));
  }
}

/// Reports its child's height after each layout.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

/// One card, all its variants together: picture, name and the lines Single
/// card and Cover flow show, as far as [shown], the others gliding closed.
/// In Small the price and copies are at the end of two lines; in Details they
/// are a table's columns.
class ListCardRow extends ConsumerWidget {
  const ListCardRow({
    super.key,
    required this.card,
    required this.onTap,
    this.onLongPress,
    this.selected,
    this.shown = const {CardDetail.set, CardDetail.rarity, CardDetail.variant, CardDetail.price},
    this.size = ListSize.medium,
  });

  final CardGroup card;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Null outside selection mode; else whether the card is picked.
  final bool? selected;
  final Set<CardDetail> shown;
  final ListSize size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context), text = theme.textTheme;
    final quiet = text.bodyMedium!.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final price = groupPriceText(ref, card);
    final slim = size == ListSize.details || size == ListSize.small;
    final picture = CardTile(
      card: card.first,
      cacheWidth: decodeWidth(context, size.picture),
      onTap: onTap,
      onLongPress: onLongPress,
    );
    return Material(
      color: selected ?? false ? theme.colorScheme.secondaryContainer : Colors.transparent,
      child: InkWell(
        // The whole row opens the card, not only the picture (user, 0.6.2).
        onTap: onTap,
        onLongPress: onLongPress,
        // From one size to another the picture glides and the text fades over,
        // the row's height following (user, 0.39.2: they snapped).
        child: TweenAnimationBuilder(
          tween: _RowTween(end: _RowSizes.of(size)),
          duration: MinimizeGlide.duration,
          curve: MinimizeGlide.curve,
          builder: (context, at, words) => Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: at.pad),
            child: Row(
              children: [
                // Slim rows end in figures: the tick goes on the picture.
                SizedBox(
                  width: at.picture,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      picture,
                      if (slim && selected != null) IgnorePointer(child: SelectionMark(selected: selected!)),
                    ],
                  ),
                ),
                SizedBox(width: at.gap),
                Expanded(child: words!),
                // The tick's room is always kept, so the text wraps the same
                // and the row keeps its height while selecting (user, 0.13.1).
                SizedBox(
                  width: at.tick,
                  child: slim || selected == null
                      ? null
                      : Align(alignment: Alignment.centerRight, child: SelectionMark(selected: selected!)),
                ),
              ],
            ),
          ),
          child: GlideSize(
            child: SwapFade(
              through: true,
              child: SizedBox(
                key: ValueKey(size),
                width: double.infinity,
                child: switch (size) {
                  ListSize.details => _TableCells(
                    shown: shown,
                    name: Text(card.first.ref.name, style: text.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    number: Text(card.first.numberLabel, style: quiet),
                    copies: Text('${card.copies}', style: quiet),
                    price: Text(price.replaceAll(' each', ''), style: text.bodyMedium),
                  ),
                  ListSize.small => _twoLines(context, price.replaceAll(' each', ''), quiet),
                  _ => _lines(context, price, quiet),
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _lines(BuildContext context, String price, TextStyle quiet) {
    final text = Theme.of(context).textTheme;
    return ShownGlide(
      shown: shown,
      builder: (context, t) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            card.first.ref.name,
            style: switch (size) {
              ListSize.large => text.titleMedium,
              ListSize.extraLarge => text.titleLarge,
              _ => text.bodyLarge,
            },
          ),
          Unfolded(t.either(CardDetail.set, CardDetail.rarity), child: _left(GlideSize(
            child: SwapText(
              setLine(card, shown),
              key: ValueKey(card.first.id),
              builder: (s) => _left(Text(s, style: quiet)),
            ),
          ))),
          Unfolded(
            t(CardDetail.variant),
            child: card.rows.length == 1
                ? _left(Text(variantLine(card), style: quiet))
                : VariantSummary(card: card, alignment: Alignment.centerLeft, onTap: selected == null ? null : onTap, onLongPress: onLongPress),
          ),
          if (price.isNotEmpty) Unfolded(t(CardDetail.price), child: _left(Text(price, style: quiet))),
        ],
      ),
    );
  }

  static Widget _left(Widget child) => SizedBox(width: double.infinity, child: child);

  /// Name and price, then set and copies: a two-line list item. The number
  /// first: a long set name is cut.
  Widget _twoLines(BuildContext context, String price, TextStyle quiet) {
    final text = Theme.of(context).textTheme, c = card.first;
    final set = shown.contains(CardDetail.set), rarity = shown.contains(CardDetail.rarity);
    final about = !set && !rarity
        ? null
        : [
            if (set) ...[c.numberLabel, c.setName],
            if (rarity) ?c.rarity,
          ].join(' · ');
    final copies = card.rows.length > 1
        ? '${card.rows.length} variants · ×${card.copies}'
        : [c.variant.label, if (c.quantity > 1) '×${c.quantity}'].join(' · ');
    Widget line(Widget start, double t, String end, TextStyle style) => Row(
      children: [
        Expanded(child: start),
        UnfoldedAcross(
          t,
          child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(end, style: style, maxLines: 1)),
        ),
      ],
    );
    return ShownGlide(
      shown: shown,
      builder: (context, t) {
        final first = t.either(CardDetail.set, CardDetail.rarity), variant = t(CardDetail.variant);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            line(
              Text(c.ref.name, style: text.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              t(CardDetail.price),
              price,
              text.bodyMedium!,
            ),
            Unfolded(
              math.max(first, variant),
              child: line(
                first == 0
                    ? const SizedBox()
                    : Opacity(
                        opacity: first,
                        child: SwapText(
                          about,
                          key: ValueKey(c.id),
                          builder: (s) => _left(Text(s, style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        ),
                      ),
                variant,
                copies,
                quiet,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A row's measures at one [ListSize], or between two.
typedef _RowMeasures = ({double picture, double pad, double gap, double tick});

abstract final class _RowSizes {
  static _RowMeasures of(ListSize size) => (
    picture: size.picture,
    pad: size == ListSize.details ? 5 : 8,
    gap: size == ListSize.details ? _TableHeader.gap : 16,
    // 8 before the 24 wide tick.
    tick: size == ListSize.details || size == ListSize.small ? 0 : 32,
  );
}

class _RowTween extends Tween<_RowMeasures> {
  _RowTween({super.end});

  @override
  _RowMeasures lerp(double t) {
    double at(double a, double b) => a + (b - a) * t;
    final a = begin!, b = end!;
    return (
      picture: at(a.picture, b.picture),
      pad: at(a.pad, b.pad),
      gap: at(a.gap, b.gap),
      tick: at(a.tick, b.tick),
    );
  }
}

/// The names of the Details table's columns, over its rows.
class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.shown});

  final Set<CardDetail> shown;

  /// Between the picture and the name.
  static const gap = 12.0;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    return Padding(
      padding: EdgeInsets.fromLTRB(16 + ListSize.details.picture + gap, 10, 16, 10),
      child: _TableCells(
        shown: shown,
        name: Text('Name', style: style),
        number: Text('No.', style: style),
        copies: Text('Qty', style: style),
        price: Text('Price', style: style),
      ),
    );
  }
}

/// One line of the Details table. Columns keep their width at every text
/// size, so names keep room; a figure too wide shrinks.
class _TableCells extends StatelessWidget {
  const _TableCells({required this.shown, required this.name, required this.number, required this.copies, required this.price});

  final Set<CardDetail> shown;
  final Widget name, number, copies, price;

  @override
  Widget build(BuildContext context) {
    Widget cell(double t, double width, Widget child) => UnfoldedAcross(
      t,
      child: Padding(
        padding: const EdgeInsets.only(left: 10),
        child: SizedBox(
          width: width,
          child: Align(
            alignment: Alignment.centerRight,
            heightFactor: 1,
            child: FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        ),
      ),
    );
    return ShownGlide(
      shown: shown,
      builder: (context, t) => Row(
        children: [
          Expanded(child: name),
          cell(t(CardDetail.set), 64, number),
          cell(t(CardDetail.variant), 32, copies),
          cell(t(CardDetail.price), 88, price),
        ],
      ),
    );
  }
}
