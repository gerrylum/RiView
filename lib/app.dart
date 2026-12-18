// opview app shell
// dark theme, single screen, no navigation needed

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/shell/app_shell.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/services/nav/shared_place.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'package:opview/services/recorder/recorder_platform.dart';
import 'package:opview/services/recorder/web_clip_store.dart';
import 'package:opview/services/recorder/web_recorder.dart';
import 'package:opview/services/system_service.dart';
import 'package:opview/services/web_insets.dart';

class OpviewApp extends StatefulWidget {
  const OpviewApp({super.key});

  @override
  State<OpviewApp> createState() => _OpviewAppState();
}

bool? _phoneOrientations;

/// head units, the EVPlay and tablets stay landscape, like the real thing; a phone turns either
/// way. Again on every screen change: a foldable opened or closed is another screen
void applyOrientations() {
  final display = WidgetsBinding.instance.platformDispatcher.displays.first;
  final phone = isPhoneScreen(display.size / display.devicePixelRatio);
  if (phone == _phoneOrientations) return;
  _phoneOrientations = phone;
  SystemChrome.setPreferredOrientations(
      phone ? DeviceOrientation.values : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
}

class _OpviewAppState extends State<OpviewApp> with WidgetsBindingObserver {
  late final UIState _uiState;
  late final ConnectionManager _connectionManager;
  final AppSettings _settings = AppSettings();
  late final Recorder _recorder;

  // Share › RiView from Google Maps
  final _shared = SharedPlaces();

  // the app went fully into the background (not just PiP or the notification shade)
  final _lifecycle = LifecycleReconnect();

  // picture-in-picture is offered on Home only while there is something to show
  bool? _pipOffered;

  void _applyCameraMode() {
    _connectionManager.cameraMode = _settings.cameraMode;
    _connectionManager.keepScreenOn = _settings.keepScreenOn;
  }

  void _updatePipOffer() {
    final want = _uiState.isConnected;
    if (want == _pipOffered) return;
    _pipOffered = want;
    setPipEnabled(want);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _uiState = UIState();
    _connectionManager = ConnectionManager(_uiState);
    _connectionManager.start();
    _settings.load();
    _recorder = Recorder(
      platform: webRecorderPlatform() ?? MethodChannelRecorder(),
      store: webClipStore(),
      settings: _settings,
      uiState: _uiState,
      videoTrack: _connectionManager.videoTrackId,
    );
    _connectionManager.onChunk = _recorder.onDriveData;
    // nothing new is recorded in a picture-in-picture window (it would be the whole screen)
    pipMode.addListener(_applyForeground);
    // the camera choice in the settings goes to the connection
    _settings.addListener(_applyCameraMode);
    listenForPip();
    _uiState.addListener(_updatePipOffer);
    listenForShares(_shared);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uiState.removeListener(_updatePipOffer);
    pipMode.removeListener(_applyForeground);
    _recorder.dispose();
    _settings.removeListener(_applyCameraMode);
    // async cleanup — best-effort, State.dispose() is sync
    _connectionManager.dispose();
    _uiState.dispose();
    _settings.dispose();
    super.dispose();
  }

  AppLifecycleState _appState = AppLifecycleState.resumed;

  void _applyForeground() =>
      _recorder.setForeground(_appState == AppLifecycleState.resumed && !pipMode.value);

  @override
  void didChangeMetrics() => applyOrientations();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive (the notification shade, a dialog) still shows the app
    _appState = state == AppLifecycleState.inactive ? AppLifecycleState.resumed : state;
    _applyForeground();
    switch (_lifecycle.onChange(state)) {
      case LifecycleAction.reconnect:
        debugPrint('[opview] app resumed, reconnecting');
        _connectionManager.reconnect();
      case LifecycleAction.pause:
        debugPrint('[opview] app paused, stopping');
        _connectionManager.pause();
      case LifecycleAction.none:
        break;
    }
  }


  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RiView',
      debugShowCheckedModeBanner: false,
      // web: the safe area as the page measures it (Flutter reports none there, web/index.html)
      builder: (context, child) => ListenableBuilder(
        listenable: webSafeAreaChanged,
        builder: (context, _) {
          final inset = webSafeArea();
          if (inset == null) return child!;
          return MediaQuery(data: MediaQuery.of(context).copyWith(padding: inset, viewPadding: inset), child: child!);
        },
      ),
      theme: riviewTheme,
      home: ListenableBuilder(
        listenable: Listenable.merge([_uiState, _settings, pipMode]),
        // the floating window shows the camera view alone; otherwise the full screen
        // with the menu column and status bar
        builder: (context, _) => pipMode.value
            ? AugmentedRoadView(
                uiState: _uiState,
                videoRenderer: _connectionManager.videoRenderer,
                settings: _settings,
                pip: true,
              )
            : AppShell(
                uiState: _uiState,
                settings: _settings,
                videoRenderer: _connectionManager.videoRenderer,
                loadManualHost: _connectionManager.loadManualHost,
                onSetManualHost: _connectionManager.setManualHost,
                currentHost: () => _connectionManager.host,
                recorder: _recorder,
                sendNavDestination: _connectionManager.sendNavDestination,
                onReconnect: _connectionManager.reconnect,
                sharedPlaces: _shared,
              ),
      ),
    );
  }
}

enum LifecycleAction { none, pause, reconnect }

/// when to stop and restart the stream. A picture-in-picture window, the
/// notification shade or a dialog only make the app inactive, and the stream
/// keeps playing through them; only a real trip to the background pauses it,
/// and only coming back from that reconnects
class LifecycleReconnect {
  bool _paused = false;

  LifecycleAction onChange(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_paused) {
      _paused = true;
      return LifecycleAction.pause;
    }
    if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      return LifecycleAction.reconnect;
    }
    return LifecycleAction.none;
  }
}

/// the app's look for what Flutter draws by default (popups, their buttons and fields, notes): the
/// colours, corners and 44 pt targets of the rest of RiView, the same on Android, iPhone and a head unit
final riviewTheme = () {
  const blue = Color(0xFF3D8DF5);  // the app's primary button (Settings' Done, Export)
  const panel = Color(0xFF1C1D20);  // a raised card
  const field = Color(0xFF2A2B2E);
  final corner12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  final base = ThemeData.dark(useMaterial3: true);
  // from the app's own type, so popups use the same font as everything else
  final type = base.textTheme;
  final label = type.labelLarge!.copyWith(fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0.1);
  return base.copyWith(
    scaffoldBackgroundColor: Colors.black,
    colorScheme: base.colorScheme.copyWith(primary: blue, onPrimary: Colors.white, surface: panel, error: const Color(0xFFFF6B6B)),
    dialogTheme: DialogThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0x14FFFFFF))),
      barrierColor: const Color(0x99000000),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      // tight, heavy title; quieter body; the buttons kept clear of the card's edge
      titleTextStyle: type.titleLarge!.copyWith(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2, height: 1.25),
      contentTextStyle: type.bodyMedium!.copyWith(color: const Color(0xC7FFFFFF), fontSize: 15, height: 1.4),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: const Color(0xE6FFFFFF),
        backgroundColor: const Color(0xFF2E3034),  // the app's secondary button
        minimumSize: const Size(88, 44),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: corner12,
        textStyle: label,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(88, 44),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: corner12,
        textStyle: label,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: field,
      hintStyle: const TextStyle(color: Color(0xFF8C8C8C)),
      labelStyle: const TextStyle(color: Color(0xFF9A9A9A)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: blue, width: 1.5)),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: blue, selectionHandleColor: blue),
    // a short note floats as a rounded card over the screen, not a bar along the bottom edge
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF2A2B2E),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0x14FFFFFF))),
      contentTextStyle: type.bodyMedium!.copyWith(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
  );
}();
