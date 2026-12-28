import 'package:intl/intl.dart' show DateFormat;

import '../catalog/catalog_models.dart';
import 'display.dart';

/// How a collection's cards are shown (remembered per collection).
enum GalleryView {
  grid('Grid'),
  list('List'),
  binder('Binder'),
  single('Single card'),
  coverFlow('Cover flow');

  const GalleryView(this.label);
  final String label;

  static GalleryView fromName(String? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => grid);
}

/// Card order in every view (remembered per collection).
enum CardSort {
  setNumber('Set and number'),
  name('Name'),
  price('Highest price');

  const CardSort(this.label);
  final String label;

  static CardSort fromName(String? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => setNumber);
}

/// Binder page size. 12-pocket pages are 3 wide × 4 high so they fit a
/// portrait phone.
enum BinderLayout {
  nine(3, 3, '9 pockets (3×3)'),
  twelve(3, 4, '12 pockets (3×4)');

  const BinderLayout(this.columns, this.rows, this.label);
  final int columns;
  final int rows;
  final String label;
  int get perPage => columns * rows;

  static BinderLayout fromName(String? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => nine);
}

/// A named collection, with counts for the list screen.
class Collection {
  const Collection({
    required this.id,
    required this.name,
    required this.createdAt,
    this.distinctCards = 0,
    this.totalCards = 0,
    this.japaneseCards = 0,
    this.view = GalleryView.grid,
    this.sort = CardSort.setNumber,
    this.binderLayout = BinderLayout.nine,
    this.display = const Display(),
  });

  final int id;
  final String name;
  final DateTime createdAt;
  final GalleryView view;
  final CardSort sort;
  final BinderLayout binderLayout;

  /// What each view shows, and its size.
  final Display display;

  /// Rows (card + variant) in the collection.
  final int distinctCards;

  /// Sum of quantities.
  final int totalCards;

  /// Sum of quantities of Japanese prints; the rest are English.
  final int japaneseCards;
  int get englishCards => totalCards - japaneseCards;
}

/// Copies of one card print in one variant in one collection. Catalog fields
/// are copied in so the collection shows offline.
class OwnedCard {
  OwnedCard({
    required this.id,
    required this.collectionId,
    required this.ref,
    required this.variant,
    required this.quantity,
    required this.setName,
    required this.addedAt,
    DateTime? lastAddedAt,
    this.setOfficialCount,
    this.rarity,
  }) : lastAddedAt = lastAddedAt ?? addedAt;

  final int id;
  final int collectionId;
  final CardRef ref;
  final CardVariant variant;
  final int quantity;
  final String setName;
  final int? setOfficialCount;
  final String? rarity;

  /// The first copy's day. Kept, not shown for now (user, 0.47.5).
  final DateTime addedAt;

  /// The latest copy's: saved for a later sort, not used yet (user, 0.47.4).
  final DateTime lastAddedAt;

  String get numberLabel => setOfficialCount == null
      ? ref.localId
      : '${ref.localId}/$setOfficialCount';
}

/// One card in one collection with every variant owned: Single card and
/// Cover flow show it once. Variants of a card share its picture
/// and details, so any row can stand for them.
class CardGroup {
  const CardGroup(this.rows) : assert(rows.length > 0);

  /// One per variant, in the collection's order.
  final List<OwnedCard> rows;

  /// Stands for the card: its picture, its card page, its place in the order
  /// (sorted by price, the most expensive variant).
  OwnedCard get first => rows.first;

  int get copies => rows.fold(0, (n, c) => n + c.quantity);
}

/// "14 Dec 2026".
String dateText(DateTime day) => DateFormat('d MMM y', 'en_US').format(day);

/// [cards] with the variants of each card together, where its first one is.
List<CardGroup> groupByCard(List<OwnedCard> cards) {
  final groups = <String, List<OwnedCard>>{};
  for (final c in cards) {
    (groups['${c.collectionId}/${c.ref.key}'] ??= []).add(c);
  }
  return [for (final rows in groups.values) CardGroup(rows)];
}

/// Several picked rows in words: "Deino (3 variants)" for one card's (picked
/// together in Single card and Cover flow), else "3 cards", with
/// the variants when some share a card: "2 cards (4 variants)".
String cardsLabel(List<OwnedCard> rows) {
  final cards = groupByCard(rows).length;
  final what = cards == 1 ? rows.first.ref.name : '$cards cards';
  return cards == rows.length ? what : '$what (${rows.length} variants)';
}
