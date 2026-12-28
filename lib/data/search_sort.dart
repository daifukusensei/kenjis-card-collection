import '../catalog/catalog_models.dart';
import 'collection_repository.dart' show compareCollectorNumbers;

/// Orders for both tabs of Find. TCGdex sorts only by fields of
/// its card list (name, id), so the app sorts: release order comes from one
/// sets request per language, prices from each card's full page.
enum SearchSort {
  bestMatch('Best match'),
  name('Name A–Z'),
  setNumber('Set and number'),
  newest('Newest first'),
  oldest('Oldest first'),
  priceHigh('Price: high to low'),
  priceLow('Price: low to high');

  const SearchSort(this.label);
  final String label;

  bool get byPrice => this == priceHigh || this == priceLow;
  bool get byRelease => this == newest || this == oldest;
}

/// [items] in [sort]'s order; [bestMatch] keeps the order given. Ties, and
/// cards with no release rank or price (those go last), fall back to set and
/// number.
///
/// [releaseRank]: higher is newer (the set's place in its language's
/// release order, 0 to 1); null when unknown.
List<T> sortFound<T>(
  List<T> items,
  SearchSort sort, {
  required CardRef Function(T) ref,
  double? Function(CardRef)? releaseRank,
  double? Function(T)? price,
}) {
  if (sort == SearchSort.bestMatch) return items;
  int setNumber(T a, T b) {
    final ra = ref(a), rb = ref(b);
    final c = ra.effectiveSetId.compareTo(rb.effectiveSetId);
    return c != 0 ? c : compareCollectorNumbers(ra.localId, rb.localId);
  }

  /// Known values first, in [ascending] order or not; unknown ones last.
  int known(num? x, num? y, bool ascending) {
    if (x == null) return y == null ? 0 : 1;
    if (y == null) return -1;
    return ascending ? x.compareTo(y) : y.compareTo(x);
  }

  final prices = <T, double?>{
    if (sort.byPrice && price != null)
      for (final i in items) i: price(i),
  };
  int compare(T a, T b) => switch (sort) {
    SearchSort.bestMatch => 0,
    SearchSort.setNumber => 0,
    SearchSort.name => ref(a).name.toLowerCase().compareTo(ref(b).name.toLowerCase()),
    SearchSort.newest ||
    SearchSort.oldest => known(releaseRank?.call(ref(a)), releaseRank?.call(ref(b)), sort == SearchSort.oldest),
    SearchSort.priceHigh || SearchSort.priceLow => known(prices[a], prices[b], sort == SearchSort.priceLow),
  };

  return [...items]..sort((a, b) {
    final c = compare(a, b);
    return c != 0 ? c : setNumber(a, b);
  });
}
