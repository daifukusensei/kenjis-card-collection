/// Collector numbers compared as printed and as listed: `001` == `1`,
/// letters case-insensitively (`tg01` == `TG01`).
bool sameNumber(String a, String b) {
  final ia = int.tryParse(a), ib = int.tryParse(b);
  if (ia != null && ib != null) return ia == ib;
  return a.toLowerCase() == b.toLowerCase();
}
