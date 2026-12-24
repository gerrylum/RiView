// Rivian vehicle data from the comma (rivianState, written by rivian_bridge from Rivian's cloud) and the power split
// (powerSplit, from the truck's CAN bus): what the TRUCK/SUV page in Details and Navigate's Rivian trip show.
//
// The comma sends SI units: km, kWh, bar, °C, kg, Wh/km, epoch seconds. The formatters here turn them into what the
// driver reads (miles, psi, °F, mi/kWh unless the comma is set to metric).

const _kmToMi = 0.621371;
const _barToPsi = 14.5038;
const _kgToLb = 2.20462;

double? _d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
int? _i(Object? v) => v is num && v.isFinite ? v.round() : null;
String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
bool _b(Object? v) => v == true;

/// one tire: pressure in bar and Rivian's status (normal / low / high / puncture)
class TireReading {
  final double bar;
  final String status;
  const TireReading(this.bar, this.status);

  bool get warning => status == 'low' || status == 'high' || status == 'puncture';
}

/// a stop of the Rivian's trip: a place, or a charging stop with arrive / leave charge
class RivianStop {
  final bool charger;
  final String name;
  final double lat, lon;
  final String status;  // next / future / arrived / stopping
  final DateTime? arrival, departure;
  final double? soc;  // a place: projected charge on arrival, percent
  final double? arriveSoc, leaveSoc, chargeMin;  // a charging stop

  const RivianStop({
    required this.charger,
    required this.name,
    required this.lat,
    required this.lon,
    this.status = 'future',
    this.arrival,
    this.departure,
    this.soc,
    this.arriveSoc,
    this.leaveSoc,
    this.chargeMin,
  });

  static RivianStop? fromJson(Object? json) {
    if (json is! Map) return null;
    final lat = _d(json['lat']), lon = _d(json['lon']);
    if (lat == null || lon == null) return null;
    final charger = json['kind'] == 'charger';
    return RivianStop(
      charger: charger,
      name: _s(json['name']) ?? (charger ? 'Charging stop' : 'Destination'),
      lat: lat,
      lon: lon,
      status: _s(json['status']) ?? 'future',
      arrival: _epoch(json['arrival']),
      departure: _epoch(json['departure']),
      soc: _d(json['soc']),
      arriveSoc: _d(json['arriveSoc']),
      leaveSoc: _d(json['leaveSoc']),
      chargeMin: _d(json['chargeMin']),
    );
  }
}

DateTime? _epoch(Object? v) {
  final s = _d(v);
  return s == null || s <= 0 ? null : DateTime.fromMillisecondsSinceEpoch((s * 1000).round());
}

/// an incident on the road ahead (closure, crash, construction, jam, police, speedCamera) and how far along the road
class RivianIncident {
  final String kind;
  final double km;
  const RivianIncident(this.kind, this.km);

  String get label => switch (kind) {
        'closure' => 'Road closed',
        'crash' => 'Crash',
        'construction' => 'Construction',
        'jam' => 'Traffic jam',
        'police' => 'Police',
        'speedCamera' => 'Speed camera',
        _ => 'Incident',
      };
}

/// the trip running in the Rivian's own navigation
class RivianTrip {
  final List<RivianStop> stops;
  final int nextStopIndex;
  final DateTime? nextEta, finalEta;
  final double? finalSoc, fasterSavesS;
  final List<RivianIncident> incidentsAhead;
  final List<(double, double)> outline;

  const RivianTrip({
    required this.stops,
    this.nextStopIndex = 0,
    this.nextEta,
    this.finalEta,
    this.finalSoc,
    this.fasterSavesS,
    this.incidentsAhead = const [],
    this.outline = const [],
  });

  static RivianTrip? fromJson(Object? json) {
    if (json is! Map) return null;
    final stops = [for (final s in (json['stops'] as List? ?? const [])) RivianStop.fromJson(s)].whereType<RivianStop>().toList();
    if (stops.isEmpty) return null;
    return RivianTrip(
      stops: stops,
      nextStopIndex: (_i(json['nextStopIndex']) ?? 0).clamp(0, stops.length - 1).toInt(),
      nextEta: _epoch(json['nextEta']),
      finalEta: _epoch(json['finalEta']),
      finalSoc: _d(json['finalSoc']),
      fasterSavesS: _d(json['fasterSavesS']),
      incidentsAhead: [
        for (final i in (json['incidentsAhead'] as List? ?? const []))
          if (i is Map && _s(i['kind']) != null && _d(i['km']) != null) RivianIncident(i['kind'] as String, _d(i['km'])!),
      ],
      outline: [
        for (final p in (json['outline'] as List? ?? const []))
          if (p is List && p.length == 2 && _d(p[0]) != null && _d(p[1]) != null) (_d(p[0])!, _d(p[1])!),
      ],
    );
  }

  RivianStop get next => stops[nextStopIndex];
  RivianStop get last => stops.last;

  /// the stops still ahead, the next one first
  List<RivianStop> get ahead => stops.sublist(nextStopIndex);

  /// when the trip reaches [s]: the live ETA for the next stop and the last, otherwise Rivian's plan
  DateTime? arrivalAt(RivianStop s) {
    if (identical(s, last) && finalEta != null) return finalEta;
    if (identical(s, next) && nextEta != null) return nextEta;
    return s.arrival;
  }

  /// the charge left at the end of the trip, percent
  double? get arriveSoc => finalSoc ?? last.soc;
}

/// one finished drive: distance and the energy it used
class DriveRecord {
  final double km, kwh;
  const DriveRecord(this.km, this.kwh);

  double get kmPerKwh => kwh > 0 ? km / kwh : 0;
}

class RivianData {
  final double? soc, packKwh, cellMinC, cellAvgC, cellMaxC;
  final bool coldPower, limitedRegenCold, limitedAccelCold, brakeFluidLow;
  final String? lowVoltage;  // normal / low
  final int? rangeKm;
  final String rangeThreshold;  // normal / low / red / critical
  final int? coldRangeKm;
  final int? whPerKm;  // what Rivian's range estimate uses
  final int? massKg;
  final String? driveMode;
  final Map<String, TireReading> tires;  // fl fr rl rr
  final double? outsideC, insideC, setC;
  final int? odometerKm;
  final String trailer;  // none / present / brakes / invalid
  final String? softwareAvailable;
  final double driveKm, driveKwh;  // this drive so far
  final List<DriveRecord> drives;  // the last finished drives, oldest first
  final RivianTrip? trip;

  /// how old the newest Rivian data was when the comma sent this, seconds
  final double? ageS;

  const RivianData({
    this.soc,
    this.packKwh,
    this.cellMinC,
    this.cellAvgC,
    this.cellMaxC,
    this.coldPower = false,
    this.limitedRegenCold = false,
    this.limitedAccelCold = false,
    this.brakeFluidLow = false,
    this.lowVoltage,
    this.rangeKm,
    this.rangeThreshold = 'normal',
    this.coldRangeKm,
    this.whPerKm,
    this.massKg,
    this.driveMode,
    this.tires = const {},
    this.outsideC,
    this.insideC,
    this.setC,
    this.odometerKm,
    this.trailer = 'none',
    this.softwareAvailable,
    this.driveKm = 0,
    this.driveKwh = 0,
    this.drives = const [],
    this.trip,
    this.ageS,
  });

  static RivianData fromJson(Map<String, dynamic> j) {
    final tires = <String, TireReading>{};
    final t = j['tires'];
    if (t is Map) {
      for (final pos in const ['fl', 'fr', 'rl', 'rr']) {
        final r = t[pos];
        final bar = r is Map ? _d(r['bar']) : null;
        if (bar != null) tires[pos] = TireReading(bar, _s((r as Map)['status']) ?? 'normal');
      }
    }
    return RivianData(
      soc: _d(j['soc']),
      packKwh: _d(j['packKwh']),
      cellMinC: _d(j['cellMinC']),
      cellAvgC: _d(j['cellAvgC']),
      cellMaxC: _d(j['cellMaxC']),
      coldPower: _b(j['coldPower']),
      limitedRegenCold: _b(j['limitedRegenCold']),
      limitedAccelCold: _b(j['limitedAccelCold']),
      brakeFluidLow: _b(j['brakeFluidLow']),
      lowVoltage: _s(j['lowVoltage']),
      rangeKm: _i(j['rangeKm']),
      rangeThreshold: _s(j['rangeThreshold']) ?? 'normal',
      coldRangeKm: _i(j['coldRangeKm']),
      whPerKm: _i(j['whPerKm']),
      massKg: _i(j['massKg']),
      driveMode: _s(j['driveMode']),
      tires: tires,
      outsideC: _d(j['outsideC']),
      insideC: _d(j['insideC']),
      setC: _d(j['setC']),
      odometerKm: _i(j['odometerKm']),
      trailer: _s(j['trailer']) ?? 'none',
      softwareAvailable: _s(j['softwareAvailable']),
      driveKm: _d(j['driveKm']) ?? 0,
      driveKwh: _d(j['driveKwh']) ?? 0,
      drives: [
        for (final d in (j['drives'] as List? ?? const []))
          if (d is Map && (_d(d['km']) ?? 0) > 0 && (_d(d['kwh']) ?? 0) > 0) DriveRecord(_d(d['km'])!, _d(d['kwh'])!),
      ],
      trip: RivianTrip.fromJson(j['trip']),
      ageS: _d(j['ageS']),
    );
  }

  /// this drive's efficiency, once it has gone far enough to mean something (km/kWh)
  double? get driveKmPerKwh => driveKm >= 1.6 && driveKwh >= 0.1 ? driveKm / driveKwh : null;

  /// the efficiency Rivian's range estimate uses (km/kWh)
  double? get estimatedKmPerKwh => whPerKm != null && whPerKm! > 0 ? 1000 / whPerKm! : null;

  /// the last drives' average, weighted by distance (km/kWh)
  double? get averageKmPerKwh {
    final kwh = drives.fold(0.0, (a, d) => a + d.kwh);
    return kwh > 0 ? drives.fold(0.0, (a, d) => a + d.km) / kwh : null;
  }
}

// -- what the driver reads --

String fmtEfficiency(double kmPerKwh, bool metric) => (metric ? kmPerKwh : kmPerKwh * _kmToMi).toStringAsFixed(1);
String efficiencyUnit(bool metric) => metric ? 'km/kWh' : 'mi/kWh';
String fmtDistanceKm(double km, bool metric) => (metric ? km : km * _kmToMi).round().toString();
String distanceUnit(bool metric) => metric ? 'km' : 'mi';
String fmtTemp(double c, bool metric) => (metric ? c : c * 9 / 5 + 32).round().toString();
String tempUnit(bool metric) => metric ? '°C' : '°F';
String fmtPressure(double bar, bool metric) => metric ? bar.toStringAsFixed(1) : (bar * _barToPsi).round().toString();
String pressureUnit(bool metric) => metric ? 'bar' : 'psi';
String fmtMass(int kg, bool metric) => _thousands(metric ? kg : (kg * _kgToLb).round());
String massUnit(bool metric) => metric ? 'kg' : 'lb';

/// 18,402
String fmtThousands(int n) => _thousands(n);

String _thousands(int n) {
  final s = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

/// Rivian's drive modes by the names on the truck's screen
String driveModeLabel(String? mode) {
  if (mode == null) return '—';
  return switch (mode) {
      'allPurpose' => 'All-Purpose',
      'conserve' => 'Conserve',
      'sport' => 'Sport',
      'snow' => 'Snow',
      'winter' => 'Winter',
      'towing' => 'Towing',
      'allTerrain' => 'All-Terrain',
      'softSand' => 'Soft Sand',
      'rockCrawl' => 'Rock Crawl',
      'drift' => 'Drift',
      'launch' => 'Launch',
      'fault' => 'Fault',
      _ => mode,
    };
}

/// how old Rivian's data is, for the page's chip: "8 s AGO", "3 min AGO"
String fmtAge(double seconds) {
  if (seconds < 60) return '${seconds.round()} s AGO';
  if (seconds < 3600) return '${(seconds / 60).round()} min AGO';
  return '${(seconds / 3600).round()} h AGO';
}

/// the power split from 0x1E0: each axle's torque relative to none (the comma's units: about 875 per m/s² of the truck's
/// acceleration, per axle)
class PowerSplit {
  final int front, rear;
  const PowerSplit(this.front, this.rear);

  /// below this the truck is coasting: no shares, empty wheels
  static const coast = 40;

  /// a full wheel: about 3 m/s² on that axle
  static const fullScale = 2600;

  int get total => front + rear;
  bool get coasting => front.abs() + rear.abs() < coast;
  bool get regen => !coasting && total < 0;

  /// the front axle's share of the torque, percent; null while coasting
  int? get frontShare => coasting ? null : (100 * front.abs() / (front.abs() + rear.abs())).round();

  /// how full a wheel on that axle is, 0..1
  static double fill(int value) => (value.abs() / fullScale).clamp(0.0, 1.0).toDouble();
}
