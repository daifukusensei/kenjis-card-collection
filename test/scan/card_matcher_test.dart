import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/scan/card_matcher.dart';
import 'package:kenjis_card_collection/scan/scan_parser.dart';

import '../helpers.dart';

void main() {
  const en = CardLanguage.en, ja = CardLanguage.ja;
  final catalog = FakeCatalog([
    testCard(id: 'swsh3-136', name: 'Furret', localId: '136'),
    testCard(id: 'swsh3-36', name: 'Sentret', localId: '36'),
    testCard(id: 'hgss1-21', name: 'Furret', localId: '21'),
    testCard(id: 'SV4a-045', name: 'ウミトリオ', localId: '045', language: ja),
    testCard(id: 'SV4a-145', name: 'ピカチュウ', localId: '145', language: ja),
    testCard(id: 'SV11B-010', name: 'パラス', localId: '010', language: ja),
  ]);
  final matcher = CardMatcher(catalog);
  List<String> ids(List<ScanMatch> m) => [for (final x in m) x.card.ref.cardId];

  test('number + set size + name picks the exact print', () async {
    final m = await matcher.match(
      const ScanClues(language: en, number: '136', total: 189, name: 'Furret'),
    );
    expect(ids(m).first, 'swsh3-136');
    expect(m.first.reasons, containsAll(['number', 'set size', 'name']));
  });

  test('substring number hits (36 in 136) are dropped', () async {
    final m = await matcher.match(const ScanClues(language: en, number: '36', total: 189));
    expect(ids(m), ['swsh3-36']);
  });

  test('Japanese set code gives the id directly, either suffix case', () async {
    final m = await matcher.match(
      const ScanClues(language: ja, number: '45', total: 190, setCode: 'SV4a', name: 'ウミトリオ'),
    );
    expect(ids(m).first, 'SV4a-045');
    expect(m.first.reasons, contains('set code'));
    final flipped = await matcher.match(
      const ScanClues(language: ja, number: '010', setCode: 'SV11b'),
    );
    expect(ids(flipped).first, 'SV11B-010');
  });

  test('name only, with a misread first character, still finds the card', () async {
    final m = await matcher.match(const ScanClues(language: ja, name: 'ロパラス'));
    expect(ids(m), ['SV11B-010']);
  });

  test('name queries', () {
    expect(CardMatcher.nameQueries('ロパラス'), ['ロパラス', 'パラス', 'ロパラ']);
    expect(CardMatcher.nameQueries('Furret'), ['Furret', 'urret', 'Furre', 'urre']);
    expect(CardMatcher.nameQueries('Mew'), ['Mew']);
  });

  test('nothing found gives no matches', () async {
    expect(await matcher.match(const ScanClues(language: en, name: 'Zzzzz')), isEmpty);
  });

  test('offline: no matches, and the reason is kept (0.15.0)', () async {
    final offline = FakeCatalog(catalog.cards)..failWith = CatalogException('TCGdex unreachable: SocketException');
    final r = await CardMatcher(offline).lookUp(
      const ScanClues(language: ja, number: '45', total: 190, setCode: 'SV4a', name: 'ウミトリオ'),
    );
    expect(r.matches, isEmpty);
    expect('${r.error}', contains('unreachable'));
  });

  test('a card that is simply not there is no lookup error', () async {
    final r = await matcher.lookUp(
      const ScanClues(language: ja, number: '99', total: 190, setCode: 'SV9z', name: 'ナイナイ'),
    );
    expect(r.matches, isEmpty);
    expect(r.error, isNull);
  });

  test('number, set size and name agree: other prints are not fetched (0.49.0)', () async {
    final fresh = FakeCatalog(catalog.cards);
    final r = await CardMatcher(fresh).lookUp(const ScanClues(language: en, number: '136', total: 189, name: 'Furret'));
    expect(r.sure, isTrue);
    expect(fresh.cardRequests, ['swsh3-136']);
    final other = await matcher.lookUp(const ScanClues(language: en, number: '136', total: 189, name: 'Pikachu'));
    expect(other.sure, isFalse);
  });

  test('details of several matches are asked for side by side (0.49.0)', () async {
    final gate = Completer<void>();
    final slow = FakeCatalog(catalog.cards)..cardGate = gate.future;
    final found = CardMatcher(slow).match(const ScanClues(language: en, name: 'Furret'));
    await pumpEventQueue();
    expect(slow.cardRequests, unorderedEquals(['swsh3-136', 'hgss1-21']));
    gate.complete();
    expect(await found, hasLength(2));
  });
}
