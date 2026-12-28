import '../catalog/card_catalog.dart';
import '../data/models.dart';
import 'exchange_rates.dart';
import 'price_models.dart';
import 'price_repository.dart';

/// Outcome of one refresh.
class RefreshResult {
  const RefreshResult({required this.checked, required this.failed, this.error, this.left = const []});

  /// Cards due / of those, cards not updated (failed, or never asked once
  /// TCGdex was found unreachable).
  final int checked, failed;

  /// Keys of the cards not updated because TCGdex was unreachable: the
  /// refresh stopped at the first such failure (user, 0.22.2). Empty when it
  /// answered.
  final List<String> left;

  /// TCGdex could not be reached.
  bool get offline => left.isNotEmpty;

  /// The first failure, for the "Details" of a snackbar.
  final String? error;
}

/// [e] says TCGdex could not be reached at all (no connection), as opposed
/// to an answer that was an error.
bool isUnreachable(Object e) => e is CatalogException && e.message.contains('unreachable');

/// The price of [card] from [prices] (EUR), null when unknown.
double? priceOf(OwnedCard card, Map<String, CardPrices?> prices) =>
    prices[card.ref.key]?.forVariant(card.variant);

ValueSummary valueOf(List<OwnedCard> cards, Map<String, CardPrices?> prices) =>
    summarize([for (final c in cards) (eur: priceOf(c, prices), quantity: c.quantity)]);

/// Fetches prices through the [CardCatalog] (TCGdex's card request carries
/// Cardmarket prices) and rates from [ExchangeRateSource], and stores them.
class PriceService {
  PriceService({
    required this.catalog,
    required this.rates,
    required this.repo,
    DateTime Function()? clock,
    this.maxAge = const Duration(hours: 24),
    this.parallel = 4,
  }) : _now = clock ?? DateTime.now;

  final CardCatalog catalog;
  final ExchangeRateSource rates;
  final PriceRepository repo;
  final DateTime Function() _now;

  /// Prices older than this are fetched again when a collection opens.
  final Duration maxAge;

  /// Requests in flight at once: quick for 150+ cards, gentle on TCGdex.
  final int parallel;

  /// Card prints of [cards] whose price is missing or older than [maxAge]
  /// (all of them when [force]).
  Future<List<OwnedCard>> stale(List<OwnedCard> cards, {bool force = false}) async {
    final byKey = <String, OwnedCard>{for (final c in cards) c.ref.key: c};
    if (force) return byKey.values.toList();
    final checked = await repo.checkedAt(byKey.keys);
    // Cards whose details were never kept (before 0.17.3) are due too: the
    // first update after it fills them all once.
    final kept = await repo.details(byKey.keys);
    final now = _now();
    return [
      for (final e in byKey.entries)
        if (checked[e.key] == null || now.difference(checked[e.key]!) >= maxAge || !kept.containsKey(e.key))
          e.value,
    ];
  }

  /// Refreshes the prices of [cards] that are stale (all when [force]; only
  /// those keyed in [only] when given), then stores today's value of
  /// [collectionId]. [onProgress] gets (done, total). Once [stopped] says
  /// so no new card is asked for (the user stopped it); those asked finish.
  /// Never throws for a single card: failures are counted. The first card is
  /// asked alone, and the first "unreachable" stops the refresh: no point
  /// asking for every card without internet (user, 0.22.2).
  Future<RefreshResult> refresh(
    int collectionId,
    List<OwnedCard> cards, {
    bool force = false,
    Set<String>? only,
    void Function(int done, int total)? onProgress,
    bool Function()? stopped,
  }) async {
    var todo = await stale(cards, force: force);
    if (only != null) todo = [for (final c in todo) if (only.contains(c.ref.key)) c];
    var done = 0, failed = 0;
    var offline = false;
    String? error;
    final updated = <String>{};
    if (todo.isNotEmpty) onProgress?.call(0, todo.length);
    final queue = todo.iterator;
    Future<void> ask() async {
      final c = queue.current;
      try {
        final card = await catalog.card(c.ref.cardId, c.ref.language);
        await repo.save(c.ref.key, card.prices);
        await repo.saveDetails(card);
        updated.add(c.ref.key);
      } catch (e) {
        failed++;
        error ??= '${c.ref.name} (${c.ref.cardId}): $e';
        if (isUnreachable(e)) offline = true;
      }
      if (!offline) onProgress?.call(++done, todo.length);
    }

    Future<void> worker() async {
      while (!offline && !(stopped?.call() ?? false) && queue.moveNext()) {
        await ask();
      }
    }

    if (queue.moveNext()) {
      await ask();
      await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    }
    final prices = await repo.latest(cards.map((c) => c.ref.key));
    await repo.saveValue(collectionId, valueOf(cards, prices).eur);
    if (offline) {
      final left = [for (final c in todo) if (!updated.contains(c.ref.key)) c.ref.key];
      return RefreshResult(checked: todo.length, failed: left.length, error: error, left: left);
    }
    return RefreshResult(checked: todo.length, failed: failed, error: error);
  }

  /// Fetches exchange rates when the last fetch is older than [maxAge] (or
  /// [force]). Returns an error message instead of throwing: prices still
  /// show in EUR without rates.
  Future<String?> refreshRates({bool force = false}) async {
    final last = await repo.ratesFetchedAt();
    if (!force && last != null && _now().difference(last) < maxAge) return null;
    try {
      await repo.saveRates(await rates.latest());
      return null;
    } catch (e) {
      return '$e';
    }
  }
}
