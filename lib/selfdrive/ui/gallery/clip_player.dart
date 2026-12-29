// one clip: the video (overlay burned in), a scrubber with what happened during it, and
// Star, Export (to Android's Videos; then Share… sends the exported copy), Delete. Sizes are Rv
// tokens × Rv.scale.
// A "Camera + drive data" clip is the camera alone: its drive data is played into a UIState of
// its own and the overlay drawn over the video as it plays (Overlay toggles it)

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:opview/common/transformations.dart' show FrameTransform;
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/recorder/drive_data.dart';
import 'package:opview/selfdrive/ui/gallery/clip_playback.dart';
import 'package:opview/selfdrive/ui/gallery/gallery_view.dart' show formatClipDate, galleryButton, rvScaled;
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/shell/app_shell.dart' show isPhoneScreen;
import 'package:opview/selfdrive/ui/shell/menu_rail.dart' show formatRecordingTime;
import 'package:opview/services/recorder/clip_export.dart';
import 'package:opview/services/recorder/clip_store.dart';

const scrubDisengaged = Color(0xFF6E6E6E);
const scrubAlert = Rv.red;
const scrubEngaged = Rv.accent;
const _starColor = Color(0xFFFFC83D);

Color scrubColor(DriveEventKind k) => switch (k) {
      DriveEventKind.disengaged => scrubDisengaged,
      DriveEventKind.alert => scrubAlert,
      DriveEventKind.engaged => scrubEngaged,
    };

typedef DriveDataLoader = Future<List<DriveLine>> Function(File file);

class ClipPlayer extends StatefulWidget {
  final Clip clip;
  final ClipPlaybackFactory playback;

  /// the overlay's look (sections, units...) for a drive data clip
  final AppSettings? settings;
  final DriveDataLoader loadDriveData;

  /// load map tiles for the overlay's mini map (off in tests)
  final bool mapTiles;
  final VoidCallback onBack;
  final ValueChanged<bool> onStar;
  /// Export to Videos (export_ui.dart)
  final VoidCallback onExport;

  /// share what's in Videos; null until the clip has been exported
  final VoidCallback? onShare;
  final VoidCallback onDelete;

  /// the export running (the button shows how far it is)
  final ClipExporter? exporter;

  const ClipPlayer({
    super.key,
    required this.clip,
    required this.playback,
    required this.onBack,
    required this.onStar,
    required this.onExport,
    this.onShare,
    required this.onDelete,
    this.exporter,
    this.settings,
    this.loadDriveData = readDriveData,
    this.mapTiles = true,
  });

  @override
  State<ClipPlayer> createState() => _ClipPlayerState();
}

class _ClipPlayerState extends State<ClipPlayer> with SingleTickerProviderStateMixin {
  late ClipPlayback _p;
  String? _error;

  // the drive data's overlay: on unless toggled off
  DriveReplay? _replay;
  bool _overlay = true;
  late final Ticker _ticker;
  // the player reports its position now and then; between reports it is worked out from the
  // ticker's time ([_tickNow]) since the report came ([_reportAt])
  Duration _reported = Duration.zero;
  Duration _reportAt = Duration.zero;
  Duration _tickNow = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _tickNow = elapsed;
      _syncReplay();
    });
    _p = widget.playback(widget.clip.video);
    _p.addListener(_changed);
    _p.init().then((_) {
      if (mounted) _p.play();
    }).catchError((Object e) {
      if (mounted) setState(() => _error = 'This clip can\'t be played');
    });
    if (widget.clip.hasDriveData) _loadDriveData();
  }

  Future<void> _loadDriveData() async {
    try {
      final lines = await widget.loadDriveData(widget.clip.driveData);
      if (!mounted || lines.isEmpty) return;
      setState(() => _replay = DriveReplay(lines, widget.clip.start)..seek(_p.position));
      _changed();
    } catch (e) {
      debugPrint('[opview] drive data: $e');
    }
  }

  void _changed() {
    if (!mounted) return;
    if (_p.position != _reported) {
      _reported = _p.position;
      _reportAt = _tickNow;
    }
    final run = _replay != null && _overlay && _p.playing;
    if (run && !_ticker.isActive) {
      _tickNow = Duration.zero;
      _reportAt = Duration.zero;
      _reported = _p.position;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
    if (!run) _syncReplay();
    setState(() {});
  }

  /// the overlay follows the video: where it is now, between the player's reports too
  void _syncReplay() {
    final r = _replay;
    if (r == null || !_overlay) return;
    var at = _p.position;
    if (_p.playing) at = _reported + (_tickNow - _reportAt);
    if (at > _length) at = _length;
    r.seek(at);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _p.removeListener(_changed);
    _p.dispose();
    super.dispose();
  }

  /// the clip's video where the live view puts the camera, so the overlay lines up the same way
  Widget _clipVideo(FrameTransform frame) => Stack(children: [
        Positioned(
          left: frame.videoLeft,
          top: frame.videoTop,
          width: frame.videoWidth,
          height: frame.videoHeight,
          child: ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(width: 1000 * _p.aspectRatio, height: 1000, child: _p.ready ? _p.view() : null),
            ),
          ),
        ),
      ]);

  Widget _video() {
    final r = _replay;
    if (r == null || !_overlay) return _p.ready ? _p.view() : const SizedBox.shrink();
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) => ListenableBuilder(
        listenable: r.state,
        builder: (context, _) => AbsorbPointer(
          child: AugmentedRoadView(
            key: const ValueKey('clipOverlay'),
            uiState: r.state,
            settings: widget.settings,
            mapTiles: widget.mapTiles,
            videoOverride: _clipVideo,
          ),
        ),
      ),
    );
  }

  double get _k => Rv.scale(context);

  /// a round grey icon button, [Rv.circle] across; [on]: white with a dark icon (a toggle that's on)
  Widget _circle(IconData icon, String label, VoidCallback onTap, {required Key key, bool on = false, Color? color}) {
    final k = _k;
    return Tooltip(
      message: label,
      child: Material(
        color: on ? Rv.text : Rv.circleFill,
        shape: const CircleBorder(),
        child: InkWell(
          key: key,
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox.square(dimension: Rv.circle * k, child: Icon(icon, color: on ? Rv.bg : color ?? Rv.text, size: Rv.icon * k)),
        ),
      ),
    );
  }

  /// Export, Exporting… 36% while this clip exports, Saved once it's in Videos (Photos on an iPhone), the download arrow
  /// turning into a check as it saves; as tall as the circles
  Widget _exportButton() {
    final x = widget.exporter;
    Widget button() {
      final j = x?.job;
      final mine = j != null && j.running && j.clip.id == widget.clip.id;
      final text = j != null && mine
          ? 'Exporting… ${(j.progress * 100).floor()}%'
          : widget.clip.inVideos
              ? 'Saved' // short: it fits between Star and Share / Delete on a phone held sideways
              : 'Export';
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: Rv.circle * _k),
        child: galleryButton(_k, text, widget.onExport,
            key: const ValueKey('clipExport'),
            primary: !widget.clip.inVideos && !mine,
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: child)),
              child: Icon(widget.clip.inVideos ? Icons.check_rounded : Icons.download_rounded,
                  key: ValueKey(widget.clip.inVideos)),
            )),
      );
    }

    return x == null ? button() : ListenableBuilder(listenable: x, builder: (context, _) => button());
  }

  Duration get _length => _p.ready && _p.duration > Duration.zero ? _p.duration : widget.clip.duration;

  /// the video, its own shape (or the overlay's 16:9) in a rounded card; a tap plays or pauses
  Widget _videoBox() {
    final k = _k;
    return AspectRatio(
      // the overlay is laid out for the head unit's camera area
      aspectRatio: _replay != null && _overlay ? 16 / 9 : _p.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Rv.rCard * k),
        child: GestureDetector(
          onTap: () => _p.playing ? _p.pause() : _p.play(),
          child: Stack(fit: StackFit.expand, children: [
            Container(color: Colors.black, child: _video()),
            if (_error != null)
              Center(child: Text(_error!, style: rvScaled(Rv.subtitle, k)))
            else if (!_p.playing)
              Center(
                child: Container(
                  key: const ValueKey('clipPlay'),
                  width: Rv.circle * 1.5 * k,
                  height: Rv.circle * 1.5 * k,
                  decoration: const BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
                  child: Icon(Icons.play_arrow_rounded, color: Rv.text, size: Rv.icon * 2 * k),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  /// the time, the scrubber with the drive's events, the length
  Widget _scrubberRow() {
    final k = _k;
    final clip = widget.clip;
    // fixed widths: the scrubber doesn't move as the time counts up
    final time = rvScaled(Rv.subtitle, k).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Row(children: [
      SizedBox(width: 56 * k, child: Text(formatRecordingTime(_p.position), style: time.copyWith(color: Rv.text, fontWeight: FontWeight.w600))),
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
          void seek(double x) {
            final f = (x / c.maxWidth).clamp(0.0, 1.0);
            _p.seekTo(_length * f);
          }

          return GestureDetector(
            key: const ValueKey('clipScrubber'),
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => seek(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => seek(d.localPosition.dx),
            child: SizedBox(
              height: Rv.touch * k,
              child: CustomPaint(
                painter: ScrubberPainter(position: _p.position, length: _length, buffered: clip.buffered, events: clip.events, unit: k),
              ),
            ),
          );
        }),
      ),
      SizedBox(width: 56 * k, child: Text(formatRecordingTime(_length), textAlign: TextAlign.right, style: time)),
    ]);
  }

  /// what the scrubber's colours mean
  Widget _legend() {
    final k = _k;
    return Wrap(spacing: Rv.s16 * k, runSpacing: Rv.s4 * k, children: [
      for (final (c, t) in const [
        (scrubDisengaged, 'disengaged'),
        (scrubAlert, 'alert'),
        (scrubEngaged, 'engaged'),
        (Color(0xFF5A5B5E), 'from before Record'),
      ])
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: Rv.s8 * k, height: Rv.s8 * k, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          SizedBox(width: Rv.s8 * k),
          // wraps in a narrow column (a phone sideways) rather than overflowing it
          Flexible(child: Text(t, style: rvScaled(Rv.subtitle, k).copyWith(color: Rv.text3))),
        ]),
    ]);
  }

  /// the date as the title, its length and size under it
  Widget _title() {
    final clip = widget.clip, k = _k;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(formatClipDate(clip.start, DateTime.now()), maxLines: 1, style: rvScaled(Rv.title, k))),
      SizedBox(height: Rv.s2 * k),
      Text('${formatRecordingTime(clip.duration)} · ${formatBytes(clip.bytes)}', maxLines: 1, style: rvScaled(Rv.subtitle, k)),
    ]);
  }

  Widget _back() => _circle(Icons.arrow_back_rounded, 'Gallery', widget.onBack, key: const ValueKey('clipBack'));

  Widget? _overlayToggle() => _replay == null
      ? null
      : _circle(Icons.layers_outlined, _overlay ? 'Overlay' : 'Camera only', () {
          setState(() => _overlay = !_overlay);
          _changed();
        }, key: const ValueKey('clipOverlayToggle'), on: _overlay);

  /// Star, Export (it takes the room left, or fits its label: [grow]), Share once exported, Delete; a gap apart
  List<Widget> _actions({required bool grow}) {
    final clip = widget.clip, gap = SizedBox(width: Rv.gap * _k);
    final export = DefaultTextStyle.merge(overflow: TextOverflow.ellipsis, child: _exportButton());
    return [
      _circle(clip.starred ? Icons.star_rounded : Icons.star_border_rounded, clip.starred ? 'Starred' : 'Star', () => widget.onStar(!clip.starred),
          key: const ValueKey('clipStar'), color: clip.starred ? _starColor : null),
      gap,
      grow ? Expanded(child: export) : Flexible(child: export),
      if (widget.onShare != null) ...[gap, _circle(Icons.ios_share, 'Share', widget.onShare!, key: const ValueKey('clipShare'))],
      gap,
      _circle(Icons.delete_outline, 'Delete', widget.onDelete, key: const ValueKey('clipDelete')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final k = _k;
    final size = MediaQuery.sizeOf(context);
    final upright = size.width < size.height;
    final toggle = _overlayToggle();
    final gap = SizedBox(width: Rv.gap * k);
    // a phone held sideways, nothing scrolls: on the left back and the title at the top, then the legend and upright's
    // row of actions, down by the thumb; the video and its scrubber on the right, as tall as the screen allows
    if (!upright && isPhoneScreen(size)) {
      return Container(
        key: const ValueKey('clipPlayer'),
        color: Rv.bg,
        // the page runs to the screen's bottom edge sideways: clear of the home bar
        padding: EdgeInsets.fromLTRB(Rv.edge, Rv.s8, Rv.edge, Rv.s8 + MediaQuery.paddingOf(context).bottom),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            // room for Export between Star and Share / Delete, its label whole ("Saved", "Exporting… 36%"), as upright
            width: 304,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [_back(), gap, Expanded(child: _title()), if (toggle != null) ...[gap, toggle]]),
              const Spacer(),
              _legend(),
              const SizedBox(height: Rv.s16),
              Row(children: _actions(grow: true)),
            ]),
          ),
          const SizedBox(width: Rv.edge),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: Center(child: _videoBox())),
              const SizedBox(height: Rv.s4),
              _scrubberRow(),
            ]),
          ),
        ]),
      );
    }
    // upright: back by the title, the video with its scrubber, the actions at the bottom by the thumb;
    // sideways and wide: back, title and the actions in one row over the video
    return Container(
      key: const ValueKey('clipPlayer'),
      color: Rv.bg,
      padding: EdgeInsets.fromLTRB(Rv.edge * k, (upright ? Rv.s8 : Rv.s12) * k, Rv.edge * k, (upright ? Rv.edge : Rv.s8) * k),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _back(),
          gap,
          Expanded(child: _title()),
          if (upright && toggle != null) ...[gap, toggle],
          if (!upright) ...[
            if (toggle != null) ...[gap, toggle],
            gap,
            Flexible(flex: 2, child: Row(mainAxisAlignment: MainAxisAlignment.end, children: _actions(grow: false))),
          ],
        ]),
        SizedBox(height: (upright ? Rv.s16 : Rv.s8) * k),
        if (upright) ...[
          // the video shrinks to the room left (a whole-screen iPhone recording is taller than the phone), the scrubber under it
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Flexible(child: Align(heightFactor: 1, child: _videoBox())),
              SizedBox(height: Rv.s8 * k),
              _scrubberRow(),
              SizedBox(height: Rv.s12 * k),
              _legend(),
            ]),
          ),
          SizedBox(height: Rv.s24 * k),
          Row(children: _actions(grow: true)),
        ] else ...[
          Expanded(child: Center(child: _videoBox())),
          SizedBox(height: Rv.s8 * k),
          _scrubberRow(),
          SizedBox(height: Rv.s12 * k),
          _legend(),
        ],
      ]),
    );
  }
}

/// the scrubber: track, the buffered part shaded, played part white, a tick at each event, the thumb
class ScrubberPainter extends CustomPainter {
  final Duration position;
  final Duration length;
  final Duration buffered;
  final List<DriveEvent> events;
  final double unit;

  const ScrubberPainter({required this.position, required this.length, required this.buffered, required this.events, required this.unit});

  /// where [d] falls on a scrubber [width] wide
  static double xFor(Duration d, Duration length, double width) =>
      length <= Duration.zero ? 0 : (d.inMicroseconds / length.inMicroseconds).clamp(0.0, 1.0) * width;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, cy = size.height / 2, h = Rv.s4 * unit;
    final r = Radius.circular(h / 2);
    canvas.drawRRect(RRect.fromLTRBR(0, cy - h / 2, w, cy + h / 2, r), Paint()..color = Rv.raised);
    if (buffered > Duration.zero) {
      canvas.drawRRect(RRect.fromLTRBR(0, cy - h / 2, xFor(buffered, length, w), cy + h / 2, r), Paint()..color = const Color(0x29FFFFFF));
    }
    final at = xFor(position, length, w);
    canvas.drawRRect(RRect.fromLTRBR(0, cy - h / 2, at, cy + h / 2, r), Paint()..color = Rv.text);
    for (final e in events) {
      final x = xFor(e.at, length, w);
      canvas.drawRRect(
        RRect.fromLTRBR(x - 2 * unit, cy - Rv.s8 * unit, x + 2 * unit, cy + Rv.s8 * unit, Radius.circular(2 * unit)),
        Paint()..color = scrubColor(e.kind),
      );
    }
    canvas.drawCircle(Offset(at, cy), Rv.s8 * unit, Paint()..color = Rv.text);
  }

  @override
  bool shouldRepaint(ScrubberPainter old) =>
      old.position != position || old.length != length || old.buffered != buffered || old.events != events || old.unit != unit;
}
