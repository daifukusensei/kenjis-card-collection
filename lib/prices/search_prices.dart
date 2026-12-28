import 'dart:async';

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';

/// Prices (EUR) of TCGdex search results, for Find's price sort.
/// TCGdex's card list has no prices, so each card's full page is asked for,
/// a few at a time: about 2 s for 126 cards on the PC.
class SearchPrices {
  SearchPrices(this._catalog, {this.parallel = 6, this.patience = const Duration(seconds: 8)});

  final CardCatalog _catalog;

  /// Requests at a time.
  final int parallel;

  /// Most results the price sort loads: TCGdex has no price sort, so the
  /// order is exact only once every result's price is known. Above this the
  /// screen asks for a narrower search rather than sort part of the list
  /// (user, 0.16.0). 246 card pages took ~6 s from the PC.
  static const maxSorted = 500;

  /// Longest wait for one card. The catalog itself waits 20 s per try and
  /// tries three times, so a connection lost mid-load kept the progress bar
  /// up for over a minute (user, 0.15.0 on the phone).
  final Duration patience;

  /// By card key; null: the card has no price. Kept for the screen's life,
  /// so sorting again or narrowing the search asks nothing again.
  final known = <String, double?>{};

  /// Requests under way, by card key: a load started while an abandoned one
  /// still waits for a card waits for the same request (user, 0.16.0: a new
  /// search mid-load fetched those cards twice, two loads at once).
  final _inFlight = <String, Future<void>>{};

  Future<void> _fetch(CardRef r) async {
    try {
      final card = await _catalog
          .card(r.cardId, r.language)
          .timeout(
            patience,
            onTimeout: () => throw CatalogException('TCGdex unreachable: no answer in ${patience.inSeconds} s'),
          );
      known[r.key] = priceOfCatalogCard(card);
    } on CatalogNotFound {
      known[r.key] = null;
    }
  }

  /// Fetches the prices of [refs] not yet [known]. [onProgress] after each
  /// card; [stale] stops it early (a newer search). Returns the first failed
  /// request that was not "no such card", e.g. offline; those cards stay
  /// unknown and are asked for again next time.
  Future<CatalogException?> load(
    List<CardRef> refs, {
    void Function(int done, int total)? onProgress,
    bool Function()? stale,
  }) async {
    final todo = [
      for (final r in refs)
        if (!known.containsKey(r.key)) r,
    ];
    CatalogException? error;
    var done = 0, next = 0;
    Future<void> worker() async {
      while (next < todo.length && error == null && !(stale?.call() ?? false)) {
        final r = todo[next++];
        try {
          // A block body: `=> _inFlight.remove(…)` returns this very future,
          // and whenComplete then waits for itself for ever.
          await (_inFlight[r.key] ??= _fetch(r).whenComplete(() {
            _inFlight.remove(r.key);
          }));
        } on CatalogException catch (e) {
          error ??= e;
        }
        done++;
        onProgress?.call(done, todo.length);
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    return error;
  }
}

/// The price a card's page shows first: its first variant's.
double? priceOfCatalogCard(CatalogCard card) => card.prices?.forVariant(card.variants.first);
