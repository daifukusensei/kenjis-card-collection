import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_catalog.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/scan/card_strips.dart';
import 'package:kenjis_card_collection/scan/ocr_page.dart';
import 'package:kenjis_card_collection/scan/ocr_service.dart';
import 'package:kenjis_card_collection/scan/scan_parser.dart';
import 'package:kenjis_card_collection/scan/scan_service.dart';

import '../helpers.dart';

/// Strips first, the whole photo only when they don't settle it.
void main() {
  const corners = [Offset(.1, .1), Offset(.9, .1), Offset(.9, .9), Offset(.1, .9)];
  final furret = testCard(id: 'swsh3-136', name: 'Furret', localId: '136');
  const name = OcrLine('Furret', 100, 100, 300, 150), number = OcrLine('136/189', 100, 1000, 200, 1020);
  const whole = OcrPage([name, number]);

  test('name and number agree: the whole photo is not read', () async {
    final ocr = _Ocr(strips: whole, whole: whole);
    final out = await ScanService(ocr, FakeCatalog([furret])).scan('p', corners: corners);
    expect(out.matches.single.card.ref.cardId, 'swsh3-136');
    expect(ocr.calls, ['strips']);
  });

  test('no number, or one that fits another card: the whole photo is read', () async {
    for (final strips in const [
      OcrPage([name]),
      OcrPage([name, OcrLine('135/189', 100, 1000, 200, 1020)]),
    ]) {
      final ocr = _Ocr(strips: strips, whole: whole);
      final cards = [furret, testCard(id: 'swsh3-135', name: 'Sentret', localId: '135')];
      final out = await ScanService(ocr, FakeCatalog(cards)).scan('p', corners: corners);
      expect(out.matches.first.card.ref.cardId, 'swsh3-136');
      expect(ocr.calls, ['strips', 'whole']);
    }
  });

  test('strips that fail, or no corners: the whole photo', () async {
    var ocr = _Ocr(strips: null, whole: whole);
    var out = await ScanService(ocr, FakeCatalog([furret])).scan('p', corners: corners);
    expect(out.matches, hasLength(1));
    ocr = _Ocr(strips: whole, whole: whole);
    out = await ScanService(ocr, FakeCatalog([furret])).scan('p');
    expect(out.matches, hasLength(1));
    expect(ocr.calls, ['whole']);
  });

  test('offline: says so without reading the photo again', () async {
    final ocr = _Ocr(strips: whole, whole: whole);
    final catalog = FakeCatalog([furret])..failWith = CatalogException('TCGdex unreachable');
    final out = await ScanService(ocr, catalog).scan('p', corners: corners);
    expect(out.matches, isEmpty);
    expect(out.lookupError, isNotNull);
    expect(ocr.calls, ['strips']);
  });

  test('a misread stage label is not part of the name', () {
    for (final label in ['STAGEl', 'STAGE1', 'BASIG', '日ASIG', 'STAGE|']) {
      final page = OcrPage([OcrLine('$label Furret', 100, 100, 300, 150), number]);
      expect(const ScanParser().parse(page).name, 'Furret', reason: label);
    }
  });

  test('strips: lines go back to their place in the photo', () {
    const card = Rect.fromLTWH(100, 200, 800, 1000);
    final s = CardStrips(card, const Size(1080, 1920));
    expect(s.top, const Rect.fromLTRB(36, 120, 964, 400));
    expect(s.bottom, const Rect.fromLTRB(36, 1020, 964, 1280));
    expect(s.size, const Size(928, 280 + 40 + 260));
    final page = s.inPhoto(const OcrPage([OcrLine('a', 10, 20, 30, 40), OcrLine('b', 10, 330, 30, 350)]));
    expect([for (final l in page.lines) l.top], [140, 1030]);
    expect(page.lines.first.left, 46);
    // A card at the photo's edge: never outside it.
    expect(CardStrips(card, const Size(900, 1210)).bottom, const Rect.fromLTRB(36, 1020, 900, 1210));
  });

  test('recorded cards are read in the same language with the lines between the strips gone', () {
    // The language is told from the share of kana, which fewer lines change.
    for (final f in Directory('test/fixtures/ocr').listSync().whereType<File>()) {
      final page = OcrPage.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
      final e = page.extent, h = e.bottom - e.top;
      final cut = OcrPage([
        for (final l in page.lines)
          if (l.centreY < e.top + h * .2 || l.centreY > e.top + h * .82) l,
      ]);
      final id = f.uri.pathSegments.last;
      final lang = id.startsWith('ja') ? CardLanguage.ja : CardLanguage.en;
      expect(const ScanParser().parse(cut).language, lang, reason: id);
    }
  });
}

class _Ocr implements OcrService {
  _Ocr({required this.strips, required this.whole});

  final OcrPage? strips;
  final OcrPage whole;
  final calls = <String>[];

  @override
  Future<OcrPage> read(String imagePath) async {
    calls.add('whole');
    return whole;
  }

  @override
  Future<OcrPage> readStrips(String imagePath, List<Offset> corners) async {
    calls.add('strips');
    return strips ?? (throw StateError('unreadable'));
  }

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> dispose() async {}
}
