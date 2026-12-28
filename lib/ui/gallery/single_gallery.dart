import 'package:material_ui/material_ui.dart';

import '../../data/display.dart';
import '../../data/models.dart';
import '../prices/price_widgets.dart';
import 'caption_line.dart';
import 'card_tile.dart';
import 'minimize.dart';
import 'shown_glide.dart';
import 'step_arrow.dart';
import 'variant_summary.dart';
import '../card_detail_screen.dart';

/// One large card at a time with its details, all its variants together;
/// swipe for the next.
/// Touch and hold picks cards like the grid (user 0.16.0); while
/// selecting, a tap picks or drops the card.
class SingleGallery extends StatefulWidget {
  const SingleGallery({super.key, required this.cards, this.selection, this.shown = const {CardDetail.name, CardDetail.set, CardDetail.rarity, CardDetail.variant, CardDetail.price, CardDetail.page}});

  final List<OwnedCard> cards;
  final CardSelection? selection;

  /// The text under (or beside) the card; empty: only the card.
  final Set<CardDetail> shown;

  @override
  State<SingleGallery> createState() => _SingleGalleryState();
}

class _SingleGalleryState extends State<SingleGallery> {
  /// Between the card and its name in portrait.
  static const _gap = 12.0;

  final _pages = PageController();

  late List<CardGroup> _cards = groupByCard(widget.cards);

  void _step(int by) => by < 0
      ? _pages.previousPage(duration: MinimizeGlide.duration, curve: Curves.easeOut)
      : _pages.nextPage(duration: MinimizeGlide.duration, curve: Curves.easeOut);

  @override
  void didUpdateWidget(SingleGallery old) {
    super.didUpdateWidget(old);
    _cards = groupByCard(widget.cards);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return PageView.builder(
      controller: _pages,
      itemCount: _cards.length,
      itemBuilder: (context, i) {
        final group = _cards[i];
        final card = group.first;
        final selection = widget.selection;
        final selecting = selection != null && selection.active;
        // Follows the card swiped to on its card page (user, 0.20.3).
        void open() => openCardPage(
          context,
          card,
          browse: [for (final g in _cards) g.first],
          onShown: (i) {
            if (_pages.hasClients) _pages.jumpToPage(i);
          },
        );
        void tap() => selection == null ? open() : selection.tapAll(group, open);
        final pick = selection == null ? null : () => selection.toggleAll(group);
        final picture = CardTile(
          card: card,
          onTap: tap,
          onLongPress: pick,
          selected: selecting ? selection.containsAll(group) : null,
        );
        // Text opens the card too, not only the picture (user, 0.6.2).
        Widget opens(Widget child) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: child,
        );
        List<Widget> details(ShownAmounts t) => [
          Unfolded(t(CardDetail.name), child: opens(CaptionLine(card.ref.name, style: text.titleLarge!))),
          Unfolded(
            t.either(CardDetail.set, CardDetail.rarity),
            child: opens(SwapText(
              setLine(group, widget.shown),
              key: ValueKey(card.id),
              builder: (s) => CaptionLine(s, style: text.bodyMedium!),
            )),
          ),
          Unfolded(
            t(CardDetail.variant),
            child: group.rows.length > 1
                ? VariantSummary(card: group, onTap: selecting ? tap : null, onLongPress: pick)
                : opens(CaptionLine(variantLine(group), style: text.bodyMedium!)),
          ),
          Unfolded(t(CardDetail.price), child: OwnedPriceLine(card: group)),
        ];
        final count = CaptionLine('${i + 1} of ${_cards.length}', style: text.bodySmall!);
        Widget arrow(int by) => StepArrow(by: by, index: i, count: _cards.length, onStep: _step);
        // Landscape: details under the card left it no height at all (user,
        // 0.5.2); the card takes the full height on the left instead.
        if (MediaQuery.orientationOf(context) == Orientation.landscape) {
          final beside = ShownGlide(shown: widget.shown, builder: (context, t) => Column(
            children: [
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: details(t)),
                  ),
                ),
              ),
              // As far down as it goes, on the bar (user).
              if (t(CardDetail.page) > 0) Opacity(opacity: t(CardDetail.page), child: SizedBox(
                height: 40,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [arrow(-1), opens(count), arrow(1)],
                ),
              )),
            ],
          ));
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: LayoutBuilder(
              builder: (context, box) {
                // The text keeps its width while it slides out, so no line
                // shrinks on the way, and the card glides to the middle
                // (user, 0.30.0: it jumped).
                const gap = 16.0;
                final width = (box.maxWidth - gap) / 2;
                return Row(
                  children: [
                    Expanded(
                      child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Center(child: picture)),
                    ),
                    MinimizeGlide(
                      minimized: widget.shown.isEmpty,
                      builder: (context, t, child) => t == 0
                          ? const SizedBox.shrink()
                          : ClipRect(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                widthFactor: t,
                                child: Opacity(opacity: t, child: child),
                              ),
                            ),
                      child: Padding(
                        padding: const EdgeInsets.only(left: gap),
                        child: SizedBox(width: width, child: beside),
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Column(
            children: [
              Expanded(child: Center(child: picture)),
              // Each line closes and opens on its own, the card gliding.
              ShownGlide(
                shown: widget.shown,
                builder: (context, t) => Column(
                  children: [
                    SizedBox(height: _gap * t.any),
                    ...details(t),
                    Unfolded(
                      t(CardDetail.page),
                      child: Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: countGap),
                            child: SizedBox(width: double.infinity, child: opens(Center(heightFactor: 1, child: count))),
                          ),
                          // Level with the count, taking no height of their own.
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: (lineHeight(context, text.bodySmall!) - StepArrow.size) / 2,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [arrow(-1), const SizedBox(width: 72), arrow(1)],
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: 12 * t.any),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
