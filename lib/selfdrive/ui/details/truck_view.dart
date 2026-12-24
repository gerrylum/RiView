// Details › TRUCK (an R1S: SUV): Rivian's own data about the vehicle, from the comma's Rivian Navigation Sync (Rivian's
// cloud), and the power split from the truck's CAN bus. Design: mockups riview-truck-page-R1T/R1S.png (Gerry
// 2026-12-24).
//
//   row 1: BATTERY & RANGE (wide, with the DRIVE | TRUCK switch)    | TIRES (top view, where the camera window is)
//   row 2: LOAD & EFFICIENCY | POWER SPLIT | CLIMATE & TRUCK
//
// a phone held upright: the cards one under the other. Sizes are the Details mockup's pixels (1770x916), scaled by `unit`

import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart' show detailsUnit;
import 'package:opview/selfdrive/ui/details/vehicle_painters.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/rivian/rivian_data.dart';

const _cardColor = Color(0xFF17181A);
const _cardEdge = Color(0x0FFFFFFF);
const _labelColor = Color(0xFF8C8C8C);
const _rowLabelColor = Color(0xFFA6A6A6);
const _green = Color(0xFF3ADB6D);
const _orange = Color(0xFFFF9A3C);
const _blue = Color(0xFF4D9DFF);
const _red = Color(0xFFFF5A5A);
const _dim = Color(0xFF8A8A8A);
const _none = '—';

/// Rivian data older than this is shown as stale (orange)
const rivianStaleAfter = Duration(minutes: 2);

/// no power split for this long: the card says so
const powerSplitStaleAfter = Duration(seconds: 2);

/// "TRUCK" or "SUV" for the page and its labels
String truckPageLabel(UIState st) => st.carModel == 'R1S' ? 'SUV' : 'TRUCK';

/// DRIVE | TRUCK at the top of a Details card
class DetailsPageSwitch extends StatelessWidget {
  final bool truck;
  final String truckLabel;
  final ValueChanged<bool> onChanged;
  final double unit;
  final bool phone;

  const DetailsPageSwitch({super.key, required this.truck, required this.truckLabel, required this.onChanged, required this.unit, this.phone = false});

  @override
  Widget build(BuildContext context) {
    final u = unit;
    Widget side(String text, bool on, bool value) => GestureDetector(
          key: ValueKey(value ? 'detailsPageTruck' : 'detailsPageDrive'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(value),
          child: Container(
            constraints: BoxConstraints(minHeight: phone ? 44 : 0),
            padding: EdgeInsets.symmetric(horizontal: phone ? 16 : 22 * u, vertical: phone ? 0 : 8 * u),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? const Color(0xFF2A2C30) : Colors.transparent, borderRadius: BorderRadius.circular(phone ? 9 : 9 * u)),
            child: Text(text,
                style: TextStyle(
                    color: on ? Colors.white : _labelColor,
                    fontSize: phone ? 13 : max(18 * u, 11),
                    fontWeight: FontWeight.w800,
                    letterSpacing: phone ? 1 : 1.5 * u,
                    height: 1.0)),
          ),
        );
    return Container(
      key: const ValueKey('detailsPageSwitch'),
      padding: EdgeInsets.all(phone ? 3 : 4 * u),
      decoration: BoxDecoration(color: const Color(0xFF0B0C0D), borderRadius: BorderRadius.circular(phone ? 12 : 12 * u)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [side('DRIVE', !truck, false), SizedBox(width: 4 * u), side(truckLabel, truck, true)]),
    );
  }
}

class TruckView extends StatelessWidget {
  final UIState uiState;

  /// back to the driving Details
  final VoidCallback onDrive;
  final bool phone;

  const TruckView({super.key, required this.uiState, required this.onDrive, this.phone = false});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final upright = c.maxHeight > c.maxWidth;
      final u = detailsUnit(c.biggest);
      return Container(
        key: const ValueKey('truckView'),
        color: const Color(0xFF0E0F10),
        padding: EdgeInsets.all(20 * u),
        child: _TruckCards(st: uiState, u: u, upright: upright, phone: phone, onDrive: onDrive, now: DateTime.now()),
      );
    });
  }
}

class _TruckCards extends StatelessWidget {
  final UIState st;
  final double u;
  final bool upright, phone;
  final VoidCallback onDrive;
  final DateTime now;

  const _TruckCards({required this.st, required this.u, required this.upright, required this.phone, required this.onDrive, required this.now});

  /// the mockup's [px] scaled, and on a phone never under [floor] pt
  double _f(double px, double floor) => phone ? max(px * u, floor) : px * u;

  bool get _metric => st.isMetric;
  bool get _suv => st.carModel == 'R1S';
  RivianData? get _r => st.rivian;

  @override
  Widget build(BuildContext context) {
    final gap = 16 * u;
    if (upright) {
      Widget card(double h, Widget child) => SizedBox(height: h * u, child: child);
      return ListView(padding: EdgeInsets.zero, children: [
        card(400, _battery()),
        SizedBox(height: gap),
        card(420, _tires()),
        SizedBox(height: gap),
        card(470, _efficiency()),
        SizedBox(height: gap),
        card(420, _power()),
        SizedBox(height: gap),
        card(430, _climate()),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 394 * u,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _battery()),
          SizedBox(width: gap),
          SizedBox(width: 700 * u, child: _tires()),
        ]),
      ),
      SizedBox(height: gap),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _efficiency()),
          SizedBox(width: gap),
          Expanded(child: _power()),
          SizedBox(width: gap),
          Expanded(child: _climate()),
        ]),
      ),
    ]);
  }

  // -- the cards --

  Widget _battery() {
    final r = _r;
    final age = _ageSeconds();
    final fresh = age != null && age < rivianStaleAfter.inSeconds;
    final chips = <Widget>[
      if (r?.driveMode != null) _chip(driveModeLabel(r!.driveMode).toUpperCase(), _blue),
      if (age != null) _chip('RIVIAN · ${fmtAge(age)}', fresh ? _green : _orange, key: const ValueKey('truckDataAge'))
      else _chip('NO RIVIAN DATA', _dim, key: const ValueKey('truckDataAge')),
    ];
    final lead = DetailsPageSwitch(truck: true, truckLabel: truckPageLabel(st), onChanged: (truck) {
      if (!truck) onDrive();
    }, unit: u, phone: phone);
    if (r == null) {
      return _card('BATTERY & RANGE', chips, lead: lead, body: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'No Rivian data yet. On the comma, sign in to Rivian Navigation Sync (Settings › Developer); it needs internet while driving.',
          key: const ValueKey('truckNoData'),
          style: TextStyle(color: _rowLabelColor, fontSize: _f(22, 14), height: 1.3),
        ),
      ));
    }
    final rangeColor = switch (r.rangeThreshold) { 'low' => _orange, 'red' || 'critical' => _red, _ => Colors.white };
    final cells = [r.cellMinC, r.cellAvgC, r.cellMaxC];
    final cold = [
      if (r.limitedRegenCold) 'Regen limited',
      if (r.limitedAccelCold) 'Acceleration limited',
      if (r.coldPower && !r.limitedAccelCold) 'Power limited',
      if ((r.coldRangeKm ?? 0) > 0) 'costing ${fmtDistanceKm(r.coldRangeKm!.toDouble(), _metric)} ${distanceUnit(_metric)}',
    ];
    final soc = r.soc;
    return _card('BATTERY & RANGE', chips, lead: lead, body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _figuresRow([
        _big('BATTERY', soc == null ? _none : soc.round().toString(), unit: '%', key: 'truckSoc'),
        _big('RANGE', r.rangeKm == null ? _none : fmtDistanceKm(r.rangeKm!.toDouble(), _metric), unit: distanceUnit(_metric), color: rangeColor, key: 'truckRange'),
        _big('IN THE PACK', r.packKwh == null ? _none : r.packKwh!.toStringAsFixed(1), unit: 'kWh', size: 44),
        if (cells.every((c) => c != null))
          _big('CELLS MIN · AVG · MAX', cells.map((c) => fmtTemp(c!, _metric)).join(' · '), unit: tempUnit(_metric), size: 40),
      ], 48),
      SizedBox(height: 22 * u),
      _socBar(soc),
      _bottomRows([
        _kv('Cold weather', cold.isEmpty ? 'No limits' : cold.join(' · '), color: cold.isEmpty ? Colors.white : _orange),
        _kv('12 V battery', switch (r.lowVoltage) { 'low' => 'Low', 'normal' => 'Normal', _ => _none }, color: r.lowVoltage == 'low' ? _orange : Colors.white),
      ]),
    ]));
  }

  Widget _socBar(double? soc) {
    return Container(
      height: 18 * u,
      decoration: BoxDecoration(color: const Color(0xFF2A2C30), borderRadius: BorderRadius.circular(9 * u)),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: ((soc ?? 0) / 100).clamp(0.0, 1.0).toDouble(),
        heightFactor: 1,
        child: DecoratedBox(decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(9 * u))),
      ),
    );
  }

  Widget _tires() {
    final tires = _r?.tires ?? const <String, TireReading>{};
    const names = {'fl': 'FRONT LEFT', 'fr': 'FRONT RIGHT', 'rl': 'REAR LEFT', 'rr': 'REAR RIGHT'};
    final warn = [for (final e in tires.entries) if (e.value.warning) e];
    Color colorOf(TireReading t) => t.status == 'puncture' ? _red : (t.warning ? _orange : Colors.white);
    Widget reading(String pos, CrossAxisAlignment align) {
      final t = tires[pos];
      return Column(crossAxisAlignment: align, mainAxisSize: MainAxisSize.min, children: [
        _label(names[pos]!),
        SizedBox(height: 6 * u),
        _figure(t == null ? _none : fmtPressure(t.bar, _metric), pressureUnit(_metric), size: 52, color: t == null ? Colors.white : colorOf(t), key: 'truckTire_$pos'),
      ]);
    }
    final first = warn.isEmpty ? null : warn.first;
    final chips = <Widget>[
      if (first != null)
        _chip('${names[first.key]} ${first.value.status == 'puncture' ? 'PUNCTURE' : (first.value.status == 'high' ? 'HIGH' : 'LOW')}',
            first.value.status == 'puncture' ? _red : _orange, key: const ValueKey('truckTireWarning')),
    ];
    final wheels = <String, WheelPaint>{
      for (final pos in names.keys) pos: (fill: null, color: tires[pos] == null ? const Color(0xFF5A5F66) : (tires[pos]!.warning ? colorOf(tires[pos]!) : const Color(0xFFBFBFBF))),
    };
    return _card('TIRES', chips, body: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        reading('fl', CrossAxisAlignment.end),
        reading('rl', CrossAxisAlignment.end),
      ])),
      SizedBox(width: 24 * u),
      AspectRatio(
        aspectRatio: vehicleAspect(_suv),
        child: CustomPaint(key: const ValueKey('truckTiresDrawing'), painter: VehicleTopDownPainter(suv: _suv, wheels: wheels)),
      ),
      SizedBox(width: 24 * u),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        reading('fr', CrossAxisAlignment.start),
        reading('rr', CrossAxisAlignment.start),
      ])),
    ]));
  }

  Widget _efficiency() {
    final r = _r;
    double show(double kmPerKwh) => _metric ? kmPerKwh : kmPerKwh * 0.621371;
    final drives = [for (final d in r?.drives ?? const <DriveRecord>[]) if (d.kmPerKwh > 0) show(d.kmPerKwh)];
    final now = r?.driveKmPerKwh;
    final avg = r?.averageKmPerKwh;
    final est = r?.estimatedKmPerKwh;
    return _card('LOAD & EFFICIENCY', const [], body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _figuresRow([
        _big('WEIGHT', r?.massKg == null ? _none : fmtMass(r!.massKg!, _metric), unit: massUnit(_metric), size: 46, key: 'truckWeight'),
        _big('THIS DRIVE', now == null ? _none : fmtEfficiency(now, _metric), unit: efficiencyUnit(_metric), size: 46, key: 'truckThisDrive'),
      ], 30),
      SizedBox(height: 12 * u),
      Row(children: [
        Expanded(child: _label('LAST ${drives.isEmpty ? 10 : drives.length} DRIVES · ${efficiencyUnit(_metric)}')),
        if (avg != null)
          Text('- - avg ${fmtEfficiency(avg, _metric)}',
              key: const ValueKey('truckAverage'), style: TextStyle(color: const Color(0xFFFFA463), fontSize: _f(15, 11), fontWeight: FontWeight.w700)),
      ]),
      SizedBox(height: 6 * u),
      Expanded(
        child: drives.isEmpty && now == null
            ? Center(child: Text('Drives show here once they’re over 2 miles', style: TextStyle(color: _dim, fontSize: _f(18, 12))))
            : CustomPaint(
                key: const ValueKey('truckEfficiencyChart'),
                painter: EfficiencyChartPainter(drives: drives, now: now == null ? null : show(now), average: avg == null ? null : show(avg), unit: u),
                child: const SizedBox.expand(),
              ),
      ),
      _kv('Estimated efficiency', est == null ? _none : '${fmtEfficiency(est, _metric)} ${efficiencyUnit(_metric)}', key: 'truckEstimated'),
    ]));
  }

  Widget _power() {
    final at = st.powerSplitAt;
    final p = at != null && now.difference(at) < powerSplitStaleAfter ? st.powerSplit : null;
    final front = p?.frontShare;
    final color = p != null && p.regen ? _blue : _green;
    final chip = p == null ? _chip('NO DATA', _dim) : (p.coasting ? _chip('COAST', _dim) : (p.regen ? _chip('REGEN', _blue) : _chip('DRIVE', _green)));
    final wheels = <String, WheelPaint>{
      for (final pos in const ['fl', 'fr']) pos: (fill: p == null ? 0.0 : PowerSplit.fill(p.front), color: color),
      for (final pos in const ['rl', 'rr']) pos: (fill: p == null ? 0.0 : PowerSplit.fill(p.rear), color: color),
    };
    Widget share(String label, int? pct) => Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          _label(label),
          SizedBox(height: 6 * u),
          _figure(pct == null ? _none : '$pct', '%', size: 52, key: 'truckShare_$label'),
        ]);
    return _card('POWER SPLIT', [chip], body: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        share('FRONT', front),
        share('REAR', front == null ? null : 100 - front),
      ])),
      SizedBox(width: 24 * u),
      AspectRatio(
        aspectRatio: vehicleAspect(_suv),
        child: CustomPaint(key: const ValueKey('truckPowerDrawing'), painter: VehicleTopDownPainter(suv: _suv, wheels: wheels)),
      ),
      SizedBox(width: 24 * u),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        _legendDot('DRIVE', _green),
        SizedBox(height: 12 * u),
        _legendDot('REGEN', _blue),
        SizedBox(height: 16 * u),
        Text('Fuller wheel = more torque', style: TextStyle(color: _labelColor, fontSize: _f(16, 11), fontWeight: FontWeight.w700, height: 1.3)),
      ])),
    ]));
  }

  Widget _climate() {
    final r = _r;
    return _card('CLIMATE & ${truckPageLabel(st)}', const [], body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _figuresRow([
        _big('OUTSIDE', r?.outsideC == null ? _none : fmtTemp(r!.outsideC!, _metric), unit: tempUnit(_metric), key: 'truckOutside'),
        _big('CABIN', r?.insideC == null ? _none : fmtTemp(r!.insideC!, _metric), unit: tempUnit(_metric)),
      ], 40),
      _bottomRows([
        _kv('Set to', r?.setC == null ? _none : '${fmtTemp(r!.setC!, _metric)} ${tempUnit(_metric)}'),
        _kv('Drive mode', driveModeLabel(r?.driveMode)),
        _kv('Odometer', r?.odometerKm == null ? _none : '${fmtThousands(_metric ? r!.odometerKm! : (r!.odometerKm! * 0.621371).round())} ${distanceUnit(_metric)}'),
        _kv('Trailer', switch (r?.trailer) { 'present' => 'Connected', 'brakes' => 'Connected, with brakes', null => _none, _ => 'Not connected' }),
        if (r?.brakeFluidLow == true) _kv('Brake fluid', 'Low', color: _red),
        if (r?.softwareAvailable != null) _kv('Software update', 'Ready: ${r!.softwareAvailable}', color: _green, key: 'truckSoftware'),
      ]),
    ]));
  }

  double? _ageSeconds() {
    final r = _r, at = st.rivianAt;
    if (r == null || at == null) return null;
    return (r.ageS ?? 0) + now.difference(at).inMilliseconds / 1000;
  }

  // -- the pieces, in the Details cards' style --

  /// big figures side by side on one line, scaled down together when the card is narrow
  Widget _figuresRow(List<Widget> figures, double spacing) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < figures.length; i++) ...[if (i > 0) SizedBox(width: spacing * u), figures[i]],
        ]),
      );

  /// rows at the foot of a card; they scroll rather than overflow when the card is short
  Widget _bottomRows(List<Widget> rows) => Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
          ),
        ),
      );

  Widget _card(String title, List<Widget> chips, {Widget? lead, required Widget body}) {
    return Container(
      key: ValueKey('truckCard_$title'),
      padding: EdgeInsets.fromLTRB(24 * u, 20 * u, 24 * u, 16 * u),
      decoration: BoxDecoration(color: _cardColor, borderRadius: BorderRadius.circular(20 * u), border: Border.all(color: _cardEdge)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (lead != null) lead else
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(title,
                  style: TextStyle(color: const Color(0xFFCFCFCF), fontSize: _f(19, 11), fontWeight: FontWeight.w800, letterSpacing: 2 * u, height: 1.0)),
            ),
          ),
          SizedBox(width: 10 * u),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < chips.length; i++) ...[if (i > 0) SizedBox(width: 10 * u), chips[i]],
                ]),
              ),
            ),
          ),
        ]),
        SizedBox(height: 14 * u),
        Expanded(child: body),
      ]),
    );
  }

  Widget _chip(String text, Color color, {Key? key}) => Container(
        key: key,
        padding: EdgeInsets.symmetric(horizontal: 14 * u, vertical: 6 * u),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10 * u)),
        child: Text(text, style: TextStyle(color: color, fontSize: _f(18, 11), fontWeight: FontWeight.w800, letterSpacing: 0.8 * u, height: 1.0)),
      );

  Widget _label(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _labelColor, fontSize: _f(17, 11), fontWeight: FontWeight.w700, letterSpacing: 1.2 * u, height: 1.0));

  Widget _figure(String value, String unit, {double size = 56, Color color = Colors.white, String? key}) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          key: key == null ? null : ValueKey(key),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(value, style: TextStyle(color: color, fontSize: size * u, fontWeight: FontWeight.w700, height: 1.0, fontFeatures: const [FontFeature.tabularFigures()])),
            if (unit.isNotEmpty) ...[
              SizedBox(width: 6 * u),
              Text(unit, style: TextStyle(color: _rowLabelColor, fontSize: _f(24, 13), fontWeight: FontWeight.w600, height: 1.0)),
            ],
          ],
        ),
      );

  Widget _big(String label, String value, {String unit = '', Color color = Colors.white, double size = 56, String? key}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        _label(label),
        SizedBox(height: 6 * u),
        _figure(value, unit, size: size, color: color, key: key),
      ]);

  Widget _kv(String label, String value, {Color color = Colors.white, String? key}) => Container(
        padding: EdgeInsets.symmetric(vertical: 9 * u),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0x12FFFFFF)))),
        child: Row(children: [
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _rowLabelColor, fontSize: _f(21, 13), height: 1.0))),
          SizedBox(width: 8 * u),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(value,
                  key: key == null ? null : ValueKey(key),
                  style: TextStyle(color: color, fontSize: _f(24, 13), fontWeight: FontWeight.w700, height: 1.0, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ),
        ]),
      );

  Widget _legendDot(String text, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14 * u, height: 14 * u, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3 * u))),
        SizedBox(width: 8 * u),
        Text(text, style: TextStyle(color: _labelColor, fontSize: _f(16, 11), fontWeight: FontWeight.w700, letterSpacing: 1 * u)),
      ]);
}
