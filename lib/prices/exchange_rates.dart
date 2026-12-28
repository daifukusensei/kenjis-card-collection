import 'package:http/http.dart' as http;

import 'price_models.dart';

/// Where EUR exchange rates come from.
abstract interface class ExchangeRateSource {
  Future<FxRates> latest();
}

/// The European Central Bank's daily reference rates: free, no key, EUR-based,
/// published on working days around 16:00 CET.
class EcbRates implements ExchangeRateSource {
  EcbRates(this._client, {this.url = defaultUrl});

  static const defaultUrl = 'https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml';

  final http.Client _client;
  final String url;

  @override
  Future<FxRates> latest() async {
    final http.Response res;
    try {
      res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    } catch (e) {
      throw FxException('Exchange rates unreachable: $e');
    }
    if (res.statusCode != 200) {
      throw FxException('Exchange rates: HTTP ${res.statusCode}');
    }
    return parseEcbXml(res.body);
  }
}

class FxException implements Exception {
  FxException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _time = RegExp(r"""<Cube\s+time=['"](\d{4}-\d{2}-\d{2})['"]""");
final _rate = RegExp(r"""<Cube\s+currency=['"]([A-Z]{3})['"]\s+rate=['"]([\d.]+)['"]""");

/// Parses the ECB feed. The format is fixed and small, so a regex is enough
/// (no XML dependency).
FxRates parseEcbXml(String xml) {
  final day = _time.firstMatch(xml)?.group(1);
  final rates = {
    for (final m in _rate.allMatches(xml)) m.group(1)!: double.parse(m.group(2)!),
  };
  if (day == null || rates.isEmpty) {
    throw FxException('Exchange rates: unexpected answer');
  }
  return FxRates(parseDay(day), rates);
}
