import 'dart:math' as math;

import '../catalog/card_catalog.dart';
import '../catalog/catalog_models.dart';
import '../catalog/card_number.dart';
import 'scan_parser.dart';

/// A catalog card with how well it fits the scan (higher is better).
class ScanMatch {
  const ScanMatch(this.card, this.score, this.reasons);

  final CatalogCard card;
  final double score;

  /// Why it scored, for the confirm sheet and logs (`number`, `set size`…).
  final List<String> reasons;
}

/// Turns [ScanClues] into ranked catalog cards. Lookups, strongest
/// first: Japanese set code + number → exact id; number + set size; name.
class CardMatcher {
  CardMatcher(this._catalog);

  final CardCatalog _catalog;

  /// Full cards fetched for ranking; the rest are dropped.
  static const maxDetails = 8;

  Future<List<ScanMatch>> match(ScanClues clues) async => (await lookUp(clues)).matches;

  /// A name read at least this alike to the catalog's settles which card it is
  /// when the number and the set (its code or size) fit too. `Pikachu` against
  /// `Pikachu ex` stays below it.
  static const sureName = 0.8;

  /// [match], plus the first failed request that was not a plain "no such
  /// card" (offline, HTTP 5xx): with no matches, that, not the card, is
  /// why nothing was found.
  ///
  /// The lookups run side by side: each is a round trip to TCGdex.
  /// The weaker ones are not waited for once a stronger one is [sure]: number,
  /// set and name all fit.
  Future<({List<ScanMatch> matches, CatalogException? error, bool sure})> lookUp(ScanClues clues) async {
    CatalogException? error;
    void failed(Object e) {
      if (e is CatalogException && e is! CatalogNotFound) error ??= e;
    }

    bool named(CardRef ref) => _nameScore(clues.name, ref.name) >= sureName;

    final lang = clues.language;
    // None of these throws: failures go to [failed].
    final finding = _bySetCode(clues, failed);
    final numbering = _byNumber(clues, failed);
    final naming = _byName(clues, failed);

    final direct = await finding;
    if (direct != null && named(direct.ref)) {
      return (matches: [_score(direct, clues, true)], error: null, sure: true);
    }

    final numbered = await numbering;
    final briefs = <CardBrief>[];
    final certain = clues.total == null ? const <CardBrief>[] : [for (final b in numbered) if (named(b.ref)) b];
    if (certain.isNotEmpty) {
      briefs.addAll(certain);
    } else {
      final byName = await naming;
      briefs
        ..addAll(numbered)
        // With a number, keep only name hits that share it; else take all.
        ..addAll(byName.where((b) => clues.number == null || sameNumber(b.ref.localId, clues.number!)));
      if (briefs.isEmpty) briefs.addAll(byName.take(maxDetails));
    }

    // Name similarity on briefs decides which ones get full details.
    final unique = <String, CardBrief>{
      for (final b in briefs)
        if (b.ref.cardId != direct?.ref.cardId) b.ref.cardId: b,
    };
    final ranked = unique.values.toList()
      ..sort((a, b) => _nameScore(clues.name, b.ref.name).compareTo(_nameScore(clues.name, a.ref.name)));
    final detailed = await Future.wait([
      for (final b in ranked.take(maxDetails - (direct == null ? 0 : 1))) _details(b.ref.cardId, lang, failed),
    ]);

    final matches = [
      if (direct != null) _score(direct, clues, true),
      for (final c in detailed.nonNulls) _score(c, clues, false),
    ]..sort((a, b) => b.score.compareTo(a.score));
    return (matches: matches, error: error, sure: certain.isNotEmpty && matches.isNotEmpty);
  }

  Future<CatalogCard?> _details(String cardId, CardLanguage lang, void Function(Object) failed) async {
    try {
      return await _catalog.card(cardId, lang);
    } catch (e) {
      failed(e);
      return null;
    }
  }

  Future<CatalogCard?> _bySetCode(ScanClues clues, void Function(Object) failed) async {
    final code = clues.setCode, number = clues.number;
    if (clues.language != CardLanguage.ja || code == null || number == null) return null;
    // TCGdex ids mix cases (SV4a, S8b, SV11B, SV2D): try as read, then
    // with the suffix letter in the other case.
    final last = code[code.length - 1];
    final flipped = code.substring(0, code.length - 1) +
        (last == last.toLowerCase() ? last.toUpperCase() : last.toLowerCase());
    for (final set in {code, flipped}) {
      final card = await _details('$set-${_pad3(number)}', clues.language, failed);
      if (card != null) return card;
    }
    return null;
  }

  Future<List<CardBrief>> _byNumber(ScanClues clues, void Function(Object) failed) async {
    final number = clues.number;
    if (number == null) return const [];
    try {
      final hits = await _catalog.findByNumber(_unpad(number), clues.total, clues.language);
      return [for (final b in hits) if (sameNumber(b.ref.localId, number) && !_isPocket(b.ref)) b];
    } catch (e) {
      failed(e);
      return const [];
    }
  }

  Future<List<CardBrief>> _byName(ScanClues clues, void Function(Object) failed) async {
    final name = clues.name;
    if (name == null || name.length < 2) return const [];
    try {
      final hits = await _searchName(name, clues.language);
      return [for (final b in hits) if (!_isPocket(b.ref)) b];
    } catch (e) {
      failed(e);
      return const [];
    }
  }

  ScanMatch _score(CatalogCard c, ScanClues clues, bool directHit) {
    var score = 0.0;
    final reasons = <String>[];
    if (directHit) {
      score += 4;
      reasons.add('set code');
    }
    if (clues.number != null && sameNumber(c.ref.localId, clues.number!)) {
      score += 3;
      reasons.add('number');
    }
    if (clues.total != null && c.setOfficialCount == clues.total) {
      score += 2;
      reasons.add('set size');
    }
    final n = _nameScore(clues.name, c.ref.name);
    if (n > 0.5) reasons.add('name');
    score += 4 * n;
    return ScanMatch(c, score, reasons);
  }

  /// Name search that survives one misread character: TCGdex matches
  /// substrings, so retry without the first or last character, then with the
  /// middle (`ロパラス` → `パラス`, `ビカチュウ` → `カチュウ`).
  Future<List<CardBrief>> _searchName(String name, CardLanguage lang) async {
    for (final q in nameQueries(name)) {
      final hits = await _catalog.search(q, lang);
      if (hits.isNotEmpty) return hits;
    }
    return const [];
  }

  /// Queries tried in order; the shortest is 3 characters (or 4 in Latin,
  /// where 3 letters match too much).
  static List<String> nameQueries(String name) {
    final n = name.trim();
    final min = RegExp(r'[A-Za-z]').hasMatch(n) ? 4 : 3;
    final out = <String>{n};
    if (n.length - 1 >= min) {
      out.add(n.substring(1));
      out.add(n.substring(0, n.length - 1));
    }
    if (n.length - 2 >= min) out.add(n.substring(1, n.length - 1));
    return out.toList();
  }

  /// TCG Pocket (the mobile game) cards share TCGdex but aren't physical.
  static bool _isPocket(CardRef r) => r.imageBase?.contains('/tcgp/') ?? false;

  static String _pad3(String n) => int.tryParse(n) == null ? n : n.padLeft(3, '0');
  static String _unpad(String n) {
    final i = int.tryParse(n);
    return i == null ? n : '$i';
  }
}

/// 0..1 similarity of an OCR'd name to a catalog name (1 = same letters).
double _nameScore(String? ocr, String name) {
  if (ocr == null || ocr.isEmpty) return 0;
  final a = _normal(ocr), b = _normal(name);
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  final d = _levenshtein(a, b);
  return math.max(0, 1 - d / math.max(a.length, b.length));
}

String _normal(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}\p{S}]', unicode: true), '');

int _levenshtein(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
    }
    prev = cur;
  }
  return prev[b.length];
}
