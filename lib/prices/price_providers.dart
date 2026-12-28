import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../catalog/catalog_models.dart';
import '../data/models.dart';
import '../providers.dart';
import '../settings/app_settings.dart';
import '../ui/catalog_offline.dart';
import 'exchange_rates.dart';
import 'price_models.dart';
import 'price_repository.dart';
import 'price_service.dart';

/// Same database as the collections (schema v4).
final priceRepositoryProvider = Provider<PriceRepository>(
  (ref) => ref.watch(collectionRepositoryProvider).prices,
);

final exchangeRateSourceProvider = Provider<ExchangeRateSource>(
  (ref) => EcbRates(ref.watch(httpClientProvider)),
);

final priceServiceProvider = Provider<PriceService>(
  (ref) => PriceService(
    catalog: ref.watch(catalogProvider),
    rates: ref.watch(exchangeRateSourceProvider),
    repo: ref.watch(priceRepositoryProvider),
  ),
);

/// The phone's locale (`en_CA`); overridden in tests.
final deviceLocaleProvider = Provider<String>(
  (ref) => PlatformDispatcher.instance.locale.toString(),
);

/// Every stored day of exchange rates, oldest first.
final rateHistoryProvider = FutureProvider<List<FxRates>>(
  (ref) => ref.watch(priceRepositoryProvider).rateHistory(),
);

/// Formats EUR amounts in the display currency.
final moneyProvider = Provider<Money>((ref) {
  final setting = ref.watch(settingsProvider).currency;
  final locale = ref.watch(deviceLocaleProvider);
  final rates = ref.watch(rateHistoryProvider).value ?? const [];
  return Money(
    wanted: setting == AppSettings.autoCurrency ? localeCurrency(locale) : setting,
    locale: locale,
    rates: rates,
  );
});

/// Latest prices of the cards in a collection, by card key.
final collectionPricesProvider = FutureProvider.family<Map<String, CardPrices?>, int>((ref, id) async {
  final cards = await ref.watch(collectionCardsProvider(id).future);
  return ref.watch(priceRepositoryProvider).latest(cards.map((c) => c.ref.key));
});

/// Kept details (illustrator, game text) of a collection's cards, by card
/// key: the cover flow backs, without asking TCGdex (schema v8).
final collectionDetailsProvider = FutureProvider.family<Map<String, CardDetails>, int>((ref, id) async {
  final cards = await ref.watch(collectionCardsProvider(id).future);
  return ref.watch(priceRepositoryProvider).details(cards.map((c) => c.ref.key));
});

/// One owned card's saved prices and details, by card key: what its card
/// page draws before TCGdex answers. Keyed by card, not collection, so a
/// card opened from Find (whose collection's lists were never loaded) draws
/// whole at once (user saw it fill in).
final storedCardProvider = FutureProvider.family<({CardPrices? prices, CardDetails? details}), String>((
  ref,
  key,
) async {
  final repo = ref.watch(priceRepositoryProvider);
  final prices = await repo.latest([key]);
  final details = await repo.details([key]);
  return (prices: prices[key], details: details[key]);
});

/// Latest prices of every owned card, by card key: Find's My cards tab.
final allOwnedPricesProvider = FutureProvider<Map<String, CardPrices?>>((ref) async {
  final cards = await ref.watch(allOwnedCardsProvider.future);
  return ref.watch(priceRepositoryProvider).latest(cards.map((c) => c.ref.key));
});

/// Current value of every collection, by collection id.
final allValuesProvider = FutureProvider<Map<int, ValueSummary>>((ref) async {
  await ref.watch(collectionsProvider.future); // refresh with every write
  final cards = await ref.watch(collectionRepositoryProvider).allCards();
  final prices = await ref.watch(priceRepositoryProvider).latest(cards.map((c) => c.ref.key));
  final byCollection = <int, List<OwnedCard>>{};
  for (final c in cards) {
    (byCollection[c.collectionId] ??= []).add(c);
  }
  return {for (final e in byCollection.entries) e.key: valueOf(e.value, prices)};
});

final valueHistoryProvider = FutureProvider.family<List<ValuePoint>, int>(
  (ref, id) => ref.watch(priceRepositoryProvider).valueHistory(id),
);

final cardHistoryProvider = FutureProvider.family<List<PricePoint>, String>(
  (ref, key) => ref.watch(priceRepositoryProvider).history(key),
);

/// Progress of a collection's price refresh.
class RefreshState {
  const RefreshState({this.running = false, this.silent = false, this.done = 0, this.total = 0, this.result, this.ratesError});

  final bool running;

  /// Running by itself (the collection opened, its cards changed), not
  /// pulled: the page says nothing about it (user, 0.30.0). [result] is
  /// still the last one meanwhile.
  final bool silent;
  final int done, total;
  final RefreshResult? result;
  final String? ratesError;
}

final priceRefreshProvider = NotifierProvider.family<PriceRefresh, RefreshState, int>(
  PriceRefresh.new,
);

/// Runs refreshes for one collection; one at a time. Kept alive, so a refresh
/// finishes even when the user leaves the collection.
class PriceRefresh extends Notifier<RefreshState> {
  PriceRefresh(this.collectionId);

  final int collectionId;

  @override
  RefreshState build() {
    // Unreachable: ask again for the cards left on the shared offline ticks
    // (every 5 s and on return to the app), as the card pages do (user,
    // 0.22.2).
    ref.listen(catalogOfflineProvider, (_, next) {
      if (next != null && _left.isNotEmpty && !_busy) _run(only: _left, quiet: true, silent: _leftSilent);
    });
    return const RefreshState();
  }

  /// A refresh was asked for while one ran (cards added meanwhile).
  bool _again = false;

  /// One is running (a quiet retry doesn't show in [state] until it gets an
  /// answer).
  bool _busy = false;

  /// Cards not updated because TCGdex was unreachable.
  Set<String> _left = const {};

  /// Whether the update that left them was an automatic one: its retries
  /// are as silent as it was.
  bool _leftSilent = false;

  /// The running one is automatic ([RefreshState.silent]).
  bool _silent = false;

  /// A pull is waiting for the silent refresh it interrupted to end.
  bool _pulled = false;

  /// Completes when the running refresh ends.
  Completer<void>? _ended;

  /// Cards left by an unreachable TCGdex.
  int get leftCount => _left.length;

  /// Cards in the update TCGdex interrupted: asking again for those it left
  /// counts on from there, "51/100" not "1/50", as Home's resume does
  /// (user, 0.26.10).
  int _leftOf = 0;

  /// Cards that interrupted update did get: where a retry's count starts.
  int get retryBase => _leftOf - _left.length;

  /// Asks again for the cards TCGdex left, counting them (Home's resumed
  /// update, user 0.26.9); if the quiet retry of the offline ticks is
  /// already asking, waits for it instead of asking twice.
  Future<void> retryLeft() async {
    if (_busy) return _ended?.future;
    if (_left.isEmpty) return;
    await _run(only: _left);
  }

  /// [force]: every card (pull-to-refresh); otherwise only stale ones,
  /// silently.
  Future<void> refresh({bool force = false}) async {
    if (_busy) {
      if (force && _silent) return _takeOver();
      _again = true;
      return;
    }
    await _run(force: force, silent: !force);
  }

  /// A pull while an automatic refresh runs unseen: ends that one after the
  /// cards already asked for, then updates every card, counted as any pull.
  Future<void> _takeOver() async {
    _pulled = true;
    _stop = true;
    state = const RefreshState(running: true);
    await _ended?.future;
    // Stopped by the user meanwhile.
    if (!_pulled || !ref.mounted) return;
    _pulled = false;
    await _run(force: true);
  }

  /// Stops a running refresh (user, 0.26.2: a tap on the dimmed page): no
  /// new card is asked for, prices already saved stay, and the page shows
  /// the value at once instead of "Updating".
  void stop() {
    if (!_busy) return;
    _stop = true;
    _again = false;
    _pulled = false;
    state = RefreshState(result: state.result, ratesError: state.ratesError);
  }

  bool _stop = false;

  /// [only]: just these cards, asked for again. [quiet]: no progress until
  /// TCGdex answers, so a retry that fails again changes nothing on screen.
  /// [silent]: an automatic one, never shown ([RefreshState.silent]).
  Future<void> _run({bool force = false, Set<String>? only, bool quiet = false, bool silent = false}) async {
    final ended = _ended = Completer<void>();
    try {
      await _runOnce(force: force, only: only, quiet: quiet, silent: silent);
    } finally {
      ended.complete();
    }
  }

  Future<void> _runOnce({required bool force, Set<String>? only, required bool quiet, required bool silent}) async {
    _busy = true;
    _again = false;
    _stop = false;
    _silent = silent;
    RefreshState progress([int done = 0, int total = 0]) =>
        RefreshState(running: true, silent: silent, done: done, total: total, result: silent ? state.result : null);
    if (!quiet) state = progress();
    final service = ref.read(priceServiceProvider);
    final cards = await ref.read(collectionRepositoryProvider).cards(collectionId);
    final base = retryBase;
    final ratesError = await service.refreshRates(force: force);
    final result = await service.refresh(
      collectionId,
      cards,
      force: force || only != null,
      only: only,
      onProgress: (done, total) {
        if (ref.mounted && !_stop && (!quiet || done > 0)) {
          state = only == null ? progress(done, total) : progress(base + done, _leftOf);
        }
      },
      stopped: () => _stop,
    );
    _busy = false;
    // [_takeOver] starts its own at once, which ends in all of the below.
    if (!ref.mounted || _pulled) return;
    final offline = ref.read(catalogOfflineProvider.notifier);
    if (result.offline) {
      if (only == null) {
        _leftOf = result.checked;
        _leftSilent = silent;
      }
      _left = result.left.toSet();
      offline.failed();
      // A quiet retry that failed again at once: nothing new to show.
      if (quiet && !state.running) {
        if (_again) await refresh();
        return;
      }
    } else {
      _left = const {};
      _leftOf = 0;
      if (result.checked > 0) offline.answered();
    }
    ref.invalidate(collectionPricesProvider(collectionId));
    ref.invalidate(collectionDetailsProvider(collectionId));
    ref.invalidate(valueHistoryProvider(collectionId));
    ref.invalidate(allValuesProvider);
    ref.invalidate(allOwnedPricesProvider);
    ref.invalidate(storedCardProvider);
    ref.invalidate(cardHistoryProvider);
    if (ratesError == null) ref.invalidate(rateHistoryProvider);
    state = RefreshState(result: result, ratesError: ratesError);
    if (_again) await refresh();
  }
}

/// The currency of [locale]'s region (`en_CA` → CAD); null when intl does not
/// know the locale.
String? localeCurrency(String locale) {
  try {
    return NumberFormat.simpleCurrency(locale: locale).currencyName;
  } catch (_) {
    return null;
  }
}

/// EUR amounts in the display currency. Falls back to EUR when no rate for
/// the wanted currency is stored yet (first start offline) or the ECB does
/// not list it.
class Money {
  Money({required String? wanted, required String locale, required this.rates})
    : _locale = _verified(locale),
      currency = (wanted == null || wanted == 'EUR' || rates.isEmpty || rates.last.perEur[wanted] == null)
          ? 'EUR'
          : wanted;

  final String _locale;

  /// What amounts are shown in.
  final String currency;

  /// Stored rate history, oldest first.
  final List<FxRates> rates;

  late final _format = _formatter();

  /// The currency's own symbol in the phone's number format (`$3.74` for
  /// USD and CAD alike: user's choice over `USD 3.74`).
  NumberFormat _formatter({int? decimalDigits}) =>
      NumberFormat.simpleCurrency(locale: _locale, name: currency, decimalDigits: decimalDigits);

  static String _verified(String locale) {
    try {
      NumberFormat.simpleCurrency(locale: locale);
      return locale;
    } catch (_) {
      return 'en';
    }
  }

  /// [eur] in [currency], at the rate of [on] (default: latest).
  double convert(double eur, {DateTime? on}) {
    if (currency == 'EUR') return eur;
    final r = on == null ? rates.last : ratesOn(rates, on)!;
    return r.convert(eur, currency) ?? rates.last.convert(eur, currency)!;
  }

  /// `$12.30`, or null for null.
  String? format(double? eur, {DateTime? on}) => eur == null ? null : _format.format(convert(eur, on: on));

  /// Already-converted [amount] with the currency symbol.
  String formatConverted(double amount) => _format.format(amount);

  /// Short form for small badges: no cents from 100 up.
  String? short(double? eur) {
    if (eur == null) return null;
    final v = convert(eur);
    if (v < 100) return _format.format(v);
    return _formatter(decimalDigits: 0).format(v);
  }
}
