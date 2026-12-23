// video watchdog: a black video while the data keeps coming is put back on screen or rebuilt

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/video_watchdog.dart';

void main() {
  late DateTime now;
  late VideoWatchdog w;
  void wait(int ms) => now = now.add(Duration(milliseconds: ms));

  setUp(() {
    now = DateTime(2026, 12, 23, 20);
    w = VideoWatchdog(now: () => now);
    w.connected();
  });

  test('quiet while frames are decoded and shown', () {
    var frames = 0;
    for (var i = 0; i < 30; i++) {
      wait(1000);
      frames += 20;
      expect(w.check(framesDecoded: frames, showing: true), VideoAction.none);
    }
    expect(w.restarts, 0);
  });

  test('no frames after connecting: rebuild after 3 s, the same as reopening the app', () {
    wait(1000);
    expect(w.check(framesDecoded: 0, showing: false), VideoAction.none);
    wait(1000);
    expect(w.check(framesDecoded: 0, showing: false), VideoAction.none);
    wait(1000);
    expect(w.check(framesDecoded: 0, showing: false), VideoAction.restart);
    expect(w.restarts, 1);
  });

  test('no frame count at all (no stats yet): the same, judged by the picture', () {
    wait(3000);
    expect(w.check(framesDecoded: null, showing: false), VideoAction.restart);
  });

  test('a picture size with no frame count counts as playing', () {
    for (var i = 0; i < 10; i++) {
      wait(1000);
      expect(w.check(framesDecoded: null, showing: true), VideoAction.none);
    }
  });

  test('rebuilds that bring no video back wait longer each time, up to 30 s', () {
    final gaps = <int>[];
    var since = now;
    for (var n = 0; n < 6; n++) {
      w.connected();
      while (true) {
        wait(1000);
        if (w.check(framesDecoded: 0, showing: false) == VideoAction.restart) break;
      }
      gaps.add(now.difference(since).inSeconds);
      since = now;
    }
    expect(gaps, [3, 6, 12, 24, 30, 30]);
  });

  test('video coming back resets the wait', () {
    wait(3000);
    expect(w.check(framesDecoded: 0, showing: false), VideoAction.restart);
    w.connected();
    wait(1000);
    w.check(framesDecoded: 0, showing: false);
    wait(1000);
    expect(w.check(framesDecoded: 15, showing: true), VideoAction.none);
    expect(w.restarts, 0);
    // a later stall is caught at 3 s again
    wait(3000);
    expect(w.check(framesDecoded: 15, showing: true), VideoAction.restart);
  });

  test('video that freezes mid-drive is rebuilt too', () {
    wait(1000);
    w.check(framesDecoded: 20, showing: true);
    wait(1000);
    w.check(framesDecoded: 40, showing: true);
    wait(1000);
    expect(w.check(framesDecoded: 40, showing: true), VideoAction.none);
    wait(1000);
    expect(w.check(framesDecoded: 40, showing: true), VideoAction.none);
    wait(1000);
    expect(w.check(framesDecoded: 40, showing: true), VideoAction.restart);
  });

  test('frames decoded but nothing on screen: attach it again once, never a rebuild for it', () {
    var frames = 0;
    final actions = <VideoAction>[];
    for (var i = 0; i < 10; i++) {
      wait(1000);
      frames += 20;
      actions.add(w.check(framesDecoded: frames, showing: false));
    }
    expect(actions.where((a) => a == VideoAction.rebind).length, 1);
    expect(actions, isNot(contains(VideoAction.restart)));
    expect(actions.indexOf(VideoAction.rebind), 2);  // at 3 s
  });

  test('a new session counts its frames from zero', () {
    wait(1000);
    w.check(framesDecoded: 500, showing: true);
    wait(1000);
    w.check(framesDecoded: 520, showing: true);
    w.connected();
    // the new session's count is lower: it starts a new baseline, not a stall
    wait(1000);
    expect(w.check(framesDecoded: 3, showing: true), VideoAction.none);
    wait(1000);
    expect(w.check(framesDecoded: 23, showing: true), VideoAction.none);
    expect(w.restarts, 0);
  });
}
