// the truck between GPS fixes. The comma's fixes reach RiView about once a second, so a marker
// put at each fix jumps ahead, about 30 m at highway speed (a driver, 2026-12-22). GpsGlide predicts
// where the truck is on every frame from the last fix's speed, heading and turn rate, and when the
// next fix lands it eases out the difference instead of snapping to it.

import 'dart:math' show cos, pi, sin;

/// where the truck is drawn: latitude, longitude and heading (degrees clockwise from north)
class GlidePose {
  final double lat, lon, bearing;
  const GlidePose(this.lat, this.lon, this.bearing);

  @override
  String toString() => 'GlidePose($lat, $lon, $bearing)';
}

const _metresPerDegree = 111320.0;

double _seconds(Duration d) => d.inMicroseconds / 1e6;

/// [deg] in 0..360
double _wrap(double deg) => (deg % 360 + 360) % 360;

/// the shortest turn from [from] to [to], in -180..180
double _turn(double from, double to) => (to - from + 540) % 360 - 180;

class GpsGlide {
  /// how long past a fix the truck keeps moving on its own: fixes that stop do not send it off
  static const maxAhead = Duration(milliseconds: 1500);

  /// how long the difference between the prediction and a new fix takes to ease out
  static const blend = Duration(milliseconds: 300);

  /// a fix further than this from the prediction (a tunnel, a GPS jump) is snapped to
  static const snapMetres = 30.0;

  /// below this (m/s) the truck is treated as standing still
  static const minSpeed = 1.0;

  /// the turn rate is kept under this (degrees a second)
  static const maxTurnRate = 30.0;

  double? _lat, _lon;
  double _speed = 0, _bearing = 0, _rate = 0;
  Duration _at = Duration.zero;
  // the prediction's lead over the new fix when it landed (metres north and east, degrees),
  // eased out over [blend]
  double _offN = 0, _offE = 0, _offB = 0;

  bool get hasFix => _lat != null;

  /// the last fix was moving (at least [minSpeed])
  bool get moving => _speed > 0;

  /// no fix: the next one is shown as it is
  void reset() {
    _lat = null;
    _lon = null;
    _speed = 0;
    _rate = 0;
    _offN = _offE = _offB = 0;
  }

  /// a GPS fix at [at] (a steady clock): [speed] in m/s, [bearing] in degrees
  void fix(double lat, double lon, double speed, double bearing, Duration at) {
    final shown = pose(at);
    final heading = _wrap(bearing);
    final dt = _seconds(at - _at);
    // turning: the heading's change since the last fix, so a curve is followed rather than cut
    _rate = shown != null && dt > 0.05 && dt < 3 && speed >= 1.5
        ? (_turn(_bearing, heading) / dt).clamp(-maxTurnRate, maxTurnRate).toDouble()
        : 0.0;
    _lat = lat;
    _lon = lon;
    _speed = speed < minSpeed ? 0.0 : speed;
    _bearing = heading;
    _at = at;
    _offN = _offE = _offB = 0;
    if (shown != null) {
      final n = (shown.lat - lat) * _metresPerDegree;
      final e = (shown.lon - lon) * _metresPerDegree * cos(lat * pi / 180);
      if (n * n + e * e <= snapMetres * snapMetres) {
        _offN = n;
        _offE = e;
        _offB = _turn(heading, shown.bearing);
      }
    }
  }

  /// where to draw the truck at [t] (the clock [fix] was given), or null before any fix
  GlidePose? pose(Duration t) {
    final lat0 = _lat, lon0 = _lon;
    if (lat0 == null || lon0 == null) return null;
    final since = _seconds(t - _at);
    final ahead = since.clamp(0.0, _seconds(maxAhead)).toDouble();
    final distance = _speed * ahead;
    final turned = _rate * ahead;
    // along the heading halfway through the turn: close to the arc for these short times
    final mid = (_bearing + turned / 2) * pi / 180;
    final left = 1 - (since / _seconds(blend)).clamp(0.0, 1.0).toDouble();
    final n = distance * cos(mid) + _offN * left;
    final e = distance * sin(mid) + _offE * left;
    return GlidePose(
      lat0 + n / _metresPerDegree,
      lon0 + e / (_metresPerDegree * cos(lat0 * pi / 180)),
      _wrap(_bearing + turned + _offB * left),
    );
  }

  /// the pose still changes at [t]: moving, or easing into the last fix
  bool animating(Duration t) {
    if (!hasFix) return false;
    final since = t - _at;
    if (_speed > 0 && since <= maxAhead) return true;
    return (_offN != 0 || _offE != 0 || _offB != 0) && since <= blend;
  }
}
