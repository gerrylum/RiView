@TestOn('browser')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/recorder/clip_store.dart';
import 'package:opview/services/recorder/web_clip_store_web.dart';

void main() {
  test('a clip goes into IndexedDB, comes back, is starred and deleted', () async {
    final store = WebClipStore.instance;
    expect(webClipStore(), same(store));
    const path = '$webClipDir/1700000000000.mp4';
    final blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(['12345'.toJS].toJS);
    await store.putVideo(path, blob);
    final clip = Clip(
      video: File(path),
      start: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      duration: const Duration(seconds: 30),
      buffered: const Duration(seconds: 10),
      events: const [DriveEvent(Duration(seconds: 3), DriveEventKind.alert)],
    );
    await store.save(clip);

    var clips = await store.list();
    expect(clips, hasLength(1));
    final c = clips.single;
    expect(c.id, '1700000000000');
    expect(c.start, clip.start);
    expect(c.duration, clip.duration);
    expect(c.buffered, clip.buffered);
    expect(c.events, clip.events);
    expect(c.bytes, 5);
    expect(c.starred, isFalse);
    expect(c.hasDriveData, isFalse);

    final url = await webClipUrl(path);
    expect(url, startsWith('blob:'));
    revokeWebClipUrl(url!);

    await store.setStarred(c, true);
    expect((await store.list()).single.starred, isTrue);

    await store.delete(c);
    expect(await store.list(), isEmpty);
    expect(await webClipUrl(path), isNull);
  });

  test('a clip gets a thumbnail from its video, kept until the clip is deleted', () async {
    final store = WebClipStore.instance;
    const path = '$webClipDir/1700000100000.mp4';
    await store.putVideo(path, await _video());
    final jpeg = await webClipThumbnail(path);
    expect(jpeg, isNotNull);
    expect(jpeg!.sublist(0, 2), [0xFF, 0xD8]);  // a JPEG
    expect(await _middle(jpeg), [greaterThan(150), lessThan(60), lessThan(60)], reason: 'a real frame (red), not a blank one');

    // kept: the same picture again without the video
    final clip = (await store.list()).singleWhere((c) => c.video.path == path);
    await store.putVideo(path, (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(['not a video'.toJS].toJS));
    expect(await webClipThumbnail(path), jpeg);

    await store.delete(clip);
    expect(await webClipThumbnail(path), isNull);
  });

  test('a clip whose video will not decode has no thumbnail, and nothing hangs', () async {
    const path = '$webClipDir/1700000200000.mp4';
    await WebClipStore.instance.putVideo(path, (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(['12345'.toJS].toJS));
    expect(await webClipThumbnail(path), isNull);
    expect(await webClipThumbnail('$webClipDir/missing.mp4'), isNull);
  });
}

/// two seconds of a red canvas, recorded as WebM (Chrome)
Future<JSObject> _video() async {
  final canvas = (globalContext['document'] as JSObject).callMethod<JSObject>('createElement'.toJS, 'canvas'.toJS);
  canvas['width'] = 320.toJS;
  canvas['height'] = 180.toJS;
  final g = canvas.callMethod<JSObject>('getContext'.toJS, '2d'.toJS);
  final stream = canvas.callMethod<JSObject>('captureStream'.toJS, 30.toJS);
  final rec = (globalContext['MediaRecorder'] as JSFunction).callAsConstructor<JSObject>(stream);
  final parts = <JSAny>[];
  final stopped = Completer<void>();
  rec['ondataavailable'] = ((JSObject e) => parts.add(e['data']!)).toJS;
  rec['onstop'] = ((JSAny _) => stopped.complete()).toJS;
  rec.callMethod('start'.toJS);
  for (var i = 0; i < 60; i++) {
    g['fillStyle'] = 'rgb(${200 + i % 50}, 0, 0)'.toJS;
    g.callMethod('fillRect'.toJS, 0.toJS, 0.toJS, 320.toJS, 180.toJS);
    await Future<void>.delayed(const Duration(milliseconds: 33));
  }
  rec.callMethod('stop'.toJS);
  await stopped.future;
  return (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(parts.toJS);
}

/// the middle pixel's red, green, blue
Future<List<int>> _middle(Uint8List jpeg) async {
  final blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>([jpeg.toJS].toJS);
  final bmp = await globalContext.callMethod<JSPromise<JSObject>>('createImageBitmap'.toJS, blob).toDart;
  final w = (bmp['width'] as JSNumber).toDartInt, h = (bmp['height'] as JSNumber).toDartInt;
  expect(w, 480);
  final canvas = (globalContext['document'] as JSObject).callMethod<JSObject>('createElement'.toJS, 'canvas'.toJS);
  canvas['width'] = w.toJS;
  canvas['height'] = h.toJS;
  final g = canvas.callMethod<JSObject>('getContext'.toJS, '2d'.toJS);
  g.callMethod('drawImage'.toJS, bmp, 0.toJS, 0.toJS);
  final d = (g.callMethod<JSObject>('getImageData'.toJS, (w ~/ 2).toJS, (h ~/ 2).toJS, 1.toJS, 1.toJS)['data'] as JSUint8ClampedArray).toDart;
  return [d[0], d[1], d[2]];
}
