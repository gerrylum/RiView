// video watchdog: notices the camera video not playing while the session is up
//
// the data channel can keep working while the video stays black: right after connecting, the
// comma's first full frame was lost (seen on sync and dev with webrtcd's zero playout delay,
// 2026-12-23) and nothing after it could be decoded, until the app was reopened. Each second the
// connection manager asks WebRTC how many video frames it has decoded:
//   - no new frames for [blackAfter]: rebuild the session, the same as reopening the app (a new
//     session starts with a new full frame). Rebuilds that bring no video back wait longer each
//     time, up to [maxBlackAfter]
//   - frames decoded but nothing on screen: put the stream on the renderer again, once a session

/// what the connection manager should do after a check
enum VideoAction { none, restart, rebind }

class VideoWatchdog {
  /// no new video frames for this long: rebuild the session
  static const blackAfter = Duration(seconds: 3);
  static const maxBlackAfter = Duration(seconds: 30);

  final DateTime Function() _now;
  DateTime _since;
  int? _frames;
  int _restarts = 0;
  bool _rebound = false;

  VideoWatchdog({DateTime Function()? now})
      : _now = now ?? DateTime.now,
        _since = (now ?? DateTime.now)();

  /// rebuilds in a row that have not brought the video back
  int get restarts => _restarts;

  /// how long without video before the next rebuild
  Duration get currentBlackAfter {
    final ms = blackAfter.inMilliseconds * (1 << _restarts.clamp(0, 10));
    return Duration(milliseconds: ms.clamp(0, maxBlackAfter.inMilliseconds));
  }

  /// a session has just connected: its frame count starts again, timed from now
  void connected() {
    _since = _now();
    _frames = null;
    _rebound = false;
  }

  /// [framesDecoded]: the session's decoded video frames so far, or null when WebRTC does not
  /// say; [showing]: the renderer has a picture size
  VideoAction check({required int? framesDecoded, required bool showing}) {
    final now = _now();
    final last = _frames;
    if (framesDecoded != null) _frames = framesDecoded;
    final decoding = framesDecoded != null && last != null && framesDecoded > last;
    if (decoding) {
      if (!showing && !_rebound && now.difference(_since) >= blackAfter) {
        // decoded but not drawn: once a session, then decoding counts as working
        _rebound = true;
        return VideoAction.rebind;
      }
      if (showing || _rebound) {
        _since = now;
        _restarts = 0;
      }
      return VideoAction.none;
    }
    if (framesDecoded == null && showing) {
      // no frame count here: the picture size has to do
      _since = now;
      _restarts = 0;
      return VideoAction.none;
    }
    if (now.difference(_since) < currentBlackAfter) return VideoAction.none;
    _restarts++;
    _since = now;  // time the next rebuild from this one
    return VideoAction.restart;
  }
}
