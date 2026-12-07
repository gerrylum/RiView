// While navigating: glowing 3D chevrons hovering over the route into the next turn, a panel
// over each lane the model sees saying whether it's the lane to be in, ">>>" to move over
// when it's clear that's needed (design: claude/riview-3d-turn-chevrons-design.md), and a
// glowing pin floating over the destination as it comes up
// (claude/riview-3d-destination-pin-design.md; the geometry is nav_guidance.dart). Drawn
// through the same calibrated transform as the path.

import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:opview/common/transformations.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/nav/nav_guidance.dart';
import 'package:opview/services/nav/places.dart' show formatNavDistance;

const navChevronFace = Color(0xFF3D8BFF);
const navChevronSide = Color(0xFF1E56B8);
const navChevronEdge = Color(0xFFA9D0FF);
// where the pulse is on a chevron
const navPulseFace = Color(0xFFE2F0FF);
const navPulseSide = Color(0xFF4E90F5);
const navPulseHalo = Color(0xFF6FB0FF);
const navLaneGood = Color(0xFF22C55E);
const navLaneGoodEdge = Color(0xFFB6F5CC);
const navLaneOther = Color(0xFF2A2F35);
const navLaneOtherEdge = Color(0xFF9AA3AD);
// the destination pin
const navPinLight = Color(0xFFE2F0FF);
const navPinMid = Color(0xFF6FB0FF);
const navPinDark = Color(0xFF2F6FD6);
const navPinRing = Color(0xFF7FC0FF);
const navPinLabel = Color(0xD10B1A2E);

/// the pin's icon: Home, Work, a saved place, or a plain place
IconData destinationIcon(String name) => switch (name) {
      'Home' => Icons.home_rounded,
      'Work' => Icons.work_rounded,
      '' => Icons.place_rounded,
      _ => Icons.star_rounded,
    };

/// the destination is coming up: the pin shows
bool destinationPinWanted(UIState st) => st.navManeuverType == 'arrive' && destinationPinOpacity(st.navTurn.value) > 0;

/// the lane panels hang this high, over the lanes the model sees ([lanePanelAhead] ahead)
const lanePanelHeight = 5.4;

/// a lane arrow as an icon
IconData laneArrowIcon(String direction) => switch (direction) {
      'left' => Icons.turn_left,
      'right' => Icons.turn_right,
      'slightLeft' => Icons.turn_slight_left,
      'slightRight' => Icons.turn_slight_right,
      _ => Icons.straight,
    };

/// the guidance over the camera: repaints every frame while the chevrons show (the pulse, and
/// the chevrons carried on by the truck's speed between the model's 20 frames a second), and
/// only with the model otherwise
class NavGuidanceLayer extends StatefulWidget {
  final UIState state;
  final List<List<double>> carSpaceTransform;
  final double scale;

  /// what RiView calls the destination (Home, a saved place...), for the pin's label; '' if nothing
  final String destinationName;

  const NavGuidanceLayer({super.key, required this.state, required this.carSpaceTransform, required this.scale, this.destinationName = ''});

  @override
  State<NavGuidanceLayer> createState() => _NavGuidanceLayerState();
}

class _NavGuidanceLayerState extends State<NavGuidanceLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _time = ValueNotifier<Duration>(Duration.zero);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) => _time.value = elapsed);
    _sync();
  }

  @override
  void didUpdateWidget(NavGuidanceLayer old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// animate only while the chevrons or the destination pin show
  void _sync() {
    final st = widget.state;
    final want = (turnShape(st.navManeuverType, st.navManeuverModifier) != null && turnGuidanceOpacity(st.navTurn.value) > 0) ||
        destinationPinWanted(st);
    if (want && !_ticker.isActive) {
      _ticker.start();
    } else if (!want && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: NavGuidancePainter(
          state: widget.state,
          carSpaceTransform: widget.carSpaceTransform,
          scale: widget.scale,
          time: _time,
          destinationName: widget.destinationName,
        ),
      );
}

class NavGuidancePainter extends CustomPainter {
  final UIState state;
  final List<List<double>> carSpaceTransform;
  final double scale;  // screen height / 1080
  /// the animation's clock: the pulse runs on it, and each tick repaints
  final ValueListenable<Duration>? time;
  final String destinationName;
  final int _version;

  NavGuidancePainter({required this.state, required this.carSpaceTransform, required this.scale, this.time, this.destinationName = ''})
      : _version = state.version,
        super(repaint: time);

  double get _ground => state.calibHeight.isNotEmpty ? state.calibHeight[0] : heightInit;

  Offset? _project(List<double> p) {
    if (p[0] < 1.5) return null;  // behind or right at the camera
    final q = matvec3(carSpaceTransform, p);
    if (q[2].abs() < 1e-6) return null;
    return Offset(q[0] / q[2], q[1] / q[2]);
  }

  Path? _polygon(List<List<double>> pts) {
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final o = _project(pts[i]);
      if (o == null) return null;
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
      }
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (state.pathX.isEmpty || state.rpyCalib.isEmpty) return;
    final shape = turnShape(state.navManeuverType, state.navManeuverModifier);
    final distance = state.navTurn.value;
    final lanes = state.navLanes;
    final view = modelLaneView(state);
    if (lanes.isNotEmpty && distance.isFinite && distance > navTurnUnderway) {
      final advice = adviseLanes(lanes, view);
      _lanePanels(canvas, lanes, advice);
      if (advice.move != 0 && view != null) _moveOver(canvas, view, advice.move);
    }
    // between the model's frames the chevrons are carried on by the truck's speed
    final now = state.navTurn.valueAt(state.clock(), state.vEgo);
    final opacity = turnGuidanceOpacity(now);
    if (shape != null && opacity > 0) _turnChevrons(canvas, size, now, shape, opacity);
    if (state.navManeuverType == 'arrive') {
      final pin = destinationPinOpacity(now);
      if (pin > 0) _destinationPin(canvas, size, now, pin);
    }
  }

  // -- the destination --

  void _destinationPin(Canvas canvas, Size size, double distance, double opacity) {
    final ground = _ground;
    final side = arriveSide(state.navManeuverModifier);
    final (x, y) = destinationSpot(SmoothedPath.xs, state.navPath.ys, distance, side);
    final base = _project([x, y, ground]);
    final up = _project([x, y, ground - 1]);
    if (base == null || up == null) return;
    final perMetre = (base - up).distance;  // px per metre up, there
    if (perMetre <= 0) return;
    final t = (time?.value.inMicroseconds ?? 0) / 1e6;
    final (bob, glow, ring1, ring2) = pinMotion(t);
    // its size on screen, kept readable far off and not overwhelming close up
    final heightPx = (pinHeight * perMetre).clamp(pinMinPx * scale, pinMaxPx * scale).toDouble();
    final k = heightPx / (pinHeight * perMetre);  // > 1 far away, < 1 close up
    var tipY = base.dy - (pinHover + bob) * perMetre * min(1.0, k);
    tipY = max(tipY, heightPx + 70 * scale);  // its head and label stay on screen
    final tip = Offset(base.dx, tipY);
    if (tip.dx < -heightPx || tip.dx > size.width + heightPx) return;

    // the rings rippling out on the ground, and a soft glow where it stands
    for (final p in [ring1, ring2]) {
      final ringPath = _groundCircle(x, y, ground, 0.8 + 3.2 * p);
      if (ringPath == null) continue;
      canvas.drawPath(
        ringPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(2.0 * scale, 0.12 * perMetre)
          ..color = navPinRing.withValues(alpha: (0.85 * (1 - p) * opacity).clamp(0.0, 1.0).toDouble()),
      );
    }
    final spot = _groundCircle(x, y, ground, 0.9);
    if (spot != null) {
      canvas.drawPath(
        spot,
        Paint()
          ..color = navPinMid.withValues(alpha: 0.55 * opacity)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * scale),
      );
    }

    // a faint beam from the tip down to the ground
    final beamW = max(3.0 * scale, heightPx * 0.03);
    final beam = Rect.fromLTRB(base.dx - beamW / 2, tipY, base.dx + beamW / 2, max(tipY, base.dy));
    if (beam.height > 1) {
      canvas.drawRect(
        beam,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [const Color(0xFFCFE6FF).withValues(alpha: 0.8 * opacity), navPinMid.withValues(alpha: 0)],
          ).createShader(beam),
      );
    }

    // the pin: a teardrop, its round head up, its point at [tip]
    final r = heightPx * 0.36;
    final c = Offset(tip.dx, tip.dy - heightPx + r);
    final drop = Path()
      ..moveTo(tip.dx, tip.dy)
      ..cubicTo(tip.dx - r * 0.55, tip.dy - heightPx * 0.32, c.dx - r, c.dy + r * 0.45, c.dx - r, c.dy)
      ..arcToPoint(Offset(c.dx + r, c.dy), radius: Radius.circular(r))
      ..cubicTo(c.dx + r, c.dy + r * 0.45, tip.dx + r * 0.55, tip.dy - heightPx * 0.32, tip.dx, tip.dy)
      ..close();
    // the breathing halo
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(1.25);
    canvas.translate(-c.dx, -c.dy);
    canvas.drawPath(
      drop,
      Paint()
        ..color = navPinMid.withValues(alpha: ((0.55 + 0.45 * glow) * 0.9 * opacity).clamp(0.0, 1.0).toDouble())
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, max(8.0 * scale, heightPx * 0.12)),
    );
    canvas.restore();
    final body = Rect.fromCircle(center: c, radius: heightPx * 0.8);
    canvas.drawPath(
      drop,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.2, -0.45),
          radius: 0.8,
          colors: [navPinLight.withValues(alpha: opacity), navPinMid.withValues(alpha: opacity), navPinDark.withValues(alpha: opacity)],
          stops: const [0, 0.45, 1],
        ).createShader(body),
    );
    canvas.drawPath(
      drop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(1.5, r * 0.07)
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: (0.6 + 0.4 * glow) * opacity),
    );
    canvas.drawCircle(c + Offset(-r * 0.28, -r * 0.3), r * 0.28, Paint()..color = Colors.white.withValues(alpha: 0.35 * opacity));
    canvas.drawCircle(c, r * 0.48, Paint()..color = Colors.white.withValues(alpha: opacity));
    final icon = destinationIcon(destinationName);
    final iconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: r * 0.7, color: navPinDark.withValues(alpha: opacity)),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    iconPainter.paint(canvas, c - Offset(iconPainter.width / 2, iconPainter.height / 2));

    // the label over it: "Home · 150 ft"
    final dist = formatNavDistance(distance, state.isMetric);
    final text = destinationName.isEmpty ? dist : '$destinationName · $dist';
    final fs = (r * 0.5).clamp(20.0 * scale, 30.0 * scale).toDouble();
    final label = TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: Colors.white.withValues(alpha: opacity), fontSize: fs, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final chip = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(c.dx, c.dy - r - 18 * scale - (fs + 20 * scale) / 2), width: label.width + 28 * scale, height: fs + 20 * scale),
      Radius.circular((fs + 20 * scale) / 2),
    );
    canvas.drawRRect(chip, Paint()..color = navPinLabel.withValues(alpha: navPinLabel.a * opacity));
    label.paint(canvas, chip.center - Offset(label.width / 2, label.height / 2));
  }

  /// a circle of [radius] m on the ground at ([x], [y]), as seen
  Path? _groundCircle(double x, double y, double ground, double radius) {
    const n = 24;
    return _polygon([
      for (var i = 0; i < n; i++) [x + radius * cos(2 * pi * i / n), y + radius * sin(2 * pi * i / n), ground],
    ]);
  }

  // -- the turn --

  void _turnChevrons(Canvas canvas, Size size, double distance, TurnShape turn, double opacity) {
    final ground = _ground;
    final spots = turnChevrons(SmoothedPath.xs, state.navPath.ys, distance, turn);
    // the ones on screen, in the route's order: the pulse runs along them, into the turn
    final screen = Offset.zero & size;
    final shown = <(double, double, double, double)>[];  // x, y, heading, how much it shows
    for (final (x, y, h) in spots) {
      final (_, _, show) = chevronSolid(x, y, ground - chevronHover, h);
      final at = _project([x, y, ground - chevronHover]);
      if (show * opacity <= 0.02 || at == null || !screen.inflate(40 * scale).contains(at)) continue;
      shown.add((x, y, h, show * opacity));
    }
    final t = (time?.value.inMicroseconds ?? 0) / 1e6;
    final pulsed = [
      for (var i = 0; i < shown.length; i++) (shown[i], chevronPulse(i, shown.length, t)),
    ];
    // furthest first, so nearer ones cover them
    pulsed.sort((a, b) => b.$1.$1.compareTo(a.$1.$1));
    for (final ((x, y, h, alpha), p) in pulsed) {
      final (front, back, _) = chevronSolid(x, y, ground - chevronHover, h, size: 1 + 0.18 * p);
      _solid(canvas, front, back, alpha * (0.8 + 0.2 * p), pulse: p);
    }
  }

  void _solid(Canvas canvas, List<List<double>> front, List<List<double>> back, double alpha, {double edge = 3, double pulse = 0}) {
    final face = _polygon(front);
    if (face == null) return;
    final sides = <Path>[];
    for (var i = 0; i < front.length; i++) {
      final j = (i + 1) % front.length;
      final side = _polygon([front[i], front[j], back[j], back[i]]);
      if (side == null) return;
      sides.add(side);
    }
    // the pulse's halo: a wide soft bloom, only on the one or two chevrons it's on
    if (pulse > 0.05) {
      canvas.drawPath(
        face,
        Paint()
          ..color = navPulseHalo.withValues(alpha: (pulse * alpha * 1.2).clamp(0.0, 1.0).toDouble())
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 22 * scale),
      );
    }
    final glow = Paint()
      ..color = navChevronFace.withValues(alpha: 0.55 * alpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * scale);
    canvas.drawPath(face, glow);
    final sidePaint = Paint()..color = Color.lerp(navChevronSide, navPulseSide, pulse)!.withValues(alpha: alpha);
    for (final s in sides) {
      canvas.drawPath(s, sidePaint);
    }
    canvas.drawPath(face, Paint()..color = Color.lerp(navChevronFace, navPulseFace, pulse)!.withValues(alpha: alpha));
    canvas.drawPath(
      face,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge * scale
        ..strokeJoin = StrokeJoin.round
        ..color = Color.lerp(navChevronEdge, Colors.white, pulse)!.withValues(alpha: alpha),
    );
  }

  // -- the lanes --

  void _lanePanels(Canvas canvas, List<NavLane> lanes, LaneAdvice advice) {
    final ground = _ground;
    const x = lanePanelAhead;
    // the lanes the model sees at the panels' distance: between which of its lines
    final lineYs = state.navPanelLines.ys;
    for (final (offset, a, b) in const [(-1, 0, 1), (0, 1, 2), (1, 2, 3)]) {
      final ya = lineYs[a], yb = lineYs[b];
      if (ya == null || yb == null) continue;
      final width = yb - ya;
      if (width < 2.4 || width > 4.8) continue;
      final valid = advice.validAt(lanes, offset);
      if (valid == null) continue;  // not clear which lane that is
      final lane = advice.laneAt(lanes, offset);
      _panel(canvas, x, (ya + yb) / 2, ground - lanePanelHeight, min(2.3, width * 0.66), valid, lane);
    }
  }

  void _panel(Canvas canvas, double x, double y, double z, double w, bool valid, NavLane? lane) {
    final h = w * 0.9;
    final corners = [
      [x, y - w / 2, z - h / 2],
      [x, y + w / 2, z - h / 2],
      [x, y + w / 2, z + h / 2],
      [x, y - w / 2, z + h / 2],
    ];
    final pts = [for (final c in corners) _project(c)];
    if (pts.any((p) => p == null)) return;
    final rect = Rect.fromPoints(pts[0]!, pts[2]!);
    final r = RRect.fromRectAndRadius(rect, Radius.circular(rect.width * 0.12));
    if (valid) {
      canvas.drawRRect(
        r.inflate(rect.width * 0.08),
        Paint()
          ..color = navLaneGood.withValues(alpha: 0.5)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, rect.width * 0.18),
      );
    }
    canvas.drawRRect(r, Paint()..color = (valid ? navLaneGood : navLaneOther).withValues(alpha: valid ? 0.92 : 0.75));
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = max(1.5, rect.width * 0.05)
        ..color = valid ? navLaneGoodEdge : navLaneOtherEdge,
    );
    if (lane == null) return;
    final icon = laneArrowIcon(lane.arrow);
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: rect.height * 0.85,
          color: valid ? Colors.white : const Color(0xFF8B939C),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, rect.center - Offset(tp.width / 2, tp.height / 2));
  }

  /// three small ">" stepping from the truck's lane across the line into the next one
  void _moveOver(Canvas canvas, LaneView view, int move) {
    final ground = _ground;
    final heading = move > 0 ? pi / 2 : -pi / 2;  // straight across: right is +y
    // furthest first; each further one sits further across, the middle one on the line
    for (final (x, f) in const [(30.0, 0.95), (22.0, 0.6), (15.0, 0.25)]) {
      final y = view.centre + move * view.width * f;
      final (front, back, _) = chevronSolid(x, y, ground - 1.5, heading, size: 0.55, thickness: 0.2);
      _solid(canvas, front, back, 1.0, edge: 2);
    }
  }

  @override
  bool shouldRepaint(NavGuidancePainter old) =>
      old._version != _version ||
      old.carSpaceTransform != carSpaceTransform ||
      old.scale != scale ||
      old.time != time ||
      old.destinationName != destinationName;
}

/// what the model sees around the truck, 15 m ahead
LaneView? modelLaneView(UIState st) => laneViewAt(
      lineX: st.laneLineX,
      lineY: st.laneLineY,
      lineProbs: st.laneLineProbs,
      edgeX: st.roadEdgeX,
      edgeY: st.roadEdgeY,
      edgeStds: st.roadEdgeStds,
    );

/// whether there's anything to draw: navigating with a turn ahead, lanes to show, or arriving
bool navGuidanceWanted(UIState st) =>
    st.navigating &&
    (turnShape(st.navManeuverType, st.navManeuverModifier) != null || st.navLanes.isNotEmpty || st.navManeuverType == 'arrive');
