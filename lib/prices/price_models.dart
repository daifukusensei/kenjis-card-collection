/// Card prices and money. Pure Dart: no Flutter imports, so it runs
/// in host tests.
library;

import '../catalog/catalog_models.dart';

/// Cardmarket prices in EUR for one card print, as TCGdex reports them.
/// Cardmarket splits only "normal" and "holo" (its foil, i.e. reverse holo);
/// [forVariant] maps the app's variants onto them.
class CardPrices {
  const CardPrices({
    this.trend,
    this.avg1,
    this.avg7,
    this.avg30,
    this.low,
    this.trendHolo,
    this.avg1Holo,
    this.avg7Holo,
    this.avg30Holo,
    this.lowHolo,
    this.updated,
  });

  final double? trend, avg7, avg30, low;
  final double? trendHolo, avg7Holo, avg30Holo, lowHolo;

  /// Yesterday's average sale (`avg1`), for the card page's market chart.
  /// Stored since schema v8; not in backups.
  final double? avg1, avg1Holo;

  /// When Cardmarket's numbers were taken (TCGdex `updated`).
  final DateTime? updated;

  /// Null when TCGdex has no Cardmarket data for the card.
  static CardPrices? fromTcgdex(Map<String, dynamic>? pricing) {
    final cm = pricing?['cardmarket'];
    if (cm is! Map<String, dynamic>) return null;
    double? n(String k) {
      final v = cm[k];
      // Cardmarket reports 0 for "no sales"; that is not a price.
      return v is num && v > 0 ? v.toDouble() : null;
    }

    final p = CardPrices(
      trend: n('trend'),
      avg1: n('avg1'),
      avg7: n('avg7'),
      avg30: n('avg30'),
      low: n('low'),
      trendHolo: n('trend-holo'),
      avg1Holo: n('avg1-holo'),
      avg7Holo: n('avg7-holo'),
      avg30Holo: n('avg30-holo'),
      lowHolo: n('low-holo'),
      updated: DateTime.tryParse('${cm['updated']}'),
    );
    return p.isEmpty ? null : p;
  }

  bool get isEmpty => trend == null && trendHolo == null && avg30 == null && avg30Holo == null;

  /// Whether [variant] is priced from Cardmarket's foil fields.
  static bool usesHolo(CardVariant variant) => variant == CardVariant.reverse;

  /// The price shown for [variant]: the trend price, or the 30-day average
  /// when there is no trend; the other kind (holo/normal) when this one has
  /// neither.
  double? forVariant(CardVariant variant) {
    final normal = trend ?? avg30;
    final holo = trendHolo ?? avg30Holo;
    return usesHolo(variant) ? (holo ?? normal) : (normal ?? holo);
  }

  /// 1-, 7- and 30-day averages and low for [variant], for the card page.
  ({double? avg1, double? avg7, double? avg30, double? low}) statsFor(CardVariant variant) =>
      usesHolo(variant) && (trendHolo != null || avg30Holo != null)
      ? (avg1: avg1Holo, avg7: avg7Holo, avg30: avg30Holo, low: lowHolo)
      : (avg1: avg1, avg7: avg7, avg30: avg30, low: low);
}

/// One day of a card's price history (EUR).
class PricePoint {
  const PricePoint(this.day, this.trend, this.trendHolo);

  final DateTime day;
  final double? trend, trendHolo;

  double? forVariant(CardVariant v) =>
      CardPrices(trend: trend, trendHolo: trendHolo).forVariant(v);
}

/// A dated value (EUR), e.g. a collection's value on one day.
class ValuePoint {
  const ValuePoint(this.day, this.eur);

  final DateTime day;
  final double eur;
}

/// EUR exchange rates for one day (ECB: units of currency per 1 EUR).
class FxRates {
  const FxRates(this.day, this.perEur);

  final DateTime day;
  final Map<String, double> perEur;

  /// Currencies prices can be shown in.
  List<String> get currencies => {'EUR', ...perEur.keys}.toList()..sort();

  /// [eur] in [currency]; null when the rate is unknown.
  double? convert(double eur, String currency) {
    if (currency == 'EUR') return eur;
    final r = perEur[currency];
    return r == null ? null : eur * r;
  }
}

/// Day key `yyyy-MM-dd` for the local date of [t].
String dayKey(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

DateTime parseDay(String key) => DateTime.parse(key);

/// The rates in force on [day]: that day's, or the latest before it, or (for
/// days before the first stored rates) the earliest. [history] is sorted by
/// day ascending.
FxRates? ratesOn(List<FxRates> history, DateTime day) {
  if (history.isEmpty) return null;
  FxRates? best;
  for (final r in history) {
    if (r.day.isAfter(day)) break;
    best = r;
  }
  return best ?? history.first;
}

/// Totals for a set of owned cards.
class ValueSummary {
  const ValueSummary({required this.eur, required this.priced, required this.unpriced});

  /// Sum of quantity × price over priced cards.
  final double eur;

  /// Copies with a price / without one (quantities summed).
  final int priced, unpriced;
}

/// Value of [items] (price in EUR or null, quantity).
ValueSummary summarize(Iterable<({double? eur, int quantity})> items) {
  var eur = 0.0;
  var priced = 0, unpriced = 0;
  for (final i in items) {
    if (i.eur == null) {
      unpriced += i.quantity;
    } else {
      eur += i.eur! * i.quantity;
      priced += i.quantity;
    }
  }
  return ValueSummary(eur: eur, priced: priced, unpriced: unpriced);
}
