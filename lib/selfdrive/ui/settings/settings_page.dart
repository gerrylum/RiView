// Settings, as a page in the camera area like the Gallery (Gerry 2026-11-05: idea A, mockups
// opview-mici/preview/settings2/S1-S6). Categories down the left, a fixed header with Done:
//   Driving view    a picture of the screen to tap parts on and off, the same as switches, the
//                   speed limit sign
//   Display         brightness, clock, keep the screen on
//   Recording       Keep the last, storage limit, what is stored, delete unstarred clips
//   Navigation      the driver's Mapbox token, the comma's navigation and GPS, Home / Work, recent
//                   places, map style
//   Comma device    the connection, the comma's own settings (read only), camera, reconnect
//   Updates & about in-app updates, version, licences
// Rivian-style list cards (Rv tokens), scaled by Rv.scale on a head unit or tablet; the Driving view picture
// keeps its 820x463 drawing, scaled to the room it gets

import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:opview/selfdrive/ui/navigate/navigate_view.dart' show askPlaceName;
import 'package:opview/selfdrive/ui/shell/menu_rail.dart' show formatRecordingTime;
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/nav/mapbox.dart';
import 'package:opview/services/nav/places.dart';
import 'package:opview/services/nav/shared_place.dart';
import 'package:opview/services/recorder/clip_store.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'package:opview/services/updater.dart';

enum SettingsCategory { drivingView, display, recording, navigation, comma, about }

String settingsCategoryLabel(SettingsCategory c) => switch (c) {
      SettingsCategory.drivingView => 'Driving view',
      SettingsCategory.display => 'Display',
      SettingsCategory.recording => 'Recording',
      SettingsCategory.navigation => 'Navigation',
      SettingsCategory.comma => 'Comma device',
      SettingsCategory.about => 'Updates & about',
    };

IconData _categoryIcon(SettingsCategory c) => switch (c) {
      SettingsCategory.drivingView => Icons.desktop_windows_outlined,
      SettingsCategory.display => Icons.wb_sunny_outlined,
      SettingsCategory.recording => Icons.radio_button_checked,
      SettingsCategory.navigation => Icons.navigation_outlined,
      SettingsCategory.comma => Icons.memory,
      SettingsCategory.about => Icons.info_outline,
    };

/// the Driving view switches, grouped by where they sit on the screen
const drivingViewGroups = <(String, List<DriveSection?>)>[
  // null is the speed limit sign (Settings' speed limit choice, not a section)
  ('TOP', [DriveSection.speed, null, DriveSection.roadName, DriveSection.driver, DriveSection.confidence]),
  ('BOTTOM', [DriveSection.steering, DriveSection.lead, DriveSection.torque, DriveSection.statusBar]),
  ('WHILE NAVIGATING', [DriveSection.turnBanner, DriveSection.miniMap, DriveSection.turnArrows]),
];

const _label = Rv.text3;
const _value = Rv.text2;
const _green = Rv.accent;
const _blue = Rv.blue;
const _amber = Rv.orange;
const _dot = 10.0; // a status dot

// the size of an iPhone's own switch: 51 x 31 pt with a 27 pt knob
const _switchW = 51.0, _switchH = 31.0, _knob = 27.0;

/// the grey line under a category's name in the list
String _categorySub(SettingsCategory c) => switch (c) {
      SettingsCategory.drivingView => 'Screen parts, speed limit sign',
      SettingsCategory.display => 'Brightness, clock, screen on',
      SettingsCategory.recording => 'Keep the last, storage limit, clips',
      SettingsCategory.navigation => 'Mapbox token, places, map style',
      SettingsCategory.comma => 'Connection, camera, reconnect',
      SettingsCategory.about => 'Updates, version, licences',
    };

class SettingsPage extends StatefulWidget {
  final AppSettings settings;
  final UIState uiState;
  final VoidCallback onDone;
  final Recorder? recorder;
  final Updater updater;

  /// the comma's address and whether it was typed in; [onChangeHost] asks for a new one
  final String? host;
  final bool hostIsManual;
  final VoidCallback? onChangeHost;
  final VoidCallback? onReconnect;

  /// tries a Mapbox token before it is saved: null when it works, otherwise why not (a real
  /// request to Mapbox unless replaced, in tests)
  final Future<String?> Function(String key)? checkMapKey;

  /// finds places for "Add place…" (an address, a name, or a Google Maps link); Mapbox and
  /// Google unless replaced, in tests
  final Future<List<Place>> Function(String query)? findPlaces;

  /// this build's name, under the categories
  final String? build;

  final SettingsCategory initial;

  const SettingsPage({
    super.key,
    required this.settings,
    required this.uiState,
    required this.onDone,
    required this.updater,
    this.recorder,
    this.host,
    this.hostIsManual = false,
    this.onChangeHost,
    this.onReconnect,
    this.checkMapKey,
    this.findPlaces,
    this.build,
    this.initial = SettingsCategory.drivingView,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late SettingsCategory _cat = widget.initial;

  // too narrow for the list beside the page (a phone held upright): one at a time. Settings
  // from the menu starts on the list; opened at a page (Add token), on that page
  late bool _listShown = widget.initial == SettingsCategory.drivingView;

  // what the Recording page shows about the clips, read when it opens
  List<Clip>? _clips;

  /// Rv.scale: 1 on a phone, more on a head unit or tablet (set in build)
  double _k = 1;

  AppSettings get s => widget.settings;
  UIState get st => widget.uiState;

  @override
  void initState() {
    super.initState();
    if (_cat == SettingsCategory.recording) _loadClips();
  }

  Future<void> _loadClips() async {
    final store = await widget.recorder?.store();
    final clips = store == null ? <Clip>[] : await store.list();
    if (mounted) setState(() => _clips = clips);
  }

  void _open(SettingsCategory c) {
    setState(() {
      _cat = c;
      _listShown = false;
    });
    if (c == SettingsCategory.recording) _loadClips();
  }

  @override
  Widget build(BuildContext context) {
    // follows the settings, the updater (the update card's progress), and the comma on the
    // pages that show its readouts
    final readsComma = _cat == SettingsCategory.comma || _cat == SettingsCategory.navigation;
    _k = Rv.scale(context);
    return ListenableBuilder(
      listenable: Listenable.merge(
          [s, widget.updater, if (widget.recorder != null) widget.recorder!, if (readsComma) st]),
      builder: (context, _) => Container(
        key: const ValueKey('settingsPage'),
        color: Rv.bg,
        child: LayoutBuilder(builder: (context, c) {
          // the list a fraction of the page, plus its inset; alone (a phone held upright) when the page beside it
          // would be narrower than a card
          final listW = (c.maxWidth * 0.3).clamp(216 * _k, 320 * _k) + Rv.edge * _k;
          if (c.maxWidth - listW >= Rv.cardMin * _k) {
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [SizedBox(width: listW, child: _categories()), Expanded(child: _page())]);
          }
          return _listShown ? _list() : _page(onBack: () => setState(() => _listShown = true));
        }),
      ),
    );
  }

  /// the open category: its name, Done, and what it holds; [onBack] adds a way back to the list
  Widget _page({VoidCallback? onBack}) {
    final k = _k;
    return Padding(
      padding: EdgeInsets.fromLTRB((onBack == null ? Rv.s20 : Rv.edge) * k, Rv.s12 * k, Rv.edge * k, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: Rv.touch * k,
          child: Row(children: [
            if (onBack != null) ...[
              _circleButton(Icons.arrow_back_ios_new, onBack, key: 'settingsBack'),
              SizedBox(width: Rv.s12 * k),
            ],
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(settingsCategoryLabel(_cat), maxLines: 1, style: Rv.title.copyWith(fontSize: Rv.title.fontSize! * k)),
              ),
            ),
            SizedBox(width: Rv.s12 * k),
            _button('Done', widget.onDone, primary: true, key: 'settingsDone'),
          ]),
        ),
        SizedBox(height: Rv.s16 * k),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey('settingsBody_${_cat.name}'),
            // to the screen's edge sideways: the last row clear of the home bar
            padding: EdgeInsets.only(bottom: Rv.s24 * k + MediaQuery.paddingOf(context).bottom),
            child: _body(),
          ),
        ),
      ]),
    );
  }

  /// a round grey icon button (Rivian's), 44 pt
  Widget _circleButton(IconData icon, VoidCallback onTap, {required String key}) => Material(
        color: Rv.circleFill,
        shape: const CircleBorder(),
        child: InkWell(
          key: ValueKey(key),
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(dimension: Rv.circleSmall * _k, child: Icon(icon, color: Rv.text, size: Rv.iconSmall * _k)),
        ),
      );

  /// a category as a row of the categories' one card: its icon in a grey circle, its name, and [sub] under it (the
  /// list on a phone); [current] lights it, [side]: the list beside the page
  Widget _categoryCard(SettingsCategory c, {String? sub, bool current = false, bool side = false, double? height}) {
    final k = _k;
    final updateWaiting = c == SettingsCategory.about && widget.updater.status == UpdateStatus.available;
    final circle = (sub == null ? Rv.chip : Rv.circleSmall) * k;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular((side || sub == null ? Rv.rControl : 0) * k));
    return Material(
      color: current ? Rv.raised : Colors.transparent,
      shape: shape,
      child: InkWell(
        key: ValueKey('settingsCat_${c.name}'),
        customBorder: shape,
        onTap: () => _open(c),
        child: Container(
          constraints: BoxConstraints(minHeight: height ?? Rv.touch * k),
          padding: sub == null
              ? EdgeInsets.symmetric(horizontal: Rv.s8 * k)
              : EdgeInsets.all((side ? Rv.s12 : Rv.cardPad) * k),
          child: Row(children: [
            Container(
              width: circle,
              height: circle,
              decoration: const BoxDecoration(color: Rv.circleFill, shape: BoxShape.circle),
              child: Icon(_categoryIcon(c), color: current ? Rv.accent : Rv.text, size: (sub == null ? Rv.iconSmall : Rv.icon) * k),
            ),
            SizedBox(width: (sub == null ? Rv.s12 : Rv.s16) * k),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(settingsCategoryLabel(c),
                    style: Rv.headline.copyWith(fontSize: Rv.headline.fontSize! * k, fontWeight: FontWeight.w700)),
                if (sub != null) ...[
                  SizedBox(height: Rv.s2 * k),
                  Text(sub, style: Rv.subtitle.copyWith(fontSize: Rv.subtitle.fontSize! * k)),
                ],
              ]),
            ),
            if (updateWaiting) ...[
              SizedBox(width: Rv.s8 * k),
              Container(
                key: const ValueKey('settingsUpdateDot'),
                width: _dot * k,
                height: _dot * k,
                decoration: const BoxDecoration(color: _amber, shape: BoxShape.circle),
              ),
            ],
            if (sub != null && !side) ...[
              SizedBox(width: Rv.s8 * k),
              Icon(Icons.chevron_right, color: Rv.text3, size: Rv.icon * k),
            ],
          ]),
        ),
      ),
    );
  }

  /// a phone held upright: "Settings" in large type over the build, then a card per category
  Widget _list() {
    final k = _k;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Rv.edge * k, Rv.gap * k, Rv.edge * k, Rv.s24 * k),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(Rv.s4 * k, Rv.s8 * k, 0, Rv.s24 * k),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Settings', style: Rv.display.copyWith(fontSize: Rv.display.fontSize! * k)),
            if (widget.build != null) ...[
              SizedBox(height: Rv.s4 * k),
              Text('RiView · ${widget.build}', style: Rv.subtitle.copyWith(fontSize: Rv.subtitle.fontSize! * k)),
            ],
          ]),
        ),
        // one card, the categories as its rows (as iOS and Rivian group a list), lines between them
        Container(
          decoration: Rv.cardBox(k),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, c) in SettingsCategory.values.indexed) ...[
              if (i > 0) Divider(height: 1, thickness: 1, indent: (Rv.cardPad + Rv.circleSmall + Rv.s16) * k, color: Rv.line),
              _categoryCard(c, sub: _categorySub(c)),
            ],
          ]),
        ),
      ]),
    );
  }

  /// the list of categories beside the open one (a phone sideways, a tablet, a head unit), level with the page's
  /// header: the menu's Settings names it. The six rows share the height, the build line right under them
  Widget _categories() {
    final k = _k;
    return LayoutBuilder(builder: (context, c) {
      // the build line kept clear of the home bar: the page runs to the screen's bottom edge sideways
      final bottom = Rv.s12 * k + MediaQuery.paddingOf(context).bottom;
      final footer = widget.build == null ? 0 : (Rv.s8 + Rv.caption.fontSize! * Rv.caption.height!) * k;
      final row = ((c.maxHeight - Rv.s12 * k - bottom - footer - 2 * Rv.s4 * k) / 6).floorToDouble();
      // a row with its subtitle: padding, the name and two lines of subtitle (it may wrap)
      final richH = (2 * Rv.s12 + Rv.headline.fontSize! * Rv.headline.height! + Rv.s2 +
              2 * Rv.subtitle.fontSize! * Rv.subtitle.height!) * k;
      final rich = row >= richH;
      final height = row.clamp(Rv.touch * k, rich ? richH : Rv.field * k);
      // too short for six touch rows: it scrolls
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(Rv.edge * k, Rv.s12 * k, 0, bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // one card, the open category lit inside it
          Container(
            padding: EdgeInsets.all(Rv.s4 * k),
            decoration: Rv.cardBox(k, Rv.around(Rv.s4)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final c in SettingsCategory.values)
                _categoryCard(c, current: c == _cat, side: true, sub: rich ? _categorySub(c) : null, height: height),
            ]),
          ),
          if (widget.build != null)
            Padding(
              padding: EdgeInsets.only(top: Rv.s8 * k),
              child: Text('RiView · ${widget.build}',
                  style: Rv.caption.copyWith(fontSize: Rv.caption.fontSize! * k, color: Rv.text3)),
            ),
        ]),
      );
    });
  }

  Widget _body() => switch (_cat) {
        SettingsCategory.drivingView => _drivingView(),
        SettingsCategory.display => _display(),
        SettingsCategory.recording => _recording(),
        SettingsCategory.navigation => _navigation(),
        SettingsCategory.comma => _comma(),
        SettingsCategory.about => _about(),
      };

  // -- Driving view --

  bool _shown(DriveSection? section) => section == null ? s.speedLimitDisplay != SpeedLimitDisplay.off : s.shows(section);

  void _toggle(DriveSection? section) {
    if (section == null) {
      s.setSpeedLimitDisplay(s.speedLimitDisplay == SpeedLimitDisplay.off ? SpeedLimitDisplay.auto : SpeedLimitDisplay.off);
    } else {
      s.setShows(section, !s.shows(section));
    }
  }

  String _sectionName(DriveSection? section) => switch (section) {
        null => 'Speed limit sign',
        DriveSection.turnBanner => 'Turn banner',
        DriveSection.miniMap => 'Mini map',
        DriveSection.turnArrows => '3D turn and lane arrows',
        final x => driveSectionLabel(x),
      };

  Widget _drivingView() {
    return LayoutBuilder(builder: (context, c) {
      final gap = Rv.s24 * _k;
      // the switches beside the picture only when both get a card's width
      final side = (c.maxWidth - gap) * 0.4 >= Rv.cardMin * _k;
      final pictureW = side ? (c.maxWidth - gap) * 0.6 : c.maxWidth;
      // at most 45% of the screen's height, for a short screen
      final w = min(pictureW, MediaQuery.sizeOf(context).height * 0.45 * DrivingViewPicture.size.aspectRatio);
      // too small for its labels to read (11 pt) or its parts to tap: a preview, and the switches do it
      final live = w / DrivingViewPicture.size.width * DrivingViewPicture.labelMax >= Rv.label.fontSize! * _k;
      final picture = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: w,
          child: AspectRatio(
            aspectRatio: DrivingViewPicture.size.aspectRatio,
            child: DrivingViewPicture(settings: s, onToggle: live ? _toggle : null, shown: _shown),
          ),
        ),
        SizedBox(height: Rv.s8 * _k),
        Text(live ? 'Tap a part of the screen to hide or show it' : 'Switch its parts on and off in the list',
            style: Rv.caption.copyWith(fontSize: Rv.caption.fontSize! * _k, color: _label)),
        SizedBox(height: Rv.s16 * _k),
        _cardBox(
            'Speed limit sign',
            [
              _choices<SpeedLimitDisplay>(
                  'speedLimit', SpeedLimitDisplay.values, s.speedLimitDisplay, speedLimitDisplayLabel, s.setSpeedLimitDisplay),
            ],
            sub: 'Auto shows it once the comma has a limit'),
      ]);
      final list = _cardBox(null, [
        for (final (title, sections) in drivingViewGroups) ...[
          _groupLabel(title),
          for (final section in sections)
            _switchRow(_sectionName(section), _shown(section), () => _toggle(section), key: 'section_${section?.name ?? 'speedLimit'}'),
          SizedBox(height: Rv.s8 * _k),
        ],
      ]);
      if (!side) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [picture, SizedBox(height: Rv.s20 * _k), list]);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: pictureW, child: picture),
        SizedBox(width: gap),
        Expanded(child: list),
      ]);
    });
  }

  // -- Display --

  Widget _display() => _columns([
        _cardBox('Brightness', [_brightness()], sub: 'Auto follows this device. Set here, it applies while RiView is open'),
        _cardBox(
            'Clock',
            [
              _choices<ClockMode>(
                  'clock',
                  const [ClockMode.h12, ClockMode.h24],
                  s.clockMode == ClockMode.h24 ? ClockMode.h24 : ClockMode.h12,
                  (m) => m == ClockMode.h24 ? '24 h' : '12 h',
                  s.setClockMode),
            ],
            sub: 'In the status bar'),
        _cardBox(
            'Keep the screen on',
            [
              _switchRow('While connected to the comma', s.keepScreenOn, () => s.setKeepScreenOn(!s.keepScreenOn), key: 'keepScreenOn'),
            ],
            sub: 'Off lets the screen dim and sleep as usual'),
      ]);

  Widget _brightness() {
    final auto = s.brightness == null;
    final value = s.brightness ?? s.manualBrightness;
    return Row(children: [
      Icon(Icons.wb_sunny_outlined, size: Rv.s20 * _k, color: Colors.white54),
      Expanded(
        child: Opacity(
          opacity: auto ? 0.4 : 1,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: Rv.s4 * _k,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Rv.raised,
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: Rv.s12 * _k),
            ),
            child: Slider(
              key: const ValueKey('brightnessSlider'),
              value: value,
              min: minBrightness,
              max: 1,
              onChanged: (v) => s.setBrightness(v),  // moving it takes brightness off Auto
            ),
          ),
        ),
      ),
      SizedBox(
        width: Rv.field * _k, // "100%"
        child: Text('${(value * 100).round()}%',
            textAlign: TextAlign.right,
            style: _headStyle.copyWith(color: Colors.white.withValues(alpha: auto ? 0.4 : 1))),
      ),
      SizedBox(width: Rv.s8 * _k),
      _button('Auto', () => s.setBrightness(auto ? s.manualBrightness : null), primary: auto, key: 'brightnessAuto'),
    ]);
  }

  // -- Recording --

  Widget _recording() {
    final r = widget.recorder;
    final clips = _clips;
    final bytes = (clips ?? const <Clip>[]).fold<int>(0, (a, c) => a + c.bytes);
    final unstarred = (clips ?? const <Clip>[]).where((c) => !c.starred).toList();
    final String state = r == null
        ? 'not available'
        : switch (r.state) {
            RecordState.recording => 'recording a clip',
            RecordState.buffering => 'keeping the last ${recordBufferLabel(s.recordBufferSeconds)}',
            RecordState.off => s.recordMethod == RecordMethod.stream
                ? (st.isConnected ? 'waiting for the camera' : 'off until connected')
                : (r.declined ? (kIsWeb ? 'off until you tap Record' : 'not allowed this launch') : 'off'),
          };
    final stream = s.recordMethod == RecordMethod.stream;
    return _columns([
      if (!kIsWeb) // the web only records the screen
        _cardBox(
            'How clips are recorded',
            [
              _choices<RecordMethod>('recordMethod', RecordMethod.values, s.recordMethod,
                  (m) => m == RecordMethod.stream ? '${recordMethodLabel(m)} (beta)' : recordMethodLabel(m), s.setRecordMethod),
            ],
            sub: stream
                ? 'The comma\'s camera and its drive data. No Android prompt, and pages over the camera don\'t pause '
                    'it. The Gallery draws the overlay when a clip plays; shared clips are the camera alone'
                : 'What\'s on screen, overlay included. Android asks each time RiView starts'),
      _cardBox(
          'Keep the last',
          [
            _choices<int>('recordBuffer', recordBufferChoices, s.recordBufferSeconds, recordBufferLabel, s.setRecordBufferSeconds),
          ],
          sub: kIsWeb
              // iOS shows its recording indicator for as long as the buffer keeps the capture running
              ? 'Saved with the clip when you tap Record, so iOS keeps recording between clips. Off stops it with each clip'
              : 'Saved with the clip when you tap Record. Off records only from the tap'),
      _cardBox(
          'Storage limit',
          [
            _choices<int>('storageLimit', storageLimitChoices, s.storageLimitGb, (gb) => '$gb GB', s.setStorageLimitGb),
          ],
          sub: 'Over it the oldest unstarred clips are removed; starred clips are kept'),
      _cardBox('On this device', [
        _valueRow('Clips', clips == null ? '…' : '${clips.length} · ${formatBytes(bytes)}', key: 'recordingClips'),
        _valueRow(stream ? 'Camera recording' : 'Screen recording', state,
            color: r == null || r.state == RecordState.off ? _value : _green, key: 'recordingState'),
      ]),
      _cardBox('Clips', [
        _valueRow('Clips stop at', formatRecordingTime(maxClipLength)),
        _row('Delete all unstarred clips',
            _button('Delete…', unstarred.isEmpty ? null : () => _deleteUnstarred(unstarred), key: 'deleteUnstarred'),
            sub: clips == null ? null : '${unstarred.length} of ${clips.length}'),
      ]),
    ]);
  }

  Future<void> _deleteUnstarred(List<Clip> clips) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
        title: Text('Delete ${clips.length} unstarred ${clips.length == 1 ? 'clip' : 'clips'}?'),
        content: const Text('Starred clips are kept.'),
        actions: [
          TextButton(key: const ValueKey('deleteUnstarredCancel'), onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('deleteUnstarredConfirm'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC92231)),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final r = widget.recorder;
    final store = await r?.store();
    if (store == null) return;
    for (final c in clips) {
      await store.delete(c);
    }
    r!.clipsVersion++;
    await _loadClips();
  }

  // -- Navigation --

  Widget _navigation() {
    final dest = st.navDestination;
    Place? named;
    if (dest != null) {
      final probe = Place(name: '', address: '', lat: dest.$1, lon: dest.$2);
      for (final p in [if (s.navHome != null) s.navHome!, if (s.navWork != null) s.navWork!, ...s.navRecents]) {
        if (p.sameSpot(probe)) {
          named = p;
          break;
        }
      }
    }
    final navOn = st.navigationEnabled;
    final key = s.mapboxToken;
    return _columns([
      _cardBox(
          'Mapbox token',
          [
            // the buttons go under the status when they don't fit beside it
            Wrap(spacing: Rv.s12 * _k, runSpacing: Rv.s8 * _k, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: _dot * _k,
                  height: _dot * _k,
                  decoration: BoxDecoration(color: key == null ? _amber : _green, shape: BoxShape.circle),
                ),
                SizedBox(width: Rv.s12 * _k),
                Flexible(
                  child: Text(
                      key == null
                          ? 'Not set: the map and search are off'
                          : 'Your token ··· ${key.length > 4 ? key.substring(key.length - 4) : key}',
                      key: const ValueKey('mapKeyStatus'),
                      style: _headStyle),
                ),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (key == null)
                  _button('Add token…', _editMapKey, primary: true, key: 'mapKeyAdd')
                else ...[
                  _button('Change…', _editMapKey, key: 'mapKeyChange'),
                  SizedBox(width: Rv.s8 * _k),
                  _button('Remove', () => s.setMapboxToken(null), key: 'mapKeyRemove'),
                ],
              ]),
            ]),
          ],
          sub: mapboxTokenHelp),
      _cardBox('On the comma', [
        _valueRow('Navigation', navOn == null ? '–' : (navOn ? 'on' : 'off: turn it on on the comma'),
            color: navOn == true ? _green : (navOn == false ? _amber : _value), sub: 'The comma plans the route (needs prime and a GPS fix)'),
        _valueRow('GPS', !st.gpsSeen ? '–' : (st.gpsFix ? 'fix · ±${st.gpsAccuracy.round()} m' : 'no fix'), color: st.gpsFix ? _green : _value),
        _valueRow('Route', dest == null ? 'none' : 'to ${named?.name ?? '${dest.$1.toStringAsFixed(4)}, ${dest.$2.toStringAsFixed(4)}'}'),
      ]),
      _cardBox(
          'Saved places',
          [
            _placeRow('Home', s.navHome, () => s.setNavHome(null), 'clearHome'),
            _placeRow('Work', s.navWork, () => s.setNavWork(null), 'clearWork'),
            for (final (i, p) in s.navSaved.indexed)
              _row(
                p.name,
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _button('Rename', () => _renameSaved(i), key: 'savedRename_$i'),
                  SizedBox(width: Rv.s8 * _k),
                  _button('Delete', () => s.removeNavSaved(i), key: 'savedDelete_$i'),
                ]),
                sub: p.address.isEmpty ? null : p.address,
              ),
            _row('Add a place by its address', _button('Add place…', _addSaved, primary: true, key: 'savedAdd')),
          ],
          sub: 'Or save one from a destination\'s card in Navigate. Saved places are one tap away there'),
      _cardBox('Recent places', [
        if (s.navRecents.isEmpty) Text('None yet', style: _bodyStyle.copyWith(color: _label)),
        for (final p in s.navRecents) _row(p.name, const SizedBox.shrink(), sub: p.address, control: false),
        _row('Clear recent places', _button('Clear', s.navRecents.isEmpty ? null : s.clearNavRecents, key: 'clearRecents')),
      ]),
      _cardBox(
          'Map',
          [
            _choices<MapStyle>('mapStyle', MapStyle.values, s.mapStyle, mapStyleLabel, s.setMapStyle),
            _valueRow('Map data', mapAttribution),
          ],
          sub: 'Navigate\'s map and the mini map while driving'),
    ]);
  }

  /// asks for a Mapbox token, tries it, and saves it once it works
  Future<void> _editMapKey() async {
    final field = TextEditingController();
    final check = widget.checkMapKey;
    http.Client? client;
    String? error;
    var checking = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialog) {
        Future<void> save() async {
          setDialog(() {
            checking = true;
            error = null;
          });
          final k = field.text.trim();
          final why = check != null ? await check(k) : await checkMapboxToken(client ??= http.Client(), k);
          if (!dialogContext.mounted) return;
          if (why == null) {
            await s.setMapboxToken(k);
            if (dialogContext.mounted) Navigator.of(dialogContext).pop();
          } else {
            setDialog(() {
              checking = false;
              error = why;
            });
          }
        }

        Future<void> paste() async {
          final clip = await Clipboard.getData(Clipboard.kTextPlain);
          final t = clip?.text?.trim();
          if (t != null && t.isNotEmpty) setDialog(() => field.text = t);
        }

        return AlertDialog(
          scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
          key: const ValueKey('mapKeyDialog'),
          title: const Text('Mapbox token'),
          content: SizedBox(
            width: min(640 * _k, MediaQuery.sizeOf(context).width * 0.9),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text(mapboxTokenHelp, style: TextStyle(color: _label)),
              SizedBox(height: Rv.s16 * _k),
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('mapKeyField'),
                    controller: field,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: (_) => checking ? null : save(),
                    decoration: const InputDecoration(hintText: 'Paste your token (pk.…)'),
                  ),
                ),
                // a browser reads the clipboard only for https pages, and the comma serves http: there
                // the field's own long-press Paste does it
                if (!kIsWeb) ...[
                  SizedBox(width: Rv.s12 * _k),
                  TextButton(key: const ValueKey('mapKeyPaste'), onPressed: paste, child: const Text('Paste')),
                ],
              ]),
              if (checking) ...[
                SizedBox(height: Rv.s12 * _k),
                const Text('Checking the token with Mapbox…', style: TextStyle(color: _label)),
              ],
              if (error != null) ...[
                SizedBox(height: Rv.s12 * _k),
                Text(error!, key: const ValueKey('mapKeyError'), style: const TextStyle(color: Rv.red)),
              ],
            ]),
          ),
          actions: [
            TextButton(key: const ValueKey('mapKeyCancel'), onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            FilledButton(key: const ValueKey('mapKeySave'), onPressed: checking ? null : save, child: const Text('Test & save')),
          ],
        );
      }),
    );
    client?.close();
    // the controller is left to go with the dialog: it is still drawn while the dialog fades out
  }

  Future<void> _renameSaved(int i) async {
    final name = await askPlaceName(context, title: 'Rename', initial: s.navSaved[i].name);
    if (name != null) await s.renameNavSaved(i, name);
  }

  /// places for "Add place…": a Google Maps link's place, or Mapbox's matches near the truck
  Future<List<Place>> _find(String query) async {
    final f = widget.findPlaces;
    if (f != null) return f(query);
    final known = st.gpsFix || st.gpsLat != 0 || st.gpsLon != 0;
    final lat = known ? st.gpsLat : null, lon = known ? st.gpsLon : null;
    final client = http.Client();
    try {
      if (looksLikeMapsLink(query)) {
        final r = await resolveSharedPlace(query, client: client, mapKey: s.mapboxToken, lat: lat, lon: lon);
        return r.place != null ? [r.place!] : r.matches;
      }
      final key = s.mapboxToken;
      if (key == null) throw StateError('Add a Mapbox token above first, or paste a Google Maps link');
      return await searchPlaces(client, key, query, lat: lat, lon: lon);
    } finally {
      client.close();
    }
  }

  /// find a place by its address (or a Maps link), pick it, name it, save it
  Future<void> _addSaved() async {
    final query = TextEditingController();
    final name = TextEditingController();
    List<Place> found = const [];
    Place? picked;
    String? error;
    var finding = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialog) {
        Future<void> find() async {
          final q = query.text.trim();
          if (q.isEmpty) return;
          setDialog(() {
            finding = true;
            error = null;
            picked = null;
          });
          try {
            final r = await _find(q);
            setDialog(() {
              found = r;
              finding = false;
              error = r.isEmpty ? 'Nothing found' : null;
            });
          } catch (e) {
            setDialog(() {
              found = const [];
              finding = false;
              error = e is StateError ? e.message : 'Search failed: no internet on this device?';
            });
          }
        }

        return AlertDialog(
          scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
          key: const ValueKey('savedAddDialog'),
          title: const Text('Add a saved place'),
          content: SizedBox(
            width: min(680 * _k, MediaQuery.sizeOf(context).width * 0.9),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('savedAddQuery'),
                      controller: query,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => find(),
                      decoration: const InputDecoration(hintText: 'Address, place, or a Google Maps link'),
                    ),
                  ),
                  SizedBox(width: Rv.s12 * _k),
                  TextButton(key: const ValueKey('savedAddFind'), onPressed: finding ? null : find, child: const Text('Find')),
                ]),
                if (finding) ...[SizedBox(height: Rv.s12 * _k), const Text('Finding…', style: TextStyle(color: _label))],
                if (error != null) ...[
                  SizedBox(height: Rv.s12 * _k),
                  Text(error!, key: const ValueKey('savedAddError'), style: const TextStyle(color: Rv.red)),
                ],
                for (final (i, p) in found.indexed)
                  ListTile(
                    key: ValueKey('savedAddResult_$i'),
                    selected: identical(p, picked),
                    selectedTileColor: Rv.raised,
                    leading: Icon(identical(p, picked) ? Icons.radio_button_checked : Icons.radio_button_off),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: p.address.isEmpty ? null : Text(p.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => setDialog(() {
                      picked = p;
                      name.text = p.name;
                    }),
                  ),
                if (picked != null) ...[
                  SizedBox(height: Rv.s12 * _k),
                  TextField(
                    key: const ValueKey('savedAddName'),
                    controller: name,
                    onChanged: (_) => setDialog(() {}),
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Save it as'),
                  ),
                ],
              ]),
            ),
          ),
          actions: [
            TextButton(key: const ValueKey('savedAddCancel'), onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            FilledButton(
              key: const ValueKey('savedAddSave'),
              onPressed: picked == null || name.text.trim().isEmpty
                  ? null
                  : () {
                      s.saveNavPlace(picked!.named(name.text.trim()));
                      Navigator.of(dialogContext).pop();
                    },
              child: const Text('Save'),
            ),
          ],
        );
      }),
    );
  }

  Widget _placeRow(String label, Place? p, VoidCallback clear, String key) =>
      _row(label, p == null ? _valueText('Not set') : _button('Clear', clear, key: key),
          sub: p == null ? null : (p.address.isEmpty ? p.name : p.address), control: p != null);

  // -- Comma device --

  Widget _comma() {
    final address = widget.host;
    final lane = st.laneGuardSeen ? (st.laneGuardEnabled ? 'on' : 'off') : '–';
    final nav = st.navigationEnabled == null ? '–' : (st.navigationEnabled! ? 'on' : 'off');
    return _columns([
      _cardBox('Connection', [
        Row(children: [
          Container(
            width: _dot * _k,
            height: _dot * _k,
            decoration: BoxDecoration(color: st.isConnected ? _green : Rv.dotOff, shape: BoxShape.circle),
          ),
          SizedBox(width: Rv.s12 * _k),
          Expanded(child: Text(st.isConnected ? 'Connected' : 'Not connected', style: _headStyle)),
          if (widget.onChangeHost != null) _button('Change', widget.onChangeHost, key: 'changeHost'),
        ]),
        Text(address ?? 'Not found yet', key: const ValueKey('commaAddress'), style: _subStyle),
        Text(address == null ? 'searching the network' : (widget.hostIsManual ? 'entered by hand' : 'found automatically'),
            style: _captionStyle),
      ]),
      _cardBox(
          'On the comma',
          [
            _valueRow('Lane guard', lane, color: lane == 'on' ? _green : _value),
            _valueRow('Navigation', nav, color: nav == 'on' ? _green : _value),
            _valueRow('Units', st.paramsSeen ? (st.isMetric ? 'kilometres' : 'miles') : '–'),
            if (st.brand.isNotEmpty) _valueRow('Car', st.brand),
          ],
          sub: 'Read from the comma; change them there'),
      _cardBox(
          'Camera',
          [
            _choices<CameraMode>('camera', CameraMode.values, s.cameraMode, cameraModeLabel, s.setCameraMode),
          ],
          sub: 'Auto switches to the wide camera at low speed while openpilot controls speed, as the comma does; '
              'each switch briefly restarts the video. Road and Wide never switch'),
      _cardBox('Troubleshooting', [
        _row('Reconnect now', _button('Reconnect', widget.onReconnect, key: 'reconnect'), sub: 'Restarts the stream from the comma'),
      ]),
    ]);
  }

  // -- Updates & about --

  Widget _about() => _columns([
        _cardBox('Update', [_updateCard()]),
        _cardBox('About', [
          _valueRow('Version', widget.updater.installed),
          _valueRow('Source', 'gerrylum/riview'),
          _row('Licences', _button('View', () => showLicensePage(context: context, applicationName: 'RiView'), key: 'licences')),
          _valueRow('Map data', mapAttribution),
        ]),
      ]);

  Widget _updateCard() {
    final up = widget.updater;
    final release = up.latest;
    String title;
    String sub;
    Widget action;
    Color dot = Rv.dotOff;
    switch (up.status) {
      case UpdateStatus.idle:
        title = up.installed;
        sub = 'Installed';
        action = _button('Check', up.check, key: 'updateCheck');
      case UpdateStatus.checking:
        title = up.installed;
        sub = 'Checking GitHub…';
        action = _button('Check', null);
      case UpdateStatus.upToDate:
        title = up.installed;
        sub = 'Up to date';
        dot = _green;
        action = _button('Check', up.check, key: 'updateCheck');
      case UpdateStatus.available:
      case UpdateStatus.installing:
        title = '${release?.version ?? 'Update'} available';
        sub = up.message.isNotEmpty ? up.message : 'Installed ${up.installed}. Android asks you to confirm the install';
        dot = _amber;
        action = _button('Update', up.status == UpdateStatus.installing ? null : up.downloadAndInstall, primary: true, key: 'updateInstall');
      case UpdateStatus.downloading:
        String mb(int b) => (b / 1048576).toStringAsFixed(1);
        title = 'Downloading update';
        sub = up.total > 0 ? '${mb(up.received)} of ${mb(up.total)} MB' : '${mb(up.received)} MB';
        action = _button('Cancel', up.cancel, key: 'updateCancel');
      case UpdateStatus.failed:
        title = up.installed;
        sub = up.message;
        action = _button('Retry', up.check, key: 'updateCheck');
    }
    final notes = (up.status == UpdateStatus.available && release != null) ? releaseNoteLines(release.notes) : const <String>[];
    final frac = up.total > 0 ? (up.received / up.total).clamp(0.0, 1.0).toDouble() : 0.0;
    return Column(key: const ValueKey('updatesRow'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(width: _dot * _k, height: _dot * _k, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        SizedBox(width: Rv.s12 * _k),
        Expanded(
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _headStyle),
        ),
        SizedBox(width: Rv.s12 * _k),
        action,
      ]),
      if (up.status == UpdateStatus.downloading) ...[
        SizedBox(height: Rv.s8 * _k),
        ClipRRect(
          borderRadius: BorderRadius.circular(Rv.s4 * _k),
          child: SizedBox(
            height: Rv.s8 * _k,
            child: Container(
              color: Rv.raised,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(widthFactor: frac, heightFactor: 1, child: const ColoredBox(color: Colors.white)),
            ),
          ),
        ),
      ],
      SizedBox(height: Rv.s8 * _k),
      Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: _captionStyle),
      for (final line in notes)
        Padding(
          padding: EdgeInsets.only(top: Rv.s8 * _k),
          child: Text('• $line', maxLines: 1, overflow: TextOverflow.ellipsis, style: _subStyle),
        ),
    ]);
  }

  // -- pieces --

  /// cards in as many columns as fit a card's width, two at most
  Widget _columns(List<Widget> cards) {
    final gap = Rv.gap * _k;
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / (Rv.cardMin * _k)).floor().clamp(1, 2);
      if (cols == 1) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final card in cards) Padding(padding: EdgeInsets.only(bottom: gap), child: card),
        ]);
      }
      Widget col(int start) => Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = start; i < cards.length; i += cols) Padding(padding: EdgeInsets.only(bottom: gap), child: cards[i]),
            ]),
          );
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var j = 0; j < cols; j++) ...[if (j > 0) SizedBox(width: gap), col(j)],
      ]);
    });
  }

  /// a card: its bold [title] over a grey [sub] line, then what it holds
  Widget _cardBox(String? title, List<Widget> children, {String? sub}) {
    final k = _k;
    return Container(
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: Rv.cardBox(k),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) Text(title, style: Rv.headline.copyWith(fontSize: Rv.headline.fontSize! * k, fontWeight: FontWeight.w700)),
        if (sub != null) ...[
          SizedBox(height: Rv.s2 * k),
          Text(sub, style: _subStyle),
        ],
        if (title != null || sub != null) SizedBox(height: Rv.s12 * k),
        ...children,
      ]),
    );
  }

  TextStyle get _subStyle => Rv.subtitle.copyWith(fontSize: Rv.subtitle.fontSize! * _k);
  TextStyle get _bodyStyle => Rv.body.copyWith(fontSize: Rv.body.fontSize! * _k);
  TextStyle get _captionStyle => Rv.caption.copyWith(fontSize: Rv.caption.fontSize! * _k, color: _label);
  TextStyle get _headStyle => Rv.headline.copyWith(fontSize: Rv.headline.fontSize! * _k, fontWeight: FontWeight.w700);

  Widget _groupLabel(String text) => Padding(
        padding: EdgeInsets.only(top: Rv.s4 * _k, bottom: Rv.s4 * _k),
        child: Text(text, style: Rv.label.copyWith(fontSize: Rv.label.fontSize! * _k)),
      );

  /// [control]: [right] is tapped, so the row is a tap target's height; a value alone is as tall as its text
  Widget _row(String label, Widget right, {String? sub, bool control = true}) {
    return Container(
      constraints: BoxConstraints(minHeight: control ? Rv.touch * _k : 0),
      padding: EdgeInsets.symmetric(vertical: Rv.s4 * _k),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: _bodyStyle.copyWith(fontWeight: FontWeight.w500)),
            if (sub != null) ...[
              SizedBox(height: Rv.s2 * _k),
              Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: _subStyle),
            ],
          ]),
        ),
        SizedBox(width: Rv.s12 * _k),
        right,
      ]),
    );
  }

  /// a value at a row's right, sharing the row with its label
  Widget _valueText(String text, {Color color = _value, String? key}) => Flexible(
        child: Text(text,
            key: key == null ? null : ValueKey(key), textAlign: TextAlign.right, maxLines: 3, style: _bodyStyle.copyWith(color: color)),
      );

  Widget _valueRow(String label, String value, {Color color = _value, String? sub, String? key}) =>
      _row(label, _valueText(value, color: color, key: key), sub: sub, control: false);

  Widget _switchRow(String label, bool on, VoidCallback onTap, {required String key}) {
    return InkWell(
      key: ValueKey(key),
      onTap: onTap,
      borderRadius: BorderRadius.circular(Rv.rControl * _k),
      child: Container(
        constraints: BoxConstraints(minHeight: Rv.touch * _k),
        padding: EdgeInsets.symmetric(vertical: Rv.s4 * _k),
        child: Row(children: [
          Expanded(child: Text(label, style: _bodyStyle)),
          SizedBox(width: Rv.s12 * _k),
          _switch(on),
        ]),
      ),
    );
  }

  Widget _switch(bool on) => AnimatedContainer(
        duration: Rv.fast,
        curve: Rv.curve,
        width: _switchW * _k,
        height: _switchH * _k,
        padding: EdgeInsets.all(Rv.s2 * _k),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(color: on ? Rv.accent : Rv.raised, borderRadius: BorderRadius.circular(Rv.rPill)),
        child: Container(width: _knob * _k, height: _knob * _k, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
      );

  /// a row of choices in a pill; the current one is lit
  Widget _choices<T>(String group, List<T> values, T current, String Function(T) labelOf, void Function(T) onPick) {
    final k = _k;
    return Container(
      padding: EdgeInsets.all(Rv.s4 * k),
      decoration: BoxDecoration(color: Rv.bg, borderRadius: BorderRadius.circular(Rv.rPill)),
      child: Row(children: [
        for (final v in values)
          Expanded(
            child: InkWell(
              key: ValueKey('choice_${group}_${labelOf(v)}'),
              onTap: () => onPick(v),
              borderRadius: BorderRadius.circular(Rv.rPill),
              child: AnimatedContainer(
                duration: Rv.fast,
                constraints: BoxConstraints(minHeight: Rv.touch * k),
                padding: EdgeInsets.symmetric(vertical: Rv.s4 * k, horizontal: Rv.s8 * k),
                decoration:
                    BoxDecoration(color: v == current ? Rv.raised : Colors.transparent, borderRadius: BorderRadius.circular(Rv.rPill)),
                // a long choice wraps to two lines rather than shrinking
                child: Center(
                  heightFactor: 1,
                  child: Text(labelOf(v),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: _bodyStyle.copyWith(
                          color: v == current ? Rv.text : Rv.text2,
                          fontWeight: v == current ? FontWeight.w700 : FontWeight.w500,
                          height: 1.15)),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  /// a pill button; [primary] in the accent green
  Widget _button(String text, VoidCallback? onTap, {bool primary = false, String? key}) {
    final k = _k;
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: primary ? Rv.accent : Rv.raised,
        shape: const StadiumBorder(),
        child: InkWell(
          key: key == null ? null : ValueKey(key),
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Container(
            constraints: BoxConstraints(minHeight: Rv.touch * k, minWidth: Rv.touch * k),
            padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(text, style: _bodyStyle.copyWith(color: primary ? Rv.bg : Rv.text, fontWeight: FontWeight.w700, height: 1.0)),
            ),
          ),
        ),
      ),
    );
  }
}

/// a drawing of the driving screen with each part outlined: tap one to hide or show it. Drawn on an 820x463 canvas
/// scaled to fill its box (give it one of [size]'s aspect ratio)
class DrivingViewPicture extends StatelessWidget {
  final AppSettings settings;
  /// null: a preview, without taps or labels (too small to tap or read)
  final void Function(DriveSection?)? onToggle;
  final bool Function(DriveSection?) shown;

  const DrivingViewPicture({super.key, required this.settings, this.onToggle, required this.shown});

  /// the drawing's canvas
  static const size = Size(820, 463);

  /// the largest a label may be on the canvas and still fit the smallest part (Driver, 56 wide)
  static const labelMax = 20.0;

  /// where each part sits on the canvas (the camera area and status bar, as in the mockup)
  static const parts = <(DriveSection?, String, Rect)>[
    (DriveSection.speed, 'Speed', Rect.fromLTWH(164, 37, 302, 79)),
    (null, 'Limit', Rect.fromLTWH(480, 37, 176, 79)),
    (DriveSection.roadName, 'Road name', Rect.fromLTWH(318, 5, 184, 26)),
    (DriveSection.driver, 'Driver', Rect.fromLTWH(681, 21, 56, 56)),
    (DriveSection.confidence, 'Ball', Rect.fromLTWH(743, 21, 56, 56)),
    (DriveSection.steering, 'Steering', Rect.fromLTWH(21, 326, 112, 78)),
    (DriveSection.lead, 'Lead', Rect.fromLTWH(688, 326, 112, 78)),
    (DriveSection.torque, 'Torque bar', Rect.fromLTWH(232, 354, 358, 56)),
    // clear of the camera area's border (it ends at 426)
    (DriveSection.statusBar, 'Status bar', Rect.fromLTWH(4, 429, 812, 32)),
  ];

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    return LayoutBuilder(builder: (context, c) {
      final scale = c.maxWidth / size.width;
      // on screen: labels at least 11 pt, a tap target at least Rv.touch
      final font = max(16.0, Rv.label.fontSize! * k / scale);
      final touch = Rv.touch * k / scale;
      return FittedBox(
        fit: BoxFit.contain,
        child: Container(
          key: const ValueKey('drivingViewPicture'),
          width: size.width,
          height: size.height,
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.all(Radius.circular(16)),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF3B4A55), Color(0xFF2C3B2C), Color(0xFF26282A)],
              stops: [0, 0.45, 0.9],
            ),
          ),
          clipBehavior: ui.Clip.antiAlias,  // Clip alone is the recorder's clip here
          child: Stack(children: [
            // the road and the camera area's border
            const Positioned.fill(child: CustomPaint(painter: _RoadPainter())),
            // each part's tap target grown to Rv.touch around it, under the parts so a part's own area stays its own
            if (onToggle != null)
              for (final (section, _, r) in parts)
                Positioned.fromRect(
                  rect: _grown(r, touch),
                  child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => onToggle!(section)),
                ),
            for (final (section, label, r) in parts) Positioned.fromRect(rect: r, child: _part(section, label, shown(section), font)),
          ]),
        ),
      );
    });
  }

  /// [r] grown to at least [touch] each way, kept on the canvas
  static Rect _grown(Rect r, double touch) {
    final w = max(r.width, touch), h = max(r.height, touch);
    return Rect.fromLTWH((r.center.dx - w / 2).clamp(0.0, size.width - w), (r.center.dy - h / 2).clamp(0.0, size.height - h), w, h);
  }

  Widget _part(DriveSection? section, String label, bool on, double font) {
    return Material(
      color: on ? const Color(0x2E3D8BFF) : const Color(0x8C000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: on ? _blue : const Color(0xFF8C8C8C), width: 2.5),
      ),
      child: InkWell(
        key: ValueKey('preview_${section?.name ?? 'speedLimit'}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onToggle == null ? null : () => onToggle!(section),
        child: onToggle == null ? null : Center(
          child: Padding(
            padding: const EdgeInsets.all(3),
            // a word longer than its part runs over its edge rather than shrinking under 11 pt
            child: Text(on ? label : '✕ $label',
                textAlign: TextAlign.center,
                overflow: TextOverflow.visible,
                style: TextStyle(color: on ? Colors.white : const Color(0xFFBFBFBF), fontSize: font, fontWeight: FontWeight.w700, height: 1.1)),
          ),
        ),
      ),
    );
  }
}

class _RoadPainter extends CustomPainter {
  const _RoadPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height * 0.915;  // above the status bar
    final road = Path()
      ..moveTo(w * 0.47, h * 0.42)
      ..lineTo(w * 0.53, h * 0.42)
      ..lineTo(w * 0.86, h)
      ..lineTo(w * 0.14, h)
      ..close();
    canvas.drawPath(road, Paint()..color = const Color(0xFF55585B));
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(2, 2, w - 4, h - 2), const Radius.circular(14)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = const Color(0xFF17C653),
    );
    canvas.drawRect(Rect.fromLTWH(0, h, w, size.height - h), Paint()..color = const Color(0xFF0E0F10));
  }

  @override
  bool shouldRepaint(_RoadPainter old) => false;
}
