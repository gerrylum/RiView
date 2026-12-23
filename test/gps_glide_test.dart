import 'dart:math' show cos, pi;

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/nav/gps_glide.dart';

const _lat0 = 40.0, _lon0 = -105.0;

Duration _s(double seconds) => Duration(microseconds: (seconds * 1e6).round());

/// metres north of the first fix
double _north(GlidePose p) => (p.lat - _lat0) * 111320;

/// metres east of the first fix
double _east(GlidePose p) => (p.lon - _lon0) * 111320 * cos(_lat0 * pi / 180);

void main() {
  test('no fix: nothing to draw', () {
    final g = GpsGlide();
    expect(g.pose(_s(1)), isNull);
    expect(g.animating(_s(1)), isFalse);
  });

  test('between fixes the truck keeps going along its heading, for up to a second and a half', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 30, 0, _s(10));
    expect(_north(g.pose(_s(10))!), closeTo(0, 0.01));
    expect(_north(g.pose(_s(10.5))!), closeTo(15, 0.01));
    expect(_east(g.pose(_s(10.5))!), closeTo(0, 0.01));
    expect(g.animating(_s(11.4)), isTrue);
    // no more fixes: it stops 45 m on rather than running away
    expect(_north(g.pose(_s(13))!), closeTo(45, 0.01));
    expect(g.animating(_s(13)), isFalse);
  });

  test('heading east moves it east', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 20, 90, _s(0));
    final p = g.pose(_s(1))!;
    expect(_east(p), closeTo(20, 0.01));
    expect(_north(p), closeTo(0, 0.01));
    expect(p.bearing, closeTo(90, 0.001));
  });

  test('standing still or creeping: it stays on the fix', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 0.5, 0, _s(0));
    expect(g.moving, isFalse);
    expect(g.animating(_s(0.1)), isFalse);
    expect(_north(g.pose(_s(1))!), closeTo(0, 0.001));
  });

  test('a new fix behind the prediction is eased into, not jumped to', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 30, 0, _s(0));
    // the next fix lands 2 m short of where the truck was drawn
    g.fix(_lat0 + 28 / 111320, _lon0, 30, 0, _s(1));
    expect(_north(g.pose(_s(1))!), closeTo(30, 0.01));  // still where it was drawn
    expect(g.animating(_s(1.1)), isTrue);
    // a frame later it has moved on smoothly: 0.1 s at 30 m/s, less a third of the 2 m
    expect(_north(g.pose(_s(1.1))!), closeTo(28 + 3 + 2 * (2 / 3), 0.01));
    // once eased, it is on the new fix's own track
    expect(_north(g.pose(_s(1.3))!), closeTo(28 + 9, 0.01));
  });

  test('a fix far from the prediction (a tunnel, a GPS jump) is snapped to', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 30, 0, _s(0));
    g.fix(_lat0 + 100 / 111320, _lon0, 30, 0, _s(1));
    expect(_north(g.pose(_s(1))!), closeTo(100, 0.01));
  });

  test('in a curve it turns with the truck, and the heading eases too', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 20, 0, _s(0));
    final shown = g.pose(_s(1))!;
    g.fix(shown.lat, shown.lon, 20, 10, _s(1));  // ten degrees right in a second
    expect(g.pose(_s(1))!.bearing, closeTo(0, 0.001));  // no jump in the heading
    expect(g.pose(_s(1.15))!.bearing, closeTo(10 + 1.5 - 5, 0.001));
    expect(g.pose(_s(1.5))!.bearing, closeTo(15, 0.001));  // still turning at 10 degrees a second
    expect(_east(g.pose(_s(1.5))!), greaterThan(0));
  });

  test('the heading eases the short way round through north', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 20, 350, _s(0));
    final shown = g.pose(_s(1))!;
    g.fix(shown.lat, shown.lon, 20, 10, _s(1));
    expect(g.pose(_s(1))!.bearing, closeTo(350, 0.001));
    final mid = g.pose(_s(1.15))!.bearing;
    expect(mid, closeTo(3, 0.001));  // 350 -> 10 through 0, never back through 180
    expect(mid, inInclusiveRange(0, 360));
  });

  test('the turn rate is capped', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 20, 0, _s(0));
    final shown = g.pose(_s(1))!;
    g.fix(shown.lat, shown.lon, 20, 90, _s(1));  // 90 degrees in a second: GPS noise, not a turn
    expect(g.pose(_s(2))!.bearing, closeTo(90 + GpsGlide.maxTurnRate, 0.001));
  });

  test('losing the fix starts over: the next fix is shown as it is', () {
    final g = GpsGlide()..fix(_lat0, _lon0, 30, 0, _s(0));
    g.reset();
    expect(g.pose(_s(1)), isNull);
    g.fix(_lat0 + 10 / 111320, _lon0, 0, 0, _s(5));
    expect(_north(g.pose(_s(5))!), closeTo(10, 0.01));
    expect(g.animating(_s(5)), isFalse);
  });
}
