// the app's one screen: the menu column on the left, the camera view (augmented road
// view) in the middle, and the status bar along the bottom under it. On a screen taller than
// it is wide (a phone held upright) the menu is a row along the bottom instead
//
// laid out from the redesign mockup, a 1920x1000 screen; `unit` scales its pixels

import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/selfdrive/ui/gallery/clip_playback.dart';
import 'package:opview/selfdrive/ui/gallery/gallery_view.dart';
import 'package:opview/selfdrive/ui/navigate/navigate_view.dart';
import 'package:opview/selfdrive/ui/details/details_view.dart';
import 'package:opview/selfdrive/ui/details/truck_view.dart' show TruckView;
import 'package:opview/selfdrive/ui/onroad/throttled.dart';
import 'package:opview/selfdrive/ui/shell/page_dots.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/settings/settings_page.dart';
import 'package:opview/selfdrive/ui/shell/menu_rail.dart';
import 'package:opview/selfdrive/ui/shell/status_bar.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/shared_place.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'package:opview/services/updater.dart';
import 'package:opview/services/web_insets.dart';

const shellRefWidth = 1920.0;
const shellRefHeight = 1000.0;

/// upright, this many mockup pixels span the width: big enough to read and tap on a phone
const shellPortraitRefWidth = 640.0;

/// the menu's and status bar's colour, also behind the notch and home bar
const shellBarColor = Rv.bg;

/// a phone's room at the top, under the safe area, either way up: web/index.html's #edgeTop paints it in the bars'
/// colour (as tall as the safe area plus this), so iOS 26 doesn't blur the app's top row
const phoneTopRoom = Rv.s24;


/// mockup pixel size on a screen of [size]
double shellUnit(Size size) =>
    size.height > size.width ? size.width / shellPortraitRefWidth : min(size.width / shellRefWidth, size.height / shellRefHeight);

/// a phone's menu column is narrower: beside the Dynamic Island's margin, the full width is too much
/// (70 pt: room for an 11 pt "last 1:00" under Record)
const phoneRailWidth = 140.0;

/// the upright tab bar's scale: the rail's 46 px icons become iOS's 26 pt
const phoneTabUnit = 26 / 46;

/// the smallest mockup pixel a phone gets: menu entries stay at least 44 points tall when it is turned sideways
const phoneMinUnit = 0.5;

/// a phone, either way up: it may turn upright, and has no Exit. On the web the browser saying
/// iPhone or Android phone settles it; otherwise screen size (logical pixels): a foldable's inner
/// screen (iPhone Duo 669x951, Galaxy Z Fold 8 about 704x933) is nearly square, while head units
/// are wide (944x555 the smallest, 1.7 to 1) and they, the EVPlay and tablets stay landscape
bool isPhoneScreen(Size size) =>
    isPhoneUserAgent() ||
    (size.longestSide < 1024 && (size.shortestSide < 500 || size.longestSide < 1.5 * size.shortestSide));

/// upright, the driving view is this shape (the camera is cropped at the sides, as when wide)
const portraitRoadAspect = 4 / 3;


class AppShell extends StatefulWidget {
  final UIState uiState;
  final AppSettings settings;
  final RTCVideoRenderer? videoRenderer;
  final Future<String?> Function()? loadManualHost;
  final Future<void> Function(String? host)? onSetManualHost;
  final String? Function()? currentHost;

  /// Record and the Gallery; without it (tests of other parts) Record says it is unavailable
  final Recorder? recorder;

  /// plays a clip in the Gallery; replaceable in tests
  final ClipPlaybackFactory playback;

  /// Navigate: sends a destination to the comma (ConnectionManager.sendNavDestination);
  /// without it Navigate says it is unavailable
  final SendDestination? sendNavDestination;

  /// Navigate's search; Mapbox unless replaced (tests)
  final PlaceSearch? placeSearch;

  /// Navigate's map tiles (off in tests)
  final bool mapTiles;

  /// leaves the app; replaceable in tests
  final VoidCallback? onExit;

  /// Settings' Reconnect (ConnectionManager.reconnect)
  final VoidCallback? onReconnect;

  /// Settings' updates; the app's own unless replaced (tests)
  final Updater? updater;

  /// places shared from Google Maps (Share › RiView): each opens Navigate with it
  final SharedPlaces? sharedPlaces;

  /// reads a share; replaceable in tests (Google's links and Mapbox otherwise)
  final SharedPlaceResolver? resolveShared;

  const AppShell({
    super.key,
    required this.uiState,
    required this.settings,
    this.videoRenderer,
    this.loadManualHost,
    this.onSetManualHost,
    this.currentHost,
    this.recorder,
    this.playback = videoPlayerPlayback,
    this.sendNavDestination,
    this.placeSearch,
    this.mapTiles = true,
    this.onExit,
    this.onReconnect,
    this.updater,
    this.sharedPlaces,
    this.resolveShared,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

/// what Record shows on the rail now
RecordBadge? recordBadge(Recorder? r) {
  if (r == null) return null;
  if (r.recording) return RecordingBadge(r.clipLength, maxClipLength, paused: r.paused);
  if (r.showsSaved) return SavedBadge(r.savedLength ?? Duration.zero);
  if (r.state == RecordState.buffering) return BufferBadge(r.buffer);
  return null;
}

/// what is open over the camera area, if anything
enum ShellPage { gallery, navigate, settings }

/// how the paused clip names [page] (ScreenCapture's "Recording paused" card)
String shellPageLabel(ShellPage page) => switch (page) {
      ShellPage.gallery => 'Gallery',
      ShellPage.navigate => 'Navigate',
      ShellPage.settings => 'Settings',
    };

class _AppShellState extends State<AppShell> {
  ShellPage? _page;
  bool _hostIsManual = false;
  SettingsCategory _settingsAt = SettingsCategory.drivingView;

  // the latest share for Navigate, until it takes it; the count tells one share from the next
  String? _shareText;
  int _shareId = 0;
  bool _wasConnected = false;
  late bool _rivian = uiState.brand == 'rivian';

  /// the Road screen's pages, on a Rivian; the TRUCK page is kept while the app runs
  late final _pager = PageController(initialPage: detailsTruckPage.value ? 1 : 0);
  bool _explaining = false;

  // the camera alone, without the menu and status bar: a tap on the driving view
  bool _videoOnly = false;

  // the camera area and status bar: what Record captures; kept across turning the phone
  final _captureKey = GlobalKey();

  // the driving view keeps its state (and video) across layout changes
  final _roadKey = GlobalKey();

  UIState get uiState => widget.uiState;
  AppSettings get settings => widget.settings;
  Recorder? get recorder => widget.recorder;

  @override
  void initState() {
    super.initState();
    uiState.addListener(_onUiState);
    _onUiState();  // already connected
    widget.sharedPlaces?.addListener(_onShared);
    // one that arrived before this screen was built (starting up, or in picture-in-picture)
    WidgetsBinding.instance.addPostFrameCallback((_) => _onShared());
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uiState != uiState) {
      oldWidget.uiState.removeListener(_onUiState);
      uiState.addListener(_onUiState);
    }
    if (oldWidget.sharedPlaces != widget.sharedPlaces) {
      oldWidget.sharedPlaces?.removeListener(_onShared);
      widget.sharedPlaces?.addListener(_onShared);
    }
  }

  @override
  void dispose() {
    _pager.dispose();
    uiState.removeListener(_onUiState);
    widget.sharedPlaces?.removeListener(_onShared);
    super.dispose();
  }

  // connected: start keeping the buffer (the first time ever, after the explainer)
  void _onUiState() {
    // a Rivian (opviewParams): the Road screen gets its TRUCK page
    final rivian = uiState.brand == 'rivian';
    if (rivian != _rivian) setState(() => _rivian = rivian);
    final connected = uiState.isConnected;
    if (connected && !_wasConnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startBuffer());
    }
    _wasConnected = connected;
  }

  /// a place shared from Google Maps: Navigate opens and takes it
  void _onShared() {
    if (!mounted) return;
    final text = widget.sharedPlaces?.take();
    if (text == null) return;
    if (widget.sendNavDestination == null) {
      _note('Navigate is not available');
      return;
    }
    setState(() {
      _shareText = text;
      _shareId++;
    });
    _show(ShellPage.navigate);
  }

  Future<void> _startBuffer() async {
    final r = recorder;
    if (r == null || !mounted || settings.recordBufferSeconds == 0 || r.declined) return;
    // the explainer is about Android's screen-recording prompt; the camera stream has none
    if (settings.recordMethod == RecordMethod.screen && !await _explained()) {
      r.declined = true;
      return;
    }
    await r.startBuffer();
  }

  /// the explainer before Android's own prompt, once; false for Not now
  Future<bool> _explained() async {
    if (settings.recordExplained) return true;
    if (_explaining || !mounted) return false;
    _explaining = true;
    final ok = await showRecordExplainer(context, bufferSeconds: settings.recordBufferSeconds);
    _explaining = false;
    if (ok) await settings.setRecordExplained(true);
    return ok;
  }

  Future<void> _record() async {
    final r = recorder;
    if (r == null) {
      _note('Recording is not available');
      return;
    }
    _show(null);  // Record shows the camera, which is what it records
    if (!r.recording && settings.recordMethod == RecordMethod.screen && !await _explained()) return;
    await r.toggle();
    final error = r.lastError;
    if (error != null && mounted) {
      r.lastError = null;
      _note(error);
    }
  }

  /// opens [page] over the camera area (one at a time), or closes it with null; a clip being
  /// recorded meanwhile shows the last camera frame with "Recording paused"
  void _show(ShellPage? page) {
    if (page == _page) return;
    setState(() => _page = page);
    recorder?.setCoveredBy(page == null ? null : shellPageLabel(page));
  }

  void _toggle(ShellPage page) => _show(_page == page ? null : page);

  Future<void> _openSettings({SettingsCategory at = SettingsCategory.drivingView}) async {
    _settingsAt = at;
    // whether the comma's address was typed in, for the Comma device page
    final manual = await widget.loadManualHost?.call();
    if (!mounted) return;
    _hostIsManual = manual != null;
    _show(ShellPage.settings);
  }

  Future<void> _changeHost() async {
    final set = widget.onSetManualHost;
    if (set == null) return;
    await askForDeviceIp(context, loadManualHost: widget.loadManualHost, onSetManualHost: set);
    final manual = await widget.loadManualHost?.call();
    if (mounted) setState(() => _hostIsManual = manual != null);
  }

  void _note(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final r = recorder;
    // the rail's Record note and the Gallery follow the recorder
    return r == null ? _screen(context) : ListenableBuilder(listenable: r, builder: (context, _) => _screen(context));
  }

  Widget _screen(BuildContext context) {
    final r = recorder;
    final screen = MediaQuery.sizeOf(context);
    // upright the menu row runs under the home bar, its colour filling it
    final homeBar = screen.height > screen.width ? MediaQuery.paddingOf(context).bottom : 0.0;
    // sideways, the screen's right edge: a notch's inset, else a 16 pt margin (a foldable has none)
    final rightGap = max(0.0, Rv.edge - MediaQuery.paddingOf(context).right);
    final k = RvScale.forScreen(screen, phone: isPhoneScreen(screen));
    return RvScale(scale: k, child: Scaffold(
      backgroundColor: shellBarColor,
      // the keyboard covers the bottom of the screen rather than shrinking it: the app is sized
      // to the screen (shellUnit), so a shorter body would draw everything smaller. Navigate's
      // search makes room above the keyboard itself
      resizeToAvoidBottomInset: false,
      // clear of notches and the Dynamic Island. The bottom edge is each layout's own: upright the menu row runs under the
      // home bar; sideways a page that scrolls runs to the screen's edge (so it reads as scrolling) and keeps its last
      // row clear of the home bar itself, the others stop above it
      body: SafeArea(bottom: false, child: LayoutBuilder(builder: (context, constraints) {
        final phone = isPhoneScreen(screen);
        final unit = phone ? max(shellUnit(constraints.biggest), phoneMinUnit) : shellUnit(constraints.biggest);
        final upright = constraints.maxHeight > constraints.maxWidth;
        // upright, Details shows under the camera; sideways it takes the camera's place
        final cameraTappable = _page == null && (upright || !settings.detailsOpen) && uiState.isConnected;
        final videoOnly = _videoOnly && cameraTappable;
        // what Record captures: the camera area and status bar, wherever they are on the screen
        if (r != null) {
          final dpr = MediaQuery.of(context).devicePixelRatio;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final box = _captureKey.currentContext?.findRenderObject() as RenderBox?;
            if (box == null || !box.hasSize) return;
            final at = box.localToGlobal(Offset.zero);
            r.setCrop(Rect.fromLTWH(at.dx * dpr, at.dy * dpr, box.size.width * dpr, box.size.height * dpr));
          });
        }
        final active = switch (_page) {
          ShellPage.navigate => MenuItem.navigate,
          ShellPage.gallery => MenuItem.gallery,
          ShellPage.settings => MenuItem.settings,
          null => null,
        };
        final menu = MenuRail(
            // upright, an iOS tab bar's proportions: 26 pt icons, 11 pt labels
            unit: upright ? phoneTabUnit : unit,
            active: active,
            roadView: _page == null,
            record: recordBadge(r),
            showExit: !phone,
            width: phone ? phoneRailWidth : menuRailWidth,
            itemGap: phone && !upright ? 8 : null,
            phone: phone,
            horizontal: upright,
            // a little under the home bar's inset: the tabs sat high above it
            bottomInset: max(0.0, homeBar - 20),
            onSelect: (item) => _onMenu(context, item));
        final statusShown = settings.shows(DriveSection.statusBar) && !videoOnly;
        final camera = AugmentedRoadView(
          key: _roadKey,
          uiState: uiState,
          videoRenderer: widget.videoRenderer,
          loadManualHost: widget.loadManualHost,
          onSetManualHost: widget.onSetManualHost,
          currentHost: widget.currentHost,
          settings: settings,
          details: settings.detailsOpen && !upright,
          phone: phone,
          onOpenSettings: _openSettings,
          mapTiles: widget.mapTiles,
        );
        // a tap on the camera (connected): the camera alone, and back
        final road = GestureDetector(
          key: const ValueKey('roadArea'),
          behavior: HitTestBehavior.opaque,
          onTap: cameraTappable ? () => setState(() => _videoOnly = !_videoOnly) : null,
          child: camera,
        );
        void toggleDetails() => settings.setDetailsOpen(!settings.detailsOpen);
        // green exactly while the Details panels are on screen: sideways, the connecting screen covers them
        final detailsLive = settings.detailsOpen && _page == null && !videoOnly && (upright || uiState.isConnected) && !(_rivian && detailsTruckPage.value);
        // sideways: the status bar (or, hidden, Details alone) under the camera. On a Rivian's Road screen it is part of
        // the driving page and swipes with it, as the tiles do upright
        final barOnPage = !upright && _page == null && _rivian && !videoOnly;
        Widget? bar() {
          if (statusShown && !upright && (!phone || _page == null || _page == ShellPage.navigate)) {
            return StatusBar(
              uiState: uiState,
              clockMode: settings.clockMode,
              unit: unit,
              onDetails: _page == null ? toggleDetails : null,
              detailsOn: detailsLive,
              phone: phone,
            );
          }
          // the status bar hidden: Details keeps its place on the Road screen
          if (!upright && _page == null && !videoOnly) {
            return Container(
              color: shellBarColor,
              padding: EdgeInsets.symmetric(horizontal: Rv.s8 * k, vertical: Rv.s4 * k),
              alignment: Alignment.centerLeft,
              child: DetailsButton(on: detailsLive, onTap: toggleDetails, unit: unit, phone: phone),
            );
          }
          return null;
        }
        final main = KeyedSubtree(
          key: _captureKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                // pages get the camera's rounded corners
                child: LayoutBuilder(
                  builder: (context, area) => ClipRRect(
                    borderRadius: BorderRadius.circular(Rv.rCard * Rv.scale(context)),
                    child: Stack(fit: StackFit.expand, children: [
                  // kept while a page is open, so the video does not restart
                  Offstage(
                    offstage: _page != null,
                    child: _roadPages(
                      upright: upright,
                      barHeight: barOnPage && statusShown ? (w) => statusBarHeightFor(w, unit, phone: phone) : null,
                      phone: phone,
                      single: !_rivian || videoOnly,
                      drive: upright
                          // upright, in iOS points: the camera, the comma's figures as tiles, the Details row, then
                          // Details' four condensed cards. Nothing above the cards moves when Details opens, and the
                          // page with the video never scrolls
                          ? Padding(
                              padding: const EdgeInsets.symmetric(horizontal: Rv.edge),
                              child: LayoutBuilder(builder: (context, c) {
                                final w = c.maxWidth;
                                // what the camera can't have: the tiles, the Details row (a field's height) and four 44 pt card rows
                                final gaps = (_rivian ? 4 : 5) - (statusShown ? 0 : 1); // a Rivian's dots strip is the room above the menu
                                // what the camera can't have: the tiles, the Details row and four card rows; on a short phone
                                // (an iPhone SE) 44 pt tiles and 40 pt card rows, which aren't buttons, before the camera crops
                                double fixedFor(double tile, double row) =>
                                    (statusShown ? 2 * tile + Rv.s8 : 0) + Rv.touch + 4 * row + 3 * detailsCompactGap;
                                final short = c.maxHeight - fixedFor(52, Rv.touch) - gaps * Rv.s4 < w / 2;
                                final tileHeight = short ? Rv.touch : 52.0;
                                final free = c.maxHeight - fixedFor(tileHeight, short ? 40 : Rv.touch);
                                // roomy where it fits, tighter on a short phone before the camera crops
                                final gap = free - gaps * Rv.gap >= w * 9 / 16 ? Rv.gap : (free - gaps * Rv.s8 >= w / 2 ? Rv.s8 : Rv.s4);
                                // 16:9, cropped as far as 2:1 on a short phone; an iPhone SE with a Rivian's dots crops past it
                                final cameraHeight =
                                    videoOnly ? min(c.maxHeight, w / portraitRoadAspect) : (free - gaps * gap).clamp(0.0, w * 9 / 16);
                                final cameraBox = ClipRRect(
                                  borderRadius: BorderRadius.circular(Rv.rCard * Rv.scale(context)),
                                  child: SizedBox(height: cameraHeight, child: road),
                                );
                                if (videoOnly) {
                                  return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [cameraBox]);
                                }
                                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  SizedBox(height: gap),
                                  cameraBox,
                                  SizedBox(height: gap),
                                  // the tiles stay with Details open: its cards go under them
                                  if (statusShown) ...[
                                    SizedBox(
                                      height: 2 * tileHeight + Rv.s8,
                                      child: Align(
                                          alignment: Alignment.topCenter,
                                          child: StatusGrid(uiState: uiState, clockMode: settings.clockMode, tileHeight: tileHeight)),
                                    ),
                                    SizedBox(height: gap),
                                  ],
                                  DetailsRow(on: detailsLive, onTap: toggleDetails),
                                  SizedBox(height: gap),
                                  Expanded(child: settings.detailsOpen ? DetailsView(uiState: uiState) : const SizedBox.shrink()),
                                  if (!_rivian) SizedBox(height: gap),
                                ]);
                              }),
                            )
                          : barOnPage
                              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: road), if (bar() case final b?) b])
                              : road,
                    ),
                  ),
                  if (_page == ShellPage.gallery && r != null) GalleryView(recorder: r, unit: unit, playback: widget.playback),
                  if (_page == ShellPage.navigate && widget.sendNavDestination != null)
                    NavigateView(
                      uiState: uiState,
                      settings: settings,
                      unit: unit,
                      send: widget.sendNavDestination!,
                      onClose: () => _show(null),
                      search: widget.placeSearch,
                      tiles: widget.mapTiles,
                      onAddKey: () => _openSettings(at: SettingsCategory.navigation),
                      sharedText: _shareText,
                      sharedId: _shareId,
                      onSharedTaken: () => _shareText = null,
                      resolveShared: widget.resolveShared,
                    ),
                  if (_page == ShellPage.settings)
                    SettingsPage(
                      key: ValueKey(_settingsAt),
                      initial: _settingsAt,
                      settings: settings,
                      uiState: uiState,
                      unit: unit,
                      updater: widget.updater ?? appUpdater,
                      recorder: r,
                      host: widget.currentHost?.call(),
                      hostIsManual: _hostIsManual,
                      onChangeHost: widget.onSetManualHost == null ? null : _changeHost,
                      onReconnect: widget.onReconnect,
                      build: opviewBuild,
                      onDone: () => _show(null),
                    ),
                    ]),
                  ),
                ),
              ),
              // upright it is under the camera, and pages get the whole height. Sideways, the
              // Details switch is first on the left, on the Road screen only: its one place, on
              // every screen size. A phone shows the bar under Road and Navigate only (Settings
              // and Gallery want the room)
              if (!barOnPage) if (bar() case final b?) b,
            ],
          ),
        );
        final bottom = MediaQuery.paddingOf(context).bottom;
        final scrolls = _page == ShellPage.settings || _page == ShellPage.gallery;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
          child: videoOnly
              ? main
              : upright
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _header(),
                      // the menu row takes the home bar: the pages see no bottom inset
                      Expanded(child: MediaQuery.removePadding(context: context, removeBottom: true, child: main)),
                      menu,
                    ])
                  // a phone sideways: half the upright room at the top, off the screen's edge
                  : Padding(
                      padding: EdgeInsets.only(top: phone ? phoneTopRoom / 2 : 0), // web/index.html's #edgeTop sideways
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        menu,
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: phone ? rightGap : 0, bottom: scrolls ? 0 : bottom),
                            child: MediaQuery.removePadding(context: context, removeBottom: !scrolls, child: main),
                          ),
                        ),
                      ]),
                    ),
        );
      })),
    ));
  }

  /// the Road screen: on a Rivian, swiped between the driving view and the TRUCK page (Rivian's data about the vehicle),
  /// dots under them saying which, as on the Rivian's own screen. Both are kept, so the video never restarts. [single]
  /// (another car, the camera alone): the driving view only
  Widget _roadPages(
      {required bool upright, required bool phone, required bool single, required Widget drive, double Function(double width)? barHeight}) {
    if (single) return drive;
    final truck = ThrottledByVersion(
      state: uiState,
      builder: (_) => upright
          ? Padding(padding: const EdgeInsets.symmetric(horizontal: Rv.edge), child: TruckView(uiState: uiState, phone: true))
          : LayoutBuilder(
              builder: (context, c) => TruckView(uiState: uiState, phone: phone, reserve: barHeight?.call(c.maxWidth) ?? 0),
            ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: PageView(
          key: const ValueKey('roadPages'),
          controller: _pager,
          onPageChanged: (i) => setState(() => detailsTruckPage.value = i == 1),
          children: [KeepPage(child: drive), KeepPage(child: truck)],
        ),
      ),
      PageDots(
        count: 2,
        current: detailsTruckPage.value ? 1 : 0,
        labels: const ['Driving view', 'Vehicle'],
        onTap: (i) => _pager.animateToPage(i, duration: const Duration(milliseconds: 300), curve: Rv.curve),
      ),
    ]);
  }

  /// upright, across the top: the logo and name, and whether the comma is connected (a pill)
  Widget _header() {
    final connected = uiState.isConnected;
    final color = connected ? Rv.accent : Rv.orange;
    return Container(
      key: const ValueKey('phoneHeader'),
      color: shellBarColor,
      // on the screen's edge, so the logo lines up with the camera and the cards; phoneTopRoom over it
      padding: const EdgeInsets.fromLTRB(Rv.edge, phoneTopRoom, Rv.edge, Rv.s8),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(Rv.s8),
          child: Image.asset('assets/icons/riview_logo.png',
              key: const ValueKey('headerLogo'), width: Rv.chip, height: Rv.chip, filterQuality: FilterQuality.medium),
        ),
        const SizedBox(width: Rv.s12),
        const Text('RiView', style: Rv.title),
        const Spacer(),
        Container(
          key: const ValueKey('connectionPill'),
          height: Rv.chip,
          padding: const EdgeInsets.symmetric(horizontal: Rv.s12),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Rv.rPill)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: Rv.s8, height: Rv.s8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: Rv.s8),
            Text(connected ? 'Connected' : 'Connecting…', style: Rv.chipText.copyWith(color: color)),
          ]),
        ),
      ]),
    );
  }

  void _onMenu(BuildContext context, MenuItem item) {
    switch (item) {
      case MenuItem.road:
        // back to the driving view, as it was (plain or Details)
        _show(null);
      case MenuItem.settings:
        if (_page == ShellPage.settings) {
          _show(null);
        } else {
          _openSettings();
        }
      case MenuItem.exit:
        _confirmExit(context);
      case MenuItem.record:
        _record();
      case MenuItem.navigate:
        if (widget.sendNavDestination == null) {
          _note('Navigate is not available');
        } else {
          _toggle(ShellPage.navigate);
        }
      case MenuItem.gallery:
        if (recorder == null) {
          _note('Gallery is not available');
        } else {
          _toggle(ShellPage.gallery);
        }
    }
  }

  Future<void> _confirmExit(BuildContext context) async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
        title: const Text('Exit RiView?'),
        content: const Text('The stream from the comma stops. openpilot keeps driving on the comma as usual.'),
        actions: [
          TextButton(
            key: const ValueKey('exitCancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('exitConfirm'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC92231)),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Exit'),
          ),
        ],
      ),
    );
    if (leave != true) return;
    final exit = widget.onExit;
    if (exit != null) {
      exit();
    } else {
      SystemNavigator.pop();
    }
  }
}

/// before Android's own screen-recording prompt, the first time: what Record does. True for Continue
Future<bool> showRecordExplainer(BuildContext context, {required int bufferSeconds}) async {
  final keep = bufferSeconds == 0
      ? 'It records from the moment you tap Record.'
      : 'It keeps the last ${recordBufferLabel(bufferSeconds).replaceAll('1 min', 'minute').replaceAll('2 min', '2 minutes')} ready, '
          'so tapping Record saves what just happened too.';
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
      key: const ValueKey('recordExplainer'),
      title: const Row(children: [
        Icon(Icons.radio_button_checked, color: Color(0xFFFF4D4D)),
        SizedBox(width: 12),
        Flexible(child: Text("Record what's on screen")),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('RiView records the camera view with everything drawn on it: path, speed, torque bar and '
            'alerts, plus the status bar.'),
        const SizedBox(height: 12),
        Text('$keep Clips stop at 5 minutes.'),
        const SizedBox(height: 12),
        Text(
            kIsWeb
                ? 'iOS asks to record the screen each time recording starts, and stops it if RiView leaves the '
                    'screen or the phone locks. Nothing leaves the phone unless you share it.'
                : 'Android asks once each time RiView starts, and shows its screen-recording icon while '
                    'recording is ready. Nothing leaves this device unless you share it.',
            style: const TextStyle(color: Color(0xFF8C8C8C))),
      ]),
      actions: [
        TextButton(key: const ValueKey('explainerNotNow'), onPressed: () => Navigator.of(context).pop(false), child: const Text('Not now')),
        FilledButton(
            key: const ValueKey('explainerContinue'), onPressed: () => Navigator.of(context).pop(true), child: const Text('Continue')),
      ],
    ),
  );
  return ok == true;
}
