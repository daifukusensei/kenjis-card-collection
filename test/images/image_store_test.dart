import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/images/image_store.dart';

import '../helpers.dart';

class _Misses implements ImageMissLog {
  final map = <String, DateTime>{};
  @override
  Future<DateTime?> lastMiss(String k) async => map[k];
  @override
  Future<void> recordMiss(String k) async => map[k] = DateTime.now();
}

const _en = CardRef(
  cardId: 'swsh3-136',
  language: CardLanguage.en,
  name: 'Furret',
  localId: '136',
  imageBase: 'https://assets.tcgdex.net/en/swsh/swsh3/136',
);
const _jaNoImage = CardRef(
  cardId: 'SV-P-001',
  language: CardLanguage.ja,
  name: 'ピカチュウ',
  localId: '001',
);

extension on ImageStore {
  Future<File?> file(CardRef ref) async => (await picture(ref)).file;
}

void main() {
  late Directory dir;
  late _Misses misses;
  late FakeCatalog catalog;
  late DateTime now;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('imgstore');
    misses = _Misses();
    catalog = FakeCatalog(const []);
    now = DateTime.now();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ImageStore store(MockClient client) =>
      ImageStore(directory: dir, client: client, catalog: catalog, misses: misses, now: () => now);

  final ok = MockClient((_) async => http.Response.bytes('RIFF'.codeUnits, 200));

  test('downloads the TCGdex high image once, then serves it from disk', () async {
    final urls = <String>[];
    final s = store(MockClient((req) async {
      urls.add('${req.url}');
      return http.Response.bytes([1, 2, 3], 200);
    }));
    expect(s.cached(_en), isNull);
    final results = await Future.wait([s.file(_en), s.file(_en)]);
    expect(urls, ['https://assets.tcgdex.net/en/swsh/swsh3/136/high.webp'],
        reason: 'concurrent requests share one download');
    expect(results[0]!.readAsBytesSync(), [1, 2, 3]);
    expect(s.cached(_en)!.path, results[0]!.path);
    await s.file(_en);
    expect(urls, hasLength(1));
  });

  test('a miss is remembered and not retried within a week', () async {
    final s = store(MockClient((_) async => fail('no download')));
    expect(await s.file(_jaNoImage), isNull);
    expect(misses.map.keys, ['ja:SV-P-001']);
    expect(await s.file(_jaNoImage), isNull);
    expect(catalog.imageLookups, hasLength(1));
    misses.map['ja:SV-P-001'] = DateTime.now().subtract(const Duration(days: 8));
    await s.file(_jaNoImage);
    expect(catalog.imageLookups, hasLength(2));
  });

  test('"no picture" is told apart from "could not check"', () async {
    Future<bool> none(CardRef card) async => (await store(ok).picture(card)).none;
    expect(await none(_en), isFalse, reason: 'it has one');
    expect(await none(_jaNoImage), isTrue);
    expect(await none(_jaNoImage), isTrue, reason: 'remembered');

    misses.map.clear();
    catalog.imageBases['ja:SV-P-001'] = const SocketException('offline');
    expect(await none(_jaNoImage), isFalse);
  });

  test('released cards are dropped from the queue; a card in two views goes first', () async {
    CardRef ja(int n) =>
        CardRef(cardId: 'SV-P-00$n', language: CardLanguage.ja, name: 'x', localId: '00$n');
    final s = store(MockClient((_) async => fail('no download')));
    final cards = [for (var n = 1; n <= 4; n++) ja(n)];
    final gate = Completer<void>();
    catalog.imageGate = gate.future;
    final waiting = [for (final c in cards) s.file(c)];
    await pumpEventQueue();
    s.release(cards[1]); // scrolled away
    waiting.add(s.file(cards[3])); // opened
    gate.complete();
    await Future.wait(waiting);
    expect(catalog.imageLookups, ['ja:SV-P-001', 'ja:SV-P-004', 'ja:SV-P-003']);
    expect(misses.map.keys, isNot(contains('ja:SV-P-002')), reason: 'never asked: not a miss');

    await s.file(cards[1]);
    expect(catalog.imageLookups.last, 'ja:SV-P-002', reason: 'asked for again: looked up');
  });

  test('network failure is not a miss (retried next time)', () async {
    final s = store(MockClient((_) async => throw const SocketException('offline')));
    expect(await s.file(_en), isNull);
    expect(misses.map, isEmpty);
  });

  const enNoImage = CardRef(cardId: 'mep-010', language: CardLanguage.en, name: 'Riolu', localId: '010');
  const base = 'https://assets.tcgdex.net/en/me/mep/010';

  test('a card saved without an image gets the one TCGdex has now', () async {
    catalog.imageBases['en:mep-010'] = base;
    final urls = <String>[];
    final s = store(MockClient((req) async {
      urls.add('${req.url}');
      return http.Response.bytes([7], 200);
    }));
    expect(await s.file(enNoImage), isNotNull);
    expect(urls, ['$base/high.webp']);
    expect(misses.map, isEmpty);
  });

  test("a Japanese card whose unlisted TCGdex file isn't there: no picture", () async {
    catalog.imageBases['ja:SV-P-001'] = 'https://assets.tcgdex.net/ja/SV/SV-P/001';
    final s = store(MockClient((_) async => http.Response('', 404)));
    final p = await s.picture(_jaNoImage);
    expect((p.file, p.none), (null, true));
    expect(misses.map.keys, ['ja:SV-P-001']);
  });

  test('a lookup that fails is not a miss, and TCGdex is left alone for a minute', () async {
    catalog.imageBases['ja:SV-P-001'] = const SocketException('offline');
    final s = store(ok);
    expect(await s.file(_jaNoImage), isNull);
    expect(misses.map, isEmpty);

    catalog.imageBases['ja:SV-P-001'] = 'https://assets.tcgdex.net/ja/SV/SV-P/001';
    expect(await s.file(_jaNoImage), isNull);
    expect(catalog.imageLookups, hasLength(1), reason: "a page of cards doesn't hammer a dead site");

    now = now.add(const Duration(minutes: 2));
    expect(await s.file(_jaNoImage), isNotNull);
  });
}
