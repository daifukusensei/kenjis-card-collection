// ignore_for_file: avoid_print
// Live check of TCGdex pictures against the real site: listed ones, and files
// TCGdex has but does not list.
// Usage: dart run tool/check_tcgdex_images.dart [TCGdexJaCardId | en:id ...]
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:kenjis_card_collection/catalog/catalog_models.dart';
import 'package:kenjis_card_collection/catalog/tcgdex_catalog.dart';

Future<void> main(List<String> args) async {
  final client = http.Client();
  final catalog = TcgdexCatalog(client);
  final ids = args.isNotEmpty ? args : ['SV-P-001', 'S8b-001', 'SM8b-150', 'M2a-001', 'SV4a-045'];
  for (final arg in ids) {
    final lang = arg.startsWith('en:') ? CardLanguage.en : CardLanguage.ja;
    final id = arg.replaceFirst('en:', '');
    await Future<void>.delayed(const Duration(seconds: 1));
    final CatalogCard card;
    try {
      card = await catalog.card(id, lang);
    } catch (e) {
      print(jsonEncode({'id': id, 'error': '$e'}));
      continue;
    }
    final base = await catalog.findImageBase(card.ref);
    final file = base == null ? null : await client.head(Uri.parse('$base/high.webp'));
    print(jsonEncode({
      'id': id,
      'name': card.ref.name,
      'tcgdexListed': card.ref.imageBase != null,
      'tcgdexFile': file?.statusCode == 200 ? base : null,
    }));
  }
  client.close();
}
