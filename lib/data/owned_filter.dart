import 'models.dart';

/// Owned cards matching [query]: every word must appear in the card's name,
/// set name or number ("25", "25/165"), case ignored. Pure, so host-tested.
/// An empty query matches nothing (the search screen shows a hint instead).
List<OwnedCard> filterOwned(List<OwnedCard> cards, String query) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    for (final c in cards)
      if (_matches(c, words)) c,
  ];
}

bool _matches(OwnedCard c, List<String> words) {
  final hay = '${c.ref.name} ${c.setName}'.toLowerCase();
  final number = c.numberLabel.toLowerCase();
  return words.every(
    (w) =>
        hay.contains(w) ||
        number == w ||
        number.startsWith('$w/') ||
        c.ref.localId.toLowerCase() == w,
  );
}
