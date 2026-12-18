// playing a clip: video_player on the head unit, replaceable in tests

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:opview/services/recorder/web_clip_store.dart';
import 'package:video_player/video_player.dart';

abstract class ClipPlayback implements Listenable {
  Future<void> init();
  Duration get position;
  Duration get duration;
  bool get playing;
  bool get ready;
  double get aspectRatio;
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration d);
  Widget view();
  Future<void> dispose();
}

typedef ClipPlaybackFactory = ClipPlayback Function(File video);

// on web the clip is in IndexedDB: its controller is made in init(), from a blob: URL
ClipPlayback videoPlayerPlayback(File video) => _VideoPlayerPlayback(kIsWeb ? null : VideoPlayerController.file(video), video.path);

class _VideoPlayerPlayback extends ChangeNotifier implements ClipPlayback {
  VideoPlayerController? c;
  final String path;
  String? _url;
  bool _disposed = false;
  _VideoPlayerPlayback(this.c, this.path) {
    c?.addListener(notifyListeners);
  }

  VideoPlayerValue get _v => c?.value ?? const VideoPlayerValue.uninitialized();

  @override
  Future<void> init() async {
    if (c == null) {
      final url = await webClipUrl(path);
      if (url == null) throw StateError('clip video not found: $path');
      if (_disposed) {
        revokeWebClipUrl(url); // closed before the lookup finished
        return;
      }
      _url = url;
      c = VideoPlayerController.networkUrl(Uri.parse(url))..addListener(notifyListeners);
    }
    await c!.initialize();
  }

  @override
  Duration get position => _v.position;

  @override
  Duration get duration => _v.duration;

  @override
  bool get playing => _v.isPlaying;

  @override
  bool get ready => _v.isInitialized;

  @override
  double get aspectRatio => _v.isInitialized ? _v.aspectRatio : 16 / 9;

  @override
  Future<void> play() async => c?.play();

  @override
  Future<void> pause() async => c?.pause();

  @override
  Future<void> seekTo(Duration d) async => c?.seekTo(d);

  @override
  Widget view() => VideoPlayer(c!);

  @override
  Future<void> dispose() async {
    _disposed = true;
    c?.removeListener(notifyListeners);
    await c?.dispose();
    if (_url != null) revokeWebClipUrl(_url!);
    super.dispose();
  }
}
