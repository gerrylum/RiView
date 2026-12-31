// the app's one screen: menu column, camera view, status bar

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart' show roadPage;
import 'package:opview/selfdrive/ui/navigate/nav_map.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/onroad/clock_renderer.dart';
import 'package:opview/selfdrive/ui/onroad/enhanced/enhanced_layout.dart';
import 'package:opview/selfdrive/ui/settings/settings_page.dart';
import 'package:opview/selfdrive/ui/shell/app_shell.dart';
import 'package:opview/selfdrive/ui/shell/page_dots.dart' show pageDotsShowTime;
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/shell/menu_rail.dart';
import 'package:opview/selfdrive/ui/shell/status_bar.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/places.dart';
import 'package:opview/services/nav/shared_place.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'golden/mock_ui_state.dart';
import 'support/fake_recorder.dart';

void _screen(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _shell(UIState state, AppSettings settings, {VoidCallback? onExit, Recorder? recorder, Future<void> Function(String? host)? onSetManualHost}) => MaterialApp(
      home: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => AppShell(uiState: state, settings: settings, onExit: onExit, recorder: recorder, onSetManualHost: onSetManualHost),
      ),
    );

UIState _withDevice() {
  final st = createMockUIState()
    ..deviceSeen = true
    ..cpuTempC = 61.4
    ..memoryUsagePercent = 48
    ..freeSpacePercent = 28
    ..networkStrength = 'good'
    ..powerDrawW = 6.08
    ..calStatus = 'calibrated'
    ..gearShifter = 'drive';
  return st;
}

void main() {
  connectingGrace = Duration.zero;  // the connecting card at once, not after launch's wait
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    roadPage.value = 0; // the Road page is kept for the app's run: each test starts on the driving view
  });

  test('sizes: phone points up to a 600 pt short side, phone or not, then in proportion to the screen, at most 1.3x', () {
    expect(RvScale.forScreen(const Size(852, 393)), 1);
    expect(RvScale.forScreen(const Size(944, 555)), 1); // the EVPlay
    expect(RvScale.forScreen(const Size(1024, 600)), 1);
    expect(RvScale.forScreen(const Size(933, 704)), closeTo(704 / 600, 1e-9)); // a foldable open, either way up
    expect(RvScale.forScreen(const Size(1280, 720)), closeTo(1.2, 1e-9));
    expect(RvScale.forScreen(const Size(1920, 1000)), 1.3);
  });

  test('phones turn and have no Exit; head units, the EVPlay and tablets do not', () {
    // the last two: a foldable's inner screen (iPhone Duo, Galaxy Z Fold 8), either way up
    for (final s in const [Size(393, 852), Size(852, 393), Size(430, 932), Size(412, 915), Size(669, 951), Size(933, 704)]) {
      expect(isPhoneScreen(s), isTrue, reason: '$s');
    }
    for (final s in const [Size(944, 555), Size(1024, 600), Size(1280, 480), Size(1920, 720), Size(1024, 768), Size(744, 1133)]) {
      expect(isPhoneScreen(s), isFalse, reason: '$s');
    }
  });

  test('recording time', () {
    expect(formatRecordingTime(const Duration(seconds: 134)), '2:14');
    expect(formatRecordingTime(const Duration(seconds: 5)), '0:05');
    expect(formatRecordingTime(const Duration(hours: 1, minutes: 2, seconds: 14)), '1:02:14');
  });

  test('status bar figures', () {
    final f = statusBarFigures(_withDevice());
    expect(f.map((e) => e.$1).toList(), ['CPU', 'MEM', 'DISK', 'POWER', 'CALIB', 'GEAR']);
    expect(f.map((e) => e.$2).toList(), ['61°C', '48%', '72%', '6.1 W', '100%', 'D']);
    // nothing from the comma yet: dashes, not zeros
    final none = statusBarFigures(UIState());
    expect(none.take(4).every((e) => e.$2 == '–'), isTrue);
    // a comma four measures no power draw: a dash, not 0.0 W; the comma's supply figure when it sends one
    final st = _withDevice();
    st.applyDeviceState({'deviceType': 'mici', 'powerDrawW': null});
    expect(statusBarFigures(st)[3].$2, '–');
    st.applyDeviceState({'deviceType': 'mici', 'powerDrawW': 0.0});
    expect(statusBarFigures(st)[3].$2, '–');
    st.applyDeviceState({'deviceType': 'mici', 'powerDrawW': 9.0});
    expect(statusBarFigures(st)[3].$2, '9.0 W');
  });

  group('screen', () {
    testWidgets('menu on the left, camera view, status bar underneath', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
      final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
      final camera = tester.getRect(find.byType(AugmentedRoadView));
      final bar = tester.getRect(find.byKey(const ValueKey('statusBar')));
      expect(rail.left, 0);
      expect(rail.width, closeTo(Rv.rail * RvScale.forScreen(const Size(1920, 1000)), 0.01));
      expect(rail.height, 1000);
      expect(camera.left, closeTo(rail.right, 0.01));
      expect(camera.right, 1920);
      expect(bar.top, closeTo(camera.bottom, 0.01));
      expect(bar.height, closeTo(Rv.statusBar * RvScale.forScreen(const Size(1920, 1000)), 0.01));
      expect(bar.left, closeTo(camera.left, 0.01));
      expect(find.byType(EnhancedLayout), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the menu: logo, then every item, Exit last', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
      expect(find.byKey(const ValueKey('menuLogo')), findsOneWidget);
      final tops = [for (final i in MenuItem.values) tester.getRect(find.byKey(ValueKey('menu_${i.name}'))).top];
      for (var i = 1; i < tops.length; i++) {
        expect(tops[i], greaterThan(tops[i - 1]), reason: MenuItem.values[i].name);
      }
      expect(tester.getRect(find.byKey(const ValueKey('menu_exit'))).bottom, greaterThan(1000 * 0.9));
      for (final i in MenuItem.values) {
        expect(find.text(menuItemLabel(i)), findsOneWidget);
      }
    });

    testWidgets('Road: lit on the driving view, and takes any page back to it', (tester) async {
      _screen(tester, 1920, 1000);
      final settings = AppSettings();
      final state = _withDevice();
      // the app rebuilds the shell when the settings change (Details is one), as _shell does
      await tester.pumpWidget(MaterialApp(
        home: ListenableBuilder(
          listenable: settings,
          builder: (context, _) => AppShell(
            uiState: state,
            settings: settings,
            sendNavDestination: (_) async => true,
            mapTiles: false,
            placeSearch: (q, lat, lon) async => [],
          ),
        ),
      ));
      MenuRail rail() => tester.widget<MenuRail>(find.byType(MenuRail));
      expect(find.byKey(const ValueKey('roadIcon')), findsOneWidget);
      expect(rail().roadView, isTrue);
      expect(rail().active, isNull);

      await tester.tap(find.byKey(const ValueKey('menu_navigate')));
      await tester.pump();
      expect(find.byKey(const ValueKey('navigateView')), findsOneWidget);
      expect(rail().roadView, isFalse);
      expect(rail().active, MenuItem.navigate);

      await tester.tap(find.byKey(const ValueKey('menu_road')));
      await tester.pump();
      expect(find.byKey(const ValueKey('navigateView')), findsNothing);
      expect(rail().roadView, isTrue);
      expect(rail().active, isNull);

      // Details is a Road page too: Road stays lit with it, and comes back to it
      await tester.tap(find.byKey(const ValueKey('pageDot_1')));
      await tester.pumpAndSettle();
      expect(roadPage.value, 1);
      expect(rail().active, isNull);
      expect(rail().roadView, isTrue);
      await tester.tap(find.byKey(const ValueKey('menu_navigate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('menu_road')));
      await tester.pump();
      expect(find.byKey(const ValueKey('detailsView')).hitTestable(at: const Alignment(-0.9, -0.9)), findsOneWidget);
      expect(rail().roadView, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the menu fits the short head unit screens without scrolling', (tester) async {
      for (final (w, h) in const [(1208.0, 440.0), (944.0, 555.0), (1920.0, 720.0)]) {
        _screen(tester, w, h);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        final gallery = tester.getRect(find.byKey(const ValueKey('menu_gallery')));
        final exit = tester.getRect(find.byKey(const ValueKey('menu_exit')));
        expect(gallery.bottom, lessThanOrEqualTo(exit.top + 0.5), reason: '${w}x$h');
        expect(tester.takeException(), isNull, reason: '${w}x$h');
      }
    });

    testWidgets('the status bar has the clock and the comma\'s figures', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
      final bar = find.byKey(const ValueKey('statusBar'));
      expect(find.descendant(of: bar, matching: find.byType(ClockText)), findsOneWidget);
      for (final t in ['CPU', '61°C', 'MEM', '48%', 'DISK', '72%', 'WI-FI', 'POWER', '6.1 W', 'CALIB', '100%', 'GEAR', 'D']) {
        expect(find.descendant(of: bar, matching: find.text(t)), findsOneWidget, reason: t);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('connecting: the log in a panel the column wide, its copy button copies it all; the buttons side by side', (tester) async {
      _screen(tester, 430, 932);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final st = _withDevice()..isConnected = false;
      st.connectionLog.addAll(['[19:16:22] connecting to comma.local (camera: road)', '[19:16:24] connection failed: webrtcd returned 502']);
      await tester.pumpWidget(_shell(st, AppSettings(), onSetManualHost: (_) async {}));
      await tester.pump();
      final log = tester.getRect(find.byKey(const ValueKey('connectionLog')));
      final ip = tester.getRect(find.byKey(const ValueKey('connectSetIp')));
      final set = tester.getRect(find.byKey(const ValueKey('connectSettings')));
      expect(ip.top, set.top);  // side by side
      expect(ip.width, closeTo(set.width, 0.5));
      expect(ip.left, closeTo(log.left, 0.5));
      expect(set.right, closeTo(log.right, 0.5));
      expect(ip.height, greaterThanOrEqualTo(44));
      await tester.tap(find.byKey(const ValueKey('connectionLogCopy')));
      await tester.pump();
      expect(copied, '[19:16:22] connecting to comma.local (camera: road)\n[19:16:24] connection failed: webrtcd returned 502');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('turning the status bar off gives all its space to the camera', (tester) async {
      _screen(tester, 1920, 1000);
      final settings = AppSettings()..hiddenSections.add(DriveSection.statusBar);
      await tester.pumpWidget(_shell(_withDevice(), settings));
      expect(find.byKey(const ValueKey('statusBar')), findsNothing);
      expect(tester.getRect(find.byType(AugmentedRoadView)).bottom, closeTo(1000, 0.01));
    });

    testWidgets('Settings in the menu opens Settings in the camera area; Done goes back', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
      await tester.tap(find.byKey(const ValueKey('menu_settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
      expect(tester.widget<MenuRail>(find.byType(MenuRail)).active, MenuItem.settings);
      // beside the menu, above the status bar
      final page = tester.getRect(find.byKey(const ValueKey('settingsPage')));
      expect(page.left, tester.getRect(find.byType(MenuRail)).right);
      expect(page.bottom, tester.getRect(find.byKey(const ValueKey('statusBar'))).top);
      await tester.tap(find.byKey(const ValueKey('settingsDone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settingsPage')), findsNothing);
      expect(tester.widget<MenuRail>(find.byType(MenuRail)).active, isNull);
    });

    testWidgets('Settings on the connecting screen opens the same page', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(UIState(), AppSettings()));
      await tester.tap(find.descendant(of: find.byType(AugmentedRoadView), matching: find.text('Settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
      expect(tester.widget<MenuRail>(find.byType(MenuRail)).active, MenuItem.settings);
    });

    testWidgets('a section switched off in the settings disappears from the screen', (tester) async {
      _screen(tester, 1920, 1000);
      final settings = AppSettings();
      await tester.pumpWidget(_shell(_withDevice(), settings));
      expect(find.byType(EnhancedSteeringPills), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('menu_settings')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('section_steering')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('section_steering')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settingsDone')));
      await tester.pumpAndSettle();
      expect(settings.shows(DriveSection.steering), isFalse);
      expect(find.byType(EnhancedSteeringPills), findsNothing);
    });

    testWidgets('the keyboard covers the bottom of the screen: nothing shrinks, Navigate goes wide above it', (tester) async {
      _screen(tester, 1920, 1000);
      final settings = AppSettings()..mapboxToken = 'pk.test.token';
      await tester.pumpWidget(MaterialApp(
        home: AppShell(
          uiState: _withDevice(),
          settings: settings,
          sendNavDestination: (_) async => true,
          mapTiles: false,
          placeSearch: (q, lat, lon) async => [],
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('menu_navigate')));
      await tester.pump();
      final rail = tester.getRect(find.byType(MenuRail));
      final logo = tester.getRect(find.byKey(const ValueKey('menuLogo')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 450);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(tester.getRect(find.byType(MenuRail)), rail);
      expect(tester.getRect(find.byKey(const ValueKey('menuLogo'))), logo);
      expect(find.byKey(const ValueKey('navSearchWide')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a place shared from Google Maps opens Navigate and goes to the comma', (tester) async {
      _screen(tester, 1920, 1000);
      final shared = SharedPlaces();
      final sent = <(double, double)?>[];
      await tester.pumpWidget(MaterialApp(
        home: AppShell(
          uiState: _withDevice(),
          settings: AppSettings(),
          mapTiles: false,
          sharedPlaces: shared,
          sendNavDestination: (d) async {
            sent.add(d);
            return true;
          },
          resolveShared: (text) async => const SharedResolution.exact(Place(name: 'Shared Cafe', address: '1 Main St', lat: 49.28, lon: -123.12)),
        ),
      ));
      expect(find.byKey(const ValueKey('navigateView')), findsNothing);
      shared.add('Shared Cafe\nhttps://maps.app.goo.gl/x');
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('navigateView')), findsOneWidget);
      expect(tester.widget<MenuRail>(find.byType(MenuRail)).active, MenuItem.navigate);
      expect(sent, [(49.28, -123.12)]);
      expect(find.byKey(const ValueKey('navRouteCard')), findsOneWidget);
      expect(shared.take(), isNull);  // taken
    });

    testWidgets('a share that came in before the screen was up is opened when it is', (tester) async {
      _screen(tester, 1920, 1000);
      final shared = SharedPlaces()..add('https://maps.app.goo.gl/x');
      final sent = <(double, double)?>[];
      await tester.pumpWidget(MaterialApp(
        home: AppShell(
          uiState: _withDevice(),
          settings: AppSettings(),
          mapTiles: false,
          sharedPlaces: shared,
          sendNavDestination: (d) async {
            sent.add(d);
            return true;
          },
          resolveShared: (text) async => const SharedResolution.exact(Place(name: 'Shared Cafe', address: '', lat: 49.28, lon: -123.12)),
        ),
      ));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(sent, [(49.28, -123.12)]);
    });

    testWidgets('Navigate without a Mapbox token: Add token opens Settings at Navigation', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(MaterialApp(
        home: AppShell(uiState: _withDevice(), settings: AppSettings(), sendNavDestination: (_) async => true, mapTiles: false),
      ));
      await tester.tap(find.byKey(const ValueKey('menu_navigate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('navAddKey')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
      expect(find.byKey(const ValueKey('settingsBody_navigation')), findsOneWidget);
      expect(find.byKey(const ValueKey('mapKeyAdd')), findsOneWidget);
    });

    testWidgets('Navigate without a connection to send to says so', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
      await tester.tap(find.byKey(const ValueKey('menu_navigate')));
      await tester.pump();
      expect(find.text('Navigate is not available'), findsOneWidget);
    });

    group('Record and Gallery', () {
      testWidgets('connected the first time: the explainer, then the buffer; Record runs a clip', (tester) async {
        _screen(tester, 1920, 1000);
        final settings = AppSettings();
        final st = _withDevice()..isConnected = true;
        final platform = FakeRecorderPlatform(dir: null);
        final recorder = Recorder(platform: platform, settings: settings, uiState: st);
        await tester.pumpWidget(_shell(st, settings, recorder: recorder));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recordExplainer')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('explainerContinue')));
        await tester.pumpAndSettle();
        expect(settings.recordExplained, isTrue);
        expect(platform.calls, contains('start'));
        // the crop is everything right of the menu
        final rail = Rv.rail * RvScale.forScreen(const Size(1920, 1000));
        expect(platform.crop, Rect.fromLTWH(rail, 0, 1920 - rail, 1000));
        // the column's two lines: 'last' over '1:00'
        expect(find.text('last'), findsOneWidget);
        expect(find.text('1:00'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('menu_record')));
        await tester.pump();
        await tester.pump();
        expect(recorder.recording, isTrue);
        expect(find.text('of 5:00'), findsOneWidget);
        expect(find.byKey(const ValueKey('recordTime')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        recorder.dispose();
      });

      testWidgets('Not now: no buffer, and Record asks again', (tester) async {
        _screen(tester, 1920, 1000);
        final settings = AppSettings();
        final st = _withDevice()..isConnected = true;
        final platform = FakeRecorderPlatform(dir: null);
        final recorder = Recorder(platform: platform, settings: settings, uiState: st);
        await tester.pumpWidget(_shell(st, settings, recorder: recorder));
        await tester.pump();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('explainerNotNow')));
        await tester.pumpAndSettle();
        expect(platform.calls, isEmpty);
        await tester.tap(find.byKey(const ValueKey('menu_record')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recordExplainer')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        recorder.dispose();
      });

      testWidgets('Gallery takes the camera area and pauses the recording; tapping it again goes back', (tester) async {
        _screen(tester, 1920, 1000);
        final settings = AppSettings()..recordExplained = true;
        final st = _withDevice()..isConnected = true;
        final platform = FakeRecorderPlatform(dir: null);
        final recorder = Recorder(platform: platform, settings: settings, uiState: st);
        await tester.pumpWidget(_shell(st, settings, recorder: recorder));
        await tester.pumpAndSettle();
        expect(recorder.state, RecordState.buffering);
        await tester.tap(find.byKey(const ValueKey('menu_gallery')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('galleryView')), findsOneWidget);
        expect(platform.paused, isTrue);
        expect(platform.pauseReason, 'Gallery is open');
        expect(find.byKey(const ValueKey('statusBar')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('menu_gallery')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('galleryView')), findsNothing);
        expect(platform.paused, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        recorder.dispose();
      });

      testWidgets('Navigate takes the camera area, is highlighted, pauses recording; Start goes back', (tester) async {
        _screen(tester, 1920, 1000);
        final settings = AppSettings()..recordExplained = true;
        final st = _withDevice()..isConnected = true;
        final platform = FakeRecorderPlatform(dir: null);
        final recorder = Recorder(platform: platform, settings: settings, uiState: st);
        await tester.pumpWidget(MaterialApp(
          home: ListenableBuilder(
            listenable: settings,
            builder: (context, _) => AppShell(
              uiState: st,
              settings: settings,
              recorder: recorder,
              sendNavDestination: (_) async => true,
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('menu_navigate')));
        await tester.pump();
        expect(find.byKey(const ValueKey('navigateView')), findsOneWidget);
        expect(tester.widget<MenuRail>(find.byType(MenuRail)).active, MenuItem.navigate);
        expect(platform.paused, isTrue);
        expect(platform.pauseReason, 'Navigate is open');
        // the Gallery replaces it
        await tester.tap(find.byKey(const ValueKey('menu_gallery')));
        await tester.pump();
        expect(find.byKey(const ValueKey('navigateView')), findsNothing);
        expect(find.byKey(const ValueKey('galleryView')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('menu_gallery')));
        await tester.pump();
        expect(platform.paused, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        recorder.dispose();
      });

      testWidgets('Settings pauses the recording too, and says so in the clip; Record goes back to the camera', (tester) async {
        _screen(tester, 1920, 1000);
        final settings = AppSettings()..recordExplained = true;
        final st = _withDevice()..isConnected = true;
        final platform = FakeRecorderPlatform(dir: null);
        final recorder = Recorder(platform: platform, settings: settings, uiState: st);
        await tester.pumpWidget(_shell(st, settings, recorder: recorder));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('menu_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
        expect(platform.paused, isTrue);
        expect(platform.pauseReason, 'Settings is open');
        await tester.tap(find.byKey(const ValueKey('menu_record')));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('settingsPage')), findsNothing);
        expect(platform.paused, isFalse);
        expect(recorder.recording, isTrue);
        expect(find.byKey(const ValueKey('recordPaused')), findsNothing);
        expect(find.text('of 5:00'), findsOneWidget);
        // a page opened mid-clip: the rail says the clip is paused, under its time
        await tester.tap(find.byKey(const ValueKey('menu_settings')));
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('recordPaused')), findsOneWidget);
        expect(find.text('paused'), findsOneWidget);
        expect(find.text('of 5:00'), findsNothing);
        expect(find.byKey(const ValueKey('recordTime')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('settingsDone')));
        await tester.pump();
        expect(find.byKey(const ValueKey('recordPaused')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        recorder.dispose();
      });

      testWidgets('without a recorder Record says so', (tester) async {
        _screen(tester, 1920, 1000);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        await tester.tap(find.byKey(const ValueKey('menu_record')));
        await tester.pump();
        expect(find.text('Recording is not available'), findsOneWidget);
      });
    });

    testWidgets('Exit asks first, and Cancel stays', (tester) async {
      _screen(tester, 1920, 1000);
      var exits = 0;
      await tester.pumpWidget(_shell(_withDevice(), AppSettings(), onExit: () => exits++));
      await tester.tap(find.byKey(const ValueKey('menu_exit')));
      await tester.pumpAndSettle();
      expect(find.text('Exit RiView?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exitCancel')));
      await tester.pumpAndSettle();
      expect(exits, 0);
      await tester.tap(find.byKey(const ValueKey('menu_exit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('exitConfirm')));
      await tester.pumpAndSettle();
      expect(exits, 1);
    });

    testWidgets('lays out on every head unit shape without errors', (tester) async {
      for (final (w, h) in const [(1920.0, 1000.0), (1920.0, 1080.0), (1920.0, 720.0), (1280.0, 480.0), (1024.0, 600.0)]) {
        _screen(tester, w, h);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        expect(tester.takeException(), isNull, reason: '${w}x$h');
      }
    });

    testWidgets('no Details switch anywhere: Details is a Road page, on every screen and status setting', (tester) async {
      for (final (w, h) in const [(1920.0, 1000.0), (1280.0, 480.0), (944.0, 555.0), (393.0, 852.0), (852.0, 393.0), (669.0, 951.0), (951.0, 669.0)]) {
        for (final status in [true, false]) {
          _screen(tester, w, h);
          final settings = AppSettings();
          await settings.setShows(DriveSection.statusBar, status);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(_shell(_withDevice()..isConnected = true, settings));
          await tester.pumpAndSettle();
          final at = '${w}x$h status $status';
          expect(find.byKey(const ValueKey('statusDetails')), findsNothing, reason: 'road $at');
          // sideways a page of its own; upright its cards are under the camera (another car: one page)
          expect(find.byKey(const ValueKey('roadPages')), w > h ? findsOneWidget : findsNothing, reason: 'road $at');
          expect(find.byKey(const ValueKey('detailsView')), w > h ? findsNothing : findsOneWidget, reason: 'road $at');
          await tester.tap(find.byKey(const ValueKey('menu_settings')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('roadArea')), findsNothing, reason: 'settings $at');
        }
      }
      expect(tester.takeException(), isNull);
    });

  group('phone', () {
      testWidgets('upright: header, camera, the figures as tiles, Details\' cards, the menu along the bottom; one 16 pt margin', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(_shell(_withDevice()..isConnected = true, AppSettings()));
        final header = tester.getRect(find.byKey(const ValueKey('phoneHeader')));
        final camera = tester.getRect(find.byType(AugmentedRoadView));
        final grid = tester.getRect(find.byKey(const ValueKey('statusBar')));
        final details = tester.getRect(find.byKey(const ValueKey('detailsView')));
        final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
        expect(header.top, 0);
        expect(find.byKey(const ValueKey('headerLogo')), findsOneWidget);
        expect(find.text('Connected'), findsOneWidget);
        expect(tester.getRect(find.byKey(const ValueKey('headerLogo'))).left, 16);
        for (final r in [camera, grid, details]) {
          expect(r.left, 16);
          expect(r.right, 393 - 16);
        }
        expect(camera.top, greaterThan(header.bottom));
        expect(grid.top, greaterThan(camera.bottom));
        expect(details.top, greaterThan(grid.bottom));
        expect(details.bottom, lessThanOrEqualTo(rail.top));
        expect(find.byKey(const ValueKey('roadPages')), findsNothing, reason: 'another car: one page upright');
        expect(rail.bottom, closeTo(852, 0.5));
        expect(rail.width, 393);
        expect(find.byKey(const ValueKey('menu_exit')), findsNothing);
        // every tab at least 44 points each way
        for (final i in MenuItem.values.where((i) => i != MenuItem.exit)) {
          final tab = tester.getRect(find.byKey(ValueKey('menu_${i.name}')));
          expect(tab.width, greaterThanOrEqualTo(44), reason: i.name);
          expect(tab.height, greaterThanOrEqualTo(44), reason: i.name);
        }
        expect(tester.takeException(), isNull);
      });

      // the page with the video never scrolls: all four cards above the menu, from an iPhone SE to a Pro Max
      for (final (w, h) in const [(375.0, 667.0), (393.0, 852.0), (430.0, 932.0), (412.0, 915.0)]) {
        for (final rivian in [false, true]) {
          testWidgets('upright ${w.toInt()}x${h.toInt()}${rivian ? ', a Rivian' : ''}: the four cards fit, nothing scrolls', (tester) async {
            _screen(tester, w, h);
            final st = _withDevice()..isConnected = true;
            if (rivian) st.applyOpviewParams({'CarBrand': 'rivian'});
            await tester.pumpWidget(_shell(st, AppSettings()));
            await tester.pump();
            expect(tester.takeException(), isNull);
            final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
            // the tiles over the cards
            final tiles = tester.getRect(find.byKey(const ValueKey('statusBar')));
            expect(tiles.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('detailsCard_STEERING'))).top));
            if (rivian) expect(tester.getRect(find.byKey(const ValueKey('pageDots'))).bottom, lessThanOrEqualTo(rail.top));
            // the cards' figures use their whole width: every row's first column starts at one line, its last ends at
            // the card's inner edge
            Rect figure(String card, String label) => tester.getRect(find
                .ancestor(
                    of: find.descendant(of: find.byKey(ValueKey('detailsCard_$card')), matching: find.text(label)),
                    matching: find.byType(Column))
                .first);
            final firsts = [
              for (final (c, l) in const [('STEERING', 'TARGET'), ('SPEED', 'COMMAND'), ('LEAD', 'DIST'), ('DRIVER', 'ATTENTION')]) figure(c, l).left
            ];
            final lasts = [
              for (final (c, l) in const [('STEERING', 'TORQUE'), ('SPEED', 'PEDALS'), ('LEAD', 'IMPACT'), ('DRIVER', 'RIGHT LANE')]) figure(c, l).right
            ];
            for (final x in firsts) {
              expect(x, closeTo(firsts.first, 0.5), reason: 'first columns $firsts');
            }
            // inside the card's padding and its 1 pt border
            final inner = tester.getRect(find.byKey(const ValueKey('detailsCard_STEERING'))).right - Rv.cardPad * RvScale.forScreen(Size(w, h)) - 1;
            for (final x in lasts) {
              expect(x, closeTo(inner, 0.5), reason: 'last columns $lasts');
            }
            // every card's whole title shows
            for (final t in ['Steering', 'Speed', 'Lead', 'Driver']) {
              expect(tester.renderObject<RenderParagraph>(find.text(t)).didExceedMaxLines, isFalse, reason: t);
            }
            for (final t in ['STEERING', 'SPEED', 'LEAD', 'DRIVER']) {
              final card = tester.getRect(find.byKey(ValueKey('detailsCard_$t')));
              // 40 on an iPhone SE: the rows aren't buttons, and the camera needs the room
              expect(card.height, greaterThanOrEqualTo(40), reason: t);
              expect(card.bottom, lessThanOrEqualTo(rail.top), reason: t);
            }
            // a wide camera: 16:9, or wider on a short phone
            final camera = tester.getRect(find.byType(AugmentedRoadView));
            expect(camera.width / camera.height, greaterThanOrEqualTo(16 / 9 - 0.01));
            // and never a letterbox, even on an iPhone SE with a Rivian's dots
            expect(camera.width / camera.height, lessThanOrEqualTo(2.8));
            // nothing scrolls up and down (a Rivian's pages swipe sideways)
            expect(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down), findsNothing);
          });
        }
      }

      Future<void> swipe(WidgetTester tester, double dx) async {
        await tester.drag(find.byKey(const ValueKey('roadPages')), Offset(dx, 0));
        await tester.pumpAndSettle();
      }

      testWidgets('a Rivian: the Road screen swipes to Details (sideways), then the TRUCK page, dots say which; the video is kept', (tester) async {
        for (final (w, h) in const [(393.0, 852.0), (852.0, 393.0)]) {
          _screen(tester, w, h);
          roadPage.value = 0;
          final st = _withDevice()..isConnected = true;
          st.applyOpviewParams({'CarBrand': 'rivian'});
          await tester.pumpWidget(_shell(st, AppSettings()));
          await tester.pump();
          final dots = tester.getRect(find.byKey(const ValueKey('pageDots')));
          final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
          if (h > w) expect(dots.bottom, lessThanOrEqualTo(rail.top));
          final onScreen = find.byKey(const ValueKey('truckView')).hitTestable();
          expect(onScreen, findsNothing, reason: '${w}x$h');
          final bar = find.byKey(const ValueKey('statusBar'));
          final barAt = w > h ? tester.getRect(bar) : null;
          if (w > h) {
            await swipe(tester, -w * 0.6);
            expect(roadPage.value, 1);
            expect(find.byKey(const ValueKey('detailsView')).hitTestable(at: const Alignment(-0.9, -0.9)), findsOneWidget, reason: '${w}x$h');
            // one status bar, staying where it was under the driving view and Details
            expect(bar, findsOneWidget);
            expect(tester.getRect(bar), barAt);
          }
          await swipe(tester, -w * 0.6);
          // to TRUCK it goes with Details: off the page area's left edge
          if (barAt != null) expect(tester.getRect(bar).right, lessThanOrEqualTo(barAt.left + 0.5));
          expect(onScreen, findsOneWidget, reason: '${w}x$h');
          expect(roadPage.value, 2);
          expect(tester.getRect(find.byKey(const ValueKey('pageDots'))), dots);
          final camera = find.byKey(const ValueKey('roadArea'));
          expect(camera.hitTestable(), findsNothing);
          expect(find.byKey(const ValueKey('roadArea'), skipOffstage: false), findsOneWidget, reason: 'kept, so the video does not restart');
          // a dot goes to its page
          await tester.tap(find.byKey(const ValueKey('pageDot_0')));
          await tester.pumpAndSettle();
          expect(camera.hitTestable(), findsOneWidget);
          expect(onScreen, findsNothing);
          expect(roadPage.value, 0);
          expect(tester.takeException(), isNull);
        }
      });

      // the web build rebuilds the pages' scroll position now and then (a new position takes the old one's place, its
      // haveDimensions false until laid out): the bar must keep to the page all the same
      testWidgets('a Rivian sideways: the status bar stays off TRUCK when the pages\' scroll position is rebuilt', (tester) async {
        _screen(tester, 1024, 600);
        final st = _withDevice()..isConnected = true;
        st.applyOpviewParams({'CarBrand': 'rivian'});
        final settings = AppSettings();
        Widget app(bool scrollbars) => MaterialApp(
              scrollBehavior: const MaterialScrollBehavior().copyWith(scrollbars: scrollbars),
              home: AppShell(uiState: st, settings: settings, mapTiles: false),
            );
        await tester.pumpWidget(app(false));
        await tester.pump();
        final bar = find.byKey(const ValueKey('statusBar'));
        final home = tester.getRect(bar);
        await swipe(tester, -1024 * 0.6);
        await swipe(tester, -1024 * 0.6);
        expect(roadPage.value, 2);
        expect(tester.getRect(bar).right, lessThanOrEqualTo(home.left + 0.5));
        // a new scroll behaviour: every scroll position is made anew
        await tester.pumpWidget(app(true));
        expect(tester.getRect(bar).right, lessThanOrEqualTo(home.left + 0.5), reason: 'the frame the position is rebuilt');
        await tester.pump();
        expect(tester.getRect(bar).right, lessThanOrEqualTo(home.left + 0.5), reason: 'after');
        // and back on Details it is where it was
        await swipe(tester, 1024 * 0.6);
        expect(tester.getRect(bar), home);
      });

      testWidgets('a Rivian: turning the phone keeps the page; Details sideways is the driving view upright', (tester) async {
        final st = _withDevice()..isConnected = true;
        st.applyOpviewParams({'CarBrand': 'rivian'});
        _screen(tester, 852, 393);
        await tester.pumpWidget(_shell(st, AppSettings()));
        await tester.pump();
        await swipe(tester, -852 * 0.6);
        await swipe(tester, -852 * 0.6);
        expect(roadPage.value, 2);
        _screen(tester, 393, 852);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('truckView')).hitTestable(), findsOneWidget, reason: 'TRUCK stays TRUCK');
        await swipe(tester, 393 * 0.6);
        expect(roadPage.value, 0);
        _screen(tester, 852, 393);
        await tester.pumpAndSettle();
        await swipe(tester, -852 * 0.6);
        expect(roadPage.value, 1);
        _screen(tester, 393, 852);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('roadArea')).hitTestable(), findsOneWidget, reason: 'Details upright: under the camera');
        expect(find.byKey(const ValueKey('detailsView')).hitTestable(at: const Alignment(-0.9, -0.9)), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a Rivian: the dots in a pill; in the status bar they stay, over a page they slide away and come back with a swipe', (tester) async {
        _screen(tester, 1024, 600);
        roadPage.value = 0;
        final st = _withDevice()..isConnected = true;
        st.applyOpviewParams({'CarBrand': 'rivian'});
        await tester.pumpWidget(_shell(st, AppSettings()));
        await tester.pump();
        final pill = find.byKey(const ValueKey('pageDots'));
        bool shown() => pill.hitTestable().evaluate().isNotEmpty;
        // over the page, not a strip of its own: the camera reaches the status bar
        expect(tester.getRect(find.byKey(const ValueKey('roadArea'))).bottom,
            closeTo(tester.getRect(find.byKey(const ValueKey('statusBar'))).top, 0.5));
        expect(tester.getRect(pill).width, lessThan(120));
        // sideways, centred over the status bar, as it sits at the screen's bottom upright
        expect(tester.getRect(pill).center.dy, closeTo(tester.getRect(find.byKey(const ValueKey('statusBar'))).center.dy, 0.5));
        // in a slot of its own at the bar's centre: it covers no figure
        void coversNothing(String at) {
          final bar = find.byKey(const ValueKey('statusBar'));
          final figures = find.descendant(of: bar.first, matching: find.byWidgetPredicate((w) => w is Text || w is RichText));
          expect(figures, findsWidgets);
          for (final f in figures.evaluate()) {
            expect(tester.getRect(find.byWidget(f.widget).first).overlaps(tester.getRect(pill)), isFalse, reason: '$at ${f.widget}');
          }
        }
        coversNothing('head unit');
        // in the bar's slot they cover nothing: they stay, on every page (TRUCK keeps the bar's room)
        for (final page in [1, 2]) {
          await tester.pump(pageDotsShowTime);
          await tester.pumpAndSettle();
          expect(shown(), isTrue, reason: 'page ${page - 1} stays');
          await swipe(tester, -1024 * 0.6);
          expect(roadPage.value, page);
        }
        await tester.pump(pageDotsShowTime);
        await tester.pumpAndSettle();
        expect(shown(), isTrue, reason: 'TRUCK stays');
        expect(tester.takeException(), isNull);
        // upright they float over the page: away after a few seconds, back with a swipe
        await tester.pumpWidget(const SizedBox());
        roadPage.value = 0;
        _screen(tester, 393, 852);
        await tester.pumpWidget(_shell(st, AppSettings()));
        await tester.pump();
        expect(shown(), isTrue, reason: 'there when the page loads');
        await tester.pump(pageDotsShowTime);
        await tester.pumpAndSettle();
        expect(shown(), isFalse, reason: 'away after a few seconds');
        await swipe(tester, -393 * 0.6);
        expect(shown(), isTrue, reason: 'back with a swipe');
        await tester.pump(pageDotsShowTime);
        await tester.pumpAndSettle();
        expect(shown(), isFalse, reason: 'away again');
        // a phone sideways: anchored to the screen's bottom, as far from it as the head unit's is from the camera
        await tester.pumpWidget(const SizedBox());
        roadPage.value = 0;
        _screen(tester, 852, 393);
        // an iPhone sideways: the home indicator's room under the bar
        tester.view.padding = FakeViewPadding(bottom: 21 * tester.view.devicePixelRatio);
        addTearDown(tester.view.resetPadding);
        await tester.pumpWidget(_shell(st, AppSettings()));
        await tester.pump();
        expect(tester.getRect(pill).center.dy, closeTo(tester.getRect(find.byKey(const ValueKey('statusBar'))).center.dy, 0.5),
            reason: 'phone sideways: centred in the bar, above the home indicator');
        coversNothing('phone sideways');
        await tester.pump(pageDotsShowTime);
        await tester.pumpAndSettle();
        expect(shown(), isTrue, reason: 'phone sideways: in the bar, it stays');
      });

      testWidgets('each page fills the space at rest, and mid-swipe the two are a gap apart', (tester) async {
        _screen(tester, 1024, 600);
        roadPage.value = 0;
        final st = _withDevice()..isConnected = true;
        st.applyOpviewParams({'CarBrand': 'rivian'});
        await tester.pumpWidget(_shell(st, AppSettings()));
        await tester.pump();
        final road = tester.getRect(find.byKey(const ValueKey('roadArea')));
        final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
        expect(road.left, closeTo(rail.right, 0.5));
        expect(road.right, closeTo(1024, 0.5), reason: 'at rest the page fills the space');
        final drag = await tester.startGesture(road.center);
        await drag.moveBy(const Offset(-40, 0));
        await tester.pump();
        await drag.moveBy(const Offset(-260, 0));
        await tester.pump();
        final details = tester.getRect(find.byKey(const ValueKey('detailsView')));
        final moved = tester.getRect(find.byKey(const ValueKey('roadArea')));
        // as far apart as upright's pages: each page's own 16 pt margin either side
        expect(details.left - moved.right, closeTo(2 * Rv.edge * RvScale.forScreen(const Size(1024, 600)), 0.5));
        await drag.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('parked, nothing but opviewParams comes: a Rivian still gets its pages', (tester) async {
        _screen(tester, 393, 852);
        final st = _withDevice()..isConnected = true;
        await tester.pumpWidget(_shell(st, AppSettings()));
        expect(find.byKey(const ValueKey('pageDots')), findsNothing);
        CerealAdapter().apply(st, '{"type": "opviewParams", "data": {"CarBrand": "rivian"}}');
        await tester.pump();
        expect(find.byKey(const ValueKey('pageDots')), findsOneWidget);
      });

      testWidgets('another car upright: one page, no dots, no swiping', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(_shell(_withDevice()..isConnected = true, AppSettings()));
        expect(find.byKey(const ValueKey('pageDots')), findsNothing);
        expect(find.byKey(const ValueKey('roadPages')), findsNothing);
      });

      testWidgets('upright Navigate: the map fills the page, the search pill at its top, the places and results under it; 44 pt targets', (tester) async {
        _screen(tester, 393, 852);
        final settings = AppSettings();
        await settings.setNavHome(const Place(name: 'Home base', address: '1 Main St', lat: 33.7, lon: -117.8));
        await tester.pumpWidget(MaterialApp(
          home: AppShell(
            uiState: _withDevice()..isConnected = true,
            settings: settings,
            mapTiles: false,
            sendNavDestination: (_) async => true,
            placeSearch: (q, lat, lon) async => const [Place(name: 'Found', address: '2 Main St', lat: 33.71, lon: -117.81)],
          ),
        ));
        await tester.tap(find.byKey(const ValueKey('menu_navigate')));
        await tester.pumpAndSettle();
        // the map on the page's 16 pt margins; the search pill at its top, in from its edges; the places under it
        final map = tester.getRect(find.byType(NavMap));
        final field = tester.getRect(find.byKey(const ValueKey('navSearchField')));
        final chip = tester.getRect(find.byKey(const ValueKey('navChip_Home base')));
        expect(map.left, 16);
        expect(map.right, 393 - 16);
        expect(field.left, greaterThan(map.left));
        expect(field.top, greaterThan(map.top));
        expect(field.top, lessThan(map.top + 40));
        expect(chip.top, greaterThan(field.bottom));
        expect(chip.height, greaterThanOrEqualTo(44));
        // results drop down under the places; the field and places don't move, and the map's buttons stay clear
        await tester.enterText(find.byKey(const ValueKey('navSearchField')), 'found');
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        final result = tester.getRect(find.byKey(const ValueKey('navResult_Found')));
        expect(result.top, greaterThan(chip.bottom));
        expect(tester.getRect(find.byKey(const ValueKey('navSearchField'))), field);
        expect(tester.getRect(find.byKey(const ValueKey('navChip_Home base'))), chip);
        final recentre = tester.getRect(find.byKey(const ValueKey('navRecentre')));
        expect(recentre.height, greaterThanOrEqualTo(44));
        expect(recentre.top, greaterThan(tester.getRect(find.byKey(const ValueKey('navSearchPanel'))).bottom));
        await tester.tap(find.byKey(const ValueKey('navChip_Home base')));
        await tester.pumpAndSettle();
        // picked: the route's card under the map, on the same margins
        final card = tester.getRect(find.byKey(const ValueKey('navRouteCard')));
        expect(card.left, 16);
        expect(card.right, 393 - 16);
        expect(tester.getRect(find.byKey(const ValueKey('navStart'))).height, greaterThanOrEqualTo(44));
        expect(tester.getRect(find.byType(NavMap)).top, lessThan(card.top));
        expect(tester.takeException(), isNull);
      });

      testWidgets('Navigate turned sideways: the search field, focused on open, lets go (iOS scrolled the page after it)', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(MaterialApp(
          home: AppShell(
            uiState: _withDevice()..isConnected = true,
            settings: AppSettings(),
            mapTiles: false,
            sendNavDestination: (_) async => true,
            placeSearch: (q, lat, lon) async => const [],
          ),
        ));
        await tester.tap(find.byKey(const ValueKey('menu_navigate')));
        await tester.pumpAndSettle();
        EditableTextState field() => tester.state<EditableTextState>(find.byType(EditableText));
        // focused without a keyboard, as on an iPhone, where opening the page focuses it
        field().widget.focusNode.requestFocus();
        await tester.pump();
        expect(field().widget.focusNode.hasFocus, isTrue);
        _screen(tester, 852, 393);
        await tester.pumpAndSettle();
        expect(field().widget.focusNode.hasFocus, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('upright Navigate without a Mapbox token: the whole page asks for one, its button at the bottom', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(MaterialApp(
          home: AppShell(uiState: _withDevice()..isConnected = true, settings: AppSettings(), mapTiles: false, sendNavDestination: (_) async => true),
        ));
        await tester.tap(find.byKey(const ValueKey('menu_navigate')));
        await tester.pumpAndSettle();
        final card = tester.getRect(find.byKey(const ValueKey('navNoKeyCard')));
        final rail = tester.getRect(find.byKey(const ValueKey('menuRail')));
        expect(card.left, 16);
        expect(card.right, 393 - 16);
        expect(card.bottom, closeTo(rail.top - 16, 0.5));
        expect(find.byType(NavMap), findsNothing);
        final button = tester.getRect(find.byKey(const ValueKey('navAddKey')));
        expect(button.bottom, greaterThan(card.bottom - 60));
        await tester.tap(find.byKey(const ValueKey('navAddKey')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
      });

      testWidgets('with the status hidden, Details is still there: under the camera upright, a swipe away sideways', (tester) async {
        for (final (w, h) in const [(852.0, 393.0), (393.0, 852.0)]) {
          roadPage.value = 0;
          _screen(tester, w, h);
          final settings = AppSettings();
          await settings.setShows(DriveSection.statusBar, false);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(_shell(_withDevice()..isConnected = true, settings));
          expect(find.byKey(const ValueKey('statusBar')), findsNothing);
          if (w > h) {
            await tester.drag(find.byKey(const ValueKey('roadPages')), Offset(-w * 0.6, 0));
            await tester.pumpAndSettle();
          }
          expect(find.byKey(const ValueKey('detailsView')).hitTestable(at: const Alignment(-0.9, -0.9)), findsOneWidget, reason: '${w}x$h');
          expect(tester.takeException(), isNull);
        }
      });

      testWidgets('sideways, the status bar is under Road only', (tester) async {
        _screen(tester, 852, 393);
        final settings = AppSettings();
        await tester.pumpWidget(MaterialApp(
          home: ListenableBuilder(
            listenable: settings,
            builder: (context, _) => AppShell(
              uiState: _withDevice()..isConnected = true,
              settings: settings,
              sendNavDestination: (_) async => true,
              mapTiles: false,
              placeSearch: (q, lat, lon) async => [],
            ),
          ),
        ));
        // (Gallery needs a recorder, which this shell has not; it takes the same path)
        await tester.tap(find.byKey(const ValueKey('menu_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsPage')), findsOneWidget);
        expect(find.byKey(const ValueKey('statusBar')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('menu_road')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('statusBar')), findsOneWidget);
        // Navigate: the map takes the bar's room too, as Settings and Gallery do
        final camera = tester.getRect(find.byKey(const ValueKey('roadArea')));
        await tester.tap(find.byKey(const ValueKey('menu_navigate')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('statusBar')), findsNothing);
        final map = tester.getRect(find.byKey(const ValueKey('navigateView')));
        expect(map.top, camera.top);
        expect(map.bottom, greaterThan(camera.bottom));
        expect(tester.takeException(), isNull);
      });

      testWidgets('upright pages get the whole height between the header and the menu', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        await tester.tap(find.byKey(const ValueKey('menu_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('statusBar')), findsNothing);
        expect(tester.getRect(find.byKey(const ValueKey('settingsPage'))).bottom,
            closeTo(tester.getRect(find.byKey(const ValueKey('menuRail'))).top, 0.5));
      });

      testWidgets('sideways with no notch on the right (a foldable), a 16 pt margin there (× its scale)', (tester) async {
        _screen(tester, 951, 669);
        await tester.pumpWidget(_shell(_withDevice()..isConnected = true, AppSettings()));
        final edge = Rv.edge * RvScale.forScreen(const Size(951, 669));
        expect(tester.getRect(find.byKey(const ValueKey('roadArea'))).right, closeTo(951 - edge, 0.01));
        expect(tester.getRect(find.byKey(const ValueKey('statusBar'))).right, closeTo(951 - edge, 0.01));
      });

      testWidgets('sideways: the menu column without Exit', (tester) async {
        _screen(tester, 852, 393);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        expect(tester.getRect(find.byKey(const ValueKey('menuRail'))).left, 0);
        expect(find.byKey(const ValueKey('menu_exit')), findsNothing);
        // the logo where it fits; the entries always keep their size (below)
        for (final i in MenuItem.values.where((i) => i != MenuItem.exit)) {
          final tab = tester.getRect(find.byKey(ValueKey('menu_${i.name}')));
          expect(tab.height, greaterThanOrEqualTo(44), reason: i.name);
          expect(tab.bottom, lessThanOrEqualTo(393), reason: i.name);  // no scrolling to reach it
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('every page lays out either way up', (tester) async {
        for (final (w, h) in const [(393.0, 852.0), (852.0, 393.0)]) {
          _screen(tester, w, h);
          final settings = AppSettings()..recordExplained = true;
          final st = _withDevice()..isConnected = true;
          final recorder = Recorder(platform: FakeRecorderPlatform(dir: null), settings: settings, uiState: st);
          await tester.pumpWidget(_shell(st, settings, recorder: recorder));
          await tester.pumpAndSettle();
          if (w > h) {
            await tester.drag(find.byKey(const ValueKey('roadPages')), Offset(-w * 0.6, 0));
            await tester.pumpAndSettle();
          }
          expect(find.byKey(const ValueKey('detailsView')), findsOneWidget, reason: '${w}x$h');
          expect(tester.takeException(), isNull, reason: 'details ${w}x$h');
          for (final item in [MenuItem.gallery, MenuItem.settings]) {
            await tester.tap(find.byKey(ValueKey('menu_${item.name}')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '${item.name} ${w}x$h');
          }
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('upright Settings: the list, then one page with a way back', (tester) async {
        _screen(tester, 393, 852);
        await tester.pumpWidget(_shell(_withDevice(), AppSettings()));
        await tester.tap(find.byKey(const ValueKey('menu_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsCat_display')), findsOneWidget);
        expect(find.byKey(const ValueKey('settingsBack')), findsNothing);
        // iOS grouped rows in one card on the 16 pt margin (inside its 1 pt edge), 52 pt tall, each with a chevron
        for (final c in SettingsCategory.values) {
          final row = tester.getRect(find.byKey(ValueKey('settingsCat_${c.name}')));
          expect(row.left, 16 + 1, reason: c.name);
          expect(row.right, 393 - 16 - 1, reason: c.name);
          expect(row.height, greaterThanOrEqualTo(51.9), reason: c.name);
        }
        expect(find.byIcon(Icons.chevron_right), findsNWidgets(SettingsCategory.values.length));
        await tester.tap(find.byKey(const ValueKey('settingsCat_display')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsCat_display')), findsNothing);
        expect(tester.getRect(find.byKey(const ValueKey('settingsBack'))).height, greaterThanOrEqualTo(44));
        expect(tester.getRect(find.byKey(const ValueKey('settingsDone'))).height, greaterThanOrEqualTo(44));
        await tester.tap(find.byKey(const ValueKey('settingsBack')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settingsCat_display')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a tap on the driving view shows the camera alone; another brings the menu back', (tester) async {
        _screen(tester, 852, 393);
        await tester.pumpWidget(_shell(_withDevice()..isConnected = true, AppSettings()));
        await tester.tap(find.byKey(const ValueKey('roadArea')));
        await tester.pump();
        expect(find.byKey(const ValueKey('menuRail')), findsNothing);
        expect(find.byKey(const ValueKey('statusBar')), findsNothing);
        expect(tester.getRect(find.byType(AugmentedRoadView)).width, 852);
        await tester.tap(find.byKey(const ValueKey('roadArea')));
        await tester.pump();
        expect(find.byKey(const ValueKey('menuRail')), findsOneWidget);
        expect(find.byKey(const ValueKey('statusBar')), findsOneWidget);
      });
    });

    testWidgets('connecting: the camera view says so, the menu and status bar stay', (tester) async {
      _screen(tester, 1920, 1000);
      await tester.pumpWidget(_shell(UIState(), AppSettings()));
      expect(find.text('Connecting…'), findsOneWidget);
      expect(find.byKey(const ValueKey('menuRail')), findsOneWidget);
      expect(find.byKey(const ValueKey('statusBar')), findsOneWidget);
    });
  });
}
