// screen recording on the web (an iPhone PWA): MediaRecorder on getDisplayMedia, no native side
export 'web_recorder_stub.dart' if (dart.library.js_interop) 'web_recorder_web.dart';

import 'package:opview/services/recorder/recorder.dart' show maxClipLength;

/// at a Record tap, for the clip from the oldest recorder ([start]): what startClip reports (at most
/// [buffer], as on Android), how much it really holds, and when it stops by itself
({Duration report, Duration actual, DateTime stopAt}) webClipPlan(DateTime start, DateTime tap, Duration buffer) {
  final actual = tap.difference(start);
  final report = actual < buffer ? actual : buffer;
  return (report: report, actual: actual, stopAt: tap.add(maxClipLength - report));
}
