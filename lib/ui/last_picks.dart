import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the last Add, and the last Move or copy, went from and to: the next
/// one starts there (user, 0.45.0). Forgotten when Find or Scan
/// closes, or the collection is left ([reset] in those screens' dispose).
/// Only what was carried out counts, not a cancelled dialog. The dialogs drop
/// a pick that doesn't fit the card (gone, or To the same as From).
class LastPicks {
  /// Add's To. Its own: moving cards out to Trades doesn't send new ones there.
  int? addTo;

  /// Move or copy's From, To and switch.
  int? moveFrom, moveTo;
  bool copy = false;

  void moved({required int from, required int to, required bool copy}) {
    moveFrom = from;
    moveTo = to;
    this.copy = copy;
  }

  void reset() {
    addTo = moveFrom = moveTo = null;
    copy = false;
  }
}

/// Read when a dialog opens; nothing redraws for it.
final lastPicksProvider = Provider<LastPicks>((ref) => LastPicks());
