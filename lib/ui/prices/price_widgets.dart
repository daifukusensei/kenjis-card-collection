import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../prices/price_providers.dart';
import '../../prices/price_service.dart';
import '../../providers.dart';
import '../gallery/caption_line.dart';
import '../widgets/cut_line.dart';
import 'price_screens.dart';

/// Price of an owned card in the display currency; null while unknown.
String? ownedPriceText(WidgetRef ref, OwnedCard card) {
  final prices = ref.watch(collectionPricesProvider(card.collectionId)).value;
  if (prices == null) return null;
  return ref.watch(moneyProvider).format(priceOf(card, prices));
}

/// The cheapest and dearest of a card's variants, as [format]ted; one when
/// they read the same, none while unknown.
Set<String> _priceEnds(WidgetRef ref, CardGroup card, String? Function(double?) format) {
  final prices = ref.watch(collectionPricesProvider(card.first.collectionId)).value;
  final eur = [for (final c in card.rows) ?(prices == null ? null : priceOf(c, prices))]..sort();
  // Formatted first: two prices can round to the same amount.
  return eur.isEmpty ? const {} : {?format(eur.first), ?format(eur.last)};
}

/// What a card's copies cost: "$0.22", "$0.22 each", "$0.03 – $0.22 each"
/// when its variants differ; empty while unknown.
String groupPriceText(WidgetRef ref, CardGroup card) {
  final ends = _priceEnds(ref, card, ref.watch(moneyProvider).format);
  return ends.isEmpty ? '' : '${ends.join(' – ')}${card.copies > 1 ? ' each' : ''}';
}

/// Small price label on a card tile: "$0.22", or "$0.03 – $0.22" when the
/// card's variants differ.
class PriceBadge extends ConsumerWidget {
  const PriceBadge({super.key, required this.card});

  final CardGroup card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ends = _priceEnds(ref, card, ref.watch(moneyProvider).short);
    if (ends.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Text(ends.join(' – '), style: TextStyle(color: scheme.onSecondaryContainer, fontSize: 11)),
      ),
    );
  }
}

/// The price on a line of its own under the card in Single card and Cover
/// flow; plain text, no link. "$0.22" for a single copy, "$0.22
/// each" for more, "$0.03 – $0.22 each" when its variants differ. A card
/// without a price keeps the line, empty, so the card doesn't change size
/// from one to the next.
class OwnedPriceLine extends ConsumerWidget {
  const OwnedPriceLine({super.key, required this.card});

  final CardGroup card;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return CaptionLine(
      groupPriceText(ref, card),
      style: theme.textTheme.bodyMedium!.copyWith(color: theme.colorScheme.onSurface),
    );
  }
}

/// The collection's name (or the selection's count) with its value under
/// it, for the title bar (the value bar moved up to leave the cards
/// their room; a line under the title is Material 3's top app bar
/// subtitle). Lines too long end in … ⌄ like the card page's header
/// ([CutLine]): a tap shows them whole over the dimmed page. A tap elsewhere
/// opens the value history.
class CollectionValueTitle extends ConsumerStatefulWidget {
  const CollectionValueTitle({super.key, required this.collectionId, required this.title});

  final int collectionId;
  final String title;

  @override
  ConsumerState<CollectionValueTitle> createState() => _CollectionValueTitleState();
}

class _CollectionValueTitleState extends ConsumerState<CollectionValueTitle> {
  final _lines = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final collectionId = widget.collectionId;
    final cards = ref.watch(collectionCardsProvider(collectionId)).value;
    final prices = ref.watch(collectionPricesProvider(collectionId)).value;
    final refresh = ref.watch(priceRefreshProvider(collectionId));
    final money = ref.watch(moneyProvider);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final titleStyle = DefaultTextStyle.of(context).style;
    final noValue = cards == null || cards.isEmpty;

    final summary = prices == null || noValue ? null : valueOf(cards, prices);
    final failed = refresh.result?.failed ?? 0;
    // An automatic update runs unseen: the line keeps saying what it did
    // (user, 0.30.0).
    final updating = refresh.running && !refresh.silent;
    final offline = failed > 0 && !updating;
    // One small grey line as the card page's "1 of 27", its parts joined
    // with · as on the card header (user, 0.26.0: no word "Value"). Only
    // "not updated" stays red, with its cloud.
    final amount = summary == null ? '…' : money.format(summary.eur)!;
    // A pulled update counts here (user, 0.26.5).
    final grey = [
      if (updating)
        'Updating ${refresh.done}/${refresh.total}'
      else if (summary != null && summary.unpriced > 0)
        '${summary.unpriced} without price',
    ];
    final notUpdated = offline ? '$failed not updated' : null;
    final lineStyle = text.labelMedium!.copyWith(color: scheme.onSurfaceVariant);
    final offlineStyle = lineStyle.copyWith(color: scheme.error);
    void expand() => showHeaderFacts(
      context,
      anchor: _lines,
      lines: [
        (widget.title, titleStyle),
        if (!noValue) ([amount, ...grey, ?notUpdated].join(' · '), lineStyle),
      ],
    );
    void openHistory() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => CollectionValueScreen(collectionId: collectionId)),
    );
    final lines = Column(
      key: _lines,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        CutLine(text: widget.title, style: titleStyle, onExpand: expand),
        if (!noValue)
          // Amount and status in one paragraph, so they share a baseline
          // (user, 0.26.7: in a Row, the red part sat a pixel higher).
          ValueLine(
            key: const ValueKey('collection-value'),
            lead: amount,
            grey: grey.isEmpty ? null : ' · ${grey.join(' · ')}',
            red: notUpdated,
            style: lineStyle,
            redStyle: offlineStyle,
            onExpand: expand,
            onLeadTap: openHistory,
          ),
      ],
    );
    if (noValue) return lines;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: openHistory,
      child: lines,
    );
  }
}

/// Roboto's cap height (and its digits'), in em.
const _capHeight = 0.711;

/// [child] with its alphabetic baseline at [baseline] from its top, so a
/// [WidgetSpan] on the text's baseline sits where it should.
class _OnBaseline extends SingleChildRenderObjectWidget {
  const _OnBaseline({required this.baseline, super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOnBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderOnBaseline renderObject) => renderObject.baseline = baseline;
}

class _RenderOnBaseline extends RenderProxyBox {
  _RenderOnBaseline(this._baseline);

  double _baseline;
  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => _baseline;
}

/// A value line: the amount ([lead]), grey parts, then the red "n not
/// updated" behind a cloud, as one paragraph: one baseline for all (two
/// Texts in a Row sat a pixel apart, user 0.26.7). Too long, it ends in one
/// … and ⌄ and a tap shows it whole ([CutLine]'s look, over two styles);
/// without [onExpand], only the ….
class ValueLine extends StatelessWidget {
  const ValueLine({super.key, required this.lead, this.grey, this.red, required this.style, required this.redStyle, this.onExpand, this.onLeadTap});

  final String lead;
  final String? grey, red;
  final TextStyle style, redStyle;
  final VoidCallback? onExpand;

  /// A tap on the amount of a cut line (the rest shows it whole), as when
  /// the amount was a Text of its own.
  final VoidCallback? onLeadTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The cloud as big as the digits and centred on them, on the text's
    // baseline (user, 0.26.7: middle alignment drew it larger and higher).
    final fontSize = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 12);
    final iconSize = fontSize * 1.05;
    final iconBaseline = iconSize / 2 + fontSize * _capHeight / 2;
    List<InlineSpan> spans({required bool forMeasure}) => [
      TextSpan(text: lead, style: style),
      if (grey != null) TextSpan(text: grey, style: style),
      if (red != null) ...[
        if (lead.isNotEmpty || grey != null) TextSpan(text: ' · ', style: style),
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _OnBaseline(
            baseline: iconBaseline,
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: forMeasure
                  ? SizedBox.square(dimension: iconSize)
                  : Icon(Icons.cloud_off, key: const ValueKey('value-offline'), size: iconSize, color: scheme.error),
            ),
          ),
        ),
        TextSpan(text: red, style: redStyle),
      ],
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final painter = TextPainter(
          text: TextSpan(children: spans(forMeasure: true)),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        );
        painter.setPlaceholderDimensions([
          if (red != null)
            PlaceholderDimensions(
              size: Size(iconSize + 4, iconSize),
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              baselineOffset: iconBaseline,
            ),
        ]);
        painter.layout(maxWidth: box.maxWidth);
        final cut = painter.didExceedMaxLines;
        final leadEnd = painter.getOffsetForCaret(TextPosition(offset: lead.length), Rect.zero).dx;
        painter.dispose();
        final line = Text.rich(
          TextSpan(children: spans(forMeasure: false)),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        );
        if (!cut || onExpand == null) return line;
        return Semantics(
          button: true,
          label: 'Show all: $lead${grey ?? ''}${red == null ? '' : ' · $red'}',
          excludeSemantics: true,
          child: InkWell(
            onTap: () {},
            onTapUp: (tap) => (tap.localPosition.dx < leadEnd ? onLeadTap ?? onExpand : onExpand)!(),
            child: Row(
              children: [
                Flexible(child: line),
                Icon(Icons.expand_more, size: (style.fontSize ?? 12) * 0.9, color: scheme.primary),
              ],
            ),
          ),
        );
      },
    );
  }
}

