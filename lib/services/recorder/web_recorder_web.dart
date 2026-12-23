import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:opview/services/app_settings.dart' show RecordMethod;

import 'recorder_platform.dart';
import 'web_clip_store_web.dart';
import 'web_recorder.dart';
import 'web_share.dart';

/// the web's recorder
RecorderPlatform? webRecorderPlatform() => WebRecorderPlatform();

// one MediaRecorder on the capture, with what it has given so far
class _Rec {
  final JSObject mr;
  final DateTime start = DateTime.now();
  final parts = <JSAny>[];
  final stopped = Completer<void>();
  _Rec(this.mr);
}

/// records the whole screen (iOS's prompt on each start). A MediaRecorder's pieces only play from its
/// first, so the buffer is two overlapping recorders, a new one every buffer: the older one always
/// holds between one and two buffers of the past
class WebRecorderPlatform implements RecorderPlatform {
  final _events = StreamController<RecorderEvent>.broadcast();
  JSObject? _stream;
  Duration _buffer = Duration.zero;
  final _recs = <_Rec>[];  // buffering, oldest first
  _Rec? _clip;
  Duration _clipBuffered = Duration.zero;
  int _clipAngle = 0;  // which way the phone was turned at the Record tap
  Future<void> _saving = Future.value();
  Timer? _rotate, _autoStop;
  bool _paused = false;

  @override
  Future<bool> start({required Duration buffer, required Rect crop, RecordMethod method = RecordMethod.screen, String? track}) async {
    if (method != RecordMethod.screen) return false;
    if (_stream != null) return true;
    _buffer = buffer;
    try {
      // before any await: iOS only allows it during the tap
      final p = ((globalContext['navigator'] as JSObject)['mediaDevices'] as JSObject)
          .callMethod<JSPromise<JSObject>>('getDisplayMedia'.toJS, JSObject()..['video'] = true.toJS);
      _stream = await p.toDart;
    } catch (_) {
      return false;
    }
    // iOS ends the capture when the page is hidden
    _stream!.callMethod<JSArray<JSObject>>('getVideoTracks'.toJS).toDart.first['onended'] = ((JSAny _) {
      _ended();
    }).toJS;
    _rotateEvery();
    return true;
  }

  _Rec _newRec() {
    final r = _Rec((globalContext['MediaRecorder'] as JSFunction).callAsConstructor<JSObject>(_stream));
    r.mr['ondataavailable'] = ((JSObject e) => r.parts.add(e['data']!)).toJS;
    r.mr['onstop'] = ((JSAny _) => r.stopped.complete()).toJS;
    r.mr.callMethod('start'.toJS, 1000.toJS);
    if (_paused) _call(r, 'pause');
    return r;
  }

  void _call(_Rec r, String method) {
    try {
      r.mr.callMethod(method.toJS);
    } catch (_) {
      // not in a state for it (already stopped)
    }
  }

  void _discard(_Rec r) {
    r.mr['ondataavailable'] = null;
    r.parts.clear();
    _call(r, 'stop');
  }

  void _discardBuffers() {
    _recs.forEach(_discard);
    _recs.clear();
  }

  // keep the buffer: a new recorder every buffer, at most two
  void _rotateEvery() {
    _rotate?.cancel();
    if (_buffer == Duration.zero) return _discardBuffers();
    if (_recs.isEmpty) _recs.add(_newRec());
    _rotate = Timer.periodic(_buffer, (_) {
      if (_recs.length >= 2) _discard(_recs.removeAt(0));
      _recs.add(_newRec());
    });
  }

  @override
  Future<Duration?> startClip() async {
    if (_stream == null) return null;
    _rotate?.cancel();
    if (_recs.isEmpty) _recs.add(_newRec());
    final now = DateTime.now();
    final plan = webClipPlan(_recs.first.start, now, _buffer);
    _clip = _recs.removeAt(0);
    _discardBuffers();
    _clipBuffered = plan.actual;
    _clipAngle = _screenAngle();
    _autoStop = Timer(plan.stopAt.difference(now), stopClip);
    return plan.report;
  }

  @override
  Future<void> stopClip() {
    final r = _clip;
    if (r == null) return _saving;  // already saving (stopClip and the capture ending race)
    _clip = null;
    _autoStop?.cancel();
    final end = DateTime.now();
    final buffered = _clipBuffered, angle = _clipAngle;  // a new clip may start while this one saves
    _call(r, 'stop');
    return _saving = () async {
      await r.stopped.future;
      try {
        final type = JSObject()..['type'] = r.mr['mimeType'];
        var blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>(r.parts.toJS, type);
        // recorded sideways: marked to play upright, in the Gallery, its thumbnail and Photos alike
        if (angle != 0) {
          // a clip that can't be turned is still saved, as recorded
          try {
            final bytes = (await blob.callMethod<JSPromise<JSArrayBuffer>>('arrayBuffer'.toJS).toDart).toDart.asUint8List();
            if (turnScreenRecording(bytes, angle)) {
              blob = (globalContext['Blob'] as JSFunction).callAsConstructor<JSObject>([bytes.toJS].toJS, type);
            }
          } catch (e) {
            debugPrint('[opview] clip not turned upright: $e');
          }
        }
        final path = '$webClipDir/${r.start.millisecondsSinceEpoch}.mp4';
        await WebClipStore.instance.putVideo(path, blob);
        _events.add(ClipSavedEvent(SavedClip(path, r.start, end.difference(r.start), buffered)));
      } catch (_) {
        _events.add(ClipFailedEvent('Could not save the clip'));
      }
      if (_stream != null && _clip == null) _rotateEvery();
    }();
  }

  // 0 upright; on iOS 270 turned left, 90 turned right
  int _screenAngle() {
    final o = (globalContext['screen'] as JSObject)['orientation'] as JSObject?;
    final a = (o?['angle'] as JSNumber?)?.toDartInt ?? (globalContext['orientation'] as JSNumber?)?.toDartInt ?? 0;
    return (a % 360 + 360) % 360;
  }

  // iOS stopped the capture: save a clip that was recording, then say so
  Future<void> _ended() async {
    if (_stream == null) return;
    _stream = null;
    _rotate?.cancel();
    _discardBuffers();
    await stopClip();
    _events.add(CaptureEndedEvent());
  }

  @override
  Future<void> stop() async {
    _rotate?.cancel();
    _autoStop?.cancel();
    _discardBuffers();
    final c = _clip;
    if (c != null) _discard(c);
    _clip = null;
    final s = _stream;
    _stream = null;
    if (s == null) return;
    for (final t in s.callMethod<JSArray<JSObject>>('getTracks'.toJS).toDart) {
      t['onended'] = null;
      t.callMethod('stop'.toJS);
    }
  }

  @override
  Future<void> setBuffer(Duration buffer) async {
    _buffer = buffer;
    if (_stream != null && _clip == null) _rotateEvery();
  }

  @override
  Future<void> setPaused(bool paused, {String reason = ''}) async {
    _paused = paused;
    for (final r in [..._recs, if (_clip != null) _clip!]) {
      _call(r, paused ? 'pause' : 'resume');
    }
  }

  // shortcut: records the whole screen, not the camera area; crop with a canvas if wanted
  @override
  Future<void> setCrop(Rect crop) async {}

  @override
  Future<void> setTrack(String track) async {}

  @override
  Future<String?> clipDir() async => webClipDir;

  @override
  Future<String?> saveToVideos(String path, String name) async =>
      switch (await shareWebClip(path, name)) { true => path, null => '', false => null };

  @override
  Future<void> shareVideo(String uri) => shareWebClip(uri, uri.split('/').last);

  @override
  Future<void> openVideo(String uri) async {
    try {
      // iOS's Photos app; an undocumented but long-standing URL scheme
      (globalContext['location'] as JSObject)['href'] = 'photos-redirect://'.toJS;
    } catch (_) {}
  }

  // the web can't see Photos
  @override
  Future<List<bool>> videosExist(List<String> uris) async => [for (final _ in uris) true];

  // overlay export is only for camera-stream clips, which the web doesn't make
  @override
  Future<bool> exportBegin({required String video, required int width, required int height, required int fps}) async => false;

  @override
  Future<bool> exportFrame({required Duration at, required Rect videoRect, required Uint8List rgba, required int rgbaWidth, required int rgbaHeight}) async =>
      false;

  @override
  Future<String?> exportEnd({required String name, bool cancel = false}) async => null;

  @override
  Stream<RecorderEvent> get events => _events.stream;
}
