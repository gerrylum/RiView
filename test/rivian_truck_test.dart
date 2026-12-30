// Rivian data from the comma: the TRUCK/SUV page in Details, and the Rivian trip on Navigate's route card

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart';
import 'package:opview/selfdrive/ui/details/truck_view.dart';
import 'package:opview/selfdrive/ui/details/vehicle_painters.dart';
import 'package:opview/selfdrive/ui/navigate/navigate_view.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/services/rivian/rivian_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'golden/mock_ui_state.dart';

void _screen(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

final _now = DateTime.now().millisecondsSinceEpoch / 1000;

/// what the comma's rivian_bridge writes (rivian_vehicle.py), as webrtcd sends it
Map<String, dynamic> _rivianState({bool trip = true}) => {
      'v': 1,
      'at': _now - 8,
      'ageS': 8.0,
      'soc': 78.4,
      'packKwh': 101.6,
      'cellAvgC': -6.1,
      'cellMaxC': -4.4,
      'cellMinC': -7.8,
      'coldPower': false,
      'lowVoltage': 'normal',
      'rangeKm': 388,
      'rangeThreshold': 'normal',
      'rangeColdImpact': 'yes',
      'coldRangeKm': 19,
      'whPerKm': 327,
      'rivianHistoryWhPerKm': [300, 310],
      'massKg': 3316,
      'driveMode': 'conserve',
      'limitedAccelCold': false,
      'limitedRegenCold': true,
      'tires': {
        'fl': {'status': 'normal', 'bar': 3.31},
        'fr': {'status': 'low', 'bar': 2.90},
        'rl': {'status': 'normal', 'bar': 3.31},
        'rr': {'status': 'normal', 'bar': 3.24},
      },
      'outsideC': 1.1,
      'insideC': 20.6,
      'setC': 21.1,
      'odometerKm': 29615,
      'brakeFluidLow': false,
      'trailer': 'none',
      'softwareInstalled': '2026.48.0',
      'softwareAvailable': '2026.50.1',
      'driveKm': 9.7,
      'driveKwh': 3.0,
      'drives': [
        {'km': 22.5, 'kwh': 7.5},
        {'km': 14.5, 'kwh': 4.0},
        {'km': 50.0, 'kwh': 14.0},
      ],
      'trip': trip
          ? {
              'tripId': 'abc',
              'stops': [
                {'kind': 'charger', 'name': 'Salina', 'lat': 38.8, 'lon': -97.6, 'chargeMin': 24.0, 'arriveSoc': 22.0, 'leaveSoc': 70.0,
                  'departure': _now + 3600, 'arrival': _now + 2160, 'status': 'next'},
                {'kind': 'place', 'name': 'Denver Union Station', 'lat': 39.75, 'lon': -105.0, 'status': 'future', 'soc': 41.0,
                  'rangeKm': 180.0, 'arrival': _now + 26000},
              ],
              'nextStopIndex': 0,
              'nextEta': _now + 2160,
              'finalEta': _now + 26000,
              'legRemainingKm': 61.0,
              'legRemainingS': 2640.0,
              'finalSoc': 41.0,
              'fasterSavesS': 240.0,
              'incidentsAhead': [
                {'kind': 'construction', 'km': 9.6},
              ],
              'outline': [
                [38.5, -98.0],
                [38.8, -97.6],
                [39.75, -105.0],
              ],
            }
          : null,
    };

UIState _rivian({String model = 'R1T', bool trip = true, bool metric = false}) {
  final st = createMockUIState()..isMetric = metric;
  st.applyOpviewParams({'CarBrand': 'rivian', 'CarFlags': 0, 'CarModel': model, 'IsMetric': metric});
  st.applyRivianState(_rivianState(trip: trip));
  st.applyPowerSplit({'front': 840, 'rear': 1160});
  return st;
}

Widget _truck(UIState st) => MaterialApp(home: Scaffold(body: TruckView(uiState: st)));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => detailsTruckPage.value = false);

  group('data', () {
    test('rivianState and powerSplit arrive through the adapter', () {
      final st = createMockUIState();
      final adapter = CerealAdapter();
      adapter.apply(st, '{"type": "opviewParams", "data": {"CarBrand": "rivian", "CarModel": "R1S"}}');
      adapter.apply(st, '{"type": "rivianState", "data": {"soc": 50.5, "massKg": 3000, "trip": null}}');
      adapter.apply(st, '{"type": "powerSplit", "data": {"front": -300, "rear": -100}}');
      expect(st.carModel, 'R1S');
      expect(st.rivian!.soc, 50.5);
      expect(st.rivian!.massKg, 3000);
      expect(st.rivian!.trip, isNull);
      expect(st.powerSplit!.front, -300);
      expect(st.powerSplit!.regen, isTrue);
      expect(st.powerSplit!.frontShare, 75);
    });

    test('the driver reads miles, psi, °F and mi/kWh, or metric', () {
      final r = RivianData.fromJson(_rivianState());
      expect(fmtDistanceKm(r.rangeKm!.toDouble(), false), '241');
      expect(fmtPressure(r.tires['fl']!.bar, false), '48');
      expect(fmtPressure(r.tires['fr']!.bar, false), '42');
      expect(r.tires['fr']!.warning, isTrue);
      expect(fmtTemp(r.outsideC!, false), '34');
      expect(fmtMass(r.massKg!, false), '7,311');
      expect(fmtMass(r.massKg!, true), '3,316');
      expect(fmtEfficiency(r.estimatedKmPerKwh!, false), '1.9');
      expect(fmtEfficiency(r.driveKmPerKwh!, false), '2.0');
      // weighted by distance: 87 km on 25.5 kWh
      expect(r.averageKmPerKwh, closeTo(87 / 25.5, 1e-9));
      expect(fmtPressure(3.31, true), '3.3');
      expect(fmtTemp(1.1, true), '1');
      expect(driveModeLabel('allPurpose'), 'All-Purpose');
      expect(driveModeLabel(null), '—');
      expect(fmtAge(8), '8 s AGO');
      expect(fmtAge(185), '3 min AGO');
    });

    test('a short drive has no efficiency yet', () {
      expect(const RivianData(driveKm: 1.0, driveKwh: 0.3).driveKmPerKwh, isNull);
      expect(const RivianData().averageKmPerKwh, isNull);
    });

    test('the trip: stops, live ETAs, the charge left at the end', () {
      final trip = RivianData.fromJson(_rivianState()).trip!;
      expect(trip.stops.map((s) => s.charger), [true, false]);
      expect(trip.next.name, 'Salina');
      expect(trip.arrivalAt(trip.last), trip.finalEta);
      expect(trip.arrivalAt(trip.next), trip.nextEta);
      expect(trip.arriveSoc, 41.0);
      expect(trip.incidentsAhead.single.label, 'Construction');
      expect(trip.outline.length, 3);
      // a stop without coordinates is left out, and a trip without stops is no trip
      expect(RivianTrip.fromJson({'stops': [{'kind': 'place', 'name': 'x'}]}), isNull);
    });

    test("the efficiency chart's axis: a few round steps whatever the scale", () {
      expect(EfficiencyChartPainter.axisStep(3.4), 1.0);
      expect(EfficiencyChartPainter.axisStep(6.0), 2.0);
      expect(EfficiencyChartPainter.axisStep(245), 100.0);  // drives the first build mis-measured: two lines, not 122
      expect(EfficiencyChartPainter.axisStep(0.5), closeTo(0.2, 1e-9));
    });

    test('power split shares, and none while coasting', () {
      expect(const PowerSplit(840, 1160).frontShare, 42);
      expect(const PowerSplit(10, -5).coasting, isTrue);
      expect(const PowerSplit(10, -5).frontShare, isNull);
      expect(PowerSplit.fill(1300), 0.5);
      expect(PowerSplit.fill(-5200), 1.0);
    });
  });

  group('TRUCK page', () {
    for (final (w, h) in const [(1770.0, 916.0), (1920.0, 720.0), (1280.0, 480.0), (1024.0, 600.0)]) {
      testWidgets('all five cards at ${w.toInt()}x${h.toInt()}', (tester) async {
        _screen(tester, w, h);
        await tester.pumpWidget(_truck(_rivian()));
        expect(tester.takeException(), isNull);
        for (final c in ['BATTERY & RANGE', 'TIRES', 'LOAD & EFFICIENCY', 'POWER SPLIT', 'CLIMATE & TRUCK']) {
          expect(find.byKey(ValueKey('truckCard_$c')), findsOneWidget, reason: c);
        }
      });
    }

    testWidgets("Rivian's figures in the driver's units", (tester) async {
      _screen(tester, 1770, 916);
      await tester.pumpWidget(_truck(_rivian()));
      String textIn(String key) => (tester.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first)).data!;
      expect(textIn('truckSoc'), '78');
      expect(textIn('truckRange'), '241');
      expect(textIn('truckTire_fr'), '42');
      expect(textIn('truckTire_fl'), '48');
      expect(textIn('truckWeight'), '7,311');
      expect(textIn('truckShare_FRONT'), '42');
      expect(textIn('truckShare_REAR'), '58');
      expect(find.text('FRONT RIGHT LOW'), findsOneWidget);
      expect(find.text('  ·  Conserve'), findsOneWidget);  // the drive mode, after the range
      expect(find.text('RIVIAN · 8 s AGO'), findsOneWidget);
      expect(find.text('DRIVE'), findsWidgets);
      expect(find.text('Regen limited · costing 12 mi'), findsOneWidget);
      expect(find.text('Ready: 2026.50.1'), findsOneWidget);
      expect(find.text('1.9 mi/kWh'), findsOneWidget);  // estimated efficiency
      expect(find.byKey(const ValueKey('truckEfficiencyChart')), findsOneWidget);
      expect(find.text('18,402 mi'), findsOneWidget);
      // drawings: the R1T
      final painter = tester.widget<CustomPaint>(find.byKey(const ValueKey('truckPowerDrawing'))).painter as VehicleTopDownPainter;
      expect(painter.suv, isFalse);
      expect(painter.wheels['fl']!.fill, closeTo(840 / 2600, 1e-9));
      expect(painter.wheels['rr']!.fill, closeTo(1160 / 2600, 1e-9));
    });

    testWidgets('an R1S is an SUV', (tester) async {
      _screen(tester, 1770, 916);
      await tester.pumpWidget(_truck(_rivian(model: 'R1S')));
      expect(find.text('Climate & SUV'), findsOneWidget);
      expect(find.byKey(const ValueKey('truckCard_CLIMATE & SUV')), findsOneWidget);
      final painter = tester.widget<CustomPaint>(find.byKey(const ValueKey('truckTiresDrawing'))).painter as VehicleTopDownPainter;
      expect(painter.suv, isTrue);
      expect(vehicleAspect(true), greaterThan(vehicleAspect(false)));  // shorter, same width
    });

    testWidgets('metric', (tester) async {
      _screen(tester, 1770, 916);
      await tester.pumpWidget(_truck(_rivian(metric: true)));
      expect(find.text('388'), findsOneWidget);
      expect(find.text('3.3'), findsWidgets);
      expect(find.text('29,615 km'), findsOneWidget);
    });

    testWidgets('no Rivian data yet: how to get it; the power split still shows', (tester) async {
      _screen(tester, 1770, 916);
      final st = createMockUIState()..applyOpviewParams({'CarBrand': 'rivian'});
      st.applyPowerSplit({'front': -900, 'rear': -700});
      await tester.pumpWidget(_truck(st));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('truckNoData')), findsOneWidget);
      expect(find.text('NO RIVIAN DATA'), findsOneWidget);
      expect(find.text('REGEN'), findsNWidgets(2));  // the chip and the legend
    });

    testWidgets('the power split goes quiet when it stops coming', (tester) async {
      _screen(tester, 1770, 916);
      final st = _rivian()..powerSplitAt = DateTime.now().subtract(const Duration(seconds: 5));
      await tester.pumpWidget(_truck(st));
      expect(find.text('NO DATA'), findsOneWidget);
    });

    testWidgets('old Rivian data says how old', (tester) async {
      _screen(tester, 1770, 916);
      final st = _rivian()..rivianAt = DateTime.now().subtract(const Duration(minutes: 5));
      await tester.pumpWidget(_truck(st));
      expect(find.text('RIVIAN · 5 min AGO'), findsOneWidget);
    });

    testWidgets('a phone held upright: the cards one under the other', (tester) async {
      _screen(tester, 390, 760);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TruckView(uiState: _rivian(), phone: true))));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('truckCard_BATTERY & RANGE')), findsOneWidget);
    });

    testWidgets("sideways, TRUCK is on DRIVE's grid: every card edge stays put, nothing scrolls", (tester) async {
      for (final (w, h, phone) in const [(1280.0, 720.0, false), (852.0, 393.0, true), (667.0, 375.0, true)]) {
        _screen(tester, w, h);
        final st = _rivian();
        Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: DetailsView(uiState: st, phone: phone, cameraWindow: const ColoredBox(color: Colors.black)))));
        final drive = [at('detailsCard_STEERING'), at('detailsCamera'), at('detailsCard_LONGITUDINAL'), at('detailsCard_LEAD'), at('detailsCard_DRIVER & ROAD')];
        expect(tester.takeException(), isNull, reason: '${w}x$h DRIVE');
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: TruckView(uiState: st, phone: phone))));
        final truck = [at('truckCard_BATTERY & RANGE'), at('truckCard_TIRES'), at('truckCard_LOAD & EFFICIENCY'), at('truckCard_POWER SPLIT'), at('truckCard_CLIMATE & TRUCK')];
        // the grid is the full camera's area exactly: no margin inside the camera's border
        final area = tester.getRect(find.byType(TruckView));
        expect(truck[0].topLeft, area.topLeft, reason: '${w}x$h');
        expect(truck[4].bottomRight, area.bottomRight, reason: '${w}x$h');
        for (var i = 0; i < drive.length; i++) {
          expect(truck[i].left, closeTo(drive[i].left, 0.5), reason: '${w}x$h #$i');
          expect(truck[i].width, closeTo(drive[i].width, 0.5), reason: '${w}x$h #$i');
          expect(truck[i].top, closeTo(drive[i].top, 0.5), reason: '${w}x$h #$i');
          expect(truck[i].height, closeTo(drive[i].height, 0.5), reason: '${w}x$h #$i');
        }
        expect(tester.takeException(), isNull, reason: '${w}x$h TRUCK');
        expect(find.byType(Scrollable), findsNothing, reason: '${w}x$h: no card scrolls');
      }
    });
  });

  group('Navigate', () {
    Future<void> show(WidgetTester tester, UIState st, {double w = 1770, double h = 916}) async {
      _screen(tester, w, h);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: NavigateView(uiState: st, settings: AppSettings(), tiles: false, send: (d) async => true, onClose: () {}),
        ),
      ));
      await tester.pump();
    }

    UIState routing(UIState st) {
      // a few streets from the charging stop, which the comma is routing to
      st.applyGps({'latitude': 38.795, 'longitude': -97.605, 'bearingDeg': 45.0, 'speed': 20.0, 'hasFix': true});
      st.applyOpviewParams({'CarBrand': 'rivian', 'NavigationEnabled': true, 'NavDestination': {'latitude': 38.8, 'longitude': -97.6}});
      st.applyNavInstruction({'maneuverPrimaryText': 'I-70', 'maneuverType': 'turn', 'maneuverModifier': 'right', 'maneuverDistance': 480.0,
        'distanceRemaining': 900.0, 'timeRemaining': 120.0}, valid: true);
      st.applyNavRoute({
        'coordinates': [
          [38.795, -97.605],
          [38.798, -97.602],
          [38.8, -97.6],
        ]
      });
      return st;
    }

    testWidgets("the route card shows your Rivian's trip", (tester) async {
      await show(tester, routing(_rivian()));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('navRivianTrip')), findsOneWidget);
      expect(find.text("YOUR RIVIAN'S TRIP"), findsOneWidget);
      expect(find.text('STOP 1 OF 2'), findsOneWidget);
      expect(find.text('Salina'), findsOneWidget);
      expect(find.text('22% → 70%'), findsOneWidget);
      expect(find.text('Denver Union Station'), findsOneWidget);
      expect(find.text('41% left'), findsOneWidget);
      expect(find.text('⚠ Construction in 6 mi'), findsOneWidget);
      expect(find.byKey(const ValueKey('navRivianHint')), findsNothing);
      // the raster map draws the trip's stops instead of the comma's pin (Denver is far off the map)
      expect(find.byKey(const ValueKey('navChargerStop')), findsOneWidget);
      expect(find.byKey(const ValueKey('navPin')), findsNothing);
    });

    testWidgets('a destination picked in RiView only: the hint', (tester) async {
      await show(tester, routing(_rivian(trip: false)));
      expect(find.byKey(const ValueKey('navRivianTrip')), findsNothing);
      expect(find.byKey(const ValueKey('navRivianHint')), findsOneWidget);
    });

    testWidgets('a phone held upright: the next stop and the destination fit', (tester) async {
      await show(tester, routing(_rivian()), w: 390, h: 844);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('navRivianTrip')), findsOneWidget);
      expect(find.text('Denver Union Station'), findsOneWidget);
    });

    testWidgets("an iPhone SE's Navigate area: the next stop, and the card fits", (tester) async {
      await show(tester, routing(_rivian()), w: 375, h: 520);
      expect(tester.takeException(), isNull);
      expect(find.text('Salina'), findsOneWidget);
      expect(find.text('Denver Union Station'), findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('navRouteCard'))).bottom, lessThanOrEqualTo(520));
    });

    testWidgets('a phone held sideways: the trip in a second column beside the route', (tester) async {
      await show(tester, routing(_rivian()), w: 760, h: 330);
      expect(tester.takeException(), isNull);
      final trip = tester.getRect(find.byKey(const ValueKey('navRivianTrip')));
      expect(trip.left, greaterThan(tester.getRect(find.byKey(const ValueKey('navEta'))).right));
    });
  });
}
