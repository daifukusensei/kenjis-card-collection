import 'package:flutter/services.dart';

const _channel = MethodChannel('SystemBarsChannel');

/// Hides Android's status and navigation bars, or shows them again, fading
/// them over [fade] where they are (`SystemBarsChannel.kt`). Before Android
/// 11, and in host tests, with Android's own animation.
Future<void> showSystemBars(bool shown, {required Duration fade}) async {
  try {
    if (await _channel.invokeMethod<bool>('fade', {'show': shown, 'ms': fade.inMilliseconds}) ?? false) return;
  } on MissingPluginException {
    // Host tests.
  }
  await SystemChrome.setEnabledSystemUIMode(shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
}
