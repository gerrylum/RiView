import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';

/// true when the browser's UA string identifies a phone (iPhone or Android phone). The sandbox (tools/sandbox.html)
/// says what its frame is in the address, `?device=headunit` or `?device=phone`: a head unit shown on an iPhone isn't
/// a phone
bool isPhoneUserAgent() {
  final device = Uri.base.queryParameters['device'];
  if (device != null) return device == 'phone';
  final ua = (globalContext.getProperty('navigator'.toJS) as JSObject)
      .getProperty('userAgent'.toJS)
      .toString();
  return ua.contains('iPhone') || (ua.contains('Android') && ua.contains('Mobile'));
}

/// ticks when the page says the safe area moved (the phone turned): iOS reports the turn after
/// the resize Flutter rebuilds on
final Listenable webSafeAreaChanged = () {
  final n = ValueNotifier(0);
  globalContext['riviewInsetsChanged'] = (() => n.value++).toJS;
  return n;
}();

/// the safe area index.html measures with env(safe-area-inset-*), or null on a page without it
EdgeInsets? webSafeArea() {
  if (!globalContext.has('riviewInsets')) return null;
  final v = [for (final n in globalContext.callMethod<JSArray<JSNumber>>('riviewInsets'.toJS).toDart) n.toDartDouble];
  if (v.length != 4 || v.any((x) => x.isNaN)) return null;
  return EdgeInsets.fromLTRB(v[3], v[0], v[1], v[2]);
}
