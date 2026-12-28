import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../providers.dart';
import 'owned_rows.dart';
import 'variant_lines.dart';

/// Asks which copies of one card to remove, laid out like Move or copy:
/// Variant and From ([variantAndFrom], [cards]' row picked) and How
/// many, or for several variants of it a line each and From
/// ([variantsAndFrom]); all copies by default. Then the counts before
/// → after. Returns the rows and how many copies of each go.
Future<Map<OwnedCard, int>?> askRemove(BuildContext context, {required List<OwnedCard> cards}) =>
    showDialog<Map<OwnedCard, int>>(context: context, builder: (_) => RemoveDialog(cards: cards));

class RemoveDialog extends ConsumerStatefulWidget {
  const RemoveDialog({super.key, required this.cards});

  /// Rows of one card: one, or several variants.
  final List<OwnedCard> cards;

  @override
  ConsumerState<RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends ConsumerState<RemoveDialog> {
  late int _fromId = widget.cards.first.id;

  /// Several variants of the card; empty for one row.
  late final _variants = pickedVariants(widget.cards);
  late int _fromCollection = widget.cards.first.collectionId;

  /// Copies per row id, all of them unless changed.
  final _quantities = <int, int>{};
  int _quantityOf(OwnedCard r) => (_quantities[r.id] ?? r.quantity).clamp(1, r.quantity);

  @override
  Widget build(BuildContext context) {
    final card = widget.cards.first;
    final where = OwnedRows.watch(ref, card.ref.key, picked: widget.cards);
    final several = _variants.isNotEmpty;
    final from = where.rows.where((c) => c.id == _fromId).firstOrNull ?? where.rows.first;
    final removing = several ? where.rowsIn(_fromCollection, _variants) : [from];
    void setQuantity(OwnedCard r, int q) => setState(() => _quantities[r.id] = q);
    return AlertDialog(
      title: Text('Remove ${card.ref.name}'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (several) ...[
                ...variantsAndFrom(
                  context,
                  where,
                  ref.watch(collectionsProvider).value ?? const [],
                  variants: _variants,
                  from: _fromCollection,
                  rows: removing,
                  quantityOf: _quantityOf,
                  onQuantity: setQuantity,
                  onFrom: (id) => setState(() => _fromCollection = id),
                ),
                AfterTable(
                  from: where.collectionName(_fromCollection),
                  rows: [
                    for (final r in removing)
                      (variant: r.variant, from: (r.quantity, r.quantity - _quantityOf(r)), to: null),
                  ],
                ),
              ] else ...[
                ...variantAndFrom(
                  context,
                  where,
                  from,
                  onFrom: (r) => setState(() {
                    _fromId = r.id;
                    // All copies of the new row, as at first.
                    _quantities.clear();
                  }),
                ),
                if (from.quantity > 1)
                  HowManyRow(quantity: _quantityOf(from), of: from.quantity, onChanged: (q) => setQuantity(from, q)),
                AfterBox(
                  title: where.variants.length > 1 ? 'After (${from.variant.label})' : 'After',
                  rows: [
                    (where.collectionName(from.collectionId), from.quantity, from.quantity - _quantityOf(from)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: removing.isEmpty
              ? null
              : () => Navigator.pop(context, {for (final r in removing) r: _quantityOf(r)}),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}
