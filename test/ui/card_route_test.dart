import 'package:flutter_test/flutter_test.dart';
import 'package:kenjis_card_collection/ui/card_route.dart';

void main() {
  const whole = Duration(milliseconds: 450);

  test('slow first frames move it one frame at most, later ones by the clock', () {
    final s = SteadyStart(from: 0, to: 1, duration: whole);
    expect(s.x(0), 0);
    // User, 0.37.9: a first frame of 95 ms showed the card a fifth of the way.
    expect(s.x(0.095), closeTo(1 / 60 / 0.45, 1e-9));
    expect(s.x(0.095), closeTo(1 / 60 / 0.45, 1e-9), reason: 'asked again in the same frame');
    var t = 0.095;
    for (var i = 0; i < 4; i++) {
      s.x(t += 1 / 60);
    }
    final before = s.x(t);
    expect(s.x(t + 0.045), closeTo(before + 0.1, 1e-9));
  });

  test('ends exactly at its end, both ways', () {
    for (final (from, to) in [(0.0, 1.0), (1.0, 0.0), (0.4, 0.0)]) {
      final s = SteadyStart(from: from, to: to, duration: whole);
      var t = 0.0;
      while (!s.isDone(t)) {
        t += 1 / 60;
        expect(s.x(t), inInclusiveRange(0, 1));
        expect(t, lessThan(0.5));
      }
      expect(s.x(t), to);
      expect(t, closeTo(0.45 * (to - from).abs(), 0.02), reason: 'part of the way takes part of the time');
    }
  });

  test('nowhere to go: done at once', () {
    final s = SteadyStart(from: 1, to: 1, duration: whole);
    expect(s.isDone(0), isTrue);
    expect(s.x(0), 1);
  });
}
