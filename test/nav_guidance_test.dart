// 3D turn chevrons and lane guidance while navigating

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/nav_guidance.dart';
import 'package:opview/services/nav/places.dart';
import 'package:opview/selfdrive/ui/onroad/nav_guidance_painter.dart';
import 'golden/mock_ui_state.dart';

const _lanesJson = [
  {'directions': ['straight'], 'active': false, 'activeDirection': 'none'},
  {'directions': ['straight'], 'active': false, 'activeDirection': 'none'},
  {'directions': ['straight', 'slightRight'], 'active': true, 'activeDirection': 'slightRight'},
  {'directions': ['slightRight'], 'active': true, 'activeDirection': 'slightRight'},
];

List<double> _straight(int n, double step) => List.generate(n, (i) => i * step);

/// what the model sees on a 4-lane road, the truck's lane lines at ±1.8 m
LaneView _view({bool farLeft = true, bool farRight = true, double? edgeLeft, double? edgeRight}) => LaneView(
      left: -1.8,
      right: 1.8,
      farLeft: farLeft ? -5.4 : null,
      farRight: farRight ? 5.4 : null,
      edgeLeft: edgeLeft,
      edgeRight: edgeRight,
    );

void _screen(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  group('lanes from navd', () {
    test('parsed leftmost first, with the arrow to show', () {
      final lanes = parseNavLanes(_lanesJson);
      expect(lanes.length, 4);
      expect([for (final l in lanes) l.active], [false, false, true, true]);
      expect([for (final l in lanes) l.arrow], ['straight', 'straight', 'slightRight', 'slightRight']);
      expect(parseNavLanes(null), isEmpty);
      expect(parseNavLanes([1, 'x']), isEmpty);
    });

    test('UIState keeps them with the instruction, and drops them without a route', () {
      final st = UIState();
      st.applyNavInstruction({'maneuverDistance': 300.0, 'lanes': _lanesJson}, valid: true);
      expect(st.navLanes.length, 4);
      expect(st.navTurn.value, 300.0);
      st.applyNavInstruction({}, valid: false);
      expect(st.navLanes, isEmpty);
      expect(st.navTurn.value, double.infinity);
    });
  });

  group('the turn', () {
    test('which maneuvers bend which way', () {
      expect(turnShape('turn', 'right')!.sign, 1);
      expect(turnShape('turn', 'left')!.sign, -1);
      expect(turnShape('turn', 'right')!.angle, closeTo(pi / 2, 1e-9));
      expect(turnShape('turn', 'slight left')!.angle, closeTo(pi / 4, 1e-9));
      expect(turnShape('turn', 'sharp right')!.angle, closeTo(3 * pi / 4, 1e-9));
      expect(turnShape('off ramp', 'right')!.angle, closeTo(pi / 4, 1e-9));
      expect(turnShape('turn', 'straight'), isNull);
      expect(turnShape('turn', 'uturn'), isNull);
      expect(turnShape('arrive', 'right'), isNull);
    });

    test('a point along the path, and straight on past its end', () {
      final xs = _straight(11, 3.0), ys = List.filled(11, 0.0);
      final (x, y, h) = pointAlong(xs, ys, 12.0);
      expect([x, y, h], [12.0, 0.0, 0.0]);
      final (x2, _, _) = pointAlong(xs, ys, 80.0);
      expect(x2, closeTo(80.0, 1e-9));
    });

    test('the chevrons round a right turn and down the new road, and stay put as the truck closes in', () {
      final xs = _straight(34, 3.0), ys = List.filled(34, 0.0);
      final turn = turnShape('turn', 'right')!;
      final far = turnChevrons(xs, ys, 60, turn);
      final near = turnChevrons(xs, ys, 50, turn);
      expect(far.length, near.length);
      for (var i = 0; i < far.length; i++) {
        expect(near[i].$1, closeTo(far[i].$1 - 10, 1e-6));  // 10 m nearer, same place on the road
        expect(near[i].$2, closeTo(far[i].$2, 1e-6));
      }
      // the bend starts before the corner and ends heading right, down the new road on the right
      expect(far.first.$1, lessThan(60));
      expect(far.last.$2, greaterThan(20));
      expect(far.last.$3, closeTo(pi / 2, 1e-6));
      final left = turnChevrons(xs, ys, 60, turnShape('turn', 'left')!);
      expect(left.last.$2, lessThan(-20));
    });

    test('they show from 350 ft until the turn begins', () {
      expect(turnGuidanceOpacity(200), 0);
      expect(turnGuidanceOpacity(navGuidanceRange - 1), greaterThan(0));
      expect(turnGuidanceOpacity(50), 1);
      expect(turnGuidanceOpacity(3), 0);
      expect(turnGuidanceOpacity(double.infinity), 0);
    });

    test('a chevron reads as an arrow from the side, and fades end-on and when reached', () {
      // on the new road, off to the right, pointing right: the point is right of the wings
      final (front, back, show) = chevronSolid(40, 10, -1.0, pi / 2);
      expect(show, 1.0);
      expect(front[0][1], greaterThan(front[1][1]));
      expect(back.length, 6);
      expect(chevronSolid(40, 0, -1.0, 0).$3, 0.0);       // straight ahead, pointing away: end-on
      expect(chevronSolid(4, 2, -1.0, pi / 2).$3, 0.0);   // reached
    });

    test('the distance follows the truck\'s speed, and takes up navd\'s corrections gradually', () {
      final d = TurnDistance();
      final t0 = DateTime(2026, 12, 6, 12);
      d.measured(100, t0);
      d.advance(10, t0.add(const Duration(milliseconds: 500)));
      expect(d.value, closeTo(95, 1e-9));
      // navd says 1 m further: not a jump, a little each frame
      d.measured(96, t0.add(const Duration(milliseconds: 500)));
      expect(d.value, closeTo(95, 1e-9));
      d.advance(0, t0.add(const Duration(milliseconds: 1500)));
      expect(d.value, closeTo(95.5, 1e-9));  // half of it over a second (settles over 2 s)
      d.advance(0, t0.add(const Duration(milliseconds: 1550)));
      expect(d.value, closeTo(95.5125, 1e-9));
      // a big difference is still taken up no faster than 4 m/s
      d.measured(130, t0.add(const Duration(milliseconds: 1550)));
      d.advance(0, t0.add(const Duration(milliseconds: 2550)));
      expect(d.value, closeTo(99.5125, 1e-9));
      // navd's distance is from a moment ago: at speed it counts as that much nearer
      final e = TurnDistance()..measured(100, t0, speed: 20);
      expect(e.value, closeTo(90, 1e-9));
      d.measured(300, t0.add(const Duration(seconds: 3)));  // a new route: straight there
      expect(d.value, 300);
      d.measured(null, t0.add(const Duration(seconds: 4)));
      expect(d.value, double.infinity);
    });

    test('between model frames the distance is carried on by the truck\'s speed, a little way at most', () {
      final d = TurnDistance();
      final t0 = DateTime(2026, 12, 6, 12);
      d.measured(100, t0);
      expect(d.valueAt(t0.add(const Duration(milliseconds: 100)), 10), closeTo(99, 1e-9));
      expect(d.valueAt(t0.add(const Duration(seconds: 1)), 10), closeTo(97.5, 1e-9));  // no more than 0.25 s ahead
      expect(d.at, t0);
      expect(TurnDistance().valueAt(t0, 10), double.infinity);
    });

    test('the pulse runs along the chevrons in the route\'s order, then rests', () {
      // halfway through the sweep it's on the middle one of five (the band runs from just before the first to just after the last)
      expect(chevronPulse(2, 5, pulseSweep * 3 / 7), closeTo(1.0, 1e-9));
      expect(chevronPulse(0, 5, pulseSweep * 3 / 7), lessThan(0.01));
      expect(chevronPulse(0, 5, pulseSweep / 7), closeTo(1.0, 1e-9));
      expect(chevronPulse(4, 5, pulseSweep / 7), lessThan(0.01));
      expect(chevronPulse(2, 5, pulseSweep + pulsePause / 2), 0);                 // resting
      expect(chevronPulse(0, 5, pulseSweep + pulsePause + pulseSweep / 7), closeTo(1.0, 1e-9));  // and again
      expect(chevronPulse(0, 0, 0.5), 0);
    });

    test('the road ahead is steadied: one jumpy model frame barely moves a far bend', () {
      final p = SmoothedPath();
      final t0 = DateTime(2026, 12, 6, 12);
      final xs = _straight(34, 3.0);
      p.update(xs, List.filled(34, 0.0), t0);
      expect(p.ys.every((y) => y == 0), isTrue);
      // the next frame (50 ms on) says the road ahead is 1.5 m further right everywhere
      p.update(xs, List.filled(34, 1.5), t0.add(const Duration(milliseconds: 50)));
      expect(p.ys[10], closeTo(1.5 * (1 - exp(-0.05 / SmoothedPath.tau)), 1e-9));
      // past the model's end it carries on in the path's overall direction
      final q = SmoothedPath()..update(_straight(11, 3.0), List.generate(11, (i) => i * 0.3), t0);
      expect(q.ys[SmoothedPath.xs.indexOf(100.0)], closeTo(10.0, 1e-9));
    });

    test('the lane lines at the panels are steadied too, and dropped when not seen', () {
      final l = SmoothedLaneLines();
      final t0 = DateTime(2026, 12, 6, 12);
      final xs = List.generate(4, (_) => _straight(34, 3.0));
      List<List<double>> at(double shift) => [for (final y in [-5.4, -1.8, 1.8, 5.4]) List.filled(34, y + shift)];
      l.update(xs, at(0), [0.9, 0.9, 0.9, 0.1], 42, t0);
      expect(l.ys, [-5.4, -1.8, 1.8, null]);
      l.update(xs, at(0.5), [0.9, 0.9, 0.9, 0.1], 42, t0.add(const Duration(milliseconds: 50)));
      expect(l.ys[1]!, closeTo(-1.8 + 0.5 * (1 - exp(-0.05 / SmoothedLaneLines.tau)), 1e-9));
    });
  });

  group('which lane', () {
    final lanes = parseNavLanes(_lanesJson);  // the right two take the exit

    test('lanes either side and the road edges place the truck', () {
      // a lane each side; the left edge just past the far left line, the right edge two lanes away
      final v = _view(edgeLeft: -6.0, edgeRight: 11.0);
      expect(laneRange(v, 4), (1, 1));
      final a = adviseLanes(lanes, v);
      expect(a.you, 1);
      expect(a.ownValid, isFalse);
      expect(a.move, 1);  // the exit lanes are to the right
      expect(a.validAt(lanes, 1), isTrue);
      expect(a.validAt(lanes, -1), isFalse);
    });

    test('in an exit lane: nothing to move', () {
      final v = _view(edgeLeft: -9.6, edgeRight: 7.5);  // two lanes to the left, one to the right
      final a = adviseLanes(lanes, v);
      expect(a.you, 2);
      expect(a.ownValid, isTrue);
      expect(a.move, 0);
    });

    test('without the road edges it isn\'t clear: no "move over", no "you"', () {
      final a = adviseLanes(lanes, _view());
      expect(a.range, (1, 2));
      expect(a.you, isNull);
      expect(a.ownValid, isNull);
      expect(a.move, 0);
      expect(a.validAt(lanes, 0), isNull);
    });

    test('only the rightmost lane exits: a lane seen to the right is enough to say move right', () {
      final exitOnly = parseNavLanes([
        for (var i = 0; i < 4; i++) {'directions': [i == 3 ? 'slightRight' : 'straight'], 'active': i == 3}
      ]);
      final a = adviseLanes(exitOnly, _view());
      expect(a.ownValid, isFalse);
      expect(a.move, 1);
    });

    test('no lanes, no view, or no usable lane: nothing', () {
      expect(adviseLanes(const [], _view()).range, isNull);
      expect(adviseLanes(lanes, null).range, isNull);
      expect(adviseLanes([const NavLane(['straight'], false)], _view()).range, isNull);
    });

    test('the model\'s view: unsure of its own lane gives none', () {
      final xs = List.generate(4, (_) => _straight(34, 3.0));
      List<double> at(double y) => List.filled(34, y);
      final ys = [at(-5.4), at(-1.8), at(1.8), at(5.4)];
      final edgesX = List.generate(2, (_) => _straight(34, 3.0));
      final edgesY = [at(-6.0), at(11.0)];
      final v = laneViewAt(lineX: xs, lineY: ys, lineProbs: [0.9, 0.95, 0.95, 0.9], edgeX: edgesX, edgeY: edgesY, edgeStds: [0.3, 0.3])!;
      expect([v.left, v.right, v.farLeft, v.farRight, v.edgeLeft, v.edgeRight], [-1.8, 1.8, -5.4, 5.4, -6.0, 11.0]);
      expect(laneViewAt(lineX: xs, lineY: ys, lineProbs: [0.9, 0.3, 0.95, 0.9], edgeX: edgesX, edgeY: edgesY, edgeStds: [0.3, 0.3]), isNull);
      final unsureEdges = laneViewAt(lineX: xs, lineY: ys, lineProbs: [0.9, 0.95, 0.95, 0.9], edgeX: edgesX, edgeY: edgesY, edgeStds: [1.0, 1.0])!;
      expect(unsureEdges.edgeLeft, isNull);
    });
  });

  group('the destination pin', () {
    test('shows from 350 ft, fades out as it is reached', () {
      expect(destinationPinOpacity(200), 0);
      expect(destinationPinOpacity(navGuidanceRange - 1), greaterThan(0));
      expect(destinationPinOpacity(50), 1);
      expect(destinationPinOpacity(6), allOf(greaterThan(0), lessThan(1)));
      expect(destinationPinOpacity(2), 0);
      expect(destinationPinOpacity(double.nan), 0);
    });

    test('stands beside the route on the side navd says', () {
      final xs = _straight(40, 4.0), ys = List.filled(40, 0.0);
      expect(arriveSide('right'), 1);
      expect(arriveSide('slight left'), -1);
      expect(arriveSide(''), 0);
      final (x, y) = destinationSpot(xs, ys, 60, 1);
      expect(x, closeTo(60, 1e-9));
      expect(y, closeTo(pinSide, 1e-9));
      expect(destinationSpot(xs, ys, 60, -1).$2, closeTo(-pinSide, 1e-9));
      expect(destinationSpot(xs, ys, 60, 0).$2, closeTo(0, 1e-9));
    });

    test('bobs, glows and ripples', () {
      final (bob0, glow0, r0, r1) = pinMotion(0);
      expect(bob0, 0);
      expect(glow0, 1);
      expect(r0, 0);
      expect(r1, 0.5);
      final (bob, _, ring, _) = pinMotion(pinCycle / 4);
      expect(bob, closeTo(pinBob, 1e-9));
      expect(ring, closeTo((pinCycle / 4 / pinRipple) % 1.0, 1e-9));
    });

    test('is labelled with what RiView calls the place', () {
      const home = Place(name: 'Home', address: '1 Elm', lat: 33.7, lon: -117.8);
      const cafe = Place(name: 'Cafe', address: '2 Oak', lat: 33.71, lon: -117.81);
      expect(destinationName((33.7, -117.8), home: home), 'Home');
      expect(destinationName((33.70001, -117.80001), work: home), 'Work');
      expect(destinationName((33.71, -117.81), saved: [cafe]), 'Cafe');
      expect(destinationName((33.71, -117.81), recents: [cafe]), 'Cafe');
      expect(destinationName((34.0, -118.0), home: home, saved: [cafe]), '');
      expect(destinationName(null, home: home), '');
    });
  });

  group('on the driving view', () {
    /// navigating, a right exit 70 m ahead, on a 4-lane road in the second lane from the left
    UIState routing({bool lanes = true}) {
      final st = createMockUIState()..isMetric = false;
      st.applyOpviewParams({'NavigationEnabled': true, 'NavDestination': {'latitude': 33.7, 'longitude': -117.8}});
      st.applyNavInstruction({
        'maneuverPrimaryText': 'Exit 412',
        'maneuverType': 'off ramp',
        'maneuverModifier': 'slight right',
        'maneuverDistance': 70.0,
        'distanceRemaining': 9000.0,
        'timeRemaining': 600.0,
        if (lanes) 'lanes': _lanesJson,
      }, valid: true);
      const n = 34;
      List<double> at(double y) => List.filled(n, y);
      st.pathX = _straight(n, 3.0);
      st.pathY = at(0);
      st.pathZ = at(0);
      st.laneLineX = List.generate(4, (_) => _straight(n, 3.0));
      st.laneLineY = [at(-5.4), at(-1.8), at(1.8), at(5.4)];
      st.laneLineZ = List.generate(4, (_) => at(1.22));
      st.laneLineProbs = [0.9, 0.95, 0.95, 0.9];
      st.roadEdgeX = List.generate(2, (_) => _straight(n, 3.0));
      st.roadEdgeY = [at(-6.0), at(11.0)];
      st.roadEdgeZ = List.generate(2, (_) => at(1.22));
      st.roadEdgeStds = [0.3, 0.3];
      return st;
    }

    testWidgets('the chevrons and lane panels are drawn, and the banner shows the lanes', (tester) async {
      _screen(tester, 1920, 1080);
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: routing(), settings: AppSettings(), mapTiles: false)));
      expect(find.byKey(const ValueKey('navGuidance')), findsOneWidget);
      expect(find.byKey(const ValueKey('laneStrip')), findsOneWidget);
      expect(find.byKey(const ValueKey('lane_0_other')), findsOneWidget);
      expect(find.byKey(const ValueKey('lane_3_use')), findsOneWidget);
      expect(find.byKey(const ValueKey('laneYou')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without lane data: the chevrons, no lane strip', (tester) async {
      _screen(tester, 1920, 1080);
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: routing(lanes: false), settings: AppSettings(), mapTiles: false)));
      expect(find.byKey(const ValueKey('navGuidance')), findsOneWidget);
      expect(find.byKey(const ValueKey('laneStrip')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('arriving: the destination pin floats over it, animated', (tester) async {
      _screen(tester, 1920, 1080);
      final st = routing(lanes: false);
      st.applyNavInstruction({
        'maneuverPrimaryText': 'Your destination is on the right',
        'maneuverType': 'arrive',
        'maneuverModifier': 'right',
        'maneuverDistance': 45.0,
        'distanceRemaining': 45.0,
        'timeRemaining': 8.0,
      }, valid: true);
      expect(destinationPinWanted(st), isTrue);
      final settings = AppSettings()..navHome = const Place(name: 'Home', address: '1 Elm', lat: 33.7, lon: -117.8);
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: st, settings: settings, mapTiles: false)));
      final layer = find.byKey(const ValueKey('navGuidance'));
      expect(layer, findsOneWidget);
      expect(tester.widget<NavGuidanceLayer>(layer).destinationName, 'Home');
      await tester.pump(const Duration(milliseconds: 400));  // the ticker runs: it animates
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the setting turns them off; not navigating draws none', (tester) async {
      _screen(tester, 1920, 1080);
      final settings = AppSettings()..hiddenSections.add(DriveSection.turnArrows);
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: routing(), settings: settings, mapTiles: false)));
      expect(find.byKey(const ValueKey('navGuidance')), findsNothing);
      await tester.pumpWidget(MaterialApp(home: AugmentedRoadView(uiState: createMockUIState(), settings: AppSettings(), mapTiles: false)));
      expect(find.byKey(const ValueKey('navGuidance')), findsNothing);
    });
  });
}
