// augmented road view — the camera area of the driving screen
// video and overlay share one zoom + horizon offset, as on the device
//
// one layout (enhanced_layout.dart) draws everything over the camera; which of its
// sections show is chosen in Settings > Display. The menu column and the status bar
// around it belong to the app shell (shell/app_shell.dart)

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/common/transformations.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/selfdrive/ui/onroad/enhanced/enhanced_layout.dart';
import 'package:opview/selfdrive/ui/onroad/pip_layout.dart';
import 'package:opview/selfdrive/ui/settings/settings_dialog.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/places.dart' show destinationName;

// which build this is, shown on the Connecting screen; set at build time with
// flutter build apk --dart-define=OPVIEW_BUILD=0.1.1-comma3x.N
const opviewBuild = String.fromEnvironment('OPVIEW_BUILD', defaultValue: 'dev build');

class AugmentedRoadView extends StatefulWidget {
  final UIState uiState;
  final RTCVideoRenderer? videoRenderer;

  // manual device IP, for networks where mDNS discovery does not work
  final Future<String?> Function()? loadManualHost;
  final Future<void> Function(String? host)? onSetManualHost;

  // viewer-side settings (sections, speed limit, ...); null = everything at its default
  final AppSettings? settings;

  // address of the comma in use, for the settings menu
  final String? Function()? currentHost;

  // Android has shrunk the app to a picture-in-picture window: show PipLayout, no gestures
  final bool pip;

  // the Details screen: the comma's figures in cards, the camera in a small window
  final bool details;

  /// a phone (AppShell's isPhoneScreen): Details as the condensed cards, and captions at least 13 pt
  final bool phone;

  /// the connecting screen's Settings: opens the Settings page (AppShell); without it, Settings
  /// opens over the whole screen
  final VoidCallback? onOpenSettings;

  /// load map tiles for the mini map (off in tests)
  final bool mapTiles;

  /// draws the video in place of the live stream, in the frame the overlay uses (the Gallery's
  /// clip under its replayed drive data)
  final Widget Function(FrameTransform frame)? videoOverride;

  /// nothing behind the overlay (Export draws it over the clip's frames itself)
  final bool transparent;

  const AugmentedRoadView({
    super.key,
    required this.uiState,
    this.videoRenderer,
    this.loadManualHost,
    this.onSetManualHost,
    this.settings,
    this.currentHost,
    this.pip = false,
    this.details = false,
    this.phone = false,
    this.onOpenSettings,
    this.mapTiles = true,
    this.videoOverride,
    this.transparent = false,
  });

  @override
  State<AugmentedRoadView> createState() => _AugmentedRoadViewState();
}

/// how long after launch the connecting card waits: a normal start connects in well under a second, and the card
/// flashing between the loading screen and the road view looked like a glitch. Tests set it to zero
Duration connectingGrace = const Duration(seconds: 2);

/// time since the app started (the first road view built)
final _sinceLaunch = Stopwatch()..start();

class _AugmentedRoadViewState extends State<AugmentedRoadView> {
  Timer? _graceEnds;

  bool get _inGrace => _sinceLaunch.elapsed < connectingGrace;

  @override
  void initState() {
    super.initState();
    if (_inGrace) _graceEnds = Timer(connectingGrace - _sinceLaunch.elapsed, () => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _graceEnds?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,  // the keyboard covers, nothing shrinks (app_shell.dart)
      backgroundColor: widget.transparent ? Colors.transparent : Colors.black,
      body: LayoutBuilder(builder: (context, constraints) {
        final screenH = constraints.maxHeight;
        final scale = screenH / 1080.0;
        // the connecting screen: token sizes times the screen's scale (Rv.scale); a short camera area (a phone
        // held upright) gets the compact form, so it all fits without scrolling
        final k = Rv.scale(context);
        // the height in phone points: the icon where there is room, the compact form in a short area
        final roomPt = screenH / k;
        final compact = roomPt < 340;
        final showIcon = roomPt >= 400;
        // a tiny window: the title and the buttons only
        final tiny = roomPt < 190;
        // the theme's pill buttons (app.dart), as tall as the area allows and scaled with the screen
        final button = TextButton.styleFrom(
          minimumSize: Size(0, (compact ? Rv.touch : Rv.field) * k),
          padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k),
          textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 15 * k, fontWeight: FontWeight.w600),
        );
        final settings = widget.settings;
        final speedLimitDisplay = settings?.speedLimitDisplay ?? SpeedLimitDisplay.auto;
        // read by the layout through UIState.showRoadName
        widget.uiState.roadNameEnabled = settings?.showRoadName ?? true;

        if (widget.pip) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
            child: PipLayout(
              uiState: widget.uiState,
              speedLimitDisplay: speedLimitDisplay,
              frameFor: _fullScreenFrame,
              videoBuilder: _videoLayer,
            ),
          );
        }

        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.details)
                DetailsView(
                  uiState: widget.uiState,
                  phone: widget.phone,
                  cameraWindow: PipLayout(
                    uiState: widget.uiState,
                    speedLimitDisplay: speedLimitDisplay,
                    frameFor: _fullScreenFrame,
                    videoBuilder: _videoLayer,
                  ),
                )
              else
              EnhancedLayout(
                uiState: widget.uiState,
                clockMode: settings?.clockMode ?? ClockMode.h12,
                speedLimitDisplay: speedLimitDisplay,
                hiddenSections: settings?.hiddenSections ?? const <DriveSection>{},
                mapStyle: settings?.mapStyle ?? MapStyle.dark,
                mapKey: settings?.mapboxToken,
                mapTiles: widget.mapTiles,
                destinationName: settings == null
                    ? ''
                    : destinationName(
                        widget.uiState.navDestination,
                        home: settings.navHome,
                        work: settings.navWork,
                        saved: settings.navSaved,
                        recents: settings.navRecents,
                      ),
                frameFor: _fullScreenFrame,
                videoBuilder: _videoLayer,
              ),

              // connected, but the telemetry has stopped: the overlay is old until it
              // comes back or the session is rebuilt (connection_manager.dart)
              if (widget.uiState.isConnected && widget.uiState.dataStale)
                Positioned(
                  top: screenH * 0.36,
                  left: 0,
                  right: 0,
                  child: Center(child: DataPausedTag(scale: scale)),
                ),

              // connecting overlay: a circle icon, the title and build, the log in a card, and two pill buttons;
              // over Details nearly opaque so the cards don't show through
              if (!widget.uiState.isConnected && !_inGrace)
                Container(
                  color: widget.details ? const Color(0xF2000000) : const Color(0xD9000000),
                  alignment: Alignment.center,
                  // only a safety net: every screen RiView runs on fits it without scrolling
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all((compact ? Rv.s8 : Rv.edge) * k),
                    // one readable column: the log and the buttons share its width
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 480 * k),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // a short camera area (a phone held upright): no icon, a smaller title
                          if (showIcon) ...[
                            Center(
                              child: Container(
                                width: Rv.circle * k,
                                height: Rv.circle * k,
                                decoration: const BoxDecoration(color: Rv.circleFill, shape: BoxShape.circle),
                                child: Icon(Icons.wifi_find_rounded, color: Rv.text, size: Rv.icon * k),
                              ),
                            ),
                            SizedBox(height: Rv.s16 * k),
                          ],
                          Text('Connecting…',
                              textAlign: TextAlign.center,
                              style: (compact ? Rv.headline : Rv.title).copyWith(fontSize: (compact ? 17 : 22) * k)),
                          if (!tiny) ...[
                            SizedBox(height: Rv.s4 * k),
                            Text('RiView $opviewBuild',
                                textAlign: TextAlign.center, style: Rv.subtitle.copyWith(fontSize: (compact ? 13 : 15) * k)),
                            // always there, a fixed height, so nothing moves as lines come in
                            SizedBox(height: (compact ? Rv.s8 : Rv.s20) * k),
                            ConnectionLog(lines: widget.uiState.connectionLog, fontSize: 13 * k, compact: compact),
                          ],
                          SizedBox(height: (compact ? Rv.s8 : Rv.s16) * k),
                          // side by side, each half the column, like the Navigate card's buttons
                          Row(children: [
                            if (widget.onSetManualHost != null)
                              Expanded(
                                child: TextButton(
                                  key: const ValueKey('connectSetIp'),
                                  style: button,
                                  onPressed: () => askForDeviceIp(context,
                                      loadManualHost: widget.loadManualHost, onSetManualHost: widget.onSetManualHost!),
                                  child: const Text('Set device IP', maxLines: 1),
                                ),
                              ),
                            if (widget.onSetManualHost != null && settings != null) SizedBox(width: Rv.s12 * k),
                            if (settings != null)
                              Expanded(
                                child: TextButton(
                                  key: const ValueKey('connectSettings'),
                                  style: button,
                                  onPressed: widget.onOpenSettings ??
                                      () => openSettingsMenu(context, settings,
                                          uiState: widget.uiState,
                                          loadManualHost: widget.loadManualHost,
                                          onSetManualHost: widget.onSetManualHost,
                                          currentHost: widget.currentHost),
                                  child: const Text('Settings', maxLines: 1),
                                ),
                              ),
                          ]),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }

  /// video layer: the camera image zoomed and shifted exactly as the overlay is,
  /// or black placeholder
  Widget _videoLayer(FrameTransform frame) {
    final override = widget.videoOverride;
    if (override != null) return override(frame);
    if (widget.videoRenderer == null) {
      return Container(color: Colors.black);
    }
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Positioned(
          left: frame.videoLeft,
          top: frame.videoTop,
          width: frame.videoWidth,
          height: frame.videoHeight,
          // the stream is the whole camera frame scaled down (1152x720 for 1928x1208),
          // so cover only trims a fraction of a percent
          child: RTCVideoView(
            widget.videoRenderer!,
            objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
          ),
        ),
      ],
    );
  }

  /// the Classic framing (zoom 1.1 road, 2.0 wide on a 1080 px tall screen) over the
  /// whole screen with no border inset, for layouts that draw their own border
  FrameTransform _fullScreenFrame(double w, double h) {
    final isWideCamera = widget.uiState.streamType == 'wideRoad';
    final deviceCamera = _lookupCamera();
    return calcFrameTransform(
      camera: isWideCamera ? deviceCamera.ecam : deviceCamera.fcam,
      calibration: isWideCamera ? _computeWideViewFromCalib() : _computeViewFromCalib(),
      deviceZoom: isWideCamera ? 2.0 : 1.1,
      scale: h / 1080.0,
      x: 0,
      y: 0,
      w: w,
      h: h,
    );
  }

  /// look up camera by device type + sensor, fallback to default
  DeviceCameraConfig _lookupCamera() {
    final st = widget.uiState;
    if (st.deviceType.isNotEmpty && st.sensor.isNotEmpty) {
      return deviceCameras[(st.deviceType, st.sensor)] ?? defaultDeviceCamera;
    }
    return defaultDeviceCamera;
  }

  /// road camera: view_from_calib = VIEW_FRAME_FROM_DEVICE_FRAME @ device_from_calib
  List<List<double>> _computeViewFromCalib() {
    final st = widget.uiState;
    if (st.rpyCalib.length != 3 || st.calStatus != 'calibrated') {
      return viewFrameFromDeviceFrame;
    }
    final deviceFromCalib = rotFromEuler(st.rpyCalib);
    return matmul3x3(viewFrameFromDeviceFrame, deviceFromCalib);
  }

  /// wide camera: view_from_wide_calib = VIEW_FRAME_FROM_DEVICE_FRAME @ wide_from_device @ device_from_calib
  /// (augmented_road_view.py:157-159)
  List<List<double>> _computeWideViewFromCalib() {
    final st = widget.uiState;
    if (st.rpyCalib.length != 3 || st.calStatus != 'calibrated') {
      return viewFrameFromDeviceFrame;
    }
    final deviceFromCalib = rotFromEuler(st.rpyCalib);
    if (st.wideFromDeviceEuler.length == 3) {
      final wideFromDevice = rotFromEuler(st.wideFromDeviceEuler);
      return matmul3x3(viewFrameFromDeviceFrame, matmul3x3(wideFromDevice, deviceFromCalib));
    }
    // fallback: same as road calibration
    return matmul3x3(viewFrameFromDeviceFrame, deviceFromCalib);
  }
}

/// small tag over the road while the telemetry is paused
class DataPausedTag extends StatelessWidget {
  final double scale;

  const DataPausedTag({super.key, required this.scale});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        key: const ValueKey('dataPausedTag'),
        padding: EdgeInsets.symmetric(horizontal: 26 * scale, vertical: 14 * scale),
        decoration: BoxDecoration(
          color: const Color(0xD9141414),
          borderRadius: BorderRadius.circular(40 * scale),
          border: Border.all(color: const Color(0x80FF9A3C), width: 2 * scale),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16 * scale,
              height: 16 * scale,
              decoration: const BoxDecoration(color: Color(0xFFFF9A3C), shape: BoxShape.circle),
            ),
            SizedBox(width: 14 * scale),
            Text(
              'Data paused \u00B7 reconnecting',
              style: TextStyle(color: Colors.white, fontSize: 30 * scale, fontWeight: FontWeight.w600, height: 1.0),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings over the whole screen, with the comma's address and a way to change it; from the
/// connecting screen when there is no menu column to open it as a page
Future<void> openSettingsMenu(
  BuildContext context,
  AppSettings settings, {
  UIState? uiState,
  Future<String?> Function()? loadManualHost,
  Future<void> Function(String? host)? onSetManualHost,
  String? Function()? currentHost,
}) async {
  final manualHost = await loadManualHost?.call();
  if (!context.mounted) return;
  await showSettingsDialog(
    context,
    settings,
    uiState: uiState,
    host: currentHost?.call(),
    hostIsManual: manualHost != null,
    onChangeHost: onSetManualHost == null
        ? null
        : () => askForDeviceIp(context, loadManualHost: loadManualHost, onSetManualHost: onSetManualHost),
    build: opviewBuild,
  );
}

/// ask for the device IP; empty clears it and goes back to auto-discovery
Future<void> askForDeviceIp(
  BuildContext context, {
  Future<String?> Function()? loadManualHost,
  required Future<void> Function(String? host) onSetManualHost,
}) async {
  final current = await loadManualHost?.call() ?? '';
  if (!context.mounted) return;
  final controller = TextEditingController(text: current);
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
      title: const Text('Device IP'),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(hintText: 'e.g. 192.168.1.50 (empty = auto)'),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(controller.text), child: const Text('Save')),
      ],
    ),
  );
  controller.dispose();
  if (result != null) await onSetManualHost(result);
}

/// the connection log while connecting: left-aligned lines in a panel, and a button that copies them all
class ConnectionLog extends StatefulWidget {
  final List<String> lines;
  final double fontSize;

  /// a short area: fewer lines, no caption (all of them are still copied)
  final bool compact;

  const ConnectionLog({super.key, required this.lines, required this.fontSize, this.compact = false});

  @override
  State<ConnectionLog> createState() => _ConnectionLogState();
}

class _ConnectionLogState extends State<ConnectionLog> {
  var _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.lines.join('\n')));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    final line = TextStyle(color: Rv.text2, fontSize: widget.fontSize, fontFamily: 'monospace', height: 1.3);
    // 44 pt to tap; a tick for a moment once copied
    final copy = IconButton(
      key: const ValueKey('connectionLogCopy'),
      style: IconButton.styleFrom(minimumSize: Size.square(Rv.touch * k), fixedSize: Size.square(Rv.touch * k)),
      tooltip: 'Copy the log',
      onPressed: _copy,
      icon:
          Icon(_copied ? Icons.check_rounded : Icons.copy_rounded, size: Rv.iconSmall * k, color: _copied ? Rv.accent : Rv.text2),
    );
    // a fixed box of the newest lines, at its bottom; older ones go off its top (Copy still has them all).
    // A list that can't scroll: nothing scrolls inside a card
    final rows = widget.compact ? 3 : 4;
    final linesBox = SizedBox(
      height: rows * (widget.fontSize * 1.3 + Rv.s2 * k),
      child: widget.lines.isEmpty
          ? Align(alignment: Alignment.bottomLeft, child: Text('Looking for the comma…', style: line.copyWith(color: Rv.text3)))
          // the top line fades out rather than being sliced
          : ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [Colors.transparent, Colors.white],
                stops: [0, 1 / rows],
              ).createShader(r),
              child: ListView(
                reverse: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final l in widget.lines.reversed)
                    Padding(padding: EdgeInsets.only(bottom: Rv.s2 * k), child: Text(l, style: line)),
                ],
              ),
            ),
    );
    return Container(
      key: const ValueKey('connectionLog'),
      decoration: Rv.cardBox(k),
      padding: widget.compact
          ? EdgeInsets.fromLTRB(Rv.s12 * k, Rv.s8 * k, 0, Rv.s8 * k)
          : EdgeInsets.fromLTRB(Rv.cardPad * k, 0, Rv.s4 * k, Rv.cardPad * k),
      child: widget.compact
          // a short area: no caption row, the copy button beside the lines
          ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: linesBox),
              copy,
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: Rv.touch * k + Rv.s4 * k,
                child: Row(children: [
                  Expanded(child: Text('CONNECTION LOG', style: Rv.label.copyWith(fontSize: 11 * k))),
                  copy,
                ]),
              ),
              Padding(
                padding: EdgeInsets.only(right: Rv.cardPad * k - Rv.s4 * k),
                child: linesBox,
              ),
            ]),
    );
  }
}
