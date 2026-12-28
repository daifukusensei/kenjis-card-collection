import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// TCGdex unreachable, as the card pages and Find's price sort last found it
/// (user, 0.21.1; Find 0.21.2): null
/// while it answers; once a page could not reach it, the number of
/// automatic tries since. Every card page shows the offline line at once
/// (it didn't reappear on each card swiped to), and the pages that couldn't
/// load (and a failed price sort) ask again on each try: every [retryEvery],
/// and when the app comes back to the front. The first real answer sets it
/// back to null.
class CatalogOffline extends Notifier<int?> {
  /// User, 0.21.2 (was 10 s).
  static const retryEvery = Duration(seconds: 5);

  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  @override
  int? build() {
    ref.onDispose(_stop);
    return null;
  }

  /// A page couldn't reach TCGdex.
  void failed() {
    if (state != null) return;
    state = 0;
    _timer = Timer.periodic(retryEvery, (_) => tryAgain());
    _lifecycle = AppLifecycleListener(onResume: tryAgain);
  }

  /// A page got TCGdex's answer.
  void answered() {
    if (state == null) return;
    _stop();
    state = null;
  }

  /// One automatic try now (the timer's and the return to the app's; tests).
  void tryAgain() {
    if (state != null) state = state! + 1;
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }
}

final catalogOfflineProvider = NotifierProvider<CatalogOffline, int?>(CatalogOffline.new);
