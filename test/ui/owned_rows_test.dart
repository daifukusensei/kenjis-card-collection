import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/data/models.dart';
import 'package:kenjis_card_collection/ui/widgets/owned_rows.dart';

import '../helpers.dart';

/// The card page's "which copies are where" wording.
void main() {
  final at = DateTime(2026, 12, 16);
  final collections = [
    Collection(id: 1, name: 'Main binder', createdAt: at),
    Collection(id: 2, name: 'Trades', createdAt: at),
  ];
  final ref = testCard(id: 'sv1-1', localId: '1', name: 'Poké Pad').ref;
  var nextId = 0;
  OwnedCard row(int collection, CardVariant v, int q) => OwnedCard(
    id: ++nextId,
    collectionId: collection,
    ref: ref,
    variant: v,
    quantity: q,
    setName: 'Set',
    addedAt: at,
  );

  List<String> popup(OwnedRows w) => [
    for (final g in w.byVariant()) ...[
      '${g.variant.label} ×${g.total}',
      for (final p in g.places) '  ${p.name} ×${p.count}',
    ],
  ];

  test('one copy: the popup still names the variant', () {
    final w = OwnedRows([row(1, CardVariant.holo, 1)], collections);
    expect(w.total, 1);
    expect(popup(w), ['Holo ×1', '  Main binder ×1']);
  });

  test('variants and collections alphabetical (user, 0.20.0)', () {
    final w = OwnedRows(
      [row(2, CardVariant.reverse, 1), row(2, CardVariant.normal, 1), row(1, CardVariant.normal, 5)],
      collections,
    );
    expect(popup(w), ['Normal ×6', '  Main binder ×5', '  Trades ×1', 'Reverse holo ×1', '  Trades ×1']);
    expect(w.totalOf(CardVariant.normal), 6);
    expect(w.totalOf(CardVariant.holo), 0, reason: 'not owned');
    expect(w.holds(2), '×2', reason: 'short, all variants (user, 0.18.2)');
    expect(w.holds(3), '×0');
    expect(w.countIn(1, CardVariant.normal), 5);
  });

  test('alphabetical, not Home\'s or variant order; numbers by value', () {
    final home = [
      Collection(id: 1, name: 'Trades', createdAt: at),
      Collection(id: 2, name: 'binder 10', createdAt: at),
      Collection(id: 3, name: 'Binder 2', createdAt: at),
    ];
    final w = OwnedRows(
      [row(1, CardVariant.normal, 1), row(2, CardVariant.normal, 1), row(3, CardVariant.normal, 1), row(1, CardVariant.holo, 1)],
      home,
    );
    expect(popup(w), ['Holo ×1', '  Trades ×1', 'Normal ×3', '  Binder 2 ×1', '  binder 10 ×1', '  Trades ×1']);
    expect(w.variants, [CardVariant.holo, CardVariant.normal]);
    expect([for (final r in w.rowsOf(CardVariant.normal)) r.collectionId], [3, 2, 1]);
  });
}
