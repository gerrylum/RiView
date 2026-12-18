import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'clip_store.dart';

/// where the web's clips are, as virtual paths (File and Directory are only names on the web)
const webClipDir = '/riview/clips';

/// the clip store on the web (IndexedDB)
ClipStore? webClipStore() => WebClipStore.instance;

/// a blob: URL that plays the clip's video (revoke with revokeWebClipUrl), or null if it's missing
Future<String?> webClipUrl(String videoPath) async {
  final blob = await WebClipStore.instance.videoBlob(videoPath);
  if (blob == null) return null;
  return (globalContext['URL'] as JSObject).callMethod<JSString>('createObjectURL'.toJS, blob).toDart;
}

void revokeWebClipUrl(String url) => (globalContext['URL'] as JSObject).callMethod('revokeObjectURL'.toJS, url.toJS);

/// the clip's Gallery picture (JPEG): made from its video the first time, then kept with the clip; null if it can't be
Future<Uint8List?> webClipThumbnail(String videoPath) => WebClipStore.instance.thumbnail(videoPath);

/// ClipStore in IndexedDB 'riview': 'videos' (video path → Blob), 'meta' (video path → the sidecar's JSON)
/// and 'thumbs' (video path → JPEG Blob)
class WebClipStore extends ClipStore {
  static final instance = WebClipStore._();
  WebClipStore._() : super(Directory(webClipDir));

  late final Future<JSObject> _db = _open();
  static const _stores = ['videos', 'meta', 'thumbs'];

  /// one picture made at a time (iOS allows only a few videos decoding at once); a failed one is tried again next time
  final _thumbs = <String, Future<Uint8List?>>{};
  Future<void> _making = Future.value();

  Future<JSObject> _open() {
    // version 2 added 'thumbs'; an older database keeps its clips and gets the stores it lacks
    final req = (globalContext['indexedDB'] as JSObject).callMethod<JSObject>('open'.toJS, 'riview'.toJS, 2.toJS);
    final done = Completer<JSObject>();
    req['onupgradeneeded'] = ((JSAny _) {
      final db = req['result'] as JSObject;
      final have = db['objectStoreNames'] as JSObject;
      for (final s in _stores) {
        if (!have.callMethod<JSBoolean>('contains'.toJS, s.toJS).toDart) db.callMethod('createObjectStore'.toJS, s.toJS);
      }
    }).toJS;
    req['onsuccess'] = ((JSAny _) => done.complete(req['result'] as JSObject)).toJS;
    req['onerror'] = ((JSAny _) => done.completeError('IndexedDB: ${req['error']}')).toJS;
    return done.future;
  }

  /// runs [body]'s requests in one transaction; their results once it has committed
  Future<List<JSAny?>> _tx(String mode, List<JSObject> Function(JSObject Function(String) store) body) async {
    final tx = (await _db).callMethod<JSObject>('transaction'.toJS, [for (final s in _stores) s.toJS].toJS, mode.toJS);
    final reqs = body((s) => tx.callMethod<JSObject>('objectStore'.toJS, s.toJS));
    final done = Completer<List<JSAny?>>();
    tx['oncomplete'] = ((JSAny _) => done.complete([for (final r in reqs) r['result']])).toJS;
    void fail(JSAny _) {
      if (!done.isCompleted) done.completeError('IndexedDB: ${tx['error']}');
    }
    tx['onerror'] = fail.toJS;
    tx['onabort'] = fail.toJS;
    return done.future;
  }

  /// store a finished clip's video (a JS Blob) under [videoPath] (`webClipDir/<startMs>.mp4`)
  Future<void> putVideo(String videoPath, JSObject blob) =>
      _tx('readwrite', (s) => [s('videos').callMethod('put'.toJS, blob, videoPath.toJS)]);

  /// the stored video Blob, or null
  Future<JSObject?> videoBlob(String videoPath) async =>
      (await _tx('readonly', (s) => [s('videos').callMethod('get'.toJS, videoPath.toJS)])).single as JSObject?;

  Future<Uint8List?> thumbnail(String videoPath) {
    final f = _thumbs[videoPath] ??= _thumbnail(videoPath);
    f.then((b) => b == null ? _thumbs.remove(videoPath) : null);
    return f;
  }

  Future<Uint8List?> _thumbnail(String videoPath) async {
    try {
      var jpeg = (await _tx('readonly', (s) => [s('thumbs').callMethod('get'.toJS, videoPath.toJS)])).single as JSObject?;
      if (jpeg == null) {
        final video = await videoBlob(videoPath);
        if (video == null) return null;
        final turn = _making;
        final mine = Completer<void>();
        _making = mine.future;
        await turn;
        try {
          jpeg = await _frame(video).timeout(const Duration(seconds: 10), onTimeout: () => null);
        } finally {
          mine.complete();
        }
        if (jpeg == null) return null;
        await _tx('readwrite', (s) => [s('thumbs').callMethod('put'.toJS, jpeg, videoPath.toJS)]);
      }
      final buffer = await jpeg.callMethod<JSPromise<JSArrayBuffer>>('arrayBuffer'.toJS).toDart;
      return buffer.toDart.asUint8List();
    } catch (_) {
      return null;  // the Gallery shows its placeholder
    }
  }

  /// a frame from 1 s in (or the middle of a shorter clip), 480 wide, as a JPEG Blob; like writeThumbnail on Android
  static Future<JSObject?> _frame(JSObject videoBlob) async {
    final document = globalContext['document'] as JSObject;
    final url = (globalContext['URL'] as JSObject).callMethod<JSString>('createObjectURL'.toJS, videoBlob);
    final v = document.callMethod<JSObject>('createElement'.toJS, 'video'.toJS);
    Future<void> next(String event) {
      final done = Completer<void>();
      v[event] = ((JSAny _) {
        if (!done.isCompleted) done.complete();
      }).toJS;
      v['onerror'] = ((JSAny _) {
        if (!done.isCompleted) done.completeError('video: ${v['error']}');
      }).toJS;
      return done.future;
    }
    try {
      // muted and inline: iOS loads frames without asking or going full screen
      v['muted'] = true.toJS;
      v['playsInline'] = true.toJS;
      v['preload'] = 'auto'.toJS;
      final loaded = next('onloadeddata');
      v['src'] = url;
      await loaded;
      final length = (v['duration'] as JSNumber).toDartDouble;
      final seeked = next('onseeked');
      v['currentTime'] = (length.isFinite ? (length < 2 ? length / 2 : 1.0) : 0.1).toJS;
      await seeked;
      final w = (v['videoWidth'] as JSNumber).toDartInt, h = (v['videoHeight'] as JSNumber).toDartInt;
      if (w == 0 || h == 0) return null;
      final canvas = document.callMethod<JSObject>('createElement'.toJS, 'canvas'.toJS);
      canvas['width'] = 480.toJS;
      canvas['height'] = (h * 480 ~/ w).clamp(1, 4800).toJS;
      canvas.callMethod<JSObject>('getContext'.toJS, '2d'.toJS).callMethodVarArgs(
          'drawImage'.toJS, [v, 0.toJS, 0.toJS, canvas['width'], canvas['height']]);
      final blob = Completer<JSObject?>();
      canvas.callMethod('toBlob'.toJS, ((JSObject? b) => blob.complete(b)).toJS, 'image/jpeg'.toJS, 0.82.toJS);
      return await blob.future;
    } finally {
      v.callMethod('removeAttribute'.toJS, 'src'.toJS);
      v.callMethod('load'.toJS);  // lets iOS free the decoder now
      (globalContext['URL'] as JSObject).callMethod('revokeObjectURL'.toJS, url);
    }
  }

  /// newest first; like ClipStore, a video with no sidecar is still listed (by the start in its name)
  @override
  Future<List<Clip>> list() async {
    final r = await _tx('readonly', (s) => [
          s('videos').callMethod('getAllKeys'.toJS),
          s('videos').callMethod('getAll'.toJS),
          s('meta').callMethod('getAllKeys'.toJS),
          s('meta').callMethod('getAll'.toJS),
        ]);
    List<JSAny?> all(int i) => (r[i] as JSArray<JSAny?>).toDart;
    final metaKeys = all(2), metaValues = all(3);
    final meta = {for (var i = 0; i < metaKeys.length; i++) (metaKeys[i] as JSString).toDart: (metaValues[i] as JSString).toDart};
    final videoKeys = all(0), videos = all(1);
    final clips = <Clip>[];
    for (var i = 0; i < videoKeys.length; i++) {
      final path = (videoKeys[i] as JSString).toDart;
      final size = ((videos[i] as JSObject)['size'] as JSNumber).toDartInt;
      final clip = _read(File(path), size, meta[path]);
      if (clip != null) clips.add(clip);
    }
    clips.sort((a, b) => b.start.compareTo(a.start));
    return clips;
  }

  // ClipStore._read, with the sidecar from 'meta' and no drive data
  static Clip? _read(File video, int bytes, String? json) {
    Map<String, dynamic> j = const {};
    try {
      if (json != null) j = jsonDecode(json) as Map<String, dynamic>;
    } catch (_) {
      // an unreadable sidecar: the clip still plays
    }
    final start = (j['startMs'] as num?)?.toInt() ?? int.tryParse(video.uri.pathSegments.last.replaceAll('.mp4', ''));
    if (start == null) return null;
    return Clip(
      video: video,
      start: DateTime.fromMillisecondsSinceEpoch(start),
      duration: Duration(milliseconds: (j['durationMs'] as num?)?.toInt() ?? 0),
      buffered: Duration(milliseconds: (j['bufferedMs'] as num?)?.toInt() ?? 0),
      starred: j['starred'] as bool? ?? false,
      events: (j['events'] as List? ?? const []).map(DriveEvent.fromJson).whereType<DriveEvent>().toList(),
      bytes: bytes,
      exports: parseExports(j['exports']),
    );
  }

  @override
  Future<void> save(Clip clip) =>
      _tx('readwrite', (s) => [s('meta').callMethod('put'.toJS, jsonEncode(clip.toJson()).toJS, clip.video.path.toJS)]);

  @override
  Future<void> delete(Clip clip) {
    _thumbs.remove(clip.video.path);
    return _tx('readwrite', (s) => [
        s('videos').callMethod('delete'.toJS, clip.video.path.toJS),
        s('meta').callMethod('delete'.toJS, clip.video.path.toJS),
        s('thumbs').callMethod('delete'.toJS, clip.video.path.toJS),
      ]);
  }
}
