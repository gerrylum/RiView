// The TRUCK page (an R1S: SUV), the Road screen's second page on a Rivian (swiped to): Rivian's own data about the
// vehicle, from the comma's Rivian Navigation Sync (Rivian's cloud), and the power split from the truck's CAN bus.
//
//   row 1: BATTERY & RANGE (wide)    | TIRES (top view, where the camera window is)
//   row 2: LOAD & EFFICIENCY | POWER SPLIT | CLIMATE & TRUCK
// on DRIVE's grid (detailsGrid). A tight grid (a phone sideways, a small head unit) leaves out the drives chart, the
// battery bar and the odometer, so every card fits without scrolling.
//
// a phone held upright: the cards one under the other, scrolling as one page.
//
// Sizes are Rv's points times k: Rv.scale on a big screen, kept small enough for the grid's cards to hold their rows.

import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart' show detailsCardHeight, detailsGrid, detailsTokenScale, detailsUnit;
import 'package:opview/selfdrive/ui/details/vehicle_painters.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/rivian/rivian_data.dart';

const _none = '—';

/// a bottom card's height (pt at k = 1) that holds every row; less is a tight grid
const _roomyCardHeight = 260.0;

/// Rivian data older than this is shown as stale (orange)
const rivianStaleAfter = Duration(minutes: 2);

/// no power split for this long: the card says so
const powerSplitStaleAfter = Duration(seconds: 2);

/// "TRUCK" or "SUV" for the page and its labels
String truckPageLabel(UIState st) => st.carModel == 'R1S' ? 'SUV' : 'TRUCK';

/// a caps title in sentence case, TRUCK and SUV kept: "Climate & truck", "Climate & SUV"
String _sentence(String title) {
  final t = title[0] + title.substring(1).toLowerCase();
  return t.endsWith(' suv') ? '${t.substring(0, t.length - 3)}SUV' : t;
}

class TruckView extends StatelessWidget {
  final UIState uiState;

  final bool phone;

  /// sideways on a Rivian, the height of the status bar under DRIVE's cards (TRUCK has none): sized as if it were here
  /// too, so both pages' cards and text are the same size
  final double reserve;

  const TruckView({super.key, required this.uiState, this.phone = false, this.reserve = 0});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final upright = c.maxHeight > c.maxWidth;
      final u = detailsUnit(upright ? c.biggest : Size(c.maxWidth, c.maxHeight - reserve));
      // sideways: DRIVE's multiplier, so both pages look the same; a card too short for every row is a tight grid
      final k = upright ? Rv.scale(context) : detailsTokenScale(context, u);
      final compact = !upright && (phone || detailsCardHeight * u / k < _roomyCardHeight);
      return Container(
        key: const ValueKey('truckView'),
        color: Rv.bg,
        // the shell already keeps an upright page off the screen's edges; sideways, DRIVE's own padding
        padding: upright ? EdgeInsets.zero : EdgeInsets.all(Rv.s8 * k),
        child: _TruckCards(st: uiState, u: u, k: k, upright: upright, compact: compact, phone: phone, now: DateTime.now()),
      );
    });
  }
}

class _TruckCards extends StatelessWidget {
  final UIState st;

  /// DRIVE's grid unit (its edges); [k]: Rv's size multiplier for everything in the cards
  final double u, k;
  final bool upright, compact, phone;
  final DateTime now;

  const _TruckCards({required this.st, required this.u, required this.k, required this.upright, required this.compact, required this.phone, required this.now});

  bool get _metric => st.isMetric;
  bool get _suv => st.carModel == 'R1S';
  RivianData? get _r => st.rivian;

  /// [t] at this screen's size; on a phone never under [floor] pt (as DRIVE's cards)
  TextStyle _s(TextStyle t, {double? size, double floor = 11, Color? color, FontWeight? weight}) {
    final px = (size ?? t.fontSize!) * k;
    return t.copyWith(fontSize: phone ? max(px, floor) : px, letterSpacing: (t.letterSpacing ?? 0) * k, color: color, fontWeight: weight);
  }

  @override
  Widget build(BuildContext context) {
    if (upright) {
      // fixed heights: nothing moves when data arrives
      Widget card(double h, Widget child) => SizedBox(height: h * k, child: child);
      final gap = SizedBox(height: Rv.s8 * k); // a group's tight gap, as on the DRIVE page
      return ListView(padding: EdgeInsets.only(top: Rv.s8, bottom: Rv.s12), children: [
        card(300, _battery()),
        gap,
        card(240, _tires()),
        gap,
        card(320, _efficiency()),
        gap,
        card(220, _power()),
        gap,
        card(300, _climate()),
      ]);
    }
    return detailsGrid(u, phone: phone, wide: _battery(), side: _tires(), bottom: [_efficiency(), _power(), _climate()]);
  }

  // -- the cards --

  Widget _battery() {
    final r = _r;
    final age = _ageSeconds();
    final fresh = age != null && age < rivianStaleAfter.inSeconds;
    final chips = <Widget>[
      if (age != null) _chip('RIVIAN · ${fmtAge(age)}', fresh ? Rv.accent : Rv.orange, key: const ValueKey('truckDataAge'))
      else _chip('NO RIVIAN DATA', Rv.text3, key: const ValueKey('truckDataAge')),
    ];
    if (r == null) {
      return _card('BATTERY & RANGE', chips, body: Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            'No Rivian data yet. On the comma, sign in to Rivian Navigation Sync\n(Settings › Developer); it needs internet while driving.',
            key: const ValueKey('truckNoData'),
            style: _s(Rv.subtitle),
          ),
        ),
      ));
    }
    final rangeColor = switch (r.rangeThreshold) { 'low' => Rv.orange, 'red' || 'critical' => Rv.red, _ => Rv.text };
    final cells = [r.cellMinC, r.cellAvgC, r.cellMaxC];
    final cold = [
      if (r.limitedRegenCold) 'Regen limited',
      if (r.limitedAccelCold) 'Acceleration limited',
      if (r.coldPower && !r.limitedAccelCold) 'Power limited',
      if ((r.coldRangeKm ?? 0) > 0) 'costing ${fmtDistanceKm(r.coldRangeKm!.toDouble(), _metric)} ${distanceUnit(_metric)}',
    ];
    final soc = r.soc;
    // as the Rivian app's home screen: the charge, large, over the range and the drive mode
    // a phone held sideways: a display figure, the grid's cards are short
    final heroStyle = _s(Rv.display, size: phone && !upright ? Rv.display.fontSize : 56, floor: 34, weight: FontWeight.w600);
    final line = _s(Rv.subtitle, size: 17, floor: 14);
    final hero = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(key: const ValueKey('truckSoc'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(soc == null ? _none : soc.round().toString(), style: heroStyle.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text('%', style: heroStyle.copyWith(color: Rv.text2)),
      ]),
      SizedBox(height: Rv.s4 * k),
      Row(key: const ValueKey('truckRange'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(r.rangeKm == null ? _none : fmtDistanceKm(r.rangeKm!.toDouble(), _metric), style: line.copyWith(color: rangeColor, fontWeight: FontWeight.w600)),
        Text(' ${distanceUnit(_metric)}', style: line),
        if (r.driveMode != null) Text('  ·  ${driveModeLabel(r.driveMode)}', key: const ValueKey('truckDriveMode'), style: line),
      ]),
    ]);
    // the pack and the cells over the cold-weather limits and the 12 V battery
    final facts = _grid([
      [
        _big('IN THE PACK', r.packKwh == null ? _none : r.packKwh!.toStringAsFixed(1), unit: 'kWh'),
        _big('CELLS MIN · AVG · MAX', cells.every((c) => c != null) ? cells.map((c) => fmtTemp(c!, _metric)).join(' · ') : _none, unit: tempUnit(_metric)),
      ],
      [
        _fact('COLD WEATHER', cold.isEmpty ? 'No limits' : cold.join(' · '), color: cold.isEmpty ? Rv.text : Rv.orange),
        _fact('12 V BATTERY', switch (r.lowVoltage) { 'low' => 'Low', 'normal' => 'Normal', _ => _none }, color: r.lowVoltage == 'low' ? Rv.orange : Rv.text),
      ],
    ]);
    Widget fit(Widget w, Alignment a) => FittedBox(fit: BoxFit.scaleDown, alignment: a, child: w);
    final body = upright
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: fit(hero, Alignment.centerLeft)),
            SizedBox(height: Rv.s12 * k),
            _socBar(soc),
            SizedBox(height: Rv.s16 * k),
            fit(facts, Alignment.centerLeft),
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              flex: 2,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: fit(hero, Alignment.centerLeft)),
                // a tight grid: the percentage alone, so the rest fits
                if (!compact) ...[SizedBox(height: Rv.s12 * k), _socBar(soc)],
              ]),
            ),
            SizedBox(width: Rv.s24 * k),
            Expanded(flex: 3, child: fit(facts, compact ? Alignment.centerLeft : Alignment.bottomLeft)),
          ]);
    return _card('BATTERY & RANGE', chips, body: body);
  }

  Widget _socBar(double? soc) {
    return Container(
      height: Rv.s8 * k,
      decoration: BoxDecoration(color: Rv.raised, borderRadius: BorderRadius.circular(Rv.rPill)),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: ((soc ?? 0) / 100).clamp(0.0, 1.0).toDouble(),
        heightFactor: 1,
        child: DecoratedBox(decoration: BoxDecoration(color: Rv.accent, borderRadius: BorderRadius.circular(Rv.rPill))),
      ),
    );
  }

  Widget _tires() {
    final tires = _r?.tires ?? const <String, TireReading>{};
    const names = {'fl': 'FRONT LEFT', 'fr': 'FRONT RIGHT', 'rl': 'REAR LEFT', 'rr': 'REAR RIGHT'};
    final warn = [for (final e in tires.entries) if (e.value.warning) e];
    Color colorOf(TireReading t) => t.status == 'puncture' ? Rv.red : (t.warning ? Rv.orange : Rv.text);
    Widget reading(String pos, bool left) {
      final t = tires[pos];
      final align = left ? Alignment.centerRight : Alignment.centerLeft;
      return Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: align,
          child: Column(crossAxisAlignment: left ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            _label(names[pos]!),
            SizedBox(height: Rv.s4 * k),
            _figure(t == null ? _none : fmtPressure(t.bar, _metric), pressureUnit(_metric), color: t == null ? Rv.text : colorOf(t), key: 'truckTire_$pos'),
          ]),
        ),
      );
    }
    final first = warn.isEmpty ? null : warn.first;
    final chips = <Widget>[
      if (first != null)
        _chip('${names[first.key]} ${first.value.status == 'puncture' ? 'PUNCTURE' : (first.value.status == 'high' ? 'HIGH' : 'LOW')}',
            first.value.status == 'puncture' ? Rv.red : Rv.orange, key: const ValueKey('truckTireWarning')),
    ];
    final wheels = <String, WheelPaint>{
      for (final pos in names.keys) pos: (fill: null, color: tires[pos] == null ? Rv.dotOff : (tires[pos]!.warning ? colorOf(tires[pos]!) : const Color(0xFFBFBFBF))),
    };
    return _card('TIRES', chips, body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: Column(children: [reading('fl', true), reading('rl', true)])),
      SizedBox(width: Rv.s16 * k),
      AspectRatio(
        aspectRatio: vehicleAspect(_suv),
        child: CustomPaint(key: const ValueKey('truckTiresDrawing'), painter: VehicleTopDownPainter(suv: _suv, wheels: wheels)),
      ),
      SizedBox(width: Rv.s16 * k),
      Expanded(child: Column(children: [reading('fr', false), reading('rr', false)])),
    ]));
  }

  Widget _efficiency() {
    final r = _r;
    double show(double kmPerKwh) => _metric ? kmPerKwh : kmPerKwh * 0.621371;
    final drives = [for (final d in r?.drives ?? const <DriveRecord>[]) if (d.kmPerKwh > 0) show(d.kmPerKwh)];
    final now = r?.driveKmPerKwh;
    final avg = r?.averageKmPerKwh;
    final est = r?.estimatedKmPerKwh;
    final figures = _figuresRow([
      _big('WEIGHT', r?.massKg == null ? _none : fmtMass(r!.massKg!, _metric), unit: massUnit(_metric), key: 'truckWeight'),
      _big('THIS DRIVE', now == null ? _none : fmtEfficiency(now, _metric), unit: efficiencyUnit(_metric), key: 'truckThisDrive'),
    ]);
    final estimated = est == null ? _none : '${fmtEfficiency(est, _metric)} ${efficiencyUnit(_metric)}';
    if (compact) {
      // a tight grid: no room for the chart; its average and the estimate under the figures
      return _card('LOAD & EFFICIENCY', const [], body: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _grid([
        [figures],
        [
          _fact('AVG · LAST ${drives.length} DRIVES', avg == null ? _none : '${fmtEfficiency(avg, _metric)} ${efficiencyUnit(_metric)}', color: Rv.orange, key: 'truckAverage'),
          _fact('ESTIMATED', estimated, key: 'truckEstimated'),
        ],
      ])));
    }
    return _card('LOAD & EFFICIENCY', const [], body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      figures,
      SizedBox(height: Rv.s16 * k),
      Row(children: [
        Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _label('LAST ${drives.isEmpty ? 10 : drives.length} DRIVES · ${efficiencyUnit(_metric)}'))),
        if (avg != null) ...[
          SizedBox(width: Rv.s8 * k),
          Text('- - avg ${fmtEfficiency(avg, _metric)}', key: const ValueKey('truckAverage'), style: _s(Rv.label, color: Rv.orange)),
        ],
      ]),
      SizedBox(height: Rv.s8 * k),
      Expanded(
        child: drives.isEmpty && now == null
            ? Center(child: Text('Drives show here once they’re over 2 miles', textAlign: TextAlign.center, style: _s(Rv.subtitle, color: Rv.text3)))
            : CustomPaint(
                key: const ValueKey('truckEfficiencyChart'),
                painter: EfficiencyChartPainter(drives: drives, now: now == null ? null : show(now), average: avg == null ? null : show(avg), scale: k),
                child: const SizedBox.expand(),
              ),
      ),
      _kv('Estimated', estimated, key: 'truckEstimated'),
    ]));
  }

  Widget _power() {
    final at = st.powerSplitAt;
    final p = at != null && now.difference(at) < powerSplitStaleAfter ? st.powerSplit : null;
    final front = p?.frontShare;
    final color = p != null && p.regen ? Rv.blue : Rv.accent;
    final chip = p == null ? _chip('NO DATA', Rv.text3) : (p.coasting ? _chip('COAST', Rv.text3) : (p.regen ? _chip('REGEN', Rv.blue) : _chip('DRIVE', Rv.accent)));
    final wheels = <String, WheelPaint>{
      for (final pos in const ['fl', 'fr']) pos: (fill: p == null ? 0.0 : PowerSplit.fill(p.front), color: color),
      for (final pos in const ['rl', 'rr']) pos: (fill: p == null ? 0.0 : PowerSplit.fill(p.rear), color: color),
    };
    Widget share(String label, int? pct) => Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              _label(label),
              SizedBox(height: Rv.s4 * k),
              _figure(pct == null ? _none : '$pct', '%', key: 'truckShare_$label'),
            ]),
          ),
        );
    return _card('POWER SPLIT', [chip], body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: Column(children: [share('FRONT', front), share('REAR', front == null ? null : 100 - front)])),
      SizedBox(width: Rv.s16 * k),
      AspectRatio(
        aspectRatio: vehicleAspect(_suv),
        child: CustomPaint(key: const ValueKey('truckPowerDrawing'), painter: VehicleTopDownPainter(suv: _suv, wheels: wheels)),
      ),
      SizedBox(width: Rv.s16 * k),
      Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            _legendDot('DRIVE', Rv.accent),
            SizedBox(height: Rv.s8 * k),
            _legendDot('REGEN', Rv.blue),
            SizedBox(height: Rv.s12 * k),
            Text('Fuller wheel =\nmore torque', style: _s(Rv.subtitle, size: 13, color: Rv.text3)),
          ]),
        ),
      ),
    ]));
  }

  Widget _climate() {
    final r = _r;
    final title = 'CLIMATE & ${truckPageLabel(st)}';  // its key; shown as 'Climate & truck', 'Climate & SUV'
    final outside = _big('OUTSIDE', r?.outsideC == null ? _none : fmtTemp(r!.outsideC!, _metric), unit: tempUnit(_metric), key: 'truckOutside');
    final cabin = _big('CABIN', r?.insideC == null ? _none : fmtTemp(r!.insideC!, _metric), unit: tempUnit(_metric));
    final setTo = _big('SET TO', r?.setC == null ? _none : fmtTemp(r!.setC!, _metric), unit: tempUnit(_metric));
    final trailer = switch (r?.trailer) { 'present' => 'Connected', 'brakes' => 'Connected, with brakes', null => _none, _ => 'Not connected' };
    final software = r?.softwareAvailable == null ? null : 'Ready: ${r!.softwareAvailable}';
    if (compact) {
      // a tight grid: the rows as figures, two lines of them; no odometer
      return _card(title, const [], body: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _grid([
        [outside, cabin, setTo],
        [
          _fact('TRAILER', trailer),
          if (r?.brakeFluidLow == true) _fact('BRAKE FLUID', 'Low', color: Rv.red),
          if (software != null) _fact('SOFTWARE UPDATE', software, color: Rv.accent, key: 'truckSoftware'),
        ],
      ])));
    }
    return _card(title, const [], body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // the rows at the foot, the figures in what's left
      Expanded(child: _figuresRow([outside, cabin, setTo], alignment: Alignment.topLeft)),
      // the drive mode is on the battery card, under the charge
      _kv('Odometer', r?.odometerKm == null ? _none : '${fmtThousands(_metric ? r!.odometerKm! : (r!.odometerKm! * 0.621371).round())} ${distanceUnit(_metric)}'),
      _kv('Trailer', trailer),
      if (r?.brakeFluidLow == true) _kv('Brake fluid', 'Low', color: Rv.red),
      if (software != null) _kv('Software update', software, color: Rv.accent, key: 'truckSoftware'),
    ]));
  }

  double? _ageSeconds() {
    final r = _r, at = st.rivianAt;
    if (r == null || at == null) return null;
    return (r.ageS ?? 0) + now.difference(at).inMilliseconds / 1000;
  }

  // -- the pieces --

  /// big figures side by side on one line, scaled down together when the card is narrow
  Widget _figuresRow(List<Widget> figures, {Alignment alignment = Alignment.centerLeft}) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: alignment,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < figures.length; i++) ...[if (i > 0) SizedBox(width: Rv.s24 * k), figures[i]],
        ]),
      );

  /// lines of figures and facts, left-aligned on a common gap; the caller fits it to the card
  Widget _grid(List<List<Widget>> rows) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) SizedBox(height: Rv.s12 * k),
          Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var j = 0; j < rows[i].length; j++) ...[if (j > 0) SizedBox(width: Rv.s24 * k), rows[i][j]],
          ]),
        ],
      ]);

  /// a card: its caps title and chips along the top, then [body] filling the rest; it never scrolls
  Widget _card(String title, List<Widget> chips, {required Widget body}) {
    return Container(
      key: ValueKey('truckCard_$title'),
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: Rv.chip * k,
          child: LayoutBuilder(builder: (context, c) => Row(children: [
            // a title too long for a narrow card scales down whole rather than overflow
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: chips.isEmpty ? c.maxWidth - Rv.s8 * k : c.maxWidth / 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(_sentence(title), maxLines: 1, style: _s(Rv.headline, floor: 14, color: Rv.text).copyWith(height: 1.0)),
              ),
            ),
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
          ])),
        ),
        SizedBox(height: Rv.s12 * k),
        Expanded(child: body),
      ]),
    );
  }

  Widget _chip(String text, Color color, {Key? key}) => Container(
        key: key,
        height: Rv.chip * k,
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(Rv.rPill)),
        child: Text(text, style: _s(Rv.chipText, color: color)),
      );

  Widget _label(String text) => Text(text, maxLines: 1, style: _s(Rv.label));

  Widget _figure(String value, String unit, {Color color = Rv.text, String? key}) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          key: key == null ? null : ValueKey(key),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(value, style: _s(Rv.figure, size: phone ? Rv.figure.fontSize : Rv.display.fontSize, floor: 20, color: color, weight: FontWeight.w700)),
            if (unit.isNotEmpty) ...[
              SizedBox(width: Rv.s4 * k),
              Text(unit, style: _s(Rv.subtitle, floor: 14)),
            ],
          ],
        ),
      );

  /// a caps label over a large figure
  Widget _big(String label, String value, {String unit = '', Color color = Rv.text, String? key}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _label(label),
        SizedBox(height: Rv.s4 * k),
        _figure(value, unit, color: color, key: key),
      ]);

  /// a caps label over a line of text
  Widget _fact(String label, String value, {Color color = Rv.text, String? key}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _label(label),
        SizedBox(height: Rv.s4 * k),
        Text(value, key: key == null ? null : ValueKey(key), style: _s(Rv.headline, floor: 14, color: color)),
      ]);

  /// a row at a card's foot: label on the left, value on the right, a faint line above
  Widget _kv(String label, String value, {Color color = Rv.text, String? key}) => Container(
        padding: EdgeInsets.symmetric(vertical: Rv.s4 * k),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Rv.line))),
        // the label takes what the value leaves (a value up to 60% of the row), as DRIVE's rows
        child: LayoutBuilder(
          builder: (context, c) => Row(children: [
            Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(label, style: _s(Rv.subtitle, floor: 14)))),
            SizedBox(width: Rv.s8 * k),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: c.maxWidth * 0.6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(value,
                    key: key == null ? null : ValueKey(key),
                    style: _s(Rv.body, floor: 14, color: color, weight: FontWeight.w600).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ),
          ]),
        ),
      );

  Widget _legendDot(String text, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: Rv.s8 * k, height: Rv.s8 * k, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        SizedBox(width: Rv.s8 * k),
        Text(text, style: _s(Rv.label)),
      ]);
}
