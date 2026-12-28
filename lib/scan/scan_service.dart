import 'dart:ui' show Offset;

import '../catalog/card_catalog.dart';
import 'card_matcher.dart';
import 'ocr_page.dart';
import 'ocr_service.dart';
import 'scan_parser.dart';

/// Result of scanning one photo.
class ScanOutcome {
  const ScanOutcome(this.imagePath, this.page, this.clues, this.matches, {this.lookupError});

  final String imagePath;
  final OcrPage page;
  final ScanClues clues;

  /// Best first; empty when nothing matched.
  final List<ScanMatch> matches;

  /// Why the card database could not be asked (offline, HTTP 5xx); with no
  /// [matches] the screen says so instead of "Couldn't identify".
  final CatalogException? lookupError;
}

/// Photo → OCR → clues → ranked catalog matches.
class ScanService {
  ScanService(this._ocr, CardCatalog catalog) : _matcher = CardMatcher(catalog);

  final OcrService _ocr;
  final CardMatcher _matcher;
  static const _parser = ScanParser();

  /// Loads the text model ahead of the first photo; a failure shows at the scan.
  Future<void> warmUp() async {
    try {
      await _ocr.warmUp();
    } catch (_) {}
  }

  /// With [corners] (the camera's card frame) only the card's name and number
  /// are read at first, and that answer stands only if they agree on a card;
  /// else the whole photo is read.
  Future<ScanOutcome> scan(String imagePath, {List<Offset>? corners}) async {
    final watch = Stopwatch()..start();
    if (corners != null) {
      final quick = await _quick(imagePath, corners);
      if (quick != null) {
        _log('strips', watch);
        return quick;
      }
    }
    final page = await _ocr.read(imagePath);
    final outcome = await _lookUp(imagePath, page, _parser.parse(page));
    _log(corners == null ? 'whole photo' : 'strips, then whole photo', watch);
    return outcome;
  }

  Future<ScanOutcome?> _quick(String imagePath, List<Offset> corners) async {
    final OcrPage page;
    try {
      page = await _ocr.readStrips(imagePath, corners);
    } catch (_) {
      return null;
    }
    final clues = _parser.parse(page);
    if (clues.number == null || clues.name == null) return null;
    final r = await _matcher.lookUp(clues);
    // Offline, reading more doesn't help.
    final offline = r.matches.isEmpty && r.error != null;
    if (!r.sure && !offline) return null;
    return ScanOutcome(imagePath, page, clues, r.matches, lookupError: r.error);
  }

  /// Release too: `adb logcat` shows where a slow scan's time went.
  static void _log(String read, Stopwatch watch) {
    // ignore: avoid_print
    print('CardTracker scan: $read, read and looked up in ${watch.elapsedMilliseconds} ms');
  }

  /// The catalog lookup of [earlier] again, without reading the photo again
  /// ("Look up again" after a failed connection).
  Future<ScanOutcome> lookUpAgain(ScanOutcome earlier) => _lookUp(earlier.imagePath, earlier.page, earlier.clues);

  Future<ScanOutcome> _lookUp(String imagePath, OcrPage page, ScanClues clues) async {
    if (clues.isEmpty) return ScanOutcome(imagePath, page, clues, const []);
    final r = await _matcher.lookUp(clues);
    return ScanOutcome(imagePath, page, clues, r.matches, lookupError: r.error);
  }
}
