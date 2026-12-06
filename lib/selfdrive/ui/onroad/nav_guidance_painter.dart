// While navigating: glowing 3D chevrons hovering over the route into the next turn, a panel
// over each lane the model sees saying whether it's the lane to be in, and ">>>" to move over
// when it's clear that's needed (design: claude/riview-3d-turn-chevrons-design.md; the
// geometry is nav_guidance.dart). Drawn through the same calibrated transform as the path.

import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:opview/common/transformations.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/nav/nav_guidance.dart';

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

  const NavGuidanceLayer({super.key, required this.state, required this.carSpaceTransform, required this.scale});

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

  /// animate only while the chevrons show
  void _sync() {
    final st = widget.state;
    final want = turnShape(st.navManeuverType, st.navManeuverModifier) != null && turnGuidanceOpacity(st.navTurn.value) > 0;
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
        ),
      );
}

class NavGuidancePainter extends CustomPainter {
  final UIState state;
  final List<List<double>> carSpaceTransform;
  final double scale;  // screen height / 1080
  /// the animation's clock: the pulse runs on it, and each tick repaints
  final ValueListenable<Duration>? time;
  final int _version;

  NavGuidancePainter({required this.state, required this.carSpaceTransform, required this.scale, this.time})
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
      old._version != _version || old.carSpaceTransform != carSpaceTransform || old.scale != scale || old.time != time;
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

/// whether there's anything to draw: navigating with a turn ahead, or lanes to show
bool navGuidanceWanted(UIState st) =>
    st.navigating && (turnShape(st.navManeuverType, st.navManeuverModifier) != null || st.navLanes.isNotEmpty);
