// wake lock toggle via platform channel
// enables/disables FLAG_KEEP_SCREEN_ON on the native side

import 'package:flutter/services.dart';

const _channel = MethodChannel('org.dragonpilot.opview/wake_lock');

Future<void> setKeepScreenOn(bool enabled) async {
  try {
    await _channel.invokeMethod('setKeepScreenOn', enabled);
  } catch (_) {
    // best-effort — channel missing on web (MissingPluginException isn't a PlatformException)
  }
}
