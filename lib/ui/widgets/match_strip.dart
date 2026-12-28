import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import 'card_image.dart';

/// Every match of a scan in one row that scrolls sideways, docked on the scan
/// result's bottom bar, the one shown outlined: so it is plain that
/// there are several. Always [heightOf] tall, so nothing moves while pictures
/// load.
class MatchStrip extends StatefulWidget {
  const MatchStrip({super.key, required this.cards, required this.index, required this.onTap});

  final List<CatalogCard> cards;

  /// The match shown.
  final int index;
  final ValueChanged<int> onTap;

  static const tileWidth = 84.0;
  static const _pictureWidth = 45.0;
  static const _inset = 8.0;
  static const _outline = 3.0;
  static const _gap = 2.0;

  /// Too little height (landscape) for the set names: pictures only.
  static bool _low(BuildContext context) => MediaQuery.sizeOf(context).height < 480;

  static double _labelHeight(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall!;
    return (MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.45)).ceilToDouble();
  }

  static double heightOf(BuildContext context) {
    const picture = _pictureWidth / cardAspectRatio + 2 * (_outline + _gap);
    return (picture + 2 * _inset + (_low(context) ? 0 : _labelHeight(context))).ceilToDouble();
  }

  @override
  State<MatchStrip> createState() => _MatchStripState();
}

class _MatchStripState extends State<MatchStrip> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(MatchStrip old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    // After this frame: a new lookup may have changed the row's length.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      final middle = MatchStrip._inset + (widget.index + 0.5) * MatchStrip.tileWidth;
      _scroll.animateTo(
        (middle - p.viewportDimension / 2).clamp(0.0, p.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    // A tone above the bar and the page's sections, which share one: in
    // theirs the strip melded with both (user, 0.43.1).
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: SizedBox(
      height: MatchStrip.heightOf(context),
      child: ListView.builder(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: MatchStrip._inset),
        itemExtent: MatchStrip.tileWidth,
        itemCount: widget.cards.length,
        itemBuilder: _tile,
      ),
    ),
  );

  Widget _tile(BuildContext context, int i) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = widget.cards[i];
    final shown = i == widget.index;
    return Semantics(
      button: true,
      selected: shown,
      label: '${card.ref.name}, ${card.setName}, ${card.ref.localId}',
      excludeSemantics: true,
      onTap: () => widget.onTap(i),
      child: InkWell(
        key: ValueKey('match-$i'),
        onTap: () => widget.onTap(i),
        borderRadius: BorderRadius.circular(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(MatchStrip._gap),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(width: MatchStrip._outline, color: shown ? scheme.primary : Colors.transparent),
              ),
              child: SizedBox(
                width: MatchStrip._pictureWidth,
                height: MatchStrip._pictureWidth / cardAspectRatio,
                child: CardImage(
                  key: ValueKey(card.ref.key),
                  card: card.ref,
                  face: CardFace.ofCatalog(card),
                  cacheWidth: (MatchStrip._pictureWidth * MediaQuery.devicePixelRatioOf(context)).round(),
                ),
              ),
            ),
            if (!MatchStrip._low(context))
              SizedBox(
                height: MatchStrip._labelHeight(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  // The set, not the number: matches found by their number
                  // all share it.
                  child: Text(
                    card.setName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall!.copyWith(
                      color: shown ? scheme.primary : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
