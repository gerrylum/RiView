// screen recording on the web (an iPhone PWA): MediaRecorder on getDisplayMedia, no native side
export 'web_recorder_stub.dart' if (dart.library.js_interop) 'web_recorder_web.dart';

import 'dart:typed_data';

import 'package:opview/services/recorder/recorder.dart' show maxClipLength;

/// at a Record tap, for the clip from the oldest recorder ([start]): what startClip reports (at most
/// [buffer], as on Android), how much it really holds, and when it stops by itself
({Duration report, Duration actual, DateTime stopAt}) webClipPlan(DateTime start, DateTime tap, Duration buffer) {
  final actual = tap.difference(start);
  final report = actual < buffer ? actual : buffer;
  return (report: report, actual: actual, stopAt: tap.add(maxClipLength - report));
}

/// marks an iPhone screen recording made with the phone sideways ([screenAngle] 90 or 270, as
/// screen.orientation gives it) to be shown turned upright, in the video track header (tkhd) the way
/// an iPhone's camera marks its videos: iOS records the screen as the panel is built, upright, with
/// a sideways app drawn on its side. Only frames taller than wide are marked. False when nothing
/// was changed (upright, not an MP4, already landscape)
bool turnScreenRecording(Uint8List mp4, int screenAngle) {
  if (screenAngle != 90 && screenAngle != 270) return false;
  final d = ByteData.sublistView(mp4);
  // the boxes of type [type] between [from] and [to]
  Iterable<int> boxes(int from, int to, String type) sync* {
    var at = from;
    while (at + 8 <= to) {
      var size = d.getUint32(at);
      // a 64-bit size, read as two halves: getUint64 is not supported on the web, where this runs
      if (size == 1 && at + 16 <= to) size = d.getUint32(at + 8) * 0x100000000 + d.getUint32(at + 12);
      if (size == 0) size = to - at;
      if (size < 8 || at + size > to) return;
      if (String.fromCharCodes(mp4, at + 4, at + 8) == type) yield at;
      at += size;
    }
  }
  int end(int box) => box + d.getUint32(box);
  for (final moov in boxes(0, mp4.length, 'moov')) {
    for (final trak in boxes(moov + 8, end(moov), 'trak')) {
      final video = boxes(trak + 8, end(trak), 'mdia').any((mdia) =>
          boxes(mdia + 8, end(mdia), 'hdlr').any((h) => end(h) >= h + 20 && String.fromCharCodes(mp4, h + 16, h + 20) == 'vide'));
      if (!video) continue;
      for (final tkhd in boxes(trak + 8, end(trak), 'tkhd')) {
        final matrix = tkhd + (mp4[tkhd + 8] == 1 ? 60 : 48);
        if (matrix + 44 > end(tkhd)) return false;
        final w = d.getUint32(matrix + 36), h = d.getUint32(matrix + 40);  // 16.16
        if (w >= h) return false;
        // a b u / c d v / tx ty w: iOS gives 270 for a phone turned left (its top to the left), so
        // 90° clockwise; 90 for turned right, 90° counter-clockwise (seen on an iPhone)
        const one = 0x10000, minusOne = -0x10000;
        final m = screenAngle == 270 ? [0, one, 0, minusOne, 0, 0, h, 0, 0x40000000] : [0, minusOne, 0, one, 0, 0, 0, w, 0x40000000];
        for (var i = 0; i < 9; i++) {
          d.setInt32(matrix + 4 * i, m[i]);
        }
        return true;
      }
    }
  }
  return false;
}
