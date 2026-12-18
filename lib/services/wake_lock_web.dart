import 'dart:js_interop';
import 'dart:js_interop_unsafe';

bool _enabled = false;
JSObject? _sentinel;
bool _listening = false;

/// the Screen Wake Lock API: needs a secure context; best-effort like the channel
Future<void> setWebKeepScreenOn(bool enabled) async {
  _enabled = enabled;
  if (!_listening) {
    _listening = true;
    // iOS drops the lock whenever the page is hidden: take it again on return
    (globalContext['document'] as JSObject).callMethod('addEventListener'.toJS, 'visibilitychange'.toJS, ((JSAny _) {
      if (_enabled) _request();
    }).toJS);
  }
  if (enabled) return _request();
  final s = _sentinel;
  _sentinel = null;
  try {
    s?.callMethod('release'.toJS);
  } catch (_) {}
}

Future<void> _request() async {
  try {
    final doc = globalContext['document'] as JSObject;
    if ((doc['visibilityState'] as JSString?)?.toDart != 'visible') return;
    if (_sentinel != null && (_sentinel!['released'] as JSBoolean?)?.toDart != true) return;  // still held
    final wl = (globalContext['navigator'] as JSObject)['wakeLock'] as JSObject?;
    if (wl == null) return;
    final s = await wl.callMethod<JSPromise<JSObject>>('request'.toJS, 'screen'.toJS).toDart;
    if (_enabled) {
      _sentinel = s;
    } else {
      s.callMethod('release'.toJS);  // turned off while the request was pending
    }
  } catch (_) {}
}
