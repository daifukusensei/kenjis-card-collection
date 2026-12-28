import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../data/name_order.dart';
import 'owned_rows.dart';

/// The variants of one card picked together, by name, for [variantsAndFrom];
/// empty for a single row or a mix of cards.
List<CardVariant> pickedVariants(List<OwnedCard> cards) => cards.length == 1 || groupByCard(cards).length > 1
    ? const []
    : ([for (final c in cards) c.variant]..sort((a, b) => compareNames(a.label, b.label)));

/// Variants and From of Move or copy and Remove for several variants of one
/// card, as [variantAndFrom] is for one: a line per variant with how
/// many go, then From, every collection with any of them. [rows] are the
/// variants' rows in the collection picked, [from].
List<Widget> variantsAndFrom(
  BuildContext context,
  OwnedRows where,
  List<Collection> collections, {
  required List<CardVariant> variants,
  required int from,
  required List<OwnedCard> rows,
  required int Function(OwnedCard) quantityOf,
  required void Function(OwnedCard, int) onQuantity,
  required ValueChanged<int> onFrom,
}) => [
  VariantLines(
    lines: [
      for (final v in variants)
        switch (rows.where((r) => r.variant == v).firstOrNull) {
          final r? => (variant: v, of: r.quantity, quantity: quantityOf(r)),
          null => (variant: v, of: 0, quantity: 0),
        },
    ],
    onChanged: (v, q) => onQuantity(rows.firstWhere((r) => r.variant == v), q),
  ),
  LabeledDropdown<int>(
    key: const ValueKey('from'),
    label: 'From',
    value: from,
    // The one picked stays listed while the dialog closes after its last
    // copies went.
    items: [
      for (final c in sortedByName(collections, (c) => c.name))
        if (where.countOf(c.id, variants) case final n when n > 0 || c.id == from)
          dropdownEntry(context, c.id, c.name, '×$n'),
    ],
    onChanged: onFrom,
  ),
];

/// Several picked variants of one card in Move or copy and Remove, a line
/// each: "− 3 of 4 +" above one copy, else "×1"; greyed "×0" if From has none.
class VariantLines extends StatelessWidget {
  const VariantLines({super.key, required this.lines, required this.onChanged});

  /// [of]: copies in From; [quantity]: how many of them go.
  final List<({CardVariant variant, int of, int quantity})> lines;
  final void Function(CardVariant, int) onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final grey = Theme.of(context).disabledColor;
    return InputDecorator(
      decoration: const InputDecoration(
        labelText: 'Variants',
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.fromLTRB(12, 8, 4, 8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (:variant, :of, :quantity) in lines)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Row(
                children: [
                  Expanded(child: Text(variant.label, style: text.titleMedium!.copyWith(color: of == 0 ? grey : null))),
                  if (of > 1) ...[
                    IconButton(
                      key: ValueKey('less-${variant.id}'),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'One less',
                      onPressed: quantity > 1 ? () => onChanged(variant, quantity - 1) : null,
                      icon: const Icon(Icons.remove),
                    ),
                    Text('$quantity of $of', style: text.bodyMedium),
                    IconButton(
                      key: ValueKey('more-${variant.id}'),
                      visualDensity: VisualDensity.compact,
                      tooltip: 'One more',
                      onPressed: quantity < of ? () => onChanged(variant, quantity + 1) : null,
                      icon: const Icon(Icons.add),
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text('×$of', style: text.bodyMedium!.copyWith(color: of == 0 ? grey : null)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The After box for several variants: a line per variant, a column per
/// collection, "4 → **1**"; Remove has no [to]. One block per variant was too tall.
class AfterTable extends StatelessWidget {
  const AfterTable({super.key, required this.from, this.to, required this.rows});

  /// The collections' names.
  final String from;
  final String? to;
  final List<({CardVariant variant, (int, int) from, (int, int)? to})> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final head = text.titleSmall!.copyWith(color: scheme.onSurfaceVariant);
    const line = EdgeInsets.symmetric(vertical: 2);
    Widget right(Widget child) => Padding(
      padding: line.copyWith(left: 12),
      child: Align(alignment: Alignment.centerRight, child: child),
    );
    Widget name(String s) => right(Text(s, style: head, maxLines: 1, overflow: TextOverflow.ellipsis));
    Widget change((int, int) c) => right(
      // Three figures shrink rather than wrap.
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text.rich(
          TextSpan(
            text: '${c.$1} → ',
            children: [
              TextSpan(text: '${c.$2}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
          style: text.bodyMedium,
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
      child: Table(
        // The variant keeps one line; the collections share the rest, a long
        // name is cut (whole in From and To).
        defaultColumnWidth: const FlexColumnWidth(),
        columnWidths: const {0: IntrinsicColumnWidth()},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(children: [Text('After', style: head), name(from), if (to case final to?) name(to)]),
          for (final r in rows)
            TableRow(
              children: [
                Padding(padding: line, child: Text(r.variant.label, style: text.bodyMedium)),
                change(r.from),
                if (to != null) change(r.to!),
              ],
            ),
        ],
      ),
    );
  }
}
