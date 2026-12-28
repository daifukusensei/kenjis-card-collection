import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../data/name_order.dart';
import '../../providers.dart';
import '../last_picks.dart';
import 'owned_rows.dart';
import 'target_field.dart';
import 'variant_lines.dart';

/// What the user chose in [askMoveOrCopy].
class MoveCopyChoice {
  const MoveCopyChoice({required this.to, required this.copy, this.from, this.quantity, this.rows = const {}});

  final Target to;

  /// Copy: the cards stay where they are too. Move: they leave.
  final bool copy;

  /// The owned row picked in From (one card); null for several cards.
  final OwnedCard? from;

  /// Copies of [from]; null for several cards (all their copies go).
  final int? quantity;

  /// Several variants of one card: the rows of the From picked, and how many
  /// copies of each. Empty otherwise.
  final Map<OwnedCard, int> rows;
}

/// Asks what moves where: a Move | Copy switch, then for one card
/// **Variant** and **From** ([variantAndFrom], [cards]' row picked), How many, **To** (the other collections, each saying what it has
/// of the card) and the counts before → after. Several [cards]
/// (selected in a gallery) only ask To; several variants of one card also
/// How many of each, From and After. To ends with "New collection…"
/// ([TargetField]). The switch and To start as the last time
/// ([LastPicks]).
Future<MoveCopyChoice?> askMoveOrCopy(BuildContext context, {required List<OwnedCard> cards}) =>
    showDialog<MoveCopyChoice>(context: context, builder: (_) => MoveCopyDialog(cards: cards));

class MoveCopyDialog extends ConsumerStatefulWidget {
  const MoveCopyDialog({super.key, required this.cards});

  final List<OwnedCard> cards;

  @override
  ConsumerState<MoveCopyDialog> createState() => _MoveCopyDialogState();
}

class _MoveCopyDialogState extends ConsumerState<MoveCopyDialog> {
  late bool _copy = ref.read(lastPicksProvider).copy;
  late int _fromId = widget.cards.first.id;
  late int _quantity = widget.cards.first.quantity;
  late Target? _to = switch (ref.read(lastPicksProvider).moveTo) {
    final id? => Target(id),
    null => null,
  };

  /// Several variants of one card, by name; empty for one card or a mix.
  late final List<CardVariant> _variants = pickedVariants(widget.cards);

  /// With [_variants]: the collection picked in From, and copies per row id
  /// (all of them unless changed).
  late int _fromCollection = widget.cards.first.collectionId;
  final _quantities = <int, int>{};
  int _quantityOf(OwnedCard r) => (_quantities[r.id] ?? r.quantity).clamp(1, r.quantity);

  bool get _one => widget.cards.length == 1;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(collectionsProvider).value;
    final collections = all ?? const <Collection>[];
    final card = widget.cards.first;
    final where = OwnedRows.watch(ref, card.ref.key, picked: widget.cards);
    // Falls back to a row still listed: the picked one is gone while the
    // dialog closes after moving it.
    final from = _one ? where.rows.where((c) => c.id == _fromId).firstOrNull ?? where.rows.first : null;
    final fromCollection = from?.collectionId ?? _fromCollection;
    // The picked variants From has, to move.
    final moving = where.rowsIn(fromCollection, _variants);
    // By name, like every dropdown (user, 0.20.0).
    final others = sortedByName([for (final c in collections) if (c.id != fromCollection) c], (c) => c.name);
    final target = _to?.newName != null || others.any((c) => c.id == _to?.id) ? _to : null;
    final quantity = from == null ? null : _quantity.clamp(1, from.quantity);
    final action = _copy ? 'Copy' : 'Move';

    final to = TargetField(
      key: const ValueKey('to'),
      collections: all,
      value: target?.id,
      entries: [
        for (final c in others)
          dropdownEntry(
            context,
            c.id,
            c.name,
            // That variant's copies there (user, 0.18.8: Variant is picked).
            switch (from) {
              final from? => '×${where.countIn(c.id, from.variant)}',
              null when _variants.isNotEmpty => '×${where.countOf(c.id, _variants)}',
              null => '${c.totalCards} card${c.totalCards == 1 ? '' : 's'}',
            },
          ),
      ],
      onChanged: (t) => setState(() => _to = t),
    );

    return AlertDialog(
      title: Text(_one || _variants.isNotEmpty ? 'Move or copy ${card.ref.name}' : 'Move or copy ${cardsLabel(widget.cards)}'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.drive_file_move_outlined), label: Text('Move')),
                  ButtonSegment(value: true, icon: Icon(Icons.content_copy), label: Text('Copy')),
                ],
                selected: {_copy},
                onSelectionChanged: (s) => setState(() => _copy = s.first),
              ),
              if (from != null) ...[
                ...variantAndFrom(
                  context,
                  where,
                  from,
                  onFrom: (r) => setState(() {
                    _fromId = r.id;
                    // All copies of the new row, as at first (user).
                    _quantity = r.quantity;
                  }),
                ),
                if (from.quantity > 1)
                  HowManyRow(quantity: quantity!, of: from.quantity, onChanged: (q) => setState(() => _quantity = q)),
              ],
              if (_variants.isNotEmpty) ...[
                ...variantsAndFrom(
                  context,
                  where,
                  collections,
                  variants: _variants,
                  from: fromCollection,
                  rows: moving,
                  quantityOf: _quantityOf,
                  onQuantity: (r, q) => setState(() => _quantities[r.id] = q),
                  onFrom: (id) => setState(() => _fromCollection = id),
                ),
              ],
              to,
              if (_variants.isNotEmpty && target != null)
                AfterTable(
                  from: where.collectionName(fromCollection),
                  to: target.nameIn(where),
                  rows: [
                    for (final r in moving)
                      (
                        variant: r.variant,
                        from: (r.quantity, _copy ? r.quantity : r.quantity - _quantityOf(r)),
                        to: (
                          target.countIn(where, r.variant),
                          target.countIn(where, r.variant) + _quantityOf(r),
                        ),
                      ),
                  ],
                ),
              if (from != null && target != null)
                AfterBox(
                  title: where.variants.length > 1 ? 'After (${from.variant.label})' : 'After',
                  rows: [
                    (
                      where.collectionName(from.collectionId),
                      from.quantity,
                      _copy ? from.quantity : from.quantity - quantity!,
                    ),
                    (
                      target.nameIn(where),
                      target.countIn(where, from.variant),
                      target.countIn(where, from.variant) + quantity!,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: target == null
              ? null
              : () => Navigator.pop(
                  context,
                  MoveCopyChoice(
                    to: target,
                    copy: _copy,
                    from: from,
                    quantity: quantity,
                    rows: {for (final r in moving) r: _quantityOf(r)},
                  ),
                ),
          child: Text(action),
        ),
      ],
    );
  }
}
