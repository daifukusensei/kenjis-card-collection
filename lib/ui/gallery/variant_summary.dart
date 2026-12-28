import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../prices/price_widgets.dart';
import '../widgets/dimmed_menu.dart';
import 'caption_line.dart';
import 'minimize.dart';

/// "3 variants · ×17 ⌄" under a card owned in several variants, in Single
/// card, Cover flow and List: one line however many there are (user: worried
/// about clutter). A tap anywhere on the line opens the breakdown over the
/// dimmed page, centred on it.
class VariantSummary extends ConsumerStatefulWidget {
  const VariantSummary({super.key, required this.card, this.lead, this.onTap, this.onLongPress, this.alignment = Alignment.center});

  final CardGroup card;

  /// Other details to start the line with (cover flow in landscape, where
  /// they share one).
  final String? lead;

  /// Takes the tap instead of the breakdown (while selecting).
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Where the line sits in its width, the popup with it: left in List's
  /// rows. There the popup may be wider than the text beside the picture:
  /// it then grows to the left, clear of the screen's edge.
  final Alignment alignment;

  @override
  ConsumerState<VariantSummary> createState() => VariantSummaryState();
}

class VariantSummaryState extends ConsumerState<VariantSummary> {
  VoidCallback? _open;

  /// Opens the breakdown: cover flow's pager lies over the line and takes
  /// its taps.
  void open() => _open?.call();

  static double _textWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final body = theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface);
    final head = theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant);
    final rows = widget.card.rows;
    final table = [
      (['Variant', 'Copies', 'Price each'], head),
      for (final c in rows)
        ([c.variant.label, '×${c.quantity}', ownedPriceText(ref, c) ?? ''], body),
    ];
    const gap = 20.0, side = 20.0;
    // Measured, so no column wraps at any text size, and known before it
    // opens, to centre it.
    var wide = 2 * side;
    for (var i = 0; i < table.first.$1.length; i++) {
      wide += (i == 0 ? 0 : gap) + table.map((r) => _textWidth(context, r.$1[i], r.$2)).reduce(math.max);
    }
    return LayoutBuilder(
      builder: (context, box) {
        final centred = widget.alignment == Alignment.center;
        final width = math.min(wide.ceilToDouble(), centred ? box.maxWidth : MediaQuery.sizeOf(context).width - 32);
        return DimmedMenuAnchor(
          dimKey: const ValueKey('variants-dim'),
          alignmentOffset: Offset(centred ? (box.maxWidth - width) / 2 : math.min(0, box.maxWidth - width), 4),
          menuChildren: [
            Container(
              key: const ValueKey('variants-popup'),
              width: width,
              padding: const EdgeInsets.symmetric(horizontal: side, vertical: 6),
              child: Table(
                columnWidths: const {0: FlexColumnWidth()},
                defaultColumnWidth: const IntrinsicColumnWidth(),
                children: [
                  for (final (cells, style) in table)
                    TableRow(
                      children: [
                        for (final (i, text) in cells.indexed)
                          Padding(
                            padding: EdgeInsets.fromLTRB(i == 0 ? 0 : gap, 6, 0, 6),
                            child: Text(text, style: style, textAlign: i == 0 ? TextAlign.start : TextAlign.end),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
          builder: (context, menu, open) {
            _open = open;
            return Semantics(
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap ?? open,
                onLongPress: widget.onLongPress,
                child: SizedBox(
                  width: double.infinity,
                  child: Align(
                    alignment: widget.alignment,
                    heightFactor: 1,
                    child: SwapText(
                      [?widget.lead, '${rows.length} variants', '×${widget.card.copies}'].join(' · '),
                      key: ValueKey(widget.card.first.id),
                      builder: (s) => CaptionLine(
                        s,
                        style: body,
                        icon: Icon(Icons.expand_more, size: 18, color: scheme.primary),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
