@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/recorder/web_clip_store_web.dart';
import 'package:opview/services/recorder/web_share.dart';

void main() {
  test('a missing clip is not shared; a stored one goes to navigator.share as a named mp4', () async {
    const path = '$webClipDir/1700000000001.mp4';
    final blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(['12345'.toJS].toJS);
    await WebClipStore.instance.putVideo(path, blob);
    expect(await shareWebClip('$webClipDir/missing.mp4', 'x.mp4'), isFalse);

    final nav = globalContext['navigator'] as JSObject;
    JSObject? shared;
    nav['canShare'] = ((JSAny? _) => true.toJS).toJS;
    nav['share'] = ((JSObject data) {
      shared = data;
      return (globalContext['Promise'] as JSObject).callMethod<JSAny>('resolve'.toJS);
    }).toJS;
    expect(await shareWebClip(path, 'RiView clip.mp4'), isTrue);
    final file = (shared!['files'] as JSArray<JSObject>).toDart.single;
    expect((file['name'] as JSString).toDart, 'RiView clip.mp4');
    expect((file['type'] as JSString).toDart, 'video/mp4');
    expect((file['size'] as JSNumber).toDartInt, 5);

    // the user closing the sheet is not a share
    nav['share'] = ((JSObject _) {
      final err = (globalContext['DOMException'] as JSFunction).callAsConstructor<JSObject>('closed'.toJS, 'AbortError'.toJS);
      return (globalContext['Promise'] as JSObject).callMethod<JSAny>('reject'.toJS, err);
    }).toJS;
    expect(await shareWebClip(path, 'RiView clip.mp4'), isNull);

    for (final c in await WebClipStore.instance.list()) {
      await WebClipStore.instance.delete(c);
    }
  });
}
