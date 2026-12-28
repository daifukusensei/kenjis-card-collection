import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/catalog/card_number.dart';

void main() {
  test('sameNumber ignores leading zeros and case', () {
    expect(sameNumber('001', '1'), isTrue);
    expect(sameNumber('045', '046'), isFalse);
    expect(sameNumber('tg01', 'TG01'), isTrue);
  });
}
