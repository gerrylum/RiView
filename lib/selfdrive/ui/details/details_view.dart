// Details view — everything from the old Detailed layout, with the camera in a small
// window. Opened from Details in the menu column; the menu and status bar stay.
//
//   row 1: STEERING (wide)                          | camera window (16:9, PipLayout)
//   row 2: LONGITUDINAL | LEAD | DRIVER & ROAD (three equal cards)
//
// a phone held upright, with the camera above it (no camera window): the cards condensed to
// four rows of their key figures, like Rivian's list cards (the title over a small chip, then the figures)
//
// the grid is in the redesign mockup's pixels for a 1770x916 camera area, scaled by `unit`; what is in the cards
// takes Rv's tokens, times `k` (Rv.scale, held to what the grid has room for)

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/details_format.dart';
import 'package:opview/selfdrive/ui/onroad/enhanced/enhanced_layout.dart';
import 'package:opview/selfdrive/ui/onroad/exp_button.dart' show angleColor, torqueColor;
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/throttled.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

const detailsRefWidth = 1770.0;
const detailsRefHeight = 916.0;
const detailsCameraWidth = 700.0;
const detailsCameraHeight = 394.0;  // 16:9, and the height of the first row
const _pad = 20.0;
const _gap = 16.0;

/// upright, the steering card is taller: its graph goes under the figures
const detailsUprightSteeringHeight = 640.0;

/// upright, the four condensed cards under the camera: their rows, the gaps and the room they take (iOS points)
const detailsCompactRowHeight = 56.5;
const detailsCompactGap = Rv.s8;
const detailsCompactHeight = 4 * detailsCompactRowHeight + 3 * detailsCompactGap;

/// the bottom cards' height: what is left under the first row
const detailsCardHeight = detailsRefHeight - 2 * _pad - detailsCameraHeight - _gap;

/// sideways, both Details pages (DRIVE and TRUCK) on one grid of three equal columns: the first row a wide card over
/// two of them and [side] (the camera, the tires) over the third, the second row three cards. Every edge lines up, and
/// switching pages moves nothing. A phone's rows share the height evenly: its 16:9 rows leave the second too short
Widget detailsGrid(double u, {required bool phone, required Widget wide, required Widget side, required List<Widget> bottom}) {
  return LayoutBuilder(builder: (context, c) {
    // a group's tight gap (Rv.s8), as between the tiles and the cards upright: the page's groups are further apart
    final gap = Rv.s8 * Rv.scale(context);
    final column = (c.maxWidth - 2 * gap) / 3;
    // the rows fill the page: DRIVE (the status bar under it) and TRUCK (the page's full height) both reach its bottom
    final top = phone ? (c.maxHeight - gap) / 2 : (c.maxHeight - gap) * detailsCameraHeight / (detailsCameraHeight + detailsCardHeight);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: top,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: wide), SizedBox(width: gap), SizedBox(width: column, child: side)]),
      ),
      SizedBox(height: gap),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < bottom.length; i++) ...[if (i > 0) SizedBox(width: gap), Expanded(child: bottom[i])],
        ]),
      ),
    ]);
  });
}

/// unit for a Details area of [size]; upright the camera window spans the width
double detailsUnit(Size size) => size.height > size.width
    ? size.width / (detailsCameraWidth + 2 * _pad)
    : min(size.width / detailsRefWidth, size.height / detailsRefHeight);

/// the cards' token multiplier for a grid of [unit]: this screen's Rv.scale, but no more than the grid's cards have room
/// for (a head unit's camera window leaves its cards about a phone's sizes)
double detailsTokenScale(BuildContext context, double unit) => min(Rv.scale(context), unit * 1.6);

// -- colours --

const _labelColor = Rv.text3;
const _green = Rv.accent;
const _orange = Rv.orange;
const _blue = Rv.blue;
const _red = Rv.red;
const _dim = Rv.text3;

/// the steering angle scale runs this far each way: a full turn (Gerry 2026-11-06)
const detailsAngleRange = 360.0;

/// the following gap bar: red under, orange to, green from
const detailsGapTooClose = 0.8;  // s
const detailsGapClose = 1.4;     // s
const detailsGapScale = 3.0;     // s at the right end of the bar

/// a Rivian's Road screen is on its TRUCK/SUV page (Rivian's data) rather than the driving view; for this run of the app
final detailsTruckPage = ValueNotifier<bool>(false);

class DetailsView extends StatelessWidget {
  final UIState uiState;

  /// the camera, already laid out for a small window (PipLayout); null: the cards alone, one
  /// under the other (a phone's Road screen, which shows the camera itself)
  final Widget? cameraWindow;

  /// a phone: the head unit's cards, their text kept at a phone's smallest readable sizes (scaled
  /// to a phone's camera area, the mockup's labels read at 6 to 8 pt)
  final bool phone;

  const DetailsView({super.key, required this.uiState, this.cameraWindow, this.phone = false});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final camera = cameraWindow;
      if (camera == null) {
        return KeyedSubtree(
          key: const ValueKey('detailsView'),
          child: ThrottledByVersion(state: uiState, builder: (_) => _Cards(st: uiState, u: 1, k: 1, camera: null).compact()),
        );
      }
      final upright = c.maxHeight > c.maxWidth;
      final u = detailsUnit(c.biggest);
      final k = detailsTokenScale(context, u);
      final cards = ThrottledByVersion(
        state: uiState,
        builder: (_) => _Cards(st: uiState, u: u, k: k, camera: camera, upright: upright, phone: phone),
      );
      return Container(
        key: const ValueKey('detailsView'),
        // the app's own background: a shade apart, the camera area's rounded corners showed as a frame around the cards
        color: Rv.bg,
        // TRUCK's padding too (truck_view.dart)
        padding: EdgeInsets.all(Rv.s8 * k),
        child: cards,
      );
    });
  }
}

/// "DRIVER & ROAD" -> "Driver & road"
String _sentence(String title) => title[0] + title.substring(1).toLowerCase();

class _Cards extends StatelessWidget {
  final UIState st;
  final double u;

  /// Rv's token sizes times this (detailsTokenScale)
  final double k;
  final Widget? camera;
  final bool upright;
  final bool phone;

  const _Cards({required this.st, required this.u, required this.k, required this.camera, this.upright = false, this.phone = false});

  /// [s] at this screen's size, on one line; on a phone never under [floor] pt
  TextStyle _ts(TextStyle s, {double floor = 11, Color? color}) {
    final size = s.fontSize! * k;
    return s.copyWith(fontSize: phone ? max(size, floor) : size, height: 1.0, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final cam = camera;
    final window = cam == null
        ? null
        : ClipRRect(key: const ValueKey('detailsCamera'), borderRadius: BorderRadius.circular(Rv.rCard * Rv.scale(context)), child: cam);
    if (upright) {
      final gap = SizedBox(height: _gap * u);
      Widget card(double h, Widget child) => SizedBox(height: h * u, child: child);
      return ListView(padding: EdgeInsets.zero, children: [
        if (window != null) ...[card(detailsCameraHeight, window), gap],
        card(detailsUprightSteeringHeight, _steering()),
        for (final c in [_longitudinal(), _lead(), _driverAndRoad()]) ...[gap, card(detailsCardHeight, c)],
      ]);
    }
    return detailsGrid(u, phone: phone, wide: _steering(), side: window!, bottom: [_longitudinal(), _lead(), _driverAndRoad()]);
  }

  // -- a phone held upright --

  /// the four cards as rows of their key figures (iOS points), in the room the shell keeps for them under the camera
  /// (detailsCompactHeight): the page with the video never scrolls
  Widget compact() {
    final (String mode, Color modeColor) = _mode();
    final on = st.latActive;
    final lead = enhancedShowsLead(st.status) ? st.activeLead : null;
    double numOf(Map<String, dynamic> m, String k) => (m[k] as num?)?.toDouble() ?? 0.0;
    final dRel = lead == null ? 0.0 : numOf(lead, 'dRel'), vRel = lead == null ? 0.0 : numOf(lead, 'vRel');
    final warn = lead == null ? _dim : leadWarnColor(leadWarnLevel(dRel, vRel));
    final (distance, distanceUnit) = lead == null ? (enhancedNoLeadValue, '') : _split(formatLeadDistance(dRel, st.isMetric));
    final gap = lead != null && st.vEgo > 0.5 ? dRel / st.vEgo : null;
    final ttl = lead == null ? null : timeToLead(dRel, vRel);
    final pedals = [if (st.gasPressed) 'GAS', if (st.brakePressed) 'BRAKE'];
    final seen = st.dmSeen;
    final attention = st.dmAwarenessPercent.clamp(0.0, 100.0).toDouble();
    final probs = st.laneLineProbs;
    String prob(int i) => i < probs.length ? probs[i].clamp(0.0, 1.0).toStringAsFixed(2) : detailedNoValue;
    final signal = st.leftBlinker ? '◀ SIGNAL' : (st.rightBlinker ? 'SIGNAL ▶' : null);
    final bsm = [if (st.leftBlindspot) 'BSM L', if (st.rightBlindspot) 'BSM R'];
    final rows = [
      _row('STEERING', [
        (mode, modeColor),
        if (on && st.lateralSaturated) ('SATURATED', _orange),
      ], [
        _fig('TARGET', on ? formatSteeringAngle(st.targetSteeringAngleDeg) : detailedNoValue),
        _fig('ACTUAL', formatSteeringAngle(st.steeringAngleDeg), color: _blue),
        _fig('TORQUE', on ? '${(st.torqueOutput * 100).round()}%' : detailedNoValue),
      ]),
      _row('SPEED', [
        (st.cruiseEnabled ? 'ACC ON' : 'ACC OFF', st.cruiseEnabled ? _green : _dim),
      ], [
        _fig('COMMAND', st.longActive ? _accel(st.accelCommand) : detailedNoValue),
        _fig('ACTUAL', _accel(st.aEgo)),
        _fig('PEDALS', pedals.isEmpty ? detailedNoValue : pedals.join('+'), color: pedals.isEmpty ? _dim : _orange),
      ]),
      _row('LEAD', [
        if (lead != null) (st.leadRadarRecent ? 'RADAR' : 'VISION', _blue),
      ], [
        // DISTANCE is cut off in a row of four figures on a phone held upright
        _fig('DIST', distanceUnit.isEmpty ? distance : '$distance $distanceUnit', color: warn),
        _fig('GAP', gap == null ? enhancedNoLeadValue : '${gap.toStringAsFixed(1)} s', color: warn),
        _fig('CLOSING', lead == null ? enhancedNoLeadValue : formatLeadRelSpeed(vRel, st.speedConv, st.isMetric ? 'km/h' : 'mph'),
            color: lead == null ? _dim : Rv.text),
        // always there, so the other figures never move
        _fig('IMPACT', ttl != null && ttl < 99 ? '${ttl.toStringAsFixed(1)} s' : (lead == null ? enhancedNoLeadValue : detailedNoValue),
            color: lead == null ? _dim : Rv.text),
      ]),
      _row('DRIVER', [
        if (seen) st.dmFaceDetected ? ('FACE', _green) : ('NO FACE', _orange),
        if (signal != null) (signal, _orange),
        for (final b in bsm) (b, _orange),
      ], [
        _fig('ATTENTION', seen ? '${attention.round()}%' : detailedNoValue, color: seen && st.dmAwarenessUnfull ? _orange : Rv.text),
        _fig('LEFT LANE', prob(1)),
        _fig('RIGHT LANE', prob(2)),
      ]),
    ];
    // the rows share the room: a short phone's camera leaves less (never under 40 pt a row; they aren't buttons), a tall one's more
    return LayoutBuilder(builder: (context, c) {
      final h = ((c.maxHeight - (rows.length - 1) * detailsCompactGap) / rows.length).clamp(40.0, 64.0);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < rows.length; i++) ...[if (i > 0) const SizedBox(height: detailsCompactGap), SizedBox(height: h, child: rows[i])],
      ]);
    });
  }

  /// a card as one row: the title over its first tag on the left, the figures across, any further tags after them
  Widget _row(String title, List<(String, Color)> tags, List<Widget> figures) {
    return Container(
      key: ValueKey('detailsCard_$title'),
      padding: const EdgeInsets.symmetric(horizontal: Rv.cardPad),
      decoration: Rv.cardBox(),
      child: Row(children: [
        SizedBox(
          width: 84,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(_sentence(title), maxLines: 1, style: Rv.headline.copyWith(height: 1.0)),
            for (final (text, color) in tags.take(1)) ...[const SizedBox(height: 3), _tag(text, color)],
          ]),
        ),
        for (final f in figures) Expanded(child: Padding(padding: const EdgeInsets.only(right: Rv.s8), child: f)),
        for (final (text, color) in tags.skip(1)) ...[const SizedBox(width: Rv.s4), _tag(text, color)],
      ]),
    );
  }

  /// a small pill under a compact row's title
  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Rv.s8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Rv.rPill)),
        child: Text(text, maxLines: 1, style: Rv.chipText.copyWith(color: color, fontSize: 11)),
      );

  /// a figure: a caps label over its value
  Widget _fig(String label, String value, {Color color = Rv.text}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: Rv.label)),
      const SizedBox(height: 2), // 2, not 4: fits a short phone's 40 pt row
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: Rv.figure.copyWith(color: color))),
    ]);
  }

  (String, Color) _mode() => switch (st.steeringMode) {
        LateralMode.angle => ('ANGLE', angleColor),
        LateralMode.torque => ('TORQUE', torqueColor),
        null => ('OFF', _dim),
      };

  // -- the cards --

  Widget _steering() {
    final on = st.latActive;
    final (String mode, Color modeColor) = _mode();
    final col = SizedBox(width: Rv.s24 * k);
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: _big('TARGET', on ? formatSteeringAngle(st.targetSteeringAngleDeg) : detailedNoValue)),
          col,
          Expanded(child: _big('ACTUAL', formatSteeringAngle(st.steeringAngleDeg), color: _blue)),
        ]),
        SizedBox(height: Rv.s8 * k),
        Row(children: [
          Expanded(child: _kv('Rate', '${st.steeringRateDeg.toStringAsFixed(1)}°/s')),
          col,
          Expanded(child: _kv('Torque cmd', on ? '${(st.torqueOutput * 100).round()}%' : detailedNoValue)),
        ]),
        Row(children: [
          Expanded(child: _kv('Driver torque', st.steeringTorque.toStringAsFixed(1))),
          col,
          Expanded(child: _kv('Lat accel', on ? formatAccelPair(st.latAccelWant, st.latAccelGot) : detailedNoValue)),
        ]),
      ],
    );
    // across the whole card, under the figures and the graph
    final scale = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _legend('STEERING ANGLE', [('▼ target', Rv.text), ('▮ actual', _blue)]),
      SizedBox(height: Rv.s4 * k),
      SizedBox(
        height: 60 * u,
        child: CustomPaint(
          key: const ValueKey('detailsAngleScale'),
          painter: SteeringAngleScalePainter(target: on ? st.targetSteeringAngleDeg : null, actual: st.steeringAngleDeg, unit: u),
        ),
      ),
    ]);
    final right = _trace('LAT ACCEL · 10 s', st.latAccelWantHistory, st.latAccelGotHistory, lo: -2, hi: 2);
    return _card(
      'STEERING',
      [
        _chip(mode, modeColor, solid: true),
        if (on)
          st.lateralSaturated
              ? _chip('SATURATED', _orange, key: const ValueKey('detailsSaturated'))
              : _chip('NOT SATURATED', _green),
      ],
      // a phone sideways: the figures alone, so the card fits without scrolling
      phone && !upright
          ? left
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: upright
                    ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, SizedBox(height: Rv.s16 * k), Expanded(child: right)])
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [Expanded(child: left), SizedBox(width: Rv.s24 * k), Expanded(child: right)],
                      ),
              ),
              SizedBox(height: Rv.s8 * k),
              scale,
            ]),
    );
  }

  Widget _longitudinal() {
    final pedals = [if (st.gasPressed) 'throttle', if (st.brakePressed) 'brake'];
    return _card(
      'LONGITUDINAL',
      [
        _chip(st.cruiseEnabled ? 'ACC ON' : 'ACC OFF', st.cruiseEnabled ? _green : _dim),
        if (st.personality.isNotEmpty) _chip(formatPersonality(st.personality).toUpperCase(), Rv.text2),
      ],
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: _big('COMMAND', st.longActive ? _accel(st.accelCommand) : detailedNoValue, unitText: 'm/s²')),
            SizedBox(width: Rv.s24 * k),
            Expanded(child: _big('ACTUAL', _accel(st.aEgo), unitText: 'm/s²')),
          ]),
          SizedBox(height: Rv.s8 * k),
          _kv('Throttle / brake', pedals.isEmpty ? '— / —' : pedals.join(' + '), color: pedals.isEmpty ? _dim : _orange),
          const Spacer(),
          if (!phone) SizedBox(height: 150 * u, child: _trace('ACCEL · 10 s', st.accelCommandHistory, st.accelActualHistory, lo: -2, hi: 1.5)),
        ],
      ),
    );
  }

  Widget _lead() {
    final lead = enhancedShowsLead(st.status) ? st.activeLead : null;
    double numOf(Map<String, dynamic> m, String k) => (m[k] as num?)?.toDouble() ?? 0.0;
    final figures = SizedBox(width: Rv.s24 * k);
    if (lead == null) {
      return _card(
        'LEAD',
        const [],
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: _big('DISTANCE', enhancedNoLeadValue, color: _dim)),
              figures,
              Expanded(child: _big('GAP', enhancedNoLeadValue, color: _dim)),
            ]),
            SizedBox(height: Rv.s8 * k),
            for (final label in ['Closing', if (!phone) 'Lead speed', 'Time to impact', if (!phone) 'Second lead']) _kv(label, enhancedNoLeadValue, color: _dim),
            const Spacer(),
            if (!phone) _gapBar(null),
          ],
        ),
      );
    }
    final dRel = numOf(lead, 'dRel'), vRel = numOf(lead, 'vRel');
    final warn = leadWarnColor(leadWarnLevel(dRel, vRel));
    final speedUnit = st.isMetric ? 'km/h' : 'mph';
    final (distance, distanceUnit) = _split(formatLeadDistance(dRel, st.isMetric));
    final gap = st.vEgo > 0.5 ? dRel / st.vEgo : null;
    final ttl = timeToLead(dRel, vRel);
    final two = st.leadTwo;
    var second = detailedNoValue;
    if (two != null && isLeadPresent(two) && (numOf(two, 'dRel') - dRel).abs() > 3.0) {
      second = formatLeadDistance(numOf(two, 'dRel'), st.isMetric);
    }
    return _card(
      'LEAD',
      [_chip(st.leadRadarRecent ? 'RADAR + VISION' : 'VISION', _blue)],
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: _big('DISTANCE', distance, unitText: distanceUnit, color: warn)),
            figures,
            Expanded(child: _big('GAP', gap == null ? detailedNoValue : gap.toStringAsFixed(1), unitText: 's', color: warn)),
          ]),
          SizedBox(height: Rv.s8 * k),
          _kv('Closing', formatLeadRelSpeed(vRel, st.speedConv, speedUnit)),
          if (!phone) _kv('Lead speed', '${max(0.0, (st.vEgo + vRel) * st.speedConv).round()} $speedUnit'),
          _kv('Time to impact', ttl != null && ttl < 99 ? '${ttl.toStringAsFixed(1)} s' : detailedNoValue),
          if (!phone) _kv('Second lead', second, color: second == detailedNoValue ? Rv.text : detailedSecondLeadColor),
          const Spacer(),
          if (!phone) _gapBar(gap),
        ],
      ),
    );
  }

  Widget _driverAndRoad() {
    final seen = st.dmSeen;
    final attention = st.dmAwarenessPercent.clamp(0.0, 100.0).toDouble();
    final probs = st.laneLineProbs;
    double prob(int i) => i < probs.length ? probs[i].clamp(0.0, 1.0).toDouble() : 0.0;
    final signal = st.leftBlinker ? '◀ SIGNAL' : (st.rightBlinker ? 'SIGNAL ▶' : null);
    final bsm = [if (st.leftBlindspot) 'LEFT', if (st.rightBlindspot) 'RIGHT'];
    return _card(
      'DRIVER & ROAD',
      [
        if (seen) st.dmFaceDetected ? _chip('FACE DETECTED', _green) : _chip('FACE NOT SEEN', _orange),
        // a phone sideways: along the top (which scales to fit), so they can't push the card's rows over
        if (phone && signal != null) _chip(signal, _orange),
        if (phone && bsm.isNotEmpty) _chip('BSM ${bsm.join(' ')}', _orange),
      ],
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bar('Attention', seen ? attention / 100 : 0, st.dmAwarenessUnfull ? _orange : _green, seen ? '${attention.round()}%' : detailedNoValue),
          if (!phone) ...[_kv('Monitoring', st.dmPolicy.isEmpty ? detailedNoValue : st.dmPolicy), SizedBox(height: Rv.s8 * k)],
          _bar('Left lane line', prob(1), Rv.text, probs.length > 1 ? prob(1).toStringAsFixed(2) : detailedNoValue),
          _bar('Right lane line', prob(2), Rv.text, probs.length > 2 ? prob(2).toStringAsFixed(2) : detailedNoValue),
          const Spacer(),
          if (!phone)
            Wrap(
              spacing: Rv.s8 * k,
              runSpacing: Rv.s8 * k,
              children: [
                if (signal != null) _chip(signal, _orange),
                if (bsm.isNotEmpty) _chip('BSM ${bsm.join(' ')}', _orange),
                _chip('CURV ${st.curvature.toStringAsFixed(4)}', Rv.text2),
              ],
            ),
        ],
      ),
    );
  }

  // -- pieces --

  /// a card: its title and chips along the top, then [body] filling the rest; it never scrolls (a phone sideways leaves
  /// out what doesn't fit)
  Widget _card(String title, List<Widget> chips, Widget body) {
    return Container(
      key: ValueKey('detailsCard_$title'),
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: Rv.chip * k,
            child: Row(children: [
              Text(_sentence(title), maxLines: 1, style: _ts(Rv.headline, floor: 14)),
              SizedBox(width: Rv.s8 * k),
              // the chips scale down rather than push the title
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (var i = 0; i < chips.length; i++) ...[if (i > 0) SizedBox(width: Rv.s8 * k), chips[i]],
                  ]),
                ),
              ),
            ]),
          ),
          SizedBox(height: Rv.s12 * k),
          Expanded(child: body),
        ],
      ),
    );
  }

  /// a pill: [solid] filled with [color], else tinted with it
  Widget _chip(String text, Color color, {bool solid = false, Key? key}) {
    return Container(
      key: key,
      height: Rv.chip * k,
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
      decoration: BoxDecoration(color: solid ? color : color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Rv.rPill)),
      child: Text(text, style: _ts(Rv.chipText, color: solid ? Rv.bg : color)),
    );
  }

  /// a large figure with a caps label over it and an optional unit after it
  Widget _big(String label, String value, {String unitText = '', Color color = Rv.text}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.label))),
        SizedBox(height: Rv.s4 * k),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: _ts(Rv.figure.copyWith(fontSize: phone ? Rv.figure.fontSize : Rv.display.fontSize, fontWeight: FontWeight.w700), floor: 20, color: color)),
              if (unitText.isNotEmpty) ...[
                SizedBox(width: Rv.s4 * k),
                Text(unitText, style: _ts(Rv.subtitle, floor: 14)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// one row: the label on the left, the value on the right, a faint line above; each scales down rather than cut off
  Widget _kv(String label, String value, {Color color = Rv.text}) {
    return Container(
      padding: EdgeInsets.symmetric(vertical: Rv.s4 * k),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Rv.line))),
      child: _kvInline(label, value, color),
    );
  }

  /// a row with a bar under it, filled to [frac]; a phone sideways has room for the row alone
  Widget _bar(String label, double frac, Color color, String value) {
    if (phone && !upright) return _kv(label, value, color: color);
    final r = BorderRadius.circular(Rv.rPill);
    return Container(
      padding: EdgeInsets.symmetric(vertical: Rv.s8 * k),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: Rv.line))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _kvInline(label, value, color),
          SizedBox(height: Rv.s8 * k),
          // a plain bar (no progress indicator) so the card can measure its height
          Container(
            height: Rv.s8 * k,
            decoration: BoxDecoration(color: Rv.raised, borderRadius: r),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: frac.clamp(0.0, 1.0).toDouble(),
              heightFactor: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: r)),
            ),
          ),
        ],
      ),
    );
  }

  /// the label takes what the value leaves (a value up to 60% of the row); each scales down rather than cut off
  Widget _kvInline(String label, String value, Color color) {
    return LayoutBuilder(builder: (context, c) {
      return Row(children: [
        Expanded(
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.subtitle, floor: 14))),
        ),
        SizedBox(width: Rv.s8 * k),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth * 0.6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(value, style: _ts(Rv.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: Rv.figure.fontFeatures), floor: 14, color: color)),
          ),
        ),
      ]);
    });
  }

  /// a small caption with a key of what each mark means
  Widget _legend(String title, List<(String, Color)> keys) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: _ts(Rv.label)),
          for (final (text, color) in keys) ...[
            SizedBox(width: Rv.s12 * k),
            Text(text, style: _ts(Rv.label.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0), color: color)),
          ],
        ],
      ),
    );
  }

  /// the last 10 seconds of what openpilot wanted (white, dashed) against what happened (blue)
  Widget _trace(String title, List<double> want, List<double> got, {required double lo, required double hi}) {
    return Column(
      key: ValueKey('detailsTrace_$title'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _legend(title, [('– – want', Rv.text), ('— actual', _blue)]),
        SizedBox(height: Rv.s8 * k),
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: Rv.bg, borderRadius: BorderRadius.circular(Rv.rControl * k)),
            padding: EdgeInsets.symmetric(vertical: Rv.s8 * k),
            child: CustomPaint(
              painter: DetailedTracePainter(want: want, got: got, gotColor: _blue, lo: lo, hi: hi, unit: 2.2 * u),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _gapBar(double? gap) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _legend('FOLLOWING GAP', const []),
        SizedBox(height: Rv.s4 * k),
        SizedBox(
          height: 60 * u,
          child: CustomPaint(key: const ValueKey('detailsGapBar'), painter: FollowingGapPainter(gap: gap, unit: u)),
        ),
      ],
    );
  }
}

/// "-0.62"; never "-0.00"
String _accel(double v) {
  final t = v.toStringAsFixed(2);
  return t == '-0.00' ? '0.00' : t;
}

/// "62 ft" -> ("62", "ft")
(String, String) _split(String s) {
  final i = s.indexOf(' ');
  return i < 0 ? (s, '') : (s.substring(0, i), s.substring(i + 1));
}

/// a ruler from a full turn left to a full turn right, squeezed so the few degrees of normal
/// driving still show: a triangle above it where openpilot wants the wheel, and a bar from the
/// centre to where the wheel is
class SteeringAngleScalePainter extends CustomPainter {
  final double? target;  // null: openpilot is not steering
  final double actual;
  final double unit;

  const SteeringAngleScalePainter({required this.target, required this.actual, required this.unit});

  /// the scale's shape: -1..1 for [deg], square-root spaced (±15° is about a fifth of the way out,
  /// ±90° half way, a full turn at the ends)
  static double squeeze(double deg) {
    final a = deg.abs().clamp(0.0, detailsAngleRange).toDouble();
    final s = sqrt(a / detailsAngleRange);
    return deg < 0 ? -s : s;
  }

  /// where [deg] falls across a scale [width] wide
  static double xFor(double deg, double width) => (squeeze(deg) + 1) / 2 * width;

  /// the labelled ticks, and the small ones between
  static const majorTicks = [0, 15, 45, 90, 180, 270, 360];
  static const minorTicks = [5, 10, 20, 30, 60, 120, 150, 210, 240, 300, 330];
  static const labelled = [0, 15, 45, 90, 180, 360];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // where most driving happens, ±45°
    canvas.drawRRect(
      RRect.fromLTRBR(xFor(-45, w), 10 * unit, xFor(45, w), 38 * unit, Radius.circular(6 * unit)),
      Paint()..color = Colors.white.withValues(alpha: 0.04),
    );
    void tick(double a, bool major) {
      final x = xFor(a, w);
      canvas.drawLine(
        Offset(x, (major ? 14 : 22) * unit),
        Offset(x, 36 * unit),
        Paint()
          ..color = Colors.white.withValues(alpha: major ? 0.55 : 0.2)
          ..strokeWidth = 2 * unit,
      );
    }

    for (final a in minorTicks) {
      tick(-a.toDouble(), false);
      tick(a.toDouble(), false);
    }
    for (final a in majorTicks) {
      tick(-a.toDouble(), true);
      if (a != 0) tick(a.toDouble(), true);
    }
    for (final a in labelled) {
      for (final v in a == 0 ? [0] : [-a, a]) {
        final tp = TextPainter(
          text: TextSpan(text: '${v > 0 ? '+' : ''}$v°', style: TextStyle(color: _labelColor, fontSize: 14 * unit)),
          textDirection: TextDirection.ltr,
        )..layout();
        var x = xFor(v.toDouble(), w) - tp.width / 2;
        x = x.clamp(0.0, max(0.0, w - tp.width)).toDouble();
        tp.paint(canvas, Offset(x, 40 * unit));
      }
    }
    // the wheel: a bar from the centre, and a mark at its end
    final zero = xFor(0, w), at = xFor(actual, w);
    canvas.drawRRect(
      RRect.fromLTRBR(min(zero, at), 24 * unit, max(zero, at), 32 * unit, Radius.circular(4 * unit)),
      Paint()..color = _blue.withValues(alpha: 0.5),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(at - 3 * unit, 12 * unit, at + 3 * unit, 38 * unit, Radius.circular(3 * unit)),
      Paint()..color = _blue,
    );
    final t = target;
    if (t != null) {
      final x = xFor(t, w);
      canvas.drawPath(
        Path()
          ..moveTo(x, 14 * unit)
          ..lineTo(x - 8 * unit, 2 * unit)
          ..lineTo(x + 8 * unit, 2 * unit)
          ..close(),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(SteeringAngleScalePainter old) => old.target != target || old.actual != actual || old.unit != unit;
}

/// the time gap to the lead on a 0-3 s bar: red when too close, orange when close, green
/// beyond; a white dot at the current gap, none without a lead
class FollowingGapPainter extends CustomPainter {
  final double? gap;
  final double unit;

  const FollowingGapPainter({required this.gap, required this.unit});

  static double xFor(double seconds, double width) => seconds.clamp(0.0, detailsGapScale) / detailsGapScale * width;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final top = 18 * unit, h = 14 * unit;
    final r = Radius.circular(h / 2);
    final zones = [
      (0.0, detailsGapTooClose, _red.withValues(alpha: 0.55)),
      (detailsGapTooClose, detailsGapClose, _orange.withValues(alpha: 0.55)),
      (detailsGapClose, detailsGapScale, _green.withValues(alpha: 0.45)),
    ];
    for (final (a, b, color) in zones) {
      final rect = Rect.fromLTRB(xFor(a, w), top, xFor(b, w), top + h);
      canvas.drawRRect(
        RRect.fromRectAndCorners(rect,
            topLeft: a == 0 ? r : Radius.zero,
            bottomLeft: a == 0 ? r : Radius.zero,
            topRight: b == detailsGapScale ? r : Radius.zero,
            bottomRight: b == detailsGapScale ? r : Radius.zero),
        Paint()..color = color,
      );
    }
    for (final s in const [0.5, 1.0, 1.5, 2.0, 2.5]) {
      final tp = TextPainter(
        text: TextSpan(text: '${s == s.roundToDouble() ? s.toInt() : s} s', style: TextStyle(color: _labelColor, fontSize: 14 * unit)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(xFor(s, w) - tp.width / 2, top + h + 8 * unit));
    }
    final g = gap;
    if (g != null) {
      final c = Offset(xFor(g, w), top + h / 2);
      canvas.drawCircle(c, 12 * unit, Paint()..color = const Color(0xFF0B0C0D));
      canvas.drawCircle(c, 9.5 * unit, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(FollowingGapPainter old) => old.gap != gap || old.unit != unit;
}
