// the Android side of Record (MainActivity, RecorderService, ScreenCapture.kt)

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:opview/services/app_settings.dart' show RecordMethod;

/// a clip the head unit has finished writing
class SavedClip {
  final String path;
  final DateTime start;
  final Duration duration;
  final Duration buffered;
  const SavedClip(this.path, this.start, this.duration, this.buffered);
}

sealed class RecorderEvent {}

class ClipSavedEvent extends RecorderEvent {
  final SavedClip clip;
  ClipSavedEvent(this.clip);
}

class ClipFailedEvent extends RecorderEvent {
  final String message;
  ClipFailedEvent(this.message);
}

/// the screen capture ended without being asked (stopped from Android's own controls)
class CaptureEndedEvent extends RecorderEvent {}

abstract class RecorderPlatform {
  /// keep [buffer] ready. [RecordMethod.screen]: asks Android for the screen if not yet allowed
  /// this launch; [crop] in physical pixels inside the app's window. [RecordMethod.stream]: records
  /// the camera stream's video track [track] (no prompt). False when refused or not possible
  Future<bool> start({required Duration buffer, required Rect crop, RecordMethod method = RecordMethod.screen, String? track});

  /// the camera stream's video track changed (a reconnect, the other camera)
  Future<void> setTrack(String track);
  Future<void> stop();
  Future<void> setBuffer(Duration buffer);
  Future<void> setCrop(Rect crop);
  /// while paused the clip shows the last camera frame, dimmed, with "Recording paused" and [reason]
  Future<void> setPaused(bool paused, {String reason = ''});

  /// how much the clip includes from before now, or null with no capture running
  Future<Duration?> startClip();
  Future<void> stopClip();
  Future<String?> clipDir();

  // -- Export to Videos (ClipExporter.kt; claude/riview-export-to-videos-design.md) --

  /// copy [path] into Android's Videos (Movies/RiView) as [name]; its content uri, null if it failed,
  /// or '' if the user backed out (the web's share sheet closed)
  Future<String?> saveToVideos(String path, String name);

  /// start a clip ([video]) with its overlay drawn in, [width] x [height] at [fps]; false if it can't
  Future<bool> exportBegin({required String video, required int width, required int height, required int fps});

  /// one output frame [at] from the clip's start: the camera into [videoRect] (output pixels),
  /// [rgba] ([rgbaWidth] x [rgbaHeight], premultiplied) over it; false if it failed
  Future<bool> exportFrame({required Duration at, required Rect videoRect, required Uint8List rgba, required int rgbaWidth, required int rgbaHeight});

  /// finish into Videos as [name] (its uri), or with [cancel] throw it away (null)
  Future<String?> exportEnd({required String name, bool cancel = false});

  /// for each uri from saveToVideos/exportEnd: whether it is still in Videos
  Future<List<bool>> videosExist(List<String> uris);

  /// Android's share sheet for an exported video
  Future<void> shareVideo(String uri);

  /// an exported video in Android's own viewer
  Future<void> openVideo(String uri);

  Stream<RecorderEvent> get events;
}

class MethodChannelRecorder implements RecorderPlatform {
  static const _channel = MethodChannel('org.dragonpilot.opview/recorder');
  final _events = StreamController<RecorderEvent>.broadcast();

  MethodChannelRecorder() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'clipSaved':
          final a = Map<String, dynamic>.from(call.arguments as Map);
          _events.add(ClipSavedEvent(SavedClip(
            a['path'] as String,
            DateTime.fromMillisecondsSinceEpoch((a['startMs'] as num).toInt()),
            Duration(milliseconds: (a['durationMs'] as num).toInt()),
            Duration(milliseconds: (a['bufferedMs'] as num?)?.toInt() ?? 0),
          )));
        case 'clipFailed':
          _events.add(ClipFailedEvent(call.arguments as String? ?? 'Recording failed'));
        case 'captureEnded':
          _events.add(CaptureEndedEvent());
      }
      return null;
    });
  }

  Map<String, int> _rect(Rect r) =>
      {'x': r.left.round(), 'y': r.top.round(), 'w': r.width.round(), 'h': r.height.round()};

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;  // not on Android
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> start({required Duration buffer, required Rect crop, RecordMethod method = RecordMethod.screen, String? track}) async =>
      await _call<bool>('start', {
        'bufferMs': buffer.inMilliseconds,
        ..._rect(crop),
        'mode': method == RecordMethod.stream ? 'stream' : 'screen',
        if (track != null) 'track': track,
      }) ??
      false;

  @override
  Future<void> setTrack(String track) => _call('setTrack', track);

  @override
  Future<void> stop() => _call('stop');

  @override
  Future<void> setBuffer(Duration buffer) => _call('setBuffer', buffer.inMilliseconds);

  @override
  Future<void> setCrop(Rect crop) => _call('setCrop', _rect(crop));

  @override
  Future<void> setPaused(bool paused, {String reason = ''}) => _call('setPaused', {'paused': paused, 'reason': reason});

  @override
  Future<Duration?> startClip() async {
    final ms = await _call<num>('startClip');
    return ms == null ? null : Duration(milliseconds: ms.toInt());
  }

  @override
  Future<void> stopClip() => _call('stopClip');

  @override
  Future<String?> clipDir() => _call<String>('clipDir');

  @override
  Future<String?> saveToVideos(String path, String name) => _call<String>('saveToVideos', {'path': path, 'name': name});

  @override
  Future<bool> exportBegin({required String video, required int width, required int height, required int fps}) async =>
      await _call<bool>('exportBegin', {'video': video, 'width': width, 'height': height, 'fps': fps}) ?? false;

  @override
  Future<bool> exportFrame({required Duration at, required Rect videoRect, required Uint8List rgba, required int rgbaWidth, required int rgbaHeight}) async =>
      await _call<bool>('exportFrame', {
        'tUs': at.inMicroseconds,
        'x': videoRect.left.round(),
        'y': videoRect.top.round(),
        'w': videoRect.width.round(),
        'h': videoRect.height.round(),
        'rgba': rgba,
        'ow': rgbaWidth,
        'oh': rgbaHeight,
      }) ??
      false;

  @override
  Future<String?> exportEnd({required String name, bool cancel = false}) => _call<String>('exportEnd', {'name': name, 'cancel': cancel});

  @override
  Future<List<bool>> videosExist(List<String> uris) async {
    final r = await _call<List<Object?>>('videosExist', uris);
    if (r == null || r.length != uris.length) return [for (final _ in uris) true];  // can't tell: keep them
    return [for (final v in r) v == true];
  }

  @override
  Future<void> shareVideo(String uri) => _call('shareVideo', uri);

  @override
  Future<void> openVideo(String uri) => _call('openVideo', uri);

  @override
  Stream<RecorderEvent> get events => _events.stream;
}
