import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/recorder/web_recorder.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  test('the older of two recorders makes the clip, reported as the buffer, stopping at 5:00 on the rail', () {
    final p = webClipPlan(at(0), at(90), const Duration(seconds: 60));
    expect(p.report, const Duration(seconds: 60));
    expect(p.actual, const Duration(seconds: 90));
    expect(p.stopAt, at(90 + 240));
  });

  test('no buffer: the recorder started at the tap, a full 5:00 ahead', () {
    final p = webClipPlan(at(10), at(10), Duration.zero);
    expect(p.report, Duration.zero);
    expect(p.actual, Duration.zero);
    expect(p.stopAt, at(10 + 300));
  });

  test('one recorder younger than the buffer: reports what it holds', () {
    final p = webClipPlan(at(0), at(30), const Duration(seconds: 60));
    expect(p.report, const Duration(seconds: 30));
    expect(p.actual, const Duration(seconds: 30));
    expect(p.stopAt, at(30 + 270));
  });

  // moov { trak { tkhd (version 0, w x h), mdia { hdlr <handler> } } }, as a recording has them
  Uint8List mp4(int w, int h, {String handler = 'vide'}) {
    Uint8List box(String type, List<int> body) {
      final b = ByteData(8 + body.length)..setUint32(0, 8 + body.length);
      for (var i = 0; i < 4; i++) {
        b.setUint8(4 + i, type.codeUnitAt(i));
      }
      final out = b.buffer.asUint8List()..setRange(8, 8 + body.length, body);
      return out;
    }

    final tkhd = ByteData(84);  // version/flags, times, matrix at 40 (48 from the box), then width, height
    for (final (i, v) in [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000].indexed) {
      tkhd.setInt32(40 + 4 * i, v);
    }
    tkhd..setUint32(76, w << 16)..setUint32(80, h << 16);
    final hdlr = [0, 0, 0, 0, 0, 0, 0, 0, ...handler.codeUnits, 0, 0, 0, 0];
    return box('moov', box('trak', [...box('tkhd', tkhd.buffer.asUint8List()), ...box('mdia', box('hdlr', hdlr))]));
  }

  // the tkhd box starts at 16 (after the moov and trak headers), its matrix 48 bytes in
  List<int> matrix(Uint8List f) => [for (var i = 0; i < 9; i++) ByteData.sublistView(f).getInt32(16 + 48 + 4 * i)];

  test('a sideways iPhone screen recording is marked to play upright, the way the phone was turned', () {
    final left = mp4(1179, 2556), right = mp4(1179, 2556);
    // iOS: 270 turned left, 90 turned right
    expect(turnScreenRecording(left, 270), isTrue);
    expect(matrix(left), [0, 0x10000, 0, -0x10000, 0, 0, 2556 << 16, 0, 0x40000000]);  // 90° clockwise
    expect(turnScreenRecording(right, 90), isTrue);
    expect(matrix(right), [0, -0x10000, 0, 0x10000, 0, 0, 0, 1179 << 16, 0x40000000]);  // 90° counter-clockwise
  });

  test('upright, landscape frames, no video track or not an MP4: left as it is', () {
    final upright = mp4(1179, 2556), wide = mp4(2556, 1179), audio = mp4(1179, 2556, handler: 'soun');
    final copies = [for (final f in [upright, wide, audio]) Uint8List.fromList(f)];
    expect(turnScreenRecording(upright, 0), isFalse);
    expect(turnScreenRecording(wide, 90), isFalse);
    expect(turnScreenRecording(audio, 90), isFalse);
    expect([upright, wide, audio], copies);
    expect(turnScreenRecording(Uint8List.fromList(List.filled(64, 7)), 90), isFalse);  // a WebM or garbage
  });

  test('a box with a 64-bit size before the moov is stepped over', () {
    // free box: size 1, then the real size (24) in 64 bits, then 8 bytes of padding
    final big = ByteData(24)
      ..setUint32(0, 1)
      ..setUint32(12, 24);
    for (var i = 0; i < 4; i++) {
      big.setUint8(4 + i, 'free'.codeUnitAt(i));
    }
    final f = Uint8List.fromList([...big.buffer.asUint8List(), ...mp4(1179, 2556)]);
    expect(turnScreenRecording(f, 270), isTrue);
    expect([for (var i = 0; i < 9; i++) ByteData.sublistView(f).getInt32(24 + 16 + 48 + 4 * i)],
        [0, 0x10000, 0, -0x10000, 0, 0, 2556 << 16, 0, 0x40000000]);
  });
}
