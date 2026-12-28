import 'card_number.dart';
import 'card_catalog.dart';
import 'catalog_models.dart';

/// What the search box was understood as.
sealed class SearchQuery {
  const SearchQuery();

  /// `swsh3-136`, `SV4a-045`, `sv03.5-025` → [CardIdQuery];
  /// `SV4a 045`, `swsh3 #136` → [SetNumberQuery];
  /// `136/189` → [NumberQuery]; anything else → [NameQuery].
  factory SearchQuery.parse(String text) {
    final t = text.trim();
    final id = RegExp(r'^([A-Za-z][A-Za-z0-9.]*(?:-[A-Za-z])?)-([A-Za-z]{0,2}\d{1,3}[a-z]?)$').firstMatch(t);
    // Promo sets have no digit (SV-P-001); a miss falls back to a name search.
    if (id != null) {
      return SetNumberQuery(id.group(1)!, id.group(2)!);
    }
    final setNumber = RegExp(r'^(\S*\d\S*)\s+#?([A-Za-z]{0,2}\d{1,3})$').firstMatch(t);
    if (setNumber != null) return SetNumberQuery(setNumber.group(1)!, setNumber.group(2)!);
    final number = RegExp(r'^#?(\d{1,3})\s*/\s*(\d{2,3})$').firstMatch(t);
    if (number != null) return NumberQuery(number.group(1)!, int.parse(number.group(2)!));
    return NameQuery(t);
  }
}

class NameQuery extends SearchQuery {
  const NameQuery(this.name);
  final String name;
}

/// A set id/code and a collector number.
class SetNumberQuery extends SearchQuery {
  const SetNumberQuery(this.set, this.number);
  final String set;
  final String number;

  /// TCGdex ids to try: as typed, then the usual casing (EN ids are lower
  /// case `swsh3`; JA ones `SV4a`, `S8b`), numbers as typed, padded to 3
  /// and unpadded.
  List<String> candidateIds() {
    final sets = <String>{set, set.toLowerCase()};
    final m = RegExp(r'^([A-Za-z]+)(.*)$').firstMatch(set);
    if (m != null) {
      final rest = m.group(2)!;
      sets.add(m.group(1)!.toUpperCase() + rest);
      if (rest.isNotEmpty) {
        final last = rest[rest.length - 1];
        sets.add(m.group(1)!.toUpperCase() + rest.substring(0, rest.length - 1) + last.toLowerCase());
        sets.add(m.group(1)!.toUpperCase() + rest.substring(0, rest.length - 1) + last.toUpperCase());
      }
    }
    final n = int.tryParse(number);
    final numbers = <String>{number, if (n != null) '$n', if (n != null) '$n'.padLeft(3, '0')};
    return [for (final s in sets) for (final x in numbers) '$s-$x'];
  }
}

/// `136/189`: collector number and printed set size.
class NumberQuery extends SearchQuery {
  const NumberQuery(this.number, this.total);
  final String number;
  final int total;
}

/// Runs a [SearchQuery] against the catalog. Not used since 0.6.2: the search
/// screen searches names only; kept for a later return of
/// set + number search, run on Enter only.
class CardSearch {
  CardSearch(this._catalog);

  final CardCatalog _catalog;

  Future<List<CardBrief>> run(String text, CardLanguage language) async {
    switch (SearchQuery.parse(text)) {
      case NameQuery(:final name):
        return _catalog.search(name, language);
      case NumberQuery(:final number, :final total):
        final hits = await _catalog.findByNumber(number, total, language);
        // TCGdex matches substrings: 25 also finds 125 and 250.
        return hits.where((b) => sameNumber(b.ref.localId, number)).toList();
      case final SetNumberQuery q:
        for (final id in q.candidateIds()) {
          try {
            final card = await _catalog.card(id, language);
            return [CardBrief(card.ref)];
          } catch (_) {
            // Try the next spelling.
          }
        }
        // Not an id after all (e.g. "Mewtwo 2"): search the text as a name.
        return _catalog.search(text.trim(), language);
    }
  }
}
