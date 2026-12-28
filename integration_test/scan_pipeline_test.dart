// On-device run of the whole scan pipeline (ML Kit OCR → parser → TCGdex)
// over photos served from the PC. Prints one RESULT line per photo; OCR text
// is printed by MlKitOcrService (fixtures for host tests).
//
//   (cd <photos> && python3 -m http.server 8099 --bind 127.0.0.1) &
//   adb reverse tcp:8099 tcp:8099
//   flutter test integration_test/scan_pipeline_test.dart -d <device> \
//     --dart-define=PHOTOS=en_swsh3-136.jpg,ja_SV4a-045.jpg
// FRAME=left,top,right,bottom (fractions of the photo) scans as from the
// camera, name and number first; without it as from the gallery.
// File names are [dir/]<lang>_<expected TCGdex id>.jpg.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:kenjis_card_collection/catalog/tcgdex_catalog.dart';
import 'package:kenjis_card_collection/scan/ocr_service.dart';
import 'package:kenjis_card_collection/scan/scan_service.dart';

const photos = String.fromEnvironment('PHOTOS');
const server = String.fromEnvironment('PHOTO_SERVER', defaultValue: 'http://127.0.0.1:8099');
const frame = String.fromEnvironment('FRAME');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('scan pipeline over served photos', (tester) async {
    final client = http.Client();
    final ocr = MlKitOcrService();
    final scanner = ScanService(ocr, TcgdexCatalog(client));
    final f = [for (final s in frame.split(',')) ?double.tryParse(s)];
    final corners = f.length == 4 ? [Offset(f[0], f[1]), Offset(f[2], f[1]), Offset(f[2], f[3]), Offset(f[0], f[3])] : null;
    await scanner.warmUp();
    final dir = await Directory.systemTemp.createTemp('scan');
    var hits = 0, total = 0;
    for (final name in photos.split(',').where((s) => s.isNotEmpty)) {
      final res = await client.get(Uri.parse('$server/$name'));
      final base = name.split('/').last;
      final file = File('${dir.path}/$base')..writeAsBytesSync(res.bodyBytes);
      final expected = base.substring(3, base.lastIndexOf('.'));
      final sw = Stopwatch()..start();
      final out = await scanner.scan(file.path, corners: corners);
      final top = out.matches.isEmpty ? null : out.matches.first;
      total++;
      if (top?.card.ref.cardId == expected) hits++;
      // ignore: avoid_print
      print('RESULT ${jsonEncode({
        'photo': name,
        'expected': expected,
        'top': top?.card.ref.cardId,
        'ok': top?.card.ref.cardId == expected,
        'rank': out.matches.indexWhere((m) => m.card.ref.cardId == expected),
        'candidates': out.matches.length,
        'clues': '${out.clues}',
        'ms': sw.elapsedMilliseconds,
      })}');
    }
    // ignore: avoid_print
    print('SUMMARY $hits/$total');
    await ocr.dispose();
    client.close();
  });
}
