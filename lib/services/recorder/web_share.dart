import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'web_clip_store_web.dart';

/// the iPhone share sheet for a stored clip's video, named [name] (falls back to a download):
/// true if shared or downloaded, null if the user closed the sheet, false if the clip is missing
Future<bool?> shareWebClip(String videoPath, String name) async {
  final blob = await WebClipStore.instance.videoBlob(videoPath);
  if (blob == null) return false;
  final file = (globalContext['File'] as JSFunction)
      .callAsConstructor<JSObject>([blob].toJS, name.toJS, JSObject()..['type'] = 'video/mp4'.toJS);
  final data = JSObject()..['files'] = [file].toJS;
  final nav = globalContext['navigator'] as JSObject;
  if (nav.has('canShare') && nav.callMethod<JSBoolean>('canShare'.toJS, data).toDart) {
    // then() rather than toDart, so the rejection's name reads the same under dart2js and dart2wasm
    final done = Completer<String?>();
    nav.callMethod<JSObject>('share'.toJS, data).callMethod('then'.toJS,
        ((JSAny? _) => done.complete(null)).toJS,
        ((JSAny? e) => done.complete(e.isA<JSObject>() ? ((e as JSObject)['name'] as JSString?)?.toDart ?? '' : '')).toJS);
    final error = await done.future;
    // AbortError: the user closed the sheet; anything else (NotAllowedError: the tap's activation ran out) downloads instead
    if (error == null) return true;
    if (error == 'AbortError') return null;
  }
  final url = globalContext['URL'] as JSObject;
  final href = url.callMethod<JSString>('createObjectURL'.toJS, blob);
  final a = (globalContext['document'] as JSObject).callMethod<JSObject>('createElement'.toJS, 'a'.toJS)
    ..['href'] = href
    ..['download'] = name.toJS;
  a.callMethod('click'.toJS);
  // revoking at once can cancel the download
  Timer(const Duration(seconds: 60), () => url.callMethod('revokeObjectURL'.toJS, href));
  return true;
}
