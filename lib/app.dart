// opview app shell
// dark theme, single screen, no navigation needed

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/shell/app_shell.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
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
      // lists stop at their ends: iOS's bounce, against Safari's own, jittered when a scroll ran on past the end
      scrollBehavior: const MaterialScrollBehavior().copyWith(physics: const ClampingScrollPhysics(), overscroll: false),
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

/// the app's look for what Flutter draws by default (popups, their buttons and fields, notes, switches): the Rv
/// tokens (style/rv.dart), so a dialog is a big-cornered card, a button or a field a pill, the same on every device
final riviewTheme = riviewThemeFor(1);

/// riviewTheme with every size times [k] (Rv.scale): the shell's own, so its popups match the screen they are on
ThemeData riviewThemeFor(double k) {
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rPill));
  final fieldBorder = OutlineInputBorder(borderRadius: BorderRadius.circular(Rv.rPill), borderSide: BorderSide.none);
  final base = ThemeData.dark(useMaterial3: true);
  // from the app's own type, so popups use the same font as everything else
  final type = base.textTheme;
  final label = type.labelLarge!.copyWith(fontSize: 15 * k, fontWeight: FontWeight.w600, letterSpacing: 0.1);
  final buttonSize = Size(88 * k, Rv.field * k);
  final buttonPad = EdgeInsets.symmetric(horizontal: Rv.s24 * k);
  return base.copyWith(
    scaffoldBackgroundColor: Rv.bg,
    colorScheme: base.colorScheme.copyWith(
        primary: Rv.accent, onPrimary: Rv.bg, secondary: Rv.accent, onSecondary: Rv.bg, surface: Rv.card, error: Rv.red),
    dialogTheme: DialogThemeData(
      backgroundColor: Rv.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rSheet * k), side: const BorderSide(color: Rv.line)),
      barrierColor: const Color(0x99000000),
      insetPadding: EdgeInsets.all(Rv.s24 * k),
      titleTextStyle: type.titleLarge!.merge(Rv.title).copyWith(fontSize: Rv.title.fontSize! * k),
      contentTextStyle: type.bodyMedium!.merge(Rv.subtitle).copyWith(fontSize: Rv.subtitle.fontSize! * k),
      actionsPadding: EdgeInsets.fromLTRB(Rv.s24 * k, Rv.s8 * k, Rv.s24 * k, Rv.s24 * k),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Rv.text,
        backgroundColor: Rv.raised, // the app's secondary button
        minimumSize: buttonSize,
        padding: buttonPad,
        shape: pill,
        textStyle: label,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Rv.accent,
        foregroundColor: Rv.bg,
        minimumSize: buttonSize,
        padding: buttonPad,
        shape: pill,
        textStyle: label,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Rv.raised,
      hintStyle: const TextStyle(color: Rv.text3),
      labelStyle: const TextStyle(color: Rv.text2),
      contentPadding: EdgeInsets.symmetric(horizontal: Rv.s20 * k, vertical: Rv.s16 * k),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(borderSide: const BorderSide(color: Rv.accent, width: 1.5)),
    ),
    textSelectionTheme: TextSelectionThemeData(
        cursorColor: Rv.accent, selectionHandleColor: Rv.accent, selectionColor: Rv.accent.withValues(alpha: 0.35)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Rv.bg : Rv.text2),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Rv.accent : Rv.raised),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
        activeTrackColor: Rv.accent, inactiveTrackColor: Rv.raised, thumbColor: Rv.text, overlayColor: Rv.accent.withValues(alpha: 0.15)),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Rv.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Rv.rSheet * k))),
    ),
    // a short note floats as a pill over the screen, not a bar along the bottom edge
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Rv.raised,
      elevation: 0,
      shape: StadiumBorder(side: const BorderSide(color: Rv.line)),
      contentTextStyle: type.bodyMedium!.merge(Rv.body).copyWith(fontSize: Rv.body.fontSize! * k, fontWeight: FontWeight.w500),
      actionTextColor: Rv.accent,
      insetPadding: EdgeInsets.fromLTRB(Rv.edge * k, 0, Rv.edge * k, Rv.edge * k),
    ),
  );
}
