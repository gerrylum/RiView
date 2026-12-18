// wake lock toggle via platform channel
// enables/disables FLAG_KEEP_SCREEN_ON on the native side

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// the web has no channel: the browser's Screen Wake Lock API instead
import 'wake_lock_stub.dart' if (dart.library.js_interop) 'wake_lock_web.dart';

const _channel = MethodChannel('org.dragonpilot.opview/wake_lock');

Future<void> setKeepScreenOn(bool enabled) async {
  if (kIsWeb) return setWebKeepScreenOn(enabled);
  try {
    await _channel.invokeMethod('setKeepScreenOn', enabled);
  } catch (_) {
    // best-effort — channel missing on web (MissingPluginException isn't a PlatformException)
  }
}
