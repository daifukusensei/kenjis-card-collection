/// Alphabetical order for every dropdown and menu of choices (user, 0.20.0):
/// case and accents of Latin letters aside, and runs of digits by their
/// value, so "Binder 2" comes before "Binder 10" and "9 pockets" before
/// "12 pockets". Japanese names sort by code point, which is kana order.
int compareNames(String a, String b) {
  final x = _fold(a), y = _fold(b);
  var i = 0, j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i), cy = y.codeUnitAt(j);
    if (_isDigit(cx) && _isDigit(cy)) {
      final si = i, sj = j;
      while (i < x.length && _isDigit(x.codeUnitAt(i))) {
        i++;
      }
      while (j < y.length && _isDigit(y.codeUnitAt(j))) {
        j++;
      }
      final byValue = BigInt.parse(x.substring(si, i)).compareTo(BigInt.parse(y.substring(sj, j)));
      if (byValue != 0) return byValue;
      continue;
    }
    if (cx != cy) return cx.compareTo(cy);
    i++;
    j++;
  }
  final byLength = (x.length - i).compareTo(y.length - j);
  // Same letters: a stable, case-sensitive tie-break so the order is total.
  return byLength != 0 ? byLength : a.compareTo(b);
}

/// [items] sorted by [name] with [compareNames]; a new list.
List<T> sortedByName<T>(Iterable<T> items, String Function(T) name) =>
    [...items]..sort((a, b) => compareNames(name(a), name(b)));

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
  'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

String _fold(String s) {
  final lower = s.toLowerCase();
  if (!lower.runes.any((r) => r > 0x7f)) return lower;
  return lower.split('').map((c) => _accents[c] ?? c).join();
}
