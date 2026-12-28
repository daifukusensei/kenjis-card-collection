import 'dart:convert';

import 'package:http/http.dart' as http;

import 'card_catalog.dart';
import 'catalog_models.dart';

/// [CardCatalog] over the TCGdex REST API v2 (free, no key).
/// Docs: https://tcgdex.dev
class TcgdexCatalog implements CardCatalog {
  TcgdexCatalog(
    this._client, {
    this.baseUrl = 'https://api.tcgdex.net/v2',
    this.retryDelays = const [Duration(milliseconds: 600), Duration(seconds: 2)],
  });

  final http.Client _client;
  final String baseUrl;

  /// Waits before each retry. TCGdex answers HTTP 503 now and then
  /// (seen 2026-12-06 on host and emulator; the same URL worked right after).
  final List<Duration> retryDelays;

  /// Upper bound on [findByNumber] hits (a set number with the set size
  /// matches a handful). Name search has none: a cap of 100 hid 146 of the
  /// 246 English Pikachus, oldest sets first (user, 0.16.0). A one-letter
  /// search lists ~14,700 cards, ~2 MB, acceptable on demand.
  static const maxResults = 100;

  @override
  Future<List<CardBrief>> search(String query, CardLanguage language) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final uri = Uri.parse('$baseUrl/${language.name}/cards').replace(
      queryParameters: {'name': q},
    );
    final list = await _getJson(uri) as List<dynamic>;
    return [
      for (final j in list) CardBrief.fromTcgdex(j as Map<String, dynamic>, language),
    ];
  }

  @override
  Future<CatalogCard> card(String cardId, CardLanguage language) async {
    final uri = Uri.parse(
      '$baseUrl/${language.name}/cards/${Uri.encodeComponent(cardId)}',
    );
    final j = await _getJson(uri) as Map<String, dynamic>;
    return CatalogCard.fromTcgdex(j, language);
  }

  /// Series of each set asked for (`ja:SM10` → `SM`), part of asset URLs.
  final _series = <String, String>{};

  @override
  Future<String?> findImageBase(CardRef ref) async {
    try {
      final listed = (await card(ref.cardId, ref.language)).ref.imageBase;
      if (listed != null) return listed;
      final lang = ref.language.name;
      final set = ref.effectiveSetId;
      final series = _series['$lang:$set'] ??= await _seriesOf(lang, set);
      // Never for the Japanese MEGA series: M1S's unlisted files are numbered
      // Pokémon first, so from 057 on they show another card (user, 0.8.2).
      // New M sets could do the same: no picture is better than a wrong one.
      if (ref.language == CardLanguage.ja && series == 'M') return null;
      return unlistedImageBase(ref, series);
    } on CatalogNotFound {
      return null;
    }
  }

  @override
  Future<SetInfo> setInfo(String setId, CardLanguage language) async => SetInfo.fromTcgdex(
    await _getJson(Uri.parse('$baseUrl/${language.name}/sets/${Uri.encodeComponent(setId)}')) as Map<String, dynamic>,
  );

  Future<String> _seriesOf(String lang, String set) async {
    final j = await _getJson(Uri.parse('$baseUrl/$lang/sets/${Uri.encodeComponent(set)}'));
    return ((j as Map<String, dynamic>)['serie'] as Map<String, dynamic>)['id'] as String;
  }

  @override
  Future<List<CardBrief>> findByNumber(
    String number,
    int? total,
    CardLanguage language,
  ) async {
    final uri = Uri.parse('$baseUrl/${language.name}/cards').replace(
      queryParameters: {
        'localId': number,
        'set.cardCount.official': ?total?.toString(),
        'pagination:itemsPerPage': '$maxResults',
      },
    );
    final list = await _getJson(uri) as List<dynamic>;
    return [
      for (final j in list)
        CardBrief.fromTcgdex(j as Map<String, dynamic>, language),
    ];
  }

  /// Fetched once per language and run: new sets come out a few times a year.
  final _releaseOrder = <CardLanguage, Future<List<String>>>{};

  @override
  Future<List<String>> setsByRelease(CardLanguage language) {
    final cached = _releaseOrder[language];
    if (cached != null) return cached;
    final uri = Uri.parse('$baseUrl/${language.name}/sets').replace(
      queryParameters: {'sort:field': 'releaseDate', 'sort:order': 'DESC'},
    );
    final order = _getJson(uri).then(
      (list) => [for (final j in list as List<dynamic>) (j as Map<String, dynamic>)['id'] as String],
    );
    _releaseOrder[language] = order;
    // A failure is not kept: the next sort asks again.
    order.catchError((Object _) {
      _releaseOrder.remove(language);
      return const <String>[];
    }).ignore();
    return order;
  }

  Future<Object?> _getJson(Uri uri) async {
    http.Response? res;
    Object? error;
    for (var attempt = 0; ; attempt++) {
      try {
        res = await _client.get(uri).timeout(const Duration(seconds: 20));
        error = null;
        if (res.statusCode < 500) break;
      } catch (e) {
        error = e;
      }
      if (attempt >= retryDelays.length) break;
      await Future<void>.delayed(retryDelays[attempt]);
    }
    if (error != null || res == null) {
      throw CatalogException('TCGdex unreachable: $error');
    }
    if (res.statusCode == 404) {
      throw CatalogNotFound('TCGdex: not found ($uri)');
    }
    if (res.statusCode != 200) {
      throw CatalogException('TCGdex: HTTP ${res.statusCode} for $uri');
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }
}

/// Where TCGdex keeps the image of a card it lists without one:
/// the files of many sets (SM10, S6K, English ME promos…) are on its asset
/// server although the API says `image: null`.
///
/// Gallery subsets are stored with their parent set, under their own numbers:
/// `swsh12.5gg-GG45` → `swsh12.5/GG45`. Only for numbers that keep the
/// subset's prefix: `cel25cc-CC004` is at neither, and dropping the prefix
/// gives a different card (`cel25/4`).
String unlistedImageBase(CardRef ref, String series) {
  var set = ref.effectiveSetId;
  final subset = RegExp(r'^(.*\d)(gg|tg|sv)$').firstMatch(set);
  if (subset != null && ref.localId.toLowerCase().startsWith(subset[2]!)) set = subset[1]!;
  return 'https://assets.tcgdex.net/${ref.language.name}/$series/$set/${Uri.encodeComponent(ref.localId)}';
}
