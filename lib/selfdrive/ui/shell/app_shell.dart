// the app's one screen: the menu column on the left, the camera view (augmented road
// view) in the middle, and the status bar along the bottom under it. On a screen taller than
// it is wide (a phone held upright) the menu is a row along the bottom instead
//
// sized in Rv tokens times Rv.scale (k), one scale from the screen's size; the camera overlays keep their own

import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:opview/app.dart' show riviewThemeFor;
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

/// the menu's and status bar's colour, also behind the notch and home bar
const shellBarColor = Rv.bg;

/// a phone's room at the top, under the safe area, either way up: web/index.html's #edgeTop paints it in the bars'
/// colour (as tall as the safe area plus this), so iOS 26 doesn't blur the app's top row
const phoneTopRoom = Rv.s24;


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

  /// the Road screen's pages; made anew with them (turning the phone or a Rivian changes which there are), on the
  /// page shown last (roadPage)
  PageController _pager = PageController();
  (bool, bool)? _pagerFor;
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
    // a Rivian (opviewParams): the Road screen gets its TRUCK page too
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
    final k = RvScale.forScreen(screen);
    final rightGap = max(0.0, Rv.edge * k - MediaQuery.paddingOf(context).right);
    return RvScale(scale: k, child: Theme(data: riviewThemeFor(k), child: Scaffold(
      backgroundColor: shellBarColor,
      // the keyboard covers the bottom of the screen rather than shrinking it: the app is sized
      // to the screen (Rv.scale), so a shorter body would draw everything smaller. Navigate's
      // search makes room above the keyboard itself
      resizeToAvoidBottomInset: false,
      // clear of notches and the Dynamic Island. The bottom edge is each layout's own: upright the menu row runs under the
      // home bar; sideways a page that scrolls runs to the screen's edge (so it reads as scrolling) and keeps its last
      // row clear of the home bar itself, the others stop above it
      body: SafeArea(bottom: false, child: LayoutBuilder(builder: (context, constraints) {
        final phone = isPhoneScreen(screen);
        final upright = constraints.maxHeight > constraints.maxWidth;
        final cameraTappable = _page == null && uiState.isConnected;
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
            active: active,
            roadView: _page == null,
            record: recordBadge(r),
            showExit: !phone,
            width: Rv.rail,
            phone: phone,
            horizontal: upright,
            // the full home-bar inset: the rail decides how its bar sits on it
            bottomInset: homeBar,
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
        // sideways: the status bar under the camera. On the Road screen it is under the pages, the dots centred in it
        final barOnPage = !upright && _page == null && statusShown && !videoOnly;
        Widget? bar() => statusShown && !upright && (!phone || _page == null)
            ? StatusBar(
                uiState: uiState,
                clockMode: settings.clockMode,
                // on the Road pages the dots sit at the bar's centre: a slot of their own, so they cover no figure
                centreGap: barOnPage ? (pageDotsWidth(_shown(upright).length) + 2 * Rv.s8) * k : 0,
              )
            : null;
        // the room the bar takes under the driving and Details pages: one bar over both (_roadPages)
        Widget withBar(Widget page) => barOnPage ? Padding(padding: EdgeInsets.only(bottom: Rv.statusBar * k), child: page) : page;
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
                      // what DRIVE keeps under its camera: the status bar
                      barHeight: barOnPage ? Rv.statusBar * k : null,
                      bar: barOnPage ? bar() : null,
                      phone: phone,
                      single: videoOnly,
                      k: k,
                      // sideways: the cards with the camera in a small window, the same video as the driving page's
                      details: withBar(AugmentedRoadView(
                              uiState: uiState,
                              videoRenderer: widget.videoRenderer,
                              settings: settings,
                              details: true,
                              phone: phone,
                              onOpenSettings: _openSettings,
                              mapTiles: widget.mapTiles,
                            )),
                      drive: upright
                          // upright, in iOS points: the camera, the comma's figures as tiles, then Details' four
                          // condensed cards: all on one page, which never scrolls
                          ? Padding(
                              padding: EdgeInsets.symmetric(horizontal: Rv.edge * k),
                              child: LayoutBuilder(builder: (context, c) {
                                final w = c.maxWidth;
                                final gaps = 4 - (statusShown ? 0 : 1);
                                // what the camera can't have: the tiles and four card rows; on a short phone (an iPhone SE)
                                // 44 pt tiles and 40 pt card rows, which aren't buttons, before the camera crops (tile and
                                // row in pixels, k applied)
                                double fixedFor(double tile, double row) =>
                                    (statusShown ? 2 * tile + Rv.s8 * k : 0) + 4 * row + 3 * detailsCompactGap * k;
                                final short = c.maxHeight - fixedFor(Rv.circle * k, Rv.touch * k) - gaps * Rv.s4 * k < w / 2;
                                final tileHeight = (short ? Rv.touch : Rv.circle) * k;
                                final free = c.maxHeight - fixedFor(tileHeight, (short ? Rv.s40 : Rv.touch) * k);
                                // roomy where it fits, tighter on a short phone before the camera crops
                                final gap = (free - gaps * Rv.gap * k >= w * 9 / 16
                                        ? Rv.gap
                                        : (free - gaps * Rv.s8 * k >= w / 2 ? Rv.s8 : Rv.s4)) *
                                    k;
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
                                  if (statusShown) ...[
                                    SizedBox(
                                      height: 2 * tileHeight + Rv.s8 * k,
                                      child: Align(
                                          alignment: Alignment.topCenter,
                                          child: StatusGrid(uiState: uiState, clockMode: settings.clockMode, tileHeight: tileHeight)),
                                    ),
                                    SizedBox(height: gap),
                                  ],
                                  Expanded(child: DetailsView(uiState: uiState)),
                                  SizedBox(height: gap),
                                ]);
                              }),
                            )
                          : withBar(road),
                    ),
                  ),
                  if (_page == ShellPage.gallery && r != null) GalleryView(recorder: r, playback: widget.playback),
                  if (_page == ShellPage.navigate && widget.sendNavDestination != null)
                    NavigateView(
                      uiState: uiState,
                      settings: settings,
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
              // upright the tiles are under the camera, and pages get the whole height. Sideways off the Road screen, the
              // bar under the page; a phone shows it under Road only (Navigate, Settings and Gallery want the room)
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
                      _header(k),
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
    )));
  }

  /// which Road pages there are, as roadPage counts them: the driving view (0), Details sideways (1; upright its cards are
  /// under the camera) and a Rivian's TRUCK (2)
  List<int> _shown(bool upright) => [0, if (!upright) 1, if (_rivian) 2];

  /// the Road screen: swiped between the driving view, Details (sideways) and, on a Rivian, the TRUCK page (Rivian's data
  /// about the vehicle), dots under them saying which, as on the Rivian's own screen. All are kept, so the video never
  /// restarts. [single] (the camera alone), or upright another car: the driving view only
  Widget _roadPages(
      {required bool upright,
      required bool phone,
      required bool single,
      required Widget drive,
      required Widget details,
      required double k,
      double? barHeight,
      Widget? bar}) {
    final shown = _shown(upright);
    if (single || shown.length == 1) {
      _pagerFor = null;
      return drive;
    }
    // other pages than last time: a new pager, on the page shown last (Details upright is the driving view)
    if (_pagerFor != (upright, _rivian)) {
      final old = _pager;
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      _pager = PageController(initialPage: max(0, shown.indexOf(roadPage.value)));
      _pagerFor = (upright, _rivian);
    }
    final truck = ThrottledByVersion(
      state: uiState,
      builder: (_) => upright
          ? TruckView(uiState: uiState, phone: true) // its own Rv.edge inset, as every page
          : TruckView(uiState: uiState, phone: phone, reserve: barHeight ?? 0),
    );
    final pageGap = upright ? 0.0 : 2 * Rv.edge * k;
    // the dots float over the pages' bottom and slide away when not in use: the pages get the whole height
    return Stack(children: [
      // sideways each page is a gap wider than the screen, its content the screen's width: at rest a page fills the
      // space, and while swiping the two are as far apart as upright's (each page's own Rv.edge either side). The gap
      // is past each page's right edge, out of view
      Positioned.fill(
        child: LayoutBuilder(
          builder: (context, c) => ClipRect(
            // a new pager starts its pages afresh (the camera itself is kept: _roadKey)
            key: ValueKey(_pagerFor),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: c.maxWidth + pageGap,
              maxWidth: c.maxWidth + pageGap,
              child: PageView(
                key: const ValueKey('roadPages'),
                controller: _pager,
                onPageChanged: (i) => setState(() => roadPage.value = shown[i]),
                children: [
                  for (final page in [drive, if (!upright) details, if (_rivian) truck])
                    KeepPage(child: Padding(padding: EdgeInsets.only(right: pageGap), child: page)),
                ],
              ),
            ),
          ),
        ),
      ),
      // sideways, one status bar under the driving and Details pages: it stays while they swipe, and goes with Details to
      // TRUCK. It has nothing to tap, so a swipe on it moves the pages under it
      if (bar != null)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, c) => AnimatedBuilder(
                animation: _pager,
                builder: (context, child) {
                  // page, not haveDimensions: a rebuilt scroll position (the web build makes them anew mid-swipe) has
                  // the old one's offset but haveDimensions false, and the bar snapped back onto TRUCK. Null only
                  // before the first layout
                  final page = (_pager.positions.length == 1 ? _pager.page : null) ?? _pager.initialPage.toDouble();
                  return Transform.translate(offset: Offset(-(page - 1).clamp(0.0, 1.0) * (c.maxWidth + pageGap), 0), child: child);
                },
                child: bar,
              ),
            ),
          ),
        ),
      Positioned(
        left: 0,
        right: 0,
        // upright 8 pt over the menu; sideways centred in the status bar's slot, on a phone and a head unit
        bottom: barHeight == null ? Rv.s8 * k : (barHeight - Rv.touch * k) / 2,
        child: Center(child: _dots(upright, stay: barHeight != null)),
      ),
    ]);
  }

  /// which of the Road screen's pages shows; any swipe brings the pill back
  /// [stay]: in the status bar's slot (sideways), always shown
  Widget _dots(bool upright, {bool stay = false}) => PageDots(
        stay: stay,
        count: _shown(upright).length,
        current: max(0, _shown(upright).indexOf(roadPage.value)),
        labels: [for (final p in _shown(upright)) const ['Driving view', 'Details', 'Vehicle'][p]],
        swiped: _pager,
        onTap: (i) => _pager.animateToPage(i, duration: const Duration(milliseconds: 300), curve: Rv.curve),
      );

  /// upright, across the top: the logo and name, and whether the comma is connected (a pill)
  // [k]: the shell's scale (this State's context is above its RvScale)
  Widget _header(double k) {
    final connected = uiState.isConnected;
    final color = connected ? Rv.accent : Rv.orange;
    return Container(
      key: const ValueKey('phoneHeader'),
      color: shellBarColor,
      // on the screen's edge, so the logo lines up with the camera and the cards; phoneTopRoom over it (unscaled: it
      // matches web/index.html's #edgeTop)
      padding: EdgeInsets.fromLTRB(Rv.edge * k, phoneTopRoom, Rv.edge * k, Rv.s8 * k),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(Rv.s8 * k),
          child: Image.asset('assets/icons/riview_logo.png',
              key: const ValueKey('headerLogo'), width: Rv.chip * k, height: Rv.chip * k, filterQuality: FilterQuality.medium),
        ),
        SizedBox(width: Rv.s12 * k),
        Text('RiView', style: Rv.title.copyWith(fontSize: Rv.title.fontSize! * k)),
        const Spacer(),
        Container(
          key: const ValueKey('connectionPill'),
          height: Rv.chip * k,
          padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(Rv.rPill)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: Rv.s8 * k, height: Rv.s8 * k, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            SizedBox(width: Rv.s8 * k),
            Text(connected ? 'Connected' : 'Connecting…',
                style: Rv.chipText.copyWith(color: color, fontSize: Rv.chipText.fontSize! * k)),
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
  // the shell's scale: a dialog sits above the shell's RvScale (its Theme is carried over by showDialog)
  final k = Rv.scale(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
      key: const ValueKey('recordExplainer'),
      title: Row(children: [
        Icon(Icons.radio_button_checked, color: const Color(0xFFFF4D4D), size: Rv.icon * k),
        SizedBox(width: Rv.s12 * k),
        const Flexible(child: Text("Record what's on screen")),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('RiView records the camera view with everything drawn on it: path, speed, torque bar and '
            'alerts, plus the status bar.'),
        SizedBox(height: Rv.s12 * k),
        Text('$keep Clips stop at 5 minutes.'),
        SizedBox(height: Rv.s12 * k),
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
