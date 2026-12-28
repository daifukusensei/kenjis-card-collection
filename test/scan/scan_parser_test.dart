import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/scan/ocr_page.dart';
import 'package:kenjis_card_collection/scan/scan_parser.dart';

import '../helpers.dart';

/// OCR pages recorded with ML Kit (Japanese script model) on the emulator
/// from photo-like renders of real cards (2026-12-06). File name is
/// `<lang>_<TCGdex id>`.
ScanClues parseFixture(String name) => const ScanParser().parse(
  OcrPage.fromJson(jsonDecode(fixture('ocr/$name.json')) as Map<String, dynamic>),
);

void main() {
  const en = CardLanguage.en, ja = CardLanguage.ja;
  // name, language, number, total, set code, card name (null = don't care)
  final cases = <(String, CardLanguage, String?, int?, String?, String?)>[
    ('en_swsh3-136', en, '136', 189, null, 'Furret'),
    ('en_sv03.5-025', en, '025', 165, null, 'Pikachu'),
    ('en_hgss1-21', en, '21', 123, null, 'Furret'),
    ('en_sm115-7', en, '7', 68, null, 'Charmander'),
    ('en_base1-4', en, '4', 102, null, 'Charizard'),
    ('en_dp2-21', en, null, null, null, 'Bastiodon'), // number not read by OCR
    ('ja_SV4a-045', ja, '045', 190, 'SV4a', 'ウミトリオ'),
    ('ja_SV2a-025', ja, '025', 165, null, 'ピカチュウ'),
    ('ja_S12a-001', ja, '001', 172, 'S12a', 'パラス'),
    ('ja_S8b-001', ja, '001', 184, null, 'ビードル'),
    ('ja_M2a-001', ja, '001', 193, null, 'ヒビキのカイロス'),
  ];
  for (final (file, lang, number, total, set, name) in cases) {
    test(file, () {
      final c = parseFixture(file);
      expect(c.language, lang, reason: '$c');
      expect(c.number, number, reason: '$c');
      expect(c.total, total, reason: '$c');
      if (set != null) expect(c.setCode, set, reason: '$c');
      if (name != null) expect(c.name, name, reason: '$c');
    });
  }

  group('synthetic', () {
    OcrPage page(List<String> lines) => OcrPage([
      for (var i = 0; i < lines.length; i++) OcrLine(lines[i], 0, i * 100.0, 500, i * 100.0 + 40),
    ]);

    test('trainer gallery numbers keep their prefix', () {
      final c = const ScanParser().parse(page(['Pikachu', 'text', 'TG05/TG30']));
      expect(c.number, 'TG05');
      expect(c.total, 30);
    });

    test('letters glued before the number are ignored', () {
      final c = const ScanParser().parse(page(['Mew', 'text', 'MEWn025/165 ●']));
      expect(c.number, '025');
      expect(c.total, 165);
    });

    test('clipped stage labels and bracket junk are not part of the name', () {
      expect(const ScanParser().parse(page(['ASIC Charmander', 'x', 'y', 'z', 'w'])).name, 'Charmander');
      expect(const ScanParser().parse(page(['TAGE L) Furret', 'x', 'y', 'z', 'w'])).name, 'Furret');
    });

    test('nothing readable gives empty clues', () {
      expect(const ScanParser().parse(page(['', '42'])).isEmpty, isTrue);
    });
  });
}
