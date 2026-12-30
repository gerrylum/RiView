// The TRUCK/SUV page's drawings: the R1T or R1S seen from above (the tire and power split cards), and the efficiency
// of the last drives as bars.
//
// The top views are our own outlines at the real proportions (length, width, wheelbase, front overhang), not traced
// from any drawing (Gerry 2026-12-24). The wheels sit just outside the body, so a colour or a fill reads clearly.

import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';

/// metres: length, body width, front overhang, wheelbase
const _r1t = (5.51, 2.08, 0.95, 3.45);
const _r1s = (5.10, 2.08, 0.95, 3.08);

const _body = Color(0xFF3A3D42);
const _edge = Color(0xFF6B7079);
const _glass = Color(0xFF141518);
const _panel = Color(0xFF2E3135);
const _line = Color(0xFF555A61);
const _wheelEmpty = Rv.raised;

/// a wheel: a solid colour (fill null), or filled from the bottom by [fill] (0..1) in [color]
typedef WheelPaint = ({double? fill, Color color});

/// the vehicle's aspect (width / height) with its wheels, for laying it out
double vehicleAspect(bool suv) {
  final (l, w, _, _) = suv ? _r1s : _r1t;
  return (w + 2 * 0.30 + 0.1) / (l + 0.2);
}

class VehicleTopDownPainter extends CustomPainter {
  /// the R1S's long roof instead of the R1T's cab and bed
  final bool suv;

  /// fl, fr, rl, rr; a missing wheel is drawn plain grey
  final Map<String, WheelPaint> wheels;

  const VehicleTopDownPainter({required this.suv, required this.wheels});

  @override
  void paint(Canvas canvas, Size size) {
    final (l, w, fo, wb) = suv ? _r1s : _r1t;
    // fit the whole vehicle with its wheels, centred
    final s = min(size.height / (l + 0.2), size.width / (w + 2 * 0.30 + 0.1));
    final tireW = 0.30 * s, tireL = 0.86 * s;
    final x0 = (size.width - w * s) / 2, y0 = (size.height - l * s) / 2;
    double x(double m) => x0 + m * s;
    double y(double m) => y0 + m * s;
    final stroke = 0.04 * s;
    Paint fill(Color c) => Paint()..color = c;
    Paint outline(Color c, [double? width]) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = width ?? stroke;
    RRect box(double left, double top, double width, double height, double r) =>
        RRect.fromLTRBR(x(left), y(top), x(left + width), y(top + height), Radius.circular(r * s));

    // mirrors
    for (final left in [true, false]) {
      final mx = left ? x(0) - 0.16 * s : x(w);
      final r = RRect.fromLTRBR(mx, y(1.62), mx + 0.16 * s, y(1.84), Radius.circular(0.05 * s));
      canvas.drawRRect(r, fill(_body));
      canvas.drawRRect(r, outline(_edge, stroke * 0.75));
    }

    // body: a slight taper toward the nose, rounded front corners, squarer rear, wheel arches standing out a little
    const t = 0.07, f = 0.045, a = 0.62;
    final rf = 0.42 * s, rr = 0.30 * s;
    final fa = fo, ra = fo + wb;
    final body = Path()
      ..moveTo(x(t) + rf, y(0))
      ..lineTo(x(w - t) - rf, y(0))
      ..quadraticBezierTo(x(w - t), y(0), x(w - t * 0.3 - f), y(0.42))
      ..lineTo(x(w - f), y(fa - a))
      ..quadraticBezierTo(x(w + f * 0.6), y(fa), x(w - f), y(fa + a))
      ..lineTo(x(w - f), y(ra - a))
      ..quadraticBezierTo(x(w + f * 0.6), y(ra), x(w - f), y(ra + a))
      ..lineTo(x(w - f), y(l) - rr)
      ..quadraticBezierTo(x(w - f), y(l), x(w - f) - rr, y(l))
      ..lineTo(x(f) + rr, y(l))
      ..quadraticBezierTo(x(f), y(l), x(f), y(l) - rr)
      ..lineTo(x(f), y(ra + a))
      ..quadraticBezierTo(x(-f * 0.6), y(ra), x(f), y(ra - a))
      ..lineTo(x(f), y(fa + a))
      ..quadraticBezierTo(x(-f * 0.6), y(fa), x(f), y(fa - a))
      ..lineTo(x(t * 0.3 + f), y(0.42))
      ..quadraticBezierTo(x(t), y(0), x(t) + rf, y(0))
      ..close();
    canvas.drawPath(body, fill(_body));
    canvas.drawPath(body, outline(_edge, stroke * 1.3));

    // the light bar across the nose, the hood seams, the windshield
    canvas.drawRRect(box(0.22, 0.05, w - 0.44, 0.04, 0.02), fill(const Color(0xFF5A5F66)));
    canvas.drawLine(Offset(x(0.30), y(0.25)), Offset(x(0.36), y(1.40)), outline(_line));
    canvas.drawLine(Offset(x(w - 0.30), y(0.25)), Offset(x(w - 0.36), y(1.40)), outline(_line));
    canvas.drawPath(
        Path()
          ..moveTo(x(0.30), y(1.48))
          ..quadraticBezierTo(x(w / 2), y(1.40), x(w - 0.30), y(1.48))
          ..lineTo(x(w - 0.22), y(2.08))
          ..lineTo(x(0.22), y(2.08))
          ..close(),
        fill(_glass));

    if (!suv) {
      // cab roof with its glass, the rear window, the gear tunnel, the bed under its cover, the tailgate
      canvas.drawRRect(box(0.24, 2.14, w - 0.48, 0.92, 0.08), fill(_panel));
      canvas.drawRRect(box(0.36, 2.22, w - 0.72, 0.74, 0.06), fill(_glass));
      canvas.drawRRect(box(0.30, 3.10, w - 0.60, 0.10, 0.02), fill(_glass));
      final tunnel = box(0.06, 3.30, w - 0.12, 0.20, 0.03);
      canvas.drawRRect(tunnel, fill(_panel));
      canvas.drawRRect(tunnel, outline(_line, stroke * 0.7));
      const bedTop = 3.58;
      final bedBottom = l - 0.10;
      final bed = box(0.14, bedTop, w - 0.28, bedBottom - bedTop, 0.06);
      canvas.drawRRect(bed, fill(_panel));
      canvas.drawRRect(bed, outline(_line));
      for (var i = 1; i < 7; i++) {
        final yy = y(bedTop + (bedBottom - bedTop) * i / 7);
        canvas.drawLine(Offset(x(0.20), yy), Offset(x(w - 0.20), yy), outline(_line, stroke * 0.7));
      }
      canvas.drawLine(Offset(x(0.12), y(l - 0.05)), Offset(x(w - 0.12), y(l - 0.05)), outline(_edge));
    } else {
      // one long roof with its split glass panel, the roof rails, the spoiler, the rear glass
      canvas.drawRRect(box(0.24, 2.14, w - 0.48, 2.42, 0.10), fill(_panel));
      canvas.drawRRect(box(0.38, 2.24, w - 0.76, 1.55, 0.07), fill(_glass));
      canvas.drawLine(Offset(x(0.38), y(3.18)), Offset(x(w - 0.38), y(3.18)), outline(_panel, 0.08 * s));
      for (final rx in [0.30, w - 0.34]) {
        canvas.drawRRect(box(rx, 2.30, 0.04, 2.2, 0.01), fill(_edge));
      }
      canvas.drawRRect(box(0.24, 4.56, w - 0.48, 0.05, 0.02), fill(_edge));
      canvas.drawPath(
          Path()
            ..moveTo(x(0.26), y(4.62))
            ..lineTo(x(w - 0.26), y(4.62))
            ..lineTo(x(w - 0.34), y(4.98))
            ..lineTo(x(0.34), y(4.98))
            ..close(),
          fill(_glass));
    }

    // wheels, just outside the body
    for (final (pos, axle) in [('fl', fa), ('fr', fa), ('rl', ra), ('rr', ra)]) {
      final paint = wheels[pos] ?? (fill: null, color: const Color(0xFFBFBFBF));
      final left = pos[1] == 'l';
      final wx = left ? x(0) - tireW - 0.05 * s : x(w) + 0.05 * s;
      final r = RRect.fromLTRBR(wx, y(axle) - tireL / 2, wx + tireW, y(axle) + tireL / 2, Radius.circular(tireW * 0.3));
      final level = paint.fill;
      if (level == null) {
        canvas.drawRRect(r, fill(paint.color));
        continue;
      }
      canvas.drawRRect(r, fill(_wheelEmpty));
      final h = tireL * level.clamp(0.0, 1.0);
      if (h > 0) {
        canvas.save();
        canvas.clipRRect(r);
        canvas.drawRect(Rect.fromLTRB(r.left, r.bottom - h, r.right, r.bottom), fill(paint.color));
        canvas.restore();
      }
      canvas.drawRRect(r, outline(_edge, stroke * 0.75));
    }
  }

  @override
  bool shouldRepaint(VehicleTopDownPainter old) => old.suv != suv || !_sameWheels(old.wheels, wheels);

  static bool _sameWheels(Map<String, WheelPaint> a, Map<String, WheelPaint> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

/// the last drives' efficiency as bars with the value inside, the drive in progress as a white bar labelled Now, and a
/// dashed line at the average. Sizes are Rv points times [scale]; the labels in [fontFamily] (the app's, so no tofu)
class EfficiencyChartPainter extends CustomPainter {
  final List<double> drives;  // in the driver's units, oldest first
  final double? now;
  final double? average;
  final double scale;
  final String? fontFamily;

  const EfficiencyChartPainter({required this.drives, this.now, this.average, required this.scale, this.fontFamily});

  static const _barColor = Rv.blue;
  static const _avgColor = Rv.orange;
  static const _labelColor = Rv.text3;

  @override
  void paint(Canvas canvas, Size size) {
    final values = [...drives, if (now != null) now!];
    if (values.isEmpty) return;
    final u = scale;
    final axisW = 24 * u, labelH = 16 * u, top = 8 * u, font = Rv.label.fontSize! * u;
    final baseY = size.height - labelH;
    final top0 = max(values.reduce(max), average ?? 0) * 1.12;
    final maxV = max(top0, 0.5);
    double yOf(double v) => baseY - (v / maxV) * (baseY - top);
    // the axis: at most about four lines, at round steps
    final grid = Paint()
      ..color = Rv.line
      ..strokeWidth = 1;
    final step = axisStep(maxV.toDouble());
    for (var v = step; v < maxV; v += step) {
      canvas.drawLine(Offset(axisW, yOf(v)), Offset(size.width, yOf(v)), grid);
      _text(canvas, step < 1 ? v.toStringAsFixed(1) : v.toStringAsFixed(0), Offset(0, yOf(v)), font, _labelColor, align: _Align.leftMiddle);
    }
    final avg = average;
    if (avg != null) {
      final dash = Paint()
        ..color = _avgColor
        ..strokeWidth = 1.5 * u;
      final yy = yOf(avg);
      for (var xx = axisW; xx < size.width; xx += 8 * u) {
        canvas.drawLine(Offset(xx, yy), Offset(min(xx + 4 * u, size.width), yy), dash);
      }
    }
    // ten slots, so the bars keep their width as drives build up
    final slots = max(values.length, drives.length < 10 && now != null ? 11 : 10);
    final gap = 6 * u;
    final barW = (size.width - axisW - 4 * u - gap * (slots - 1)) / slots;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final isNow = now != null && i == values.length - 1;
      final left = axisW + 4 * u + i * (barW + gap);
      final rect = RRect.fromLTRBR(left, yOf(v), left + barW, baseY, Radius.circular(4 * u));
      canvas.drawRRect(rect, Paint()..color = isNow ? Colors.white : _barColor);
      final insideTop = yOf(v) + 4 * u;
      if (baseY - insideTop > 14 * u && barW > 20 * u) {
        _text(canvas, v.toStringAsFixed(1), Offset(left + barW / 2, insideTop), font, const Color(0xFF0B0C0D),
            align: _Align.topCentre, bold: true);
      }
      if (isNow) _text(canvas, 'Now', Offset(left + barW / 2, baseY + 4 * u), font, Colors.white, align: _Align.topCentre, bold: true);
    }
  }

  /// a round step (0.5, 1, 2, 5, 10, ...) giving at most four lines under [top]
  static double axisStep(double top) {
    for (var mag = 0.1; ; mag *= 10) {
      for (final m in const [5.0, 10.0, 20.0]) {
        final step = mag * m / 10;
        if (top / step <= 4.5) return step;
      }
    }
  }

  void _text(Canvas canvas, String s, Offset at, double size, Color color, {required _Align align, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: fontFamily, color: color, fontSize: size, fontWeight: bold ? FontWeight.w800 : FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    final o = switch (align) {
      _Align.leftMiddle => Offset(at.dx, at.dy - tp.height / 2),
      _Align.topCentre => Offset(at.dx - tp.width / 2, at.dy),
    };
    tp.paint(canvas, o);
    tp.dispose();
  }

  @override
  bool shouldRepaint(EfficiencyChartPainter old) =>
      old.now != now || old.average != average || old.scale != scale || old.fontFamily != fontFamily || !_listEquals(old.drives, drives);

  static bool _listEquals(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

enum _Align { leftMiddle, topCentre }
