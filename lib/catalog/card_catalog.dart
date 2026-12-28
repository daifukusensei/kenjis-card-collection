import 'catalog_models.dart';

/// Source of card data and image URLs. TCGdex today; another
/// source would be a second implementation.
abstract interface class CardCatalog {
  /// Cards whose name contains [query], in [language].
  Future<List<CardBrief>> search(String query, CardLanguage language);

  /// The full card for [cardId], or an error.
  Future<CatalogCard> card(String cardId, CardLanguage language);

  /// Cards whose collector number contains [number] in sets whose printed
  /// size contains [total] (TCGdex filters are substring matches: callers
  /// check exact equality).
  Future<List<CardBrief>> findByNumber(
    String number,
    int? total,
    CardLanguage language,
  );

  /// Where the source has (or may have) an image for a [ref] that was saved
  /// without one: an asset base URL like [CardRef.imageBase], or null. The
  /// file may still not exist.
  Future<String?> findImageBase(CardRef ref);

  /// Series, day of release and size of the set [setId].
  Future<SetInfo> setInfo(String setId, CardLanguage language);

  /// Set ids of [language], newest release first: the order of Find's
  /// "Newest first". Sets released the same day keep TCGdex's order.
  Future<List<String>> setsByRelease(CardLanguage language);
}

/// A catalog request failed; [message] says why, including the HTTP status.
class CatalogException implements Exception {
  CatalogException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The source answered, and has no such card.
class CatalogNotFound extends CatalogException {
  CatalogNotFound(super.message);
}
