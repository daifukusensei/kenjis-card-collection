import '../catalog/catalog_models.dart';
import 'ocr_page.dart';

/// What could be read off a card photo. Every field is optional: OCR misses
/// things, and the matcher uses whatever is there.
class ScanClues {
  const ScanClues({
    required this.language,
    this.number,
    this.total,
    this.setCode,
    this.name,
  });

  final CardLanguage language;

  /// Collector number as printed (`025`, `TG05`).
  final String? number;

  /// Printed set size (`198` of `025/198`), when numeric.
  final int? total;

  /// Japanese set code printed at the bottom (`SV4a`, `S8b`).
  final String? setCode;

  /// Card name from the top of the card, cleaned of HP/stage words.
  final String? name;

  bool get isEmpty => number == null && name == null;

  @override
  String toString() =>
      'ScanClues(${language.name}, number: $number, total: $total, set: $setCode, name: $name)';
}

/// Reads [ScanClues] from OCR text. Pure Dart, tested with recorded pages.
class ScanParser {
  const ScanParser();

  /// `025/198`, `25 / 198`. No look-behind: OCR glues the regulation mark
  /// or set text onto the number (`世0136/189`, `MEWn025/165`), and scanning
  /// from the left finds the last 1–3 digits before the slash anyway.
  /// Digits plus OCR look-alikes (`4/I02`, `o45/190`); fixed in [_digits].
  static final _numberRe = RegExp(r'([0-9OoIl|]{1,3})\s*/\s*([0-9OoIl|]{2,3})(?![0-9])');

  /// Gallery subsets print the prefix on both sides: `TG05/TG30`, `GG01/GG70`.
  static final _prefixedRe = RegExp(r'([A-Z]{1,2})(\d{1,3})\s*/\s*\1(\d{2,3})(?!\d)');

  /// Japanese set codes: S8b, SV4a, SM12a, M2a, SV-P, S-P, SM-P.
  /// No look-behind: the regulation mark is often glued on (`GSv4a`).
  /// Case-insensitive: OCR reads `Sv4a`; the matcher tries both cases.
  static final _setCodeRe = RegExp(
    r'((?:SV|SM|S|M)(?:\d{1,2}[a-zA-Z]?|-P))(?![0-9A-Za-z])',
    caseSensitive: false,
  );

  static final _japaneseRe = RegExp(r'[぀-ヿ一-鿿]');
  static final _latinRe = RegExp(r'[A-Za-z]');

  /// Japanese if at least this share of letters is kana/kanji. The Japanese
  /// model invents a few kana on English cards (明, ヶ, 回), so a count alone
  /// misfired; real Japanese cards are well above 0.4.
  static const japaneseShare = 0.2;

  /// Words around the name that are not part of it.
  static final _noiseRe = RegExp(
    r'\b(BASIC|STAGE\s*[12]|Stage\s*[12]|Evolves from.*|HP\s*\d+|\d+\s*HP|V?STAR|VMAX)\b|'
    r'たね|[12１２]\s*進化|進化|ＨＰ\s*\d+|HP\d+',
  );

  ScanClues parse(OcrPage page) {
    final all = page.lines.map((l) => l.text).join('\n');
    final jaChars = _japaneseRe.allMatches(all).length;
    final latin = _latinRe.allMatches(all).length;
    final japanese = jaChars >= 3 && jaChars >= japaneseShare * (jaChars + latin);
    final language = japanese ? CardLanguage.ja : CardLanguage.en;
    final extent = page.extent;
    final height = extent.bottom - extent.top;

    String? number;
    int? total;
    double bestY = double.negativeInfinity;
    for (final line in page.lines) {
      // The collector number is at the bottom of the card: prefer the lowest.
      if (line.centreY <= bestY) continue;
      final p = _prefixedRe.firstMatch(line.text);
      final m = p == null ? _numberRe.firstMatch(line.text) : null;
      if (p != null) {
        bestY = line.centreY;
        number = '${p.group(1)}${p.group(2)}';
        total = int.parse(p.group(3)!);
      } else if (m != null) {
        final n = _digits(m.group(1)!), t = _digits(m.group(2)!);
        // At least one real digit, or it's a word like "Il/lo".
        if (!RegExp(r'\d').hasMatch(m.group(0)!)) continue;
        bestY = line.centreY;
        number = n;
        total = int.parse(t);
      }
    }

    String? setCode;
    if (language == CardLanguage.ja) {
      for (final line in page.lines) {
        if (line.centreY < extent.top + height * 0.7) continue;
        final m = _setCodeRe.firstMatch(line.text);
        if (m != null) {
          final code = m.group(1)!;
          // Upper-case prefix (SV, S, SM, M); the rest as read.
          final prefix = RegExp(r'^(sv|sm|s|m)', caseSensitive: false).stringMatch(code)!;
          setCode = prefix.toUpperCase() + code.substring(prefix.length);
        }
      }
    }

    return ScanClues(
      language: language,
      number: number,
      total: total,
      setCode: setCode,
      name: _name(page, extent.top, height, language),
    );
  }

  /// `BASIC`/`STAGE` with letters cut off by blur or the card edge, or misread
  /// (`BASIG`, `STAGEl`, `日ASIG`; 0.49.0).
  static final _clippedLabelRe = RegExp(r'^[^A-Za-z]?(B?A?SI[CG]|B?ASI|STAG|S?TAGE[LlI|]?)$');

  static String _digits(String s) =>
      s.replaceAll(RegExp('[Oo]'), '0').replaceAll(RegExp(r'[Il|]'), '1');

  /// The tallest line in the top fifth, cleaned. Card names are the largest
  /// text up there; stage and HP labels are removed.
  String? _name(OcrPage page, double top, double height, CardLanguage lang) {
    final candidates = page.lines.where((l) => l.centreY <= top + height * 0.2).toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    for (final l in candidates) {
      final cleaned = l.text
          .replaceAll(_noiseRe, ' ')
          // Words with digits are HP or OCR junk (`w.51`, `の130(G`); words
          // with brackets and clipped stage labels (`ASIC`, `TAGE`) too.
          .split(RegExp(r'\s+'))
          .where((w) => !RegExp(r'\d|[()]').hasMatch(w))
          .where((w) => !_clippedLabelRe.hasMatch(w))
          .join(' ')
          // Brackets and stray punctuation at the ends (`「Pikachu`, `) Furret`).
          .replaceAll(RegExp(r'^[^\p{L}]+|[^\p{L}.!?]+$', unicode: true), '')
          .trim();
      final letters = lang == CardLanguage.ja
          ? RegExp(r'[぀-ヿ一-鿿A-Za-z]').allMatches(cleaned).length
          : RegExp(r'[A-Za-z]').allMatches(cleaned).length;
      if (letters >= 2) return cleaned;
    }
    return null;
  }
}
