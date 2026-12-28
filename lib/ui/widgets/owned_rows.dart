import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/catalog_models.dart';
import '../../data/models.dart';
import '../../data/name_order.dart';
import '../../providers.dart';
import 'dimmed_menu.dart';

/// Where the copies of one card are: its owned rows (one per collection and
/// variant) by variant name, then collection name, both alphabetical (user,
/// 0.20.0; was Home's order, then variant order). Every
/// place that names them (the card page's "Own n×" popups, the From lists of
/// Move or copy and Remove) uses this, so they read the same.
class OwnedRows {
  OwnedRows(List<OwnedCard> rows, List<Collection> collections)
    : names = {for (final c in collections) c.id: c.name},
      rows = _sorted(rows, collections);

  /// The rows of the card [key] among everything owned, from providers. While
  /// there are none (loading, or a dialog closing after its last copy went),
  /// the [picked] ones of that card.
  factory OwnedRows.watch(WidgetRef ref, String key, {List<OwnedCard> picked = const []}) {
    final owned = [
      for (final c in ref.watch(allOwnedCardsProvider).value ?? const <OwnedCard>[])
        if (c.ref.key == key) c,
    ];
    return OwnedRows(
      owned.isNotEmpty ? owned : [for (final c in picked) if (c.ref.key == key) c],
      ref.watch(collectionsProvider).value ?? const <Collection>[],
    );
  }

  final List<OwnedCard> rows;
  final Map<int, String> names;

  static List<OwnedCard> _sorted(List<OwnedCard> rows, List<Collection> collections) {
    final names = {for (final c in collections) c.id: c.name};
    return [...rows]..sort((a, b) {
      final byVariant = compareNames(a.variant.label, b.variant.label);
      if (byVariant != 0) return byVariant;
      final byName = compareNames(names[a.collectionId] ?? '', names[b.collectionId] ?? '');
      return byName != 0 ? byName : a.collectionId.compareTo(b.collectionId);
    });
  }

  int get total => rows.fold(0, (n, c) => n + c.quantity);

  String collectionName(int id) => names[id] ?? '?';

  /// The variants owned, alphabetical: the Variant list of Move or copy
  /// and Remove (user, 0.18.8).
  List<CardVariant> get variants {
    final seen = <CardVariant>{};
    return [
      for (final c in rows)
        if (seen.add(c.variant)) c.variant,
    ];
  }

  /// The rows of [variant], by collection name: a From list.
  List<OwnedCard> rowsOf(CardVariant variant) => [
    for (final c in rows)
      if (c.variant == variant) c,
  ];

  /// After picking [variant] in a Variant list: its row in the same
  /// collection as [current] if there is one, else its first.
  OwnedCard rowAfterVariant(CardVariant variant, OwnedCard current) {
    final of = rowsOf(variant);
    return of.where((c) => c.collectionId == current.collectionId).firstOrNull ?? of.first;
  }

  /// Copies of [variant], every collection.
  int totalOf(CardVariant variant) => rowsOf(variant).fold(0, (n, c) => n + c.quantity);

  /// What the "Own n×" popups list (user's H1 and Cv): per variant
  /// owned, alphabetical, its total and its collections by name.
  List<({CardVariant variant, int total, List<({String name, int count})> places})> byVariant() => [
    for (final v in variants)
      (
        variant: v,
        total: totalOf(v),
        places: [for (final c in rowsOf(v)) (name: collectionName(c.collectionId), count: c.quantity)],
      ),
  ];

  /// How many copies of this card collection [id] holds, all variants:
  /// "×2", "×0" (user, 0.18.2: short, at the right of a To entry).
  String holds(int id) => '×${rows.where((c) => c.collectionId == id).fold(0, (n, c) => n + c.quantity)}';

  /// Copies of [variant] in collection [id].
  int countIn(int id, CardVariant variant) =>
      rows.where((c) => c.collectionId == id && c.variant == variant).fold(0, (n, c) => n + c.quantity);

  /// Copies of all [variants] in collection [id].
  int countOf(int id, List<CardVariant> variants) => variants.fold(0, (n, v) => n + countIn(id, v));

  /// The rows of [variants] in collection [id], in their order.
  List<OwnedCard> rowsIn(int id, List<CardVariant> variants) => [
    for (final v in variants) ...rows.where((c) => c.collectionId == id && c.variant == v),
  ];
}

/// A labelled outlined dropdown, controlled by [value] (a form field's
/// initialValue would not follow the dialog's state). Opens as a menu over
/// the dialog, never pushing it taller (user).
class LabeledDropdown<T> extends StatelessWidget {
  const LabeledDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.hint,
    this.helper,
  });

  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T>? onChanged;
  final String? hint;
  final String? helper;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 2,
      border: const OutlineInputBorder(),
      contentPadding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      enabled: onChanged != null,
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        hint: hint == null ? null : Text(hint!),
        items: items,
        onChanged: onChanged == null ? null : (v) => v == null ? null : onChanged!(v),
      ),
    ),
  );
}

/// One dropdown entry: [title], and at the far right a short [trailing]
/// ("×5") that keeps its width, so the title gets the rest (user, 0.18.2).
DropdownMenuItem<T> dropdownEntry<T>(BuildContext context, T value, String title, String trailing) {
  final small = Theme.of(context).textTheme.bodySmall!.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
  return DropdownMenuItem<T>(
    value: value,
    child: Row(
      children: [
        Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 12),
        Text(trailing, style: small),
      ],
    ),
  );
}

/// "How many  − 2 of 5 +".
class HowManyRow extends StatelessWidget {
  const HowManyRow({super.key, required this.quantity, required this.of, required this.onChanged});

  final int quantity;
  final int of;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      // Wraps rather than overflows with a large text size.
      Expanded(child: Text('How many', style: Theme.of(context).textTheme.titleSmall)),
      IconButton(
        tooltip: 'One less',
        onPressed: quantity > 1 ? () => onChanged(quantity - 1) : null,
        icon: const Icon(Icons.remove),
      ),
      Text('$quantity of $of', style: Theme.of(context).textTheme.titleMedium),
      IconButton(
        tooltip: 'One more',
        onPressed: quantity < of ? () => onChanged(quantity + 1) : null,
        icon: const Icon(Icons.add),
      ),
    ],
  );
}

/// The "After" box: each collection's count before → after.
class AfterBox extends StatelessWidget {
  const AfterBox({super.key, required this.title, required this.rows});

  final String title;
  final List<(String, int, int)> rows;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: text.titleSmall!.copyWith(color: scheme.onSurfaceVariant)),
          for (final (name, before, after) in rows)
            Row(
              children: [
                Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
                Text('$before → ', style: text.bodyMedium),
                Text('$after', key: ValueKey('after-$name'), style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w700)),
              ],
            ),
        ],
      ),
    );
  }
}

/// Variant and From of Move or copy and Remove (user, 0.18.8): Variant (the
/// variants owned, names only, like Add), then From, only the collections
/// holding that variant. Variant is always there so the dialog names it; with
/// one variant owned it is greyed out (user, 0.19.0). [from] is the row picked;
/// [onFrom] gets the new row, from either list.
List<Widget> variantAndFrom(
  BuildContext context,
  OwnedRows where,
  OwnedCard from, {
  required ValueChanged<OwnedCard> onFrom,
}) {
  // Still loading: the picked row alone.
  final variants = where.variants.contains(from.variant) ? where.variants : [from.variant];
  final rows = where.rowsOf(from.variant).isEmpty ? [from] : where.rowsOf(from.variant);
  return [
    LabeledDropdown<CardVariant>(
      key: const ValueKey('variant'),
      label: 'Variant',
      value: from.variant,
      items: [for (final v in variants) DropdownMenuItem(value: v, child: Text(v.label))],
      onChanged: variants.length > 1 ? (v) => onFrom(where.rowAfterVariant(v, from)) : null,
    ),
    LabeledDropdown<int>(
      key: const ValueKey('from'),
      label: 'From',
      value: from.id,
      items: [
        for (final r in rows)
          dropdownEntry(context, r.id, where.collectionName(r.collectionId), '×${r.quantity}'),
      ],
      onChanged: (id) => onFrom(rows.firstWhere((r) => r.id == id)),
    ),
  ];
}

/// "Own ×8": beside the card picture ([variant] null: every copy,
/// a popup grouped by variant, user's H1) or on a variant row (that
/// variant's collections only, user's Cv). The popup opens over the page, so
/// nothing moves; a tap outside or on the button closes it. The page behind
/// dims while it is open, as behind a dialog (user, 0.19.6).
class OwnButton extends StatefulWidget {
  const OwnButton({super.key, required this.where, this.variant, this.selected = false});

  final OwnedRows where;
  final CardVariant? variant;

  /// On the picked variant's row (a filled background).
  final bool selected;

  @override
  State<OwnButton> createState() => _OwnButtonState();
}

class _OwnButtonState extends State<OwnButton> {
  @override
  Widget build(BuildContext context) {
    final where = widget.where;
    final variant = widget.variant;
    final selected = widget.selected;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final header = variant == null;
    final count = header ? where.total : where.totalOf(variant);
    final groups = [
      for (final g in where.byVariant())
        if (header || g.variant == variant) g,
    ];
    Widget place(({String name, int count}) p) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(Icons.folder_outlined, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(p.name, style: text.bodyLarge)),
          const SizedBox(width: 16),
          Text('×${p.count}', style: text.bodyLarge),
        ],
      ),
    );
    return DimmedMenuAnchor(
      dimKey: const ValueKey('own-dim'),
      menuChildren: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Column(
              key: ValueKey(header ? 'own-popup' : 'own-popup-${variant.id}'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, g) in groups.indexed) ...[
                  // Every group named, one too: "Holo ×1" says which variant
                  // is owned (the user's complaint about the old chip).
                  if (header)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 2 : 10, bottom: 2),
                      child: Row(
                        children: [
                          Expanded(child: Text(g.variant.label, style: text.titleSmall!.copyWith(color: scheme.primary))),
                          Text('×${g.total}', style: text.titleSmall!.copyWith(color: scheme.primary)),
                        ],
                      ),
                    ),
                  for (final p in g.places) place(p),
                ],
              ],
            ),
          ),
        ),
      ],
      builder: (context, menu, openMenu) {
        final open = menu.isOpen;
        final fg = header || selected ? scheme.onSecondaryContainer : scheme.onSurface;
        return ActionChip(
          key: ValueKey(header ? 'own-total' : 'own-${variant.id}'),
          avatar: header ? Icon(Icons.inventory_2_outlined, size: 18, color: fg) : null,
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Own ×$count'),
              const SizedBox(width: 2),
              Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: fg),
            ],
          ),
          labelStyle: TextStyle(color: fg),
          backgroundColor: header ? scheme.secondaryContainer : (selected ? scheme.surface.withValues(alpha: 0.35) : scheme.surfaceContainerHigh),
          side: header ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: header ? null : MaterialTapTargetSize.shrinkWrap,
          onPressed: () => open ? menu.close() : openMenu(),
        );
      },
    );
  }
}
