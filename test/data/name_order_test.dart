import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/data/name_order.dart';

void main() {
  List<String> sorted(List<String> names) => sortedByName(names, (s) => s);

  test('case-insensitive, accents aside', () {
    expect(sorted(['binder', 'Album', 'Écrin', 'deck']), ['Album', 'binder', 'deck', 'Écrin']);
  });

  test('numbers by value', () {
    expect(sorted(['Binder 10', 'Binder 2', 'Binder 1']), ['Binder 1', 'Binder 2', 'Binder 10']);
    expect(sorted(['12 pockets (3×4)', '9 pockets (3×3)']), ['9 pockets (3×3)', '12 pockets (3×4)']);
  });

  test('a prefix first; same letters in another case have a fixed order', () {
    expect(sorted(['Holo rares', 'Holo']), ['Holo', 'Holo rares']);
    expect(compareNames('a', 'A'), isNot(0));
    expect(compareNames('a', 'A'), -compareNames('A', 'a'));
  });

  test('variant labels', () {
    expect(
      sorted(['Normal', 'Holo', 'Reverse holo', '1st edition', 'W promo stamp']),
      ['1st edition', 'Holo', 'Normal', 'Reverse holo', 'W promo stamp'],
    );
  });
}
