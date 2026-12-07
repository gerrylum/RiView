// 3D turn and lane guidance while navigating (design: claude/riview-3d-turn-chevrons-design.md).
//
// Everything here is in the model's calibrated frame, as the path is drawn: x metres ahead,
// y metres to the right, z metres down from the camera (the ground is at z = camera height).
// The turn is placed from navd's distance to the maneuver along the openpilot path, so the
// chevrons stay put on the road as the truck approaches, without GPS; the lanes the truck is
// in are only claimed when the model's lane lines and road edges make it clear.

import 'dart:math';

/// the chevrons appear this far from the turn (350 ft) and are gone once it starts
const navGuidanceRange = 107.0;
const navGuidanceFadeIn = 12.0;   // over the last stretch before [navGuidanceRange]
const navTurnUnderway = 6.0;      // closer than this the turn has begun: nothing more is drawn

const chevronHover = 2.2;         // m above the road
const chevronSpacing = 4.5;       // m along the route
const chevronRunOut = 30.0;       // m down the new road
const chevronNearFade = (5.0, 12.0);  // fully gone at 5 m, fully there at 12 m

/// the lane panels hang this far ahead
const lanePanelAhead = 42.0;

/// one lane of navInstruction.lanes (Mapbox's lane guidance), leftmost first
class NavLane {
  final List<String> directions;  // straight, left, right, slightLeft, slightRight, none
  final bool active;              // usable for the maneuver
  final String activeDirection;

  const NavLane(this.directions, this.active, [this.activeDirection = 'none']);

  static NavLane? fromJson(Object? j) {
    if (j is! Map) return null;
    final dirs = [for (final d in j['directions'] as List? ?? const []) if (d is String) d];
    return NavLane(dirs, j['active'] == true, j['activeDirection'] as String? ?? 'none');
  }

  /// the arrow to show: the way it's used for this maneuver when it's usable, else its first
  String get arrow {
    if (active && activeDirection != 'none') return activeDirection;
    return directions.isEmpty ? 'straight' : directions.first;
  }

  @override
  bool operator ==(Object other) =>
      other is NavLane && other.active == active && other.activeDirection == activeDirection && _sameList(other.directions, directions);

  @override
  int get hashCode => Object.hash(active, activeDirection, Object.hashAll(directions));
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<NavLane> parseNavLanes(Object? lanes) =>
    [for (final l in lanes is List ? lanes : const []) NavLane.fromJson(l)].whereType<NavLane>().toList();

// -- the turn --

/// how a maneuver bends the route: [sign] +1 right, -1 left; [angle] radians; [radius] m
class TurnShape {
  final int sign;
  final double angle;
  final double radius;
  const TurnShape(this.sign, this.angle, this.radius);
}

/// navd's maneuver (Mapbox type and modifier) as a bend, or null when there is nothing to show
/// (straight on, arriving, a U-turn)
TurnShape? turnShape(String type, String modifier) {
  if (type == 'arrive' || type == 'depart' || type.isEmpty) return null;
  final sign = modifier.contains('right') ? 1 : (modifier.contains('left') ? -1 : 0);
  if (sign == 0) return null;  // straight, uturn, none
  final ramp = type == 'fork' || type == 'off ramp' || type == 'on ramp' || type == 'merge';
  if (ramp || modifier.startsWith('slight')) return TurnShape(sign, pi / 4, ramp ? 60 : 30);
  if (modifier.startsWith('sharp')) return TurnShape(sign, 3 * pi / 4, 6);
  // a left turn crosses the oncoming lanes: a wider arc
  return TurnShape(sign, pi / 2, sign > 0 ? 8 : 13);
}

/// a point along the openpilot path, [s] metres from its start, with its heading (radians,
/// positive towards the right); past the path's end it carries on straight
(double, double, double) pointAlong(List<double> xs, List<double> ys, double s) {
  final n = min(xs.length, ys.length);
  if (n < 2) return (s, 0.0, 0.0);
  var acc = 0.0;
  for (var i = 1; i < n; i++) {
    final dx = xs[i] - xs[i - 1], dy = ys[i] - ys[i - 1];
    final seg = sqrt(dx * dx + dy * dy);
    if (seg < 1e-6) continue;
    if (acc + seg >= s || i == n - 1) {
      final t = (s - acc) / seg;  // past 1 on the last segment: straight on
      return (xs[i - 1] + t * dx, ys[i - 1] + t * dy, atan2(dy, dx));
    }
    acc += seg;
  }
  return (xs[n - 1], ys[n - 1], 0.0);
}

/// where the chevrons go: (x, y, heading) every [chevronSpacing] m from just into the turn,
/// round the bend and [chevronRunOut] m down the new road. [distance] is navd's distance to
/// the maneuver, the corner of the turn
List<(double, double, double)> turnChevrons(List<double> pathX, List<double> pathY, double distance, TurnShape turn) {
  // the bend's tangents meet at the maneuver: it starts this much before it
  final lead = turn.radius * tan(turn.angle / 2);
  final (x0, y0, h0) = pointAlong(pathX, pathY, max(0.0, distance - lead));
  final tx = cos(h0), ty = sin(h0);
  final rx = -sin(h0), ry = cos(h0);  // to the right of the heading
  final arc = turn.radius * turn.angle;
  final out = <(double, double, double)>[];
  for (var s = 1.5; s <= arc + chevronRunOut; s += chevronSpacing) {
    if (s <= arc) {
      final phi = s / turn.radius;
      final f = turn.radius * sin(phi), side = turn.sign * turn.radius * (1 - cos(phi));
      out.add((x0 + f * tx + side * rx, y0 + f * ty + side * ry, h0 + turn.sign * phi));
    } else {
      final f = turn.radius * sin(turn.angle), side = turn.sign * turn.radius * (1 - cos(turn.angle));
      final h = h0 + turn.sign * turn.angle;
      final more = s - arc;
      out.add((x0 + f * tx + side * rx + more * cos(h), y0 + f * ty + side * ry + more * sin(h), h));
    }
  }
  return out;
}

/// how strongly the turn guidance shows at [distance] from the maneuver, 0..1
double turnGuidanceOpacity(double distance) {
  if (!distance.isFinite || distance < navTurnUnderway || distance > navGuidanceRange) return 0;
  return ((navGuidanceRange - distance) / navGuidanceFadeIn).clamp(0.0, 1.0).toDouble();
}

// -- the destination pin (claude/riview-3d-destination-pin-design.md) --

/// a teardrop pin [pinHeight] m tall, its tip [pinHover] m above the road, [pinSide] m to the
/// side of the route at the destination; it bobs [pinBob] m over [pinCycle] s, and rings ripple
/// out on the ground under it, one every [pinRipple] s
const pinHover = 3.4;
const pinHeight = 4.2;
const pinSide = 6.5;
const pinBob = 0.25;
const pinCycle = 1.6;
const pinRipple = 1.0;

/// on screen the pin is never shorter or taller than these (px on a 1080 px tall screen)
const pinMinPx = 34.0;
const pinMaxPx = 190.0;

/// it fades out as the truck pulls up: fully there at [pinNearFade].$2 m, gone at .$1
const pinNearFade = (3.0, 8.0);

/// the side of the road the destination is on: +1 right, -1 left, 0 straight ahead (unknown)
int arriveSide(String modifier) => modifier.contains('right') ? 1 : (modifier.contains('left') ? -1 : 0);

/// how strongly the destination pin shows at [distance] from the destination, 0..1: in from
/// [navGuidanceRange] as the chevrons are, out as it's reached
double destinationPinOpacity(double distance) {
  if (!distance.isFinite || distance > navGuidanceRange || distance <= pinNearFade.$1) return 0;
  final fadeIn = (navGuidanceRange - distance) / navGuidanceFadeIn;
  final fadeOut = (distance - pinNearFade.$1) / (pinNearFade.$2 - pinNearFade.$1);
  return min(fadeIn, fadeOut).clamp(0.0, 1.0).toDouble();
}

/// where the pin stands on the ground: [distance] along the path, [pinSide] m to [side]
(double, double) destinationSpot(List<double> pathX, List<double> pathY, double distance, int side) {
  final (x, y, h) = pointAlong(pathX, pathY, distance);
  return (x - side * pinSide * sin(h), y + side * pinSide * cos(h));
}

/// the pin's animation at [t] s: (bob in m, glow 0..1, the two rings' phases 0..1)
(double, double, double, double) pinMotion(double t) {
  final a = 2 * pi * t / pinCycle;
  final ring = (t / pinRipple) % 1.0;
  return (pinBob * sin(a), 0.5 + 0.5 * cos(a), ring, (ring + 0.5) % 1.0);
}

/// one chevron: a ">" [size] m across, hovering at ([x], [y], [z]) and pointing along [heading],
/// turned to face the camera (at the origin) so it reads as an arrow from the side; its depth
/// trails behind it. Returns the front and back outlines and how much it shows (0..1): it fades
/// as it's reached, and where it would be seen end-on
(List<List<double>>, List<List<double>>, double) chevronSolid(double x, double y, double z, double heading,
    {double size = 1.0, double thickness = 0.32}) {
  final t = [cos(heading), sin(heading), 0.0];
  final dist = sqrt(x * x + y * y + z * z);
  final n = [-x / dist, -y / dist, -z / dist];  // to the camera
  final hn = sqrt(n[0] * n[0] + n[1] * n[1]);
  final away = hn < 1e-6 ? 1.0 : max(0.0, -(t[0] * n[0] + t[1] * n[1]) / hn);
  var show = ((dist - chevronNearFade.$1) / (chevronNearFade.$2 - chevronNearFade.$1)).clamp(0.0, 1.0).toDouble();
  show *= ((0.97 - away) / 0.07).clamp(0.0, 1.0).toDouble();
  // the point: the route's direction in the face's plane; the wings square to it
  final d = t[0] * n[0] + t[1] * n[1] + t[2] * n[2];
  final a = _norm([t[0] - d * n[0], t[1] - d * n[1], t[2] - d * n[2]]);
  final u = _norm(_cross(n, a));
  final e = _norm([-n[0] - 0.45 * a[0] - 0.25 * u[0], -n[1] - 0.45 * a[1] - 0.25 * u[1], -n[2] - 0.45 * a[2] - 0.25 * u[2]]);
  const shape = [(0.8, 0.0), (-0.35, 1.0), (-0.9, 1.0), (0.25, 0.0), (-0.9, -1.0), (-0.35, -1.0)];
  List<double> p(double fa, double fb, double c) => [
        x + size * (fa * a[0] + fb * u[0]) + c * e[0],
        y + size * (fa * a[1] + fb * u[1]) + c * e[1],
        z + size * (fa * a[2] + fb * u[2]) + c * e[2],
      ];
  return ([for (final (fa, fb) in shape) p(fa, fb, 0)], [for (final (fa, fb) in shape) p(fa, fb, thickness)], show);
}

List<double> _norm(List<double> v) {
  final l = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  return l < 1e-9 ? [0.0, 0.0, 0.0] : [v[0] / l, v[1] / l, v[2] / l];
}

List<double> _cross(List<double> a, List<double> b) =>
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

// -- the lanes --

/// a model line's y where it is [x] metres ahead (null without one there)
double? lineYAt(List<double> xs, List<double> ys, double x) {
  final n = min(xs.length, ys.length);
  if (n < 2 || x < xs.first || x > xs[n - 1]) return null;
  for (var i = 1; i < n; i++) {
    if (xs[i] >= x) {
      final span = xs[i] - xs[i - 1];
      final t = span.abs() < 1e-6 ? 0.0 : (x - xs[i - 1]) / span;
      return ys[i - 1] + t * (ys[i] - ys[i - 1]);
    }
  }
  return null;
}

/// what the model sees around the truck, at one distance ahead: its lane's lines, the lines
/// beyond them (if seen) and the road edges (if sure of them)
class LaneView {
  final double left, right;        // the truck's lane lines (y)
  final double? farLeft, farRight; // the next lines out, when the model is sure of them
  final double? edgeLeft, edgeRight;
  final bool farLeftUnlikely, farRightUnlikely;  // the model is sure there is no line there

  const LaneView({
    required this.left,
    required this.right,
    this.farLeft,
    this.farRight,
    this.edgeLeft,
    this.edgeRight,
    this.farLeftUnlikely = false,
    this.farRightUnlikely = false,
  });

  double get width => right - left;
  double get centre => (left + right) / 2;
}

/// the model's view [x] metres ahead, or null when it isn't sure of the truck's own lane
LaneView? laneViewAt({
  required List<List<double>> lineX,
  required List<List<double>> lineY,
  required List<double> lineProbs,
  required List<List<double>> edgeX,
  required List<List<double>> edgeY,
  required List<double> edgeStds,
  double x = 15,
}) {
  if (lineX.length < 4 || lineProbs.length < 4) return null;
  if (lineProbs[1] < 0.5 || lineProbs[2] < 0.5) return null;
  final l = lineYAt(lineX[1], lineY[1], x), r = lineYAt(lineX[2], lineY[2], x);
  if (l == null || r == null) return null;
  final w = r - l;
  if (w < 2.6 || w > 4.6) return null;
  double? far(int i, double from, int side) {
    if (lineProbs[i] < 0.5) return null;
    final y = lineYAt(lineX[i], lineY[i], x);
    if (y == null) return null;
    final gap = (y - from) * side;
    return gap > 0.7 * w && gap < 1.4 * w ? y : null;
  }
  double? edge(int i) {
    if (edgeX.length <= i || edgeStds.length <= i || edgeStds[i] > 0.6) return null;
    return lineYAt(edgeX[i], edgeY[i], x);
  }
  return LaneView(
    left: l,
    right: r,
    farLeft: far(0, l, -1),
    farRight: far(3, r, 1),
    edgeLeft: edge(0),
    edgeRight: edge(1),
    farLeftUnlikely: lineProbs[0] < 0.2,
    farRightUnlikely: lineProbs[3] < 0.2,
  );
}

/// how many lanes there can be on one side: at least [low], at most [high]
(int, int) _lanesBeyond(double? farLine, bool farUnlikely, double? edgeGap, double w) {
  var low = farLine != null ? 1 : 0;
  var high = 99;
  if (edgeGap != null) {
    if (edgeGap > 2.6 * w) low = max(low, 2);       // two lanes and a shoulder at least
    high = ((edgeGap + 0.4) / w).floor();          // no more lanes than fit before the edge
    if (farLine == null && farUnlikely && high <= 1) high = 0;  // only a shoulder there
  }
  return (low, max(low, high));
}

/// which of [count] lanes (0 = leftmost) the truck can be in: (first, last), or null when the
/// model's view and the lane count disagree
(int, int)? laneRange(LaneView v, int count) {
  if (count <= 0) return null;
  final w = v.width;
  final (lowL, highL) = _lanesBeyond(v.farLeft, v.farLeftUnlikely, v.edgeLeft == null ? null : v.left - v.edgeLeft!, w);
  final (lowR, highR) = _lanesBeyond(v.farRight, v.farRightUnlikely, v.edgeRight == null ? null : v.edgeRight! - v.right, w);
  final first = max(max(lowL, count - 1 - highR), 0);
  final last = min(min(highL, count - 1 - lowR), count - 1);
  if (first > last) return null;
  return (first, last);
}

/// what the lane guidance says
class LaneAdvice {
  /// the truck's lane (0 = leftmost) when it's clear which it is
  final int? you;
  /// the lanes the truck may be in
  final (int, int)? range;
  /// +1 move right, -1 move left, 0 nothing to say
  final int move;
  /// whether the truck's lane is usable (null when it isn't clear)
  final bool? ownValid;

  const LaneAdvice({this.you, this.range, this.move = 0, this.ownValid});

  /// for the lane [offset] lanes from the truck's (-1 left, 1 right): true usable, false not,
  /// null when it isn't clear which lane that is
  bool? validAt(List<NavLane> lanes, int offset) {
    final r = range;
    if (r == null) return null;
    final first = r.$1 + offset, last = r.$2 + offset;
    if (first < 0 || last >= lanes.length) return null;
    final all = [for (var i = first; i <= last; i++) lanes[i].active];
    if (all.every((a) => a)) return true;
    if (all.every((a) => !a)) return false;
    return null;
  }

  /// that lane, when it's clear which it is
  NavLane? laneAt(List<NavLane> lanes, int offset) {
    final y = you;
    if (y == null) return null;
    final i = y + offset;
    return i >= 0 && i < lanes.length ? lanes[i] : null;
  }
}

LaneAdvice adviseLanes(List<NavLane> lanes, LaneView? view) {
  if (lanes.isEmpty || view == null || !lanes.any((l) => l.active)) return const LaneAdvice();
  final range = laneRange(view, lanes.length);
  if (range == null) return const LaneAdvice();
  final (first, last) = range;
  final own = [for (var i = first; i <= last; i++) lanes[i].active];
  final ownValid = own.every((a) => a) ? true : (own.every((a) => !a) ? false : null);
  var move = 0;
  if (ownValid == false) {
    final valid = [for (var i = 0; i < lanes.length; i++) if (lanes[i].active) i];
    if (valid.every((i) => i > last)) move = 1;
    if (valid.every((i) => i < first)) move = -1;
  }
  return LaneAdvice(you: first == last ? first : null, range: range, move: move, ownValid: ownValid);
}

// -- smoothing: the distance to the turn, the road ahead, the lane lines --

/// how long the truck's GPS-based distance from navd lags behind (navd runs once a second)
const navdLag = 0.5;

/// navd says how far the turn is about once a second, from GPS. Between its messages the
/// truck's own speed carries the distance down; each new message's difference is then taken
/// up gradually (over [settle] seconds, at most [maxRate] m/s) instead of all at once, so the
/// chevrons glide rather than jump. A difference of over [snap] m (a new route) is taken at once
class TurnDistance {
  static const settle = 2.0;
  static const maxRate = 4.0;
  static const snap = 60.0;

  double value = double.infinity;
  DateTime? _at;
  double _pending = 0;

  /// when [value] was last brought up to date
  DateTime? get at => _at;

  /// [value] carried on to [now] at [speed] m/s (at most [maxAhead] s), for drawing between
  /// model frames
  double valueAt(DateTime now, double speed, {double maxAhead = 0.25}) {
    final a = _at;
    if (a == null || !value.isFinite) return value;
    final dt = (now.difference(a).inMicroseconds / 1e6).clamp(0.0, maxAhead).toDouble();
    return value - max(0.0, speed) * dt;
  }

  /// a message from navd (null: no route); [speed] makes up for how old its distance is
  void measured(double? metres, DateTime now, {double speed = 0}) {
    if (metres == null || !metres.isFinite) {
      value = double.infinity;
      _at = null;
      _pending = 0;
      return;
    }
    final target = metres - max(0.0, speed) * navdLag;
    if (!value.isFinite || (target - value).abs() > snap) {
      value = target;
      _pending = 0;
    } else {
      _pending = target - value;
    }
    _at ??= now;
  }

  /// the truck moved on at [speed] m/s
  void advance(double speed, DateTime now) {
    final at = _at;
    if (at == null || !value.isFinite) return;
    final dt = now.difference(at).inMicroseconds / 1e6;
    _at = now;
    if (dt <= 0 || dt > 2) return;
    value -= max(0.0, speed) * dt;
    if (_pending != 0) {
      var step = _pending * min(1.0, dt / settle);
      final cap = maxRate * dt;
      step = step.clamp(-cap, cap).toDouble();
      value += step;
      _pending -= step;
    }
  }
}

/// the glow pulse that runs along the chevrons, in the turn's direction: one sweep over
/// [pulseSweep] s, then a [pulsePause] s rest
const pulseSweep = 1.4;
const pulsePause = 0.4;
const pulseWidth = 0.85;  // in chevrons

/// how much the pulse is on the chevron [index] of [count] (in the route's order) at [t] s, 0..1
double chevronPulse(int index, int count, double t) {
  if (count <= 0) return 0;
  final cycle = t % (pulseSweep + pulsePause);
  if (cycle > pulseSweep) return 0;
  final centre = -1.0 + (count + 2.0) * cycle / pulseSweep;
  final d = (index - centre) / pulseWidth;
  return exp(-d * d);
}

/// a value that follows its input with a time constant of [tau] seconds
double smoothToward(double current, double target, double dt, double tau) =>
    current + (target - current) * (1 - exp(-max(0.0, dt) / tau));

/// the openpilot path ahead, steadied: resampled every [step] m to [length] m (straight on past
/// the model's own end, along its overall direction) and each point eased over [tau] s, so the
/// small wobble of each new model frame doesn't swing a bend placed 100 m away
class SmoothedPath {
  static const step = 4.0;
  static const length = 160.0;
  static const tau = 0.6;
  static final xs = List<double>.generate((length / step).round() + 1, (i) => i * step, growable: false);

  final ys = List<double>.filled(xs.length, 0.0);
  bool _have = false;
  DateTime? _at;

  void update(List<double> pathX, List<double> pathY, DateTime now) {
    final n = min(pathX.length, pathY.length);
    if (n < 2 || pathX[n - 1] - pathX[0] < 1) return;
    final at = _at;
    final dt = at == null ? 0.0 : now.difference(at).inMicroseconds / 1e6;
    _at = now;
    final fresh = !_have || dt > 2;
    _have = true;
    final slope = (pathY[n - 1] - pathY[0]) / (pathX[n - 1] - pathX[0]);
    for (var i = 0; i < xs.length; i++) {
      final x = xs[i];
      final y = x <= pathX[0]
          ? pathY[0]
          : (x >= pathX[n - 1] ? pathY[n - 1] + slope * (x - pathX[n - 1]) : lineYAt(pathX, pathY, x) ?? pathY[n - 1]);
      ys[i] = fresh ? y : smoothToward(ys[i], y, dt, tau);
    }
  }
}

/// the lane lines where the lane panels hang, steadied the same way (null: not seen there)
class SmoothedLaneLines {
  static const tau = 0.5;
  final ys = List<double?>.filled(4, null);
  DateTime? _at;

  void update(List<List<double>> lineX, List<List<double>> lineY, List<double> probs, double x, DateTime now) {
    final at = _at;
    final dt = at == null ? 0.0 : now.difference(at).inMicroseconds / 1e6;
    _at = now;
    for (var i = 0; i < 4; i++) {
      final y = i < probs.length && probs[i] >= 0.5 && i < lineX.length ? lineYAt(lineX[i], lineY[i], x) : null;
      final old = ys[i];
      ys[i] = y == null ? null : (old == null || dt > 2 || (y - old).abs() > 2.0 ? y : smoothToward(old, y, dt, tau));
    }
  }
}
