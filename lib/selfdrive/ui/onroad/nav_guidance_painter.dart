// While navigating: glowing 3D chevrons hovering over the route into the next turn, a panel
// over each lane the model sees saying whether it's the lane to be in, and ">>>" to move over
// when it's clear that's needed (design: claude/riview-3d-turn-chevrons-design.md; the
// geometry is nav_guidance.dart). Drawn through the same calibrated transform as the path.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/common/transformations.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/nav/nav_guidance.dart';

const navChevronFace = Color(0xFF3D8BFF);
const navChevronSide = Color(0xFF1E56B8);
const navChevronEdge = Color(0xFFA9D0FF);
const navLaneGood = Color(0xFF22C55E);
const navLaneGoodEdge = Color(0xFFB6F5CC);
const navLaneOther = Color(0xFF2A2F35);
const navLaneOtherEdge = Color(0xFF9AA3AD);

/// the lane panels hang this far ahead and this high, over the lanes the model sees
const lanePanelAhead = 42.0;
const lanePanelHeight = 5.4;

/// a lane arrow as an icon
IconData laneArrowIcon(String direction) => switch (direction) {
      'left' => Icons.turn_left,
      'right' => Icons.turn_right,
      'slightLeft' => Icons.turn_slight_left,
      'slightRight' => Icons.turn_slight_right,
      _ => Icons.straight,
    };

class NavGuidancePainter extends CustomPainter {
  final UIState state;
  final List<List<double>> carSpaceTransform;
  final double scale;  // screen height / 1080
  final int _version;

  NavGuidancePainter({required this.state, required this.carSpaceTransform, required this.scale}) : _version = state.version;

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
    final opacity = turnGuidanceOpacity(distance);
    if (shape != null && opacity > 0) _turnChevrons(canvas, distance, shape, opacity);
  }

  // -- the turn --

  void _turnChevrons(Canvas canvas, double distance, TurnShape turn, double opacity) {
    final ground = _ground;
    final spots = turnChevrons(state.pathX, state.pathY, distance, turn);
    // furthest first, so nearer ones cover them
    final solids = [
      for (final (x, y, h) in spots) chevronSolid(x, y, ground - chevronHover, h),
    ]..sort((a, b) => b.$1[0][0].compareTo(a.$1[0][0]));
    for (final (front, back, show) in solids) {
      final alpha = show * opacity;
      if (alpha <= 0.02) continue;
      _solid(canvas, front, back, alpha);
    }
  }

  void _solid(Canvas canvas, List<List<double>> front, List<List<double>> back, double alpha, {double edge = 3}) {
    final face = _polygon(front);
    if (face == null) return;
    final sides = <Path>[];
    for (var i = 0; i < front.length; i++) {
      final j = (i + 1) % front.length;
      final side = _polygon([front[i], front[j], back[j], back[i]]);
      if (side == null) return;
      sides.add(side);
    }
    final glow = Paint()
      ..color = navChevronFace.withValues(alpha: 0.55 * alpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * scale);
    canvas.drawPath(face, glow);
    final sidePaint = Paint()..color = navChevronSide.withValues(alpha: alpha);
    for (final s in sides) {
      canvas.drawPath(s, sidePaint);
    }
    canvas.drawPath(face, Paint()..color = navChevronFace.withValues(alpha: alpha));
    canvas.drawPath(
      face,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge * scale
        ..strokeJoin = StrokeJoin.round
        ..color = navChevronEdge.withValues(alpha: alpha),
    );
  }

  // -- the lanes --

  void _lanePanels(Canvas canvas, List<NavLane> lanes, LaneAdvice advice) {
    final ground = _ground;
    const x = lanePanelAhead;
    // the lanes the model sees at the panels' distance: between which of its lines
    final lineYs = [for (var i = 0; i < 4; i++) state.laneLineProbs[i] >= 0.5 ? lineYAt(state.laneLineX[i], state.laneLineY[i], x) : null];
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
      old._version != _version || old.carSpaceTransform != carSpaceTransform || old.scale != scale;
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
