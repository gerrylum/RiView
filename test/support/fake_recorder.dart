// a stand-in for the Android side of Record

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:opview/services/app_settings.dart' show RecordMethod;
import 'package:opview/services/recorder/clip_store.dart';
import 'package:opview/services/recorder/recorder_platform.dart';

class FakeRecorderPlatform implements RecorderPlatform {
  final String? dir;
  bool allow;
  final calls = <String>[];
  final _events = StreamController<RecorderEvent>.broadcast();
  bool capturing = false;
  bool paused = false;
  Duration buffer = Duration.zero;
  Rect? crop;
  Duration buffered = const Duration(seconds: 60);

  FakeRecorderPlatform({this.dir, this.allow = true});

  void emit(RecorderEvent e) => _events.add(e);

  @override
  Future<bool> start({required Duration buffer, required Rect crop, RecordMethod method = RecordMethod.screen, String? track}) async {
    calls.add(method == RecordMethod.stream ? 'start stream $track' : 'start');
    this.buffer = buffer;
    this.crop = crop;
    this.method = method;
    this.track = track;
    capturing = allow;
    return allow;
  }

  RecordMethod method = RecordMethod.screen;
  String? track;

  @override
  Future<void> setTrack(String track) async {
    calls.add('setTrack $track');
    this.track = track;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    capturing = false;
  }

  @override
  Future<void> setBuffer(Duration buffer) async {
    calls.add('setBuffer');
    this.buffer = buffer;
  }

  @override
  Future<void> setCrop(Rect crop) async {
    calls.add('setCrop');
    this.crop = crop;
  }

  String pauseReason = '';

  @override
  Future<void> setPaused(bool paused, {String reason = ''}) async {
    this.paused = paused;
    pauseReason = paused ? reason : '';
  }

  @override
  Future<Duration?> startClip() async {
    calls.add('startClip');
    return capturing ? buffered : null;
  }

  @override
  Future<void> stopClip() async {
    calls.add('stopClip');
  }

  @override
  Future<String?> clipDir() async => dir;

  // -- Export to Videos --

  /// uris saveToVideos/exportEnd hand out; [gone] are no longer in Videos
  int _uri = 0;
  final gone = <String>{};
  /// false: frames fail
  bool exportOk = true;
  /// the user closes the share sheet without saving (the web)
  bool backOut = false;
  final frames = <Duration>[];

  @override
  Future<String?> saveToVideos(String path, String name) async {
    calls.add('saveToVideos $name');
    if (backOut) return '';
    return 'content://media/video/${++_uri}';
  }

  @override
  Future<bool> exportBegin({required String video, required int width, required int height, required int fps}) async {
    calls.add('exportBegin ${width}x$height@$fps');
    frames.clear();
    return true;
  }

  @override
  Future<bool> exportFrame({required Duration at, required Rect videoRect, required Uint8List rgba, required int rgbaWidth, required int rgbaHeight}) async {
    frames.add(at);
    return exportOk;
  }

  @override
  Future<String?> exportEnd({required String name, bool cancel = false}) async {
    calls.add(cancel ? 'exportEnd cancel' : 'exportEnd $name');
    return cancel ? null : 'content://media/video/${++_uri}';
  }

  @override
  Future<List<bool>> videosExist(List<String> uris) async => [for (final u in uris) !gone.contains(u)];

  @override
  Future<void> shareVideo(String uri) async {
    calls.add('shareVideo $uri');
  }

  @override
  Future<void> openVideo(String uri) async {
    calls.add('openVideo $uri');
  }

  @override
  Stream<RecorderEvent> get events => _events.stream;
}

/// clips kept in memory: widget tests can't wait on real file reads
class MemoryClipStore extends ClipStore {
  final clips = <Clip>[];
  MemoryClipStore() : super(Directory('/memory'));

  @override
  Future<List<Clip>> list() async => [...clips]..sort((a, b) => b.start.compareTo(a.start));

  @override
  Future<void> save(Clip clip) async {
    clips.removeWhere((c) => c.id == clip.id);
    clips.add(clip);
  }

  @override
  Future<void> delete(Clip clip) async => clips.removeWhere((c) => c.id == clip.id);
}
