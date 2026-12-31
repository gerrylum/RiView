// Details view — everything from the old Detailed layout, with the camera in a small
// window. The Road screen's second page, swiped to from the driving view.
//
//   row 1: STEERING (wide)                          | camera window (16:9, PipLayout)
//   row 2: LONGITUDINAL | LEAD | DRIVER & ROAD (three equal cards)
//
// a phone held upright, with the camera above it (no camera window): the cards condensed to
// four rows of their key figures, like Rivian's list cards (the title over a small chip, then the figures)
//
// every size is an Rv token times `k` (Rv.scale); each card shows what its own height has room for

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/details_format.dart';
import 'package:opview/selfdrive/ui/onroad/enhanced/enhanced_layout.dart';
import 'package:opview/selfdrive/ui/onroad/exp_button.dart' show angleColor, torqueColor;
import 'package:opview/selfdrive/ui/onroad/model_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/throttled.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';

/// upright, the gap between the four condensed cards (iOS points)
const detailsCompactGap = Rv.s8;

// what a card's parts take, in tokens (times k): its padding and title row over the body, a _kv row (its text, s4
// above and below, its line), and the least a chart or a scale is drawn in
const _chrome = 2 * Rv.cardPad + Rv.chip + Rv.s12;
// a _kv row: its s4 padding above and below, a 15 pt line (× 1.3) and its 1 px top border
const _kvRow = 2 * Rv.s4 + 15 * 1.3 + 1;
const _plot = Rv.s40 + Rv.s20;

/// a caps label over a large figure: the display size, or the figure size where a card is short
double _figures(bool large) {
  final big = large ? Rv.display : Rv.figure;
  return Rv.label.fontSize! * Rv.label.height! + Rv.s4 + big.fontSize! * big.height!;
}

/// sideways, both Details pages (DRIVE and TRUCK) on one grid: the first row a wide card and [side] (the camera, the
/// tires) in the right column, the second row two cards under the wide one and a third under [side]. Every edge lines up, and
/// switching pages moves nothing. The first row is [aspect], the camera area's own shape with Details off, so the
/// camera is the same picture smaller; it leaves each row a card's least (its title, the figures and two rows)
Widget detailsGrid({required double aspect, required bool phone, required Widget wide, required Widget side, required List<Widget> bottom}) {
  return LayoutBuilder(builder: (context, c) {
    final k = Rv.scale(context);
    // a group's tight gap (Rv.s8), as between the tiles and the cards upright: the page's groups are further apart
    final gap = Rv.s8 * k;
    final column = (c.maxWidth - 2 * gap) / 3;
    final least = min((_chrome + _figures(false) + Rv.s8 + 2 * _kvRow) * k, (c.maxHeight - gap) / 2);
    // the rows fill the page: DRIVE (the status bar under it) and TRUCK (the page's full height) both reach its bottom
    final top = (column / aspect).clamp(least, c.maxHeight - gap - least);
    // the right column is the camera's shape at the row's full height: wider than a third where the camera is wide,
    // narrower where it is tall; the card under the camera shares its width, the other two split the rest. Only a
    // camera so wide that the cards left of it would fall under a card's least narrows the column (and the camera
    // centres in it)
    final right = min(top * aspect, c.maxWidth - 3 * gap - 0.8 * Rv.cardMin * k); // the two left: 0.4 cardMin each
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: top,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: wide), SizedBox(width: gap), SizedBox(width: right, child: side)]),
      ),
      SizedBox(height: gap),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < bottom.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            if (i == bottom.length - 1) SizedBox(width: right, child: bottom[i]) else Expanded(child: bottom[i]),
          ],
        ]),
      ),
    ]);
  });
}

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

/// the Road screen's page: 0 the driving view, 1 Details, 2 a Rivian's TRUCK/SUV page; for this run of the app
final roadPage = ValueNotifier<int>(0);

class DetailsView extends StatelessWidget {
  final UIState uiState;

  /// the camera, already laid out for a small window (PipLayout); null: the cards alone, one
  /// under the other (a phone's Road screen, which shows the camera itself)
  final Widget? cameraWindow;

  /// a phone (the cards choose what they show by their room, not by this)
  final bool phone;

  const DetailsView({super.key, required this.uiState, this.cameraWindow, this.phone = false});

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    final camera = cameraWindow;
    if (camera == null) {
      return KeyedSubtree(
          key: const ValueKey('detailsView'),
          child: ThrottledByVersion(state: uiState, builder: (_) => _Cards(st: uiState, k: k, camera: null, aspect: 1)));
    }
    // Details takes the camera's place: its area is the camera's with Details off, and the window keeps that shape
    return LayoutBuilder(builder: (context, c) => Container(
      key: const ValueKey('detailsView'),
      // the app's own background: a shade apart, the camera area's rounded corners showed as a frame around the cards
      color: Rv.bg,
      // no margin: the cards' outer edges are the full camera's (its border runs along the area's edge), as TRUCK's
      child: ThrottledByVersion(
          state: uiState, builder: (_) => _Cards(st: uiState, k: k, camera: camera, aspect: c.maxWidth / max(1.0, c.maxHeight))),
    ));
  }
}

/// "DRIVER & ROAD" -> "Driver & road"
String _sentence(String title) => title[0] + title.substring(1).toLowerCase();

class _Cards extends StatelessWidget {
  final UIState st;

  /// Rv's token sizes times this (Rv.scale)
  final double k;

  /// null: the condensed rows (a phone held upright)
  final Widget? camera;

  /// the camera area's shape with Details off
  final double aspect;

  const _Cards({required this.st, required this.k, required this.camera, required this.aspect});

  /// [s] at this screen's size, on one line
  TextStyle _ts(TextStyle s, {Color? color}) => s.copyWith(fontSize: s.fontSize! * k, height: 1.0, color: color);

  double get _rowH => _kvRow * k;

  /// the large figures where the body of [h] has room for them and two rows under them
  bool _large(double h) => h >= (_figures(true) + Rv.s8 + 2 * _kvRow) * k;

  @override
  Widget build(BuildContext context) {
    final cam = camera;
    if (cam == null) return compact(context);
    // the full camera's shape, smaller; detailsGrid sizes its cell to it (centred only where the wide card's least stops it)
    final window = Center(
      child: AspectRatio(
        aspectRatio: aspect,
        child: ClipRRect(key: const ValueKey('detailsCamera'), borderRadius: BorderRadius.circular(Rv.rCard * k), child: cam),
      ),
    );
    return detailsGrid(aspect: aspect, phone: false, wide: _steering(), side: window, bottom: [_longitudinal(), _lead(), _driverAndRoad()]);
  }

  // -- a phone held upright --

  /// the four cards as rows of their key figures, in the room the shell keeps for them under the camera: the page with
  /// the video never scrolls
  Widget compact(BuildContext context) {
    final titleWidth = _titleWidth(context);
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
      _row(titleWidth, 'STEERING', [
        (mode, modeColor),
        if (on && st.lateralSaturated) ('SATURATED', _orange),
      ], [
        _fig('TARGET', on ? formatSteeringAngle(st.targetSteeringAngleDeg) : detailedNoValue),
        _fig('ACTUAL', formatSteeringAngle(st.steeringAngleDeg), color: _blue),
        _fig('TORQUE', on ? '${(st.torqueOutput * 100).round()}%' : detailedNoValue),
      ]),
      _row(titleWidth, 'SPEED', [
        (st.cruiseEnabled ? 'ACC ON' : 'ACC OFF', st.cruiseEnabled ? _green : _dim),
      ], [
        _fig('COMMAND', st.longActive ? _accel(st.accelCommand) : detailedNoValue),
        _fig('ACTUAL', _accel(st.aEgo)),
        _fig('PEDALS', pedals.isEmpty ? detailedNoValue : pedals.join('+'), color: pedals.isEmpty ? _dim : _orange),
      ]),
      _row(titleWidth, 'LEAD', [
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
      _row(titleWidth, 'DRIVER', [
        if (seen) st.dmFaceDetected ? ('FACE', _green) : ('NO FACE', _orange),
        if (signal != null) (signal, _orange),
        for (final b in bsm) (b, _orange),
      ], [
        _fig('ATTENTION', seen ? '${attention.round()}%' : detailedNoValue, color: seen && st.dmAwarenessUnfull ? _orange : Rv.text),
        _fig('LEFT LANE', prob(1)),
        _fig('RIGHT LANE', prob(2)),
      ]),
    ];
    // the rows share the room: a short phone's camera leaves less (never under s40 a row; they aren't buttons), a tall one's more
    return LayoutBuilder(builder: (context, c) {
      final gap = detailsCompactGap * k;
      final h = ((c.maxHeight - (rows.length - 1) * gap) / rows.length).clamp(Rv.s40 * k, Rv.listRow * k);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < rows.length; i++) ...[if (i > 0) SizedBox(height: gap), SizedBox(height: h, child: rows[i])],
      ]);
    });
  }

  /// the title column: as wide as the longest title in the font the cards inherit, so no title is cut and every row's
  /// figures line up
  double _titleWidth(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(_ts(Rv.headline));
    return [
      for (final t in const ['STEERING', 'SPEED', 'LEAD', 'DRIVER'])
        (TextPainter(
          text: TextSpan(text: _sentence(t), style: style),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout())
            .width,
    ].reduce(max).ceilToDouble();
  }

  /// a card as one row: the title over its first tag on the left, the figures across the rest, any further tags after
  /// them
  Widget _row(double titleWidth, String title, List<(String, Color)> tags, List<Widget> figures) {
    return Container(
      key: ValueKey('detailsCard_$title'),
      padding: EdgeInsets.symmetric(horizontal: Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: Row(children: [
        SizedBox(
          width: titleWidth,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(_sentence(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(Rv.headline)),
            // a tag wider than the title shrinks to its width
            for (final (text, color) in tags.take(1)) ...[
              SizedBox(height: Rv.s2 * k),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _tag(text, color)),
            ],
          ]),
        ),
        SizedBox(width: Rv.s12 * k),
        // the figures across the rest of the card: the first at the title column, the last at the card's edge, the others
        // evenly between, so every row's first and last columns line up
        Expanded(
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < figures.length; i++)
              Flexible(
                child: Padding(padding: EdgeInsets.only(right: i < figures.length - 1 ? Rv.s8 * k : 0), child: figures[i]),
              ),
          ]),
        ),
        for (final (text, color) in tags.skip(1)) ...[SizedBox(width: Rv.s4 * k), _tag(text, color)],
      ]),
    );
  }

  /// a small pill under a compact row's title
  Widget _tag(String text, Color color) => Container(
        padding: EdgeInsets.symmetric(horizontal: Rv.s8 * k, vertical: Rv.s2 * k),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Rv.rPill)),
        child: Text(text, maxLines: 1, style: _ts(Rv.chipText, color: color)),
      );

  /// a figure: a caps label over its value
  Widget _fig(String label, String value, {Color color = Rv.text}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.label))),
      SizedBox(height: Rv.s2 * k), // s2, not s4: fits a short phone's s40 row
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: _ts(Rv.figure, color: color))),
    ]);
  }

  (String, Color) _mode() => switch (st.steeringMode) {
        LateralMode.angle => ('ANGLE', angleColor),
        LateralMode.torque => ('TORQUE', torqueColor),
        null => ('OFF', _dim),
      };

  // -- the cards --

  /// a card whose contents follow [h], the height its body gets
  Widget _fitted(Widget Function(double h) card) =>
      LayoutBuilder(builder: (context, c) => card(c.maxHeight - _chrome * k - 2)); // 2: the card's 1 px border

  Widget _steering() => _fitted((h) {
        final on = st.latActive;
        final (String mode, Color modeColor) = _mode();
        final large = _large(h);
        // what comes first: the figures and their rows; then the angle scale under them; then the graph beside them
        final figures = (_figures(large) + Rv.s8) * k + 2 * _rowH;
        final scaleRoom = (Rv.s8 + Rv.label.fontSize! + Rv.s4 + _plot) * k;
        final withScale = h >= figures + scaleRoom;
        final withTrace = h - (withScale ? scaleRoom : 0) >= max(figures, _traceRoom);
        final col = SizedBox(width: Rv.s24 * k);
        final rows = ((h - (_figures(large) + Rv.s8) * k) / _rowH).floor().clamp(0, 2);
        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: _big('TARGET', on ? formatSteeringAngle(st.targetSteeringAngleDeg) : detailedNoValue, large: large)),
              col,
              Expanded(child: _big('ACTUAL', formatSteeringAngle(st.steeringAngleDeg), color: _blue, large: large)),
            ]),
            SizedBox(height: Rv.s8 * k),
            // as many rows as the card has room for
            if (rows > 0)
              Row(children: [
                Expanded(child: _kv('Rate', '${st.steeringRateDeg.toStringAsFixed(1)}°/s')),
                col,
                Expanded(child: _kv('Torque cmd', on ? '${(st.torqueOutput * 100).round()}%' : detailedNoValue)),
              ]),
            if (rows > 1)
              Row(children: [
                Expanded(child: _kv('Driver torque', st.steeringTorque.toStringAsFixed(1))),
                col,
                Expanded(child: _kv('Lat accel', on ? formatAccelPair(st.latAccelWant, st.latAccelGot) : detailedNoValue)),
              ]),
          ],
        );
        return _card(
          'STEERING',
          [
            _chip(mode, modeColor, solid: true),
            if (on)
              st.lateralSaturated
                  ? _chip('SATURATED', _orange, key: const ValueKey('detailsSaturated'))
                  : _chip('NOT SATURATED', _green),
          ],
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: withTrace
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(child: left),
                      SizedBox(width: Rv.s24 * k),
                      Expanded(child: _trace('LAT ACCEL · 10 s', st.latAccelWantHistory, st.latAccelGotHistory, lo: -2, hi: 2)),
                    ])
                  : left,
            ),
            // across the whole card, under the figures and the graph
            if (withScale) ...[
              SizedBox(height: Rv.s8 * k),
              _legend('STEERING ANGLE', [('▼ target', Rv.text), ('▮ actual', _blue)]),
              SizedBox(height: Rv.s4 * k),
              SizedBox(
                height: _plot * k,
                child: Builder(
                  builder: (context) => CustomPaint(
                    key: const ValueKey('detailsAngleScale'),
                    painter: SteeringAngleScalePainter(
                        target: on ? st.targetSteeringAngleDeg : null,
                        actual: st.steeringAngleDeg,
                        unit: k,
                        fontFamily: DefaultTextStyle.of(context).style.fontFamily),
                  ),
                ),
              ),
            ],
          ]),
        );
      });

  Widget _longitudinal() => _fitted((h) {
        final pedals = [if (st.gasPressed) 'throttle', if (st.brakePressed) 'brake'];
        final large = _large(h);
        final used = (_figures(large) + 2 * Rv.s8) * k + _rowH;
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
                Expanded(child: _big('COMMAND', st.longActive ? _accel(st.accelCommand) : detailedNoValue, unitText: 'm/s²', large: large)),
                SizedBox(width: Rv.s24 * k),
                Expanded(child: _big('ACTUAL', _accel(st.aEgo), unitText: 'm/s²', large: large)),
              ]),
              SizedBox(height: Rv.s8 * k),
              if (h >= used)
                _kv('Throttle / brake', pedals.isEmpty ? '— / —' : pedals.join(' + '), color: pedals.isEmpty ? _dim : _orange),
              if (h >= used + _traceRoom) ...[
                SizedBox(height: Rv.s8 * k),
                Expanded(child: _trace('ACCEL · 10 s', st.accelCommandHistory, st.accelActualHistory, lo: -2, hi: 1.5)),
              ],
            ],
          ),
        );
      });

  Widget _lead() => _fitted((h) {
        final lead = enhancedShowsLead(st.status) ? st.activeLead : null;
        double numOf(Map<String, dynamic> m, String k) => (m[k] as num?)?.toDouble() ?? 0.0;
        final large = _large(h);
        final dRel = lead == null ? 0.0 : numOf(lead, 'dRel'), vRel = lead == null ? 0.0 : numOf(lead, 'vRel');
        final color = lead == null ? _dim : leadWarnColor(leadWarnLevel(dRel, vRel));
        final speedUnit = st.isMetric ? 'km/h' : 'mph';
        final (distance, distanceUnit) = lead == null ? (enhancedNoLeadValue, '') : _split(formatLeadDistance(dRel, st.isMetric));
        final gap = lead != null && st.vEgo > 0.5 ? dRel / st.vEgo : null;
        final ttl = lead == null ? null : timeToLead(dRel, vRel);
        final two = st.leadTwo;
        var second = detailedNoValue;
        if (lead != null && two != null && isLeadPresent(two) && (numOf(two, 'dRel') - dRel).abs() > 3.0) {
          second = formatLeadDistance(numOf(two, 'dRel'), st.isMetric);
        }
        String or(String v) => lead == null ? enhancedNoLeadValue : v;
        final rows = [
          _kv('Closing', or(formatLeadRelSpeed(vRel, st.speedConv, speedUnit)), color: lead == null ? _dim : Rv.text),
          _kv('Lead speed', or('${max(0.0, (st.vEgo + vRel) * st.speedConv).round()} $speedUnit'), color: lead == null ? _dim : Rv.text),
          _kv('Time to impact', or(ttl != null && ttl < 99 ? '${ttl.toStringAsFixed(1)} s' : detailedNoValue), color: lead == null ? _dim : Rv.text),
          _kv('Second lead', or(second), color: lead == null ? _dim : (second == detailedNoValue ? Rv.text : detailedSecondLeadColor)),
        ];
        // the rows that fit, Closing and Time to impact first; then the gap bar under them
        const keep = [0, 2, 1, 3];
        final used = (_figures(large) + Rv.s8) * k;
        final n = ((h - used) / _rowH).floor().clamp(0, rows.length);
        final withBar = h - used - n * _rowH >= (Rv.label.fontSize! + Rv.s4 + _plot) * k;
        return _card(
          'LEAD',
          [if (lead != null) _chip(st.leadRadarRecent ? 'RADAR + VISION' : 'VISION', _blue)],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: _big('DISTANCE', distance, unitText: distanceUnit, color: color, large: large)),
                SizedBox(width: Rv.s24 * k),
                Expanded(child: _big('GAP', lead == null ? enhancedNoLeadValue : (gap == null ? detailedNoValue : gap.toStringAsFixed(1)),
                    unitText: lead == null ? '' : 's', color: color, large: large)),
              ]),
              SizedBox(height: Rv.s8 * k),
              for (var i = 0; i < rows.length; i++)
                if (keep.indexOf(i) < n) rows[i],
              // the bar stays at the bottom, in line with the chart beside it
              if (withBar) ...[const Spacer(), _gapBar(gap)],
            ],
          ),
        );
      });

  Widget _driverAndRoad() => _fitted((h) {
        final seen = st.dmSeen;
        final attention = st.dmAwarenessPercent.clamp(0.0, 100.0).toDouble();
        final probs = st.laneLineProbs;
        double prob(int i) => i < probs.length ? probs[i].clamp(0.0, 1.0).toDouble() : 0.0;
        final signal = st.leftBlinker ? '◀ SIGNAL' : (st.rightBlinker ? 'SIGNAL ▶' : null);
        final bsm = [if (st.leftBlindspot) 'LEFT', if (st.rightBlindspot) 'RIGHT'];
        // the bars where they fit (with Monitoring), else plain rows; the chips under them where a chip's row is left
        // a _bar: s8 padding above and below, its row, s8, the s8 bar, its 1 px border
        final barsRoom = (3 * (4 * Rv.s8 + 15 * 1.3 + 1) + Rv.s8) * k + _rowH;
        final bars = h >= barsRoom;
        final below = h >= barsRoom + Rv.chip * k;
        final attentionValue = seen ? '${attention.round()}%' : detailedNoValue;
        final attentionColor = st.dmAwarenessUnfull ? _orange : _green;
        final left = probs.length > 1 ? prob(1).toStringAsFixed(2) : detailedNoValue;
        final right = probs.length > 2 ? prob(2).toStringAsFixed(2) : detailedNoValue;
        final monitoring = _kv('Monitoring', st.dmPolicy.isEmpty ? detailedNoValue : st.dmPolicy);
        return _card(
          'DRIVER & ROAD',
          [
            if (seen) st.dmFaceDetected ? _chip('FACE DETECTED', _green) : _chip('FACE NOT SEEN', _orange),
            // no room under the rows: along the top (which scales to fit), so they can't push the card's rows over
            if (!below && signal != null) _chip(signal, _orange),
            if (!below && bsm.isNotEmpty) _chip('BSM ${bsm.join(' ')}', _orange),
          ],
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: bars
                ? [
                    _bar('Attention', seen ? attention / 100 : 0, attentionColor, attentionValue),
                    monitoring,
                    SizedBox(height: Rv.s8 * k),
                    _bar('Left lane line', prob(1), Rv.text, left),
                    _bar('Right lane line', prob(2), Rv.text, right),
                    if (below) ...[
                      // the chips stay at the bottom, in line with the chart beside them
                      const Spacer(),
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
                  ]
                : [
                    // as many rows as fit: Attention, the lane lines, then Monitoring
                    _kv('Attention', attentionValue, color: attentionColor),
                    if (h >= 4 * _rowH) monitoring,
                    if (h >= 2 * _rowH) _kv('Left lane line', left),
                    if (h >= 3 * _rowH) _kv('Right lane line', right),
                  ],
          ),
        );
      });

  // -- pieces --

  /// the least a _trace takes: its legend, the gap under it, its box's padding and the plot
  double get _traceRoom => (Rv.label.fontSize! + 3 * Rv.s8 + _plot) * k;

  /// a card: its title and chips along the top, then [body] filling the rest; it never scrolls (each card leaves out
  /// what its height has no room for)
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
              // a narrow card ends its title with … rather than overflow
              Flexible(child: Text(_sentence(title), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _ts(Rv.headline))),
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

  /// a large figure (display size if [large], else figure size) with a caps label over it and an optional unit after it
  Widget _big(String label, String value, {String unitText = '', Color color = Rv.text, required bool large}) {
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
              Text(value, style: _ts(Rv.figure.copyWith(fontSize: (large ? Rv.display : Rv.figure).fontSize, fontWeight: FontWeight.w700), color: color)),
              if (unitText.isNotEmpty) ...[
                SizedBox(width: Rv.s4 * k),
                Text(unitText, style: _ts(Rv.subtitle)),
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

  /// a row with a bar under it, filled to [frac]
  Widget _bar(String label, double frac, Color color, String value) {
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
          child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _ts(Rv.subtitle))),
        ),
        SizedBox(width: Rv.s8 * k),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth * 0.6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(value, style: _ts(Rv.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: Rv.figure.fontFeatures), color: color)),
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
              painter: DetailedTracePainter(want: want, got: got, gotColor: _blue, lo: lo, hi: hi, unit: Rv.s2 * k),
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
          height: _plot * k,
          child: Builder(
            builder: (context) => CustomPaint(
              key: const ValueKey('detailsGapBar'),
              painter: FollowingGapPainter(gap: gap, unit: k, fontFamily: DefaultTextStyle.of(context).style.fontFamily),
            ),
          ),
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
  final double unit;  // k: the labels' and strokes' multiplier
  final String? fontFamily;  // the app's text font: a TextPainter has no DefaultTextStyle

  const SteeringAngleScalePainter({required this.target, required this.actual, required this.unit, this.fontFamily});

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
    // drawn on a grid 60 high, stretched to the box
    double y(double v) => v / 60 * size.height;
    // where most driving happens, ±45°
    canvas.drawRRect(
      RRect.fromLTRBR(xFor(-45, w), y(10), xFor(45, w), y(38), Radius.circular(y(6))),
      Paint()..color = Colors.white.withValues(alpha: 0.04),
    );
    void tick(double a, bool major) {
      final x = xFor(a, w);
      canvas.drawLine(
        Offset(x, y(major ? 14 : 22)),
        Offset(x, y(36)),
        Paint()
          ..color = Colors.white.withValues(alpha: major ? 0.55 : 0.2)
          ..strokeWidth = Rv.s2 * unit,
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
          text: TextSpan(text: '${v > 0 ? '+' : ''}$v°', style: Rv.caption.copyWith(color: _labelColor, fontSize: Rv.caption.fontSize! * unit, fontFamily: fontFamily, height: 1.0)),
          textDirection: TextDirection.ltr,
        )..layout();
        var x = xFor(v.toDouble(), w) - tp.width / 2;
        x = x.clamp(0.0, max(0.0, w - tp.width)).toDouble();
        tp.paint(canvas, Offset(x, y(40)));
      }
    }
    // the wheel: a bar from the centre, and a mark at its end
    final zero = xFor(0, w), at = xFor(actual, w);
    canvas.drawRRect(
      RRect.fromLTRBR(min(zero, at), y(24), max(zero, at), y(32), Radius.circular(y(4))),
      Paint()..color = _blue.withValues(alpha: 0.5),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(at - y(3), y(12), at + y(3), y(38), Radius.circular(y(3))),
      Paint()..color = _blue,
    );
    final t = target;
    if (t != null) {
      final x = xFor(t, w);
      canvas.drawPath(
        Path()
          ..moveTo(x, y(14))
          ..lineTo(x - y(8), y(2))
          ..lineTo(x + y(8), y(2))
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
  final double unit;  // k: the labels' multiplier
  final String? fontFamily;  // the app's text font: a TextPainter has no DefaultTextStyle

  const FollowingGapPainter({required this.gap, required this.unit, this.fontFamily});

  static double xFor(double seconds, double width) => seconds.clamp(0.0, detailsGapScale) / detailsGapScale * width;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    // drawn on a grid 60 high, stretched to the box
    double y(double v) => v / 60 * size.height;
    final top = y(18), h = y(14);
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
        text: TextSpan(
            text: '${s == s.roundToDouble() ? s.toInt() : s} s',
            style: Rv.caption.copyWith(color: _labelColor, fontSize: Rv.caption.fontSize! * unit, fontFamily: fontFamily, height: 1.0)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(xFor(s, w) - tp.width / 2, y(40)));
    }
    final g = gap;
    if (g != null) {
      final c = Offset(xFor(g, w), top + h / 2);
      canvas.drawCircle(c, y(12), Paint()..color = const Color(0xFF0B0C0D));
      canvas.drawCircle(c, y(9.5), Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(FollowingGapPainter old) => old.gap != gap || old.unit != unit;
}
