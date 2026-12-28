import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/prices/exchange_rates.dart';
import 'package:kenjis_card_collection/prices/price_models.dart';
import 'package:material_ui/material_ui.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// In-memory catalog for widget tests.
class FakeCatalog implements CardCatalog {
  FakeCatalog(this.cards);

  final List<CatalogCard> cards;

  /// When set, every request fails with it (e.g. offline).
  CatalogException? failWith;

  /// Set ids newest first, for [setsByRelease].
  List<String> releaseOrder = const [];

  /// Full card requests made, by card id.
  final cardRequests = <String>[];

  /// Answers to [setInfo], by set id; others are not found.
  final sets = <String, SetInfo>{};
  final setRequests = <String>[];

  @override
  Future<SetInfo> setInfo(String setId, CardLanguage language) async {
    setRequests.add(setId);
    if (failWith case final e?) throw e;
    return sets[setId] ?? (throw CatalogNotFound('TCGdex: not found ($setId)'));
  }

  @override
  Future<List<String>> setsByRelease(CardLanguage language) async {
    if (failWith case final e?) throw e;
    return releaseOrder;
  }

  @override
  Future<List<CardBrief>> search(String query, CardLanguage language) async {
    if (failWith case final e?) throw e;
    return [
    for (final c in cards)
      if (c.ref.language == language &&
          c.ref.name.toLowerCase().contains(query.toLowerCase()))
        CardBrief(c.ref),
    ];
  }

  /// Holds back [card] answers until it completes (prices still loading).
  Future<void>? cardGate;

  /// Card requests after this many fail as unreachable (connection lost
  /// midway).
  int? failAfter;

  @override
  Future<CatalogCard> card(String cardId, CardLanguage language) async {
    cardRequests.add(cardId);
    if (cardGate case final gate?) await gate;
    if (failWith case final e?) throw e;
    if (failAfter case final n? when cardRequests.length > n) throw CatalogException('TCGdex unreachable: timeout');
    return cards.firstWhere(
      (c) => c.ref.cardId == cardId && c.ref.language == language,
      orElse: () => throw CatalogNotFound('TCGdex: not found ($cardId)'),
    );
  }

  @override
  Future<List<CardBrief>> findByNumber(String number, int? total, CardLanguage language) async {
    if (failWith case final e?) throw e;
    return [
    for (final c in cards)
      if (c.ref.language == language &&
          c.ref.localId.contains(number) &&
          (total == null || '${c.setOfficialCount}'.contains('$total')))
        CardBrief(c.ref),
    ];
  }

  /// Answers to [findImageBase], by card key; an exception is thrown.
  final imageBases = <String, Object>{};
  final imageLookups = <String>[];

  /// Holds back [findImageBase] answers until it completes.
  Future<void>? imageGate;

  @override
  Future<String?> findImageBase(CardRef ref) async {
    imageLookups.add(ref.key);
    await imageGate;
    final answer = imageBases[ref.key];
    if (answer is Exception) throw answer;
    return answer as String?;
  }

}

CatalogCard testCard({
  String id = 'swsh3-136',
  String name = 'Furret',
  String localId = '136',
  CardLanguage language = CardLanguage.en,
  List<CardVariant> variants = const [CardVariant.normal, CardVariant.reverse],
  CardPrices? prices,
  String setName = 'Darkness Ablaze',
}) => CatalogCard(
  ref: CardRef(
    cardId: id,
    language: language,
    name: name,
    localId: localId,
    setId: id.substring(0, id.lastIndexOf('-')),
  ),
  setName: setName,
  setOfficialCount: 189,
  variants: variants,
  prices: prices,
);

/// Fixed rates for tests: 1 EUR = 1.5 CAD = 1.1 USD = 170 JPY.
class FakeRates implements ExchangeRateSource {
  FakeRates({this.fail = false});

  bool fail;
  int calls = 0;

  static final rates = FxRates(DateTime(2026, 12, 7), const {'CAD': 1.5, 'USD': 1.1, 'JPY': 170});

  @override
  Future<FxRates> latest() async {
    calls++;
    if (fail) throw FxException('Exchange rates: HTTP 500');
    return rates;
  }
}

/// The card page's ⋮ → Add… (0.18.5): opens the dialog, sets How many to
/// [count] (from 1), picks [to] in To (at first the collection the user is
/// in, nothing from Home, 0.38.0) and taps Add; with no [to] it stops before picking.
Future<void> addOnCardPage(WidgetTester tester, {int count = 1, String? to}) async {
  await tester.tap(find.byKey(const ValueKey('bar-add')));
  await tester.pumpAndSettle();
  for (var i = 1; i < count; i++) {
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byTooltip('One more')));
    await tester.pump();
  }
  if (to == null) return;
  await pickAndAdd(tester, to);
}

/// In the Add dialog: picks collection [to] in To, then taps Add.
Future<void> pickAndAdd(WidgetTester tester, String to) async {
  await tester.tap(find.byKey(const ValueKey('add-to')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(to).last);
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Add')));
  await tester.pumpAndSettle();
}

/// The card page's ⋮ → Remove…, then Remove in its dialog (always shown,
/// 0.18.9).
Future<void> removeOnCardPage(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('bar-remove')));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Remove')));
  await tester.pumpAndSettle();
}

/// Leaves the top page: its X on a card page (user, 0.21.0: no back
/// arrow there), else the back arrow ([WidgetTester.pageBack]).
Future<void> leavePage(WidgetTester tester) async {
  final close = find.byType(CloseButton).hitTestable();
  if (close.evaluate().isNotEmpty) return tester.tap(close.last);
  return tester.pageBack();
}

/// Whether the card page bar's button [key] ('bar-remove', 'bar-move') can
/// be tapped: a card nobody owns shows them disabled (0.27.2).
bool barEnabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).enabled;

/// Android 14+'s text scaling at the user's setting (font size 1.3): small
/// sizes grow most, large ones less, 100 and up not at all. A linear 1.3
/// hides layouts that scale a height or width as if it were a font size.
class Android14TextScaler extends TextScaler {
  const Android14TextScaler();

  static const _sp = [0.0, 8, 10, 12, 14, 18, 20, 24, 30, 100];
  static const _dp = [0.0, 10.4, 13, 15.6, 18.8, 21.6, 23.6, 26.4, 30, 100];

  @override
  double scale(double size) {
    for (var i = 1; i < _sp.length; i++) {
      if (size <= _sp[i]) return _dp[i - 1] + (_dp[i] - _dp[i - 1]) * (size - _sp[i - 1]) / (_sp[i] - _sp[i - 1]);
    }
    return size;
  }

  @override
  double get textScaleFactor => 1.3;
}
