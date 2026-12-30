// the Gallery: recorded clips as a grid of cards, newest first, with filters, bulk delete and the
// clip player. It fills the camera area (the menu and status bar stay). Sizes are Rv tokens × Rv.scale

import 'dart:math' show max, min;
import 'dart:ui' as ui show Clip;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/gallery/clip_player.dart';
import 'package:opview/selfdrive/ui/gallery/clip_playback.dart';
import 'package:opview/selfdrive/ui/gallery/export_ui.dart';
import 'package:opview/selfdrive/ui/shell/menu_rail.dart' show formatRecordingTime;
import 'package:opview/services/recorder/clip_store.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'package:opview/services/recorder/web_clip_store.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';

enum ClipFilter { all, week, alerts, starred }

String clipFilterLabel(ClipFilter f) =>
    switch (f) { ClipFilter.all => 'All', ClipFilter.week => 'This week', ClipFilter.alerts => 'With alerts', ClipFilter.starred => 'Starred' };

List<Clip> filterClips(List<Clip> clips, ClipFilter f, DateTime now) => switch (f) {
      ClipFilter.all => clips,
      ClipFilter.week => [for (final c in clips) if (now.difference(c.start) < const Duration(days: 7)) c],
      ClipFilter.alerts => [for (final c in clips) if (c.hasAlert) c],
      ClipFilter.starred => [for (final c in clips) if (c.starred) c],
    };

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today 5:43 PM", "Yesterday 9:15 PM", "Oct 30 7:44 AM"
String formatClipDate(DateTime t, DateTime now) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final time = '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  final day = DateTime(t.year, t.month, t.day), today = DateTime(now.year, now.month, now.day);
  final days = today.difference(day).inDays;
  if (days == 0) return 'Today $time';
  if (days == 1) return 'Yesterday $time';
  return '${_months[t.month - 1]} ${t.day} $time';
}

/// a pill button, at least 44 pt tall (× [k], Rv.scale); [primary]: RiView's green, [danger]: red
/// [icon]: drawn before the text, in its colour
Widget galleryButton(double k, String text, VoidCallback onTap, {Key? key, Color? color, bool danger = false, bool primary = false, Widget? icon}) {
  final fill = primary
      ? Rv.accent
      : danger
          ? Rv.red
          : Rv.raised;
  return Material(
    color: fill,
    shape: const StadiumBorder(),
    child: InkWell(
      key: key,
      onTap: onTap,
      customBorder: const StadiumBorder(),
      child: Container(
        constraints: BoxConstraints(minHeight: Rv.touch * k, minWidth: Rv.touch * k),
        padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k),
        child: Align(
          widthFactor: 1,
          heightFactor: 1,
          child: IconTheme.merge(
            data: IconThemeData(color: color ?? (primary ? Rv.bg : Rv.text), size: Rv.icon * k),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[icon, SizedBox(width: Rv.s8 * k)],
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    style: rvScaled(Rv.body, k).copyWith(color: color ?? (primary ? Rv.bg : Rv.text), fontWeight: FontWeight.w600, height: 1.0)),
              ),
            ]),
          ),
        ),
      ),
    ),
  );
}

/// a pill chip: [Rv.chip] tall to the eye, 44 pt to the finger; [on]: white with dark text; [fill]: as wide as it's given
Widget galleryChip(double k, String text, bool on, VoidCallback onTap, {Key? key, bool fill = false}) {
  return InkWell(
    key: key,
    onTap: onTap,
    customBorder: const StadiumBorder(),
    child: Container(
      constraints: BoxConstraints(minHeight: Rv.touch * k, minWidth: Rv.touch * k),
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: Container(
          height: Rv.chip * k,
          width: fill ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
          decoration: ShapeDecoration(color: on ? Rv.text : Rv.raised, shape: const StadiumBorder()),
          // loose, so the label sets the chip's width; shrunk to fit a narrow share of a phone's width
          child: Center(
            widthFactor: 1,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, maxLines: 1, style: rvScaled(Rv.chipText, k).copyWith(color: on ? Rv.bg : Rv.text2)),
            ),
          ),
        ),
      ),
    ),
  );
}

/// [style] × [k]
TextStyle rvScaled(TextStyle style, double k) => style.copyWith(fontSize: style.fontSize! * k);

class GalleryView extends StatefulWidget {
  final Recorder recorder;
  final ClipPlaybackFactory playback;

  /// load map tiles for a replayed overlay's mini map (off in tests)
  final bool mapTiles;

  const GalleryView({super.key, required this.recorder, this.playback = videoPlayerPlayback, this.mapTiles = true});

  @override
  State<GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<GalleryView> {
  List<Clip>? _clips;
  ClipFilter _filter = ClipFilter.all;
  Clip? _open;
  bool _selecting = false;
  final _selected = <String>{};
  int _seenVersion = -1;

  Recorder get _rec => widget.recorder;

  @override
  void initState() {
    super.initState();
    _rec.addListener(_recorderChanged);
    _load();
  }

  @override
  void dispose() {
    _rec.removeListener(_recorderChanged);
    super.dispose();
  }

  void _recorderChanged() {
    if (_rec.clipsVersion != _seenVersion) _load();
  }

  Future<void> _load() async {
    _seenVersion = _rec.clipsVersion;
    final store = await _rec.store();
    final clips = store == null ? <Clip>[] : await store.list();
    if (!mounted) return;
    setState(() {
      _clips = clips;
      final open = _open;
      if (open != null) _open = clips.where((c) => c.id == open.id).firstOrNull;
      _selected.retainAll(clips.map((c) => c.id));
    });
  }

  Future<void> _star(Clip clip, bool starred) async {
    final store = await _rec.store();
    if (store == null) return;
    final updated = await store.setStarred(clip, starred);
    if (!mounted) return;
    setState(() {
      _clips = [for (final c in _clips ?? <Clip>[]) c.id == clip.id ? updated : c];
      if (_open?.id == clip.id) _open = updated;
    });
  }

  Future<void> _delete(List<Clip> clips) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,  // a short screen (a phone sideways, the keyboard up) scrolls rather than overflows
        title: Text(clips.length == 1 ? 'Delete this clip?' : 'Delete ${clips.length} clips?'),
        // any device: a head unit, a phone or the web app. Exported copies are separate files
        content: Text(clips.length == 1
            ? "It's removed from RiView. A copy you exported stays where you saved it."
            : "They're removed from RiView. Copies you exported stay where you saved them."),
        actions: [
          TextButton(key: const ValueKey('deleteCancel'), onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('deleteConfirm'),
            style: FilledButton.styleFrom(backgroundColor: Rv.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final store = await _rec.store();
    if (store == null) return;
    for (final c in clips) {
      await store.delete(c);
    }
    _open = null;
    _selecting = false;
    _selected.clear();
    await _load();
  }

  /// the player for [clip], or the grid with null; a finished export's toast closes with the page it was on
  void _show(Clip? clip) {
    _rec.exporter.dismiss();  // does nothing while an export runs
    setState(() => _open = clip);
  }

  /// open [clip] in the player; what's no longer in Videos is forgotten
  Future<void> _openClip(Clip clip) async {
    _show(clip);
    final checked = await _rec.exporter.check(clip);
    if (!mounted || identical(checked, clip)) return;
    setState(() {
      _clips = [for (final c in _clips ?? <Clip>[]) c.id == checked.id ? checked : c];
      if (_open?.id == checked.id) _open = checked;
    });
  }

  /// Export: a screen recording goes straight in; a clip with drive data asks what to make
  Future<void> _export(Clip clip) async {
    final x = _rec.exporter;
    if (x.running) return;  // its note shows how far it is
    if (!clip.hasDriveData) {
      // in Videos already: show it there
      final uri = clip.exports[ExportKind.recorded];
      if (uri != null) {
        await _rec.platform.openVideo(uri);
      } else {
        x.start(clip, const [ExportKind.recorded]);
      }
      return;
    }
    final choice = await showExportSheet(context, clip);
    if (choice == null || !mounted) return;
    x.start(clip, choice.kinds, size: choice.size);
  }

  /// Share…: the exported copy (asks which, when there are two)
  Future<void> _share(Clip clip) async {
    final k = await showSharePicker(context, clip);
    final uri = k == null ? null : clip.exports[k];
    if (uri != null) await _rec.platform.shareVideo(uri);
  }

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    return Stack(children: [
      Positioned.fill(child: _page(k)),
      Positioned(
        // across the Gallery inside its margins; the note sizes itself by that space
        left: Rv.edge * k,
        right: Rv.edge * k,
        bottom: Rv.edge * k,
        child: ExportNote(exporter: _rec.exporter, onOpen: (uri) => _rec.platform.openVideo(uri)),
      ),
    ]);
  }

  Widget _page(double k) {
    final open = _open;
    if (open != null) {
      return ClipPlayer(
        key: ValueKey('player_${open.id}'),
        clip: open,
        playback: widget.playback,
        settings: _rec.settings,
        mapTiles: widget.mapTiles,
        onBack: () => _show(null),
        onStar: (s) => _star(open, s),
        onExport: () => _export(open),
        onShare: open.inVideos ? () => _share(open) : null,
        onDelete: () => _delete([open]),
        exporter: _rec.exporter,
      );
    }
    return LayoutBuilder(builder: (context, box) => _grid(k, box));
  }

  Widget _grid(double k, BoxConstraints box) {
    final all = _clips;
    final now = DateTime.now();
    final shown = all == null ? <Clip>[] : filterClips(all, _filter, now);
    final used = (all ?? const <Clip>[]).fold<int>(0, (s, c) => s + c.bytes);
    final gb = _rec.settings.storageLimitGb;
    final limit = gb * 1024 * 1024 * 1024;
    // upright space: the storage gets a card of its own under the filters
    final narrow = box.maxWidth < box.maxHeight;
    final usage = Text('${formatBytes(used)} of $gb GB', key: const ValueKey('galleryUsage'), maxLines: 1, style: rvScaled(Rv.headline, k));
    final rule = Text('Over $gb GB the oldest unstarred clips are removed', style: rvScaled(Rv.subtitle, k).copyWith(color: Rv.text3));
    final meter = Container(
      height: Rv.s4 * k,
      alignment: Alignment.centerLeft,
      decoration: ShapeDecoration(color: Rv.raised, shape: const StadiumBorder()),
      child: FractionallySizedBox(
        widthFactor: limit <= 0 ? 0 : (used / limit).clamp(0.0, 1.0),
        heightFactor: 1,
        child: const DecoratedBox(decoration: ShapeDecoration(color: Rv.accent, shape: StadiumBorder())),
      ),
    );
    final chips = [
      for (final f in ClipFilter.values)
        galleryChip(k, clipFilterLabel(f), f == _filter, () => setState(() => _filter = f), key: ValueKey('galleryFilter_${f.name}'), fill: narrow),
    ];
    return Container(
      key: const ValueKey('galleryView'),
      color: Rv.bg,
      padding: EdgeInsets.fromLTRB(Rv.edge * k, Rv.gap * k, Rv.edge * k, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Gallery', style: rvScaled(Rv.title, k)),
                SizedBox(height: Rv.s2 * k),
                // the same line before the clips are read, so nothing moves when they come
                Text(all == null ? ' ' : '${all.length} ${all.length == 1 ? 'clip' : 'clips'}', maxLines: 1, style: rvScaled(Rv.subtitle, k)),
              ]),
            ),
            // sideways and wide: the storage beside the title
            if (!narrow) ...[
              SizedBox(width: Rv.s16 * k),
              SizedBox(
                width: min(200 * k, box.maxWidth * 0.3),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, child: usage)),
                  SizedBox(height: Rv.s8 * k),
                  meter,
                ]),
              ),
            ],
            SizedBox(width: Rv.s16 * k),
            if (_selecting) ...[
              galleryButton(k, 'Delete (${_selected.length})', () {
                final pick = [
                  for (final c in all ?? <Clip>[])
                    if (_selected.contains(c.id)) c
                ];
                if (pick.isNotEmpty) _delete(pick);
              }, key: const ValueKey('galleryDeleteSelected'), danger: _selected.isNotEmpty),
              SizedBox(width: Rv.s8 * k),
              galleryButton(
                  k,
                  'Cancel',
                  () => setState(() {
                        _selecting = false;
                        _selected.clear();
                      }),
                  key: const ValueKey('gallerySelectCancel')),
            ] else
              galleryButton(k, 'Select', () => setState(() => _selecting = true), key: const ValueKey('gallerySelect')),
          ]),
          SizedBox(height: Rv.s12 * k),
          // upright: the filters share the width; wide: side by side, the storage rule at the right
          if (narrow)
            Row(children: [
              for (final (i, c) in chips.indexed) ...[if (i > 0) SizedBox(width: Rv.s8 * k), Expanded(child: c)],
            ])
          else
            Row(children: [
              Flexible(child: Wrap(spacing: Rv.s8 * k, runSpacing: Rv.s8 * k, children: chips)),
              SizedBox(width: Rv.s16 * k),
              Expanded(child: DefaultTextStyle.merge(textAlign: TextAlign.right, child: rule)),
            ]),
          if (narrow) ...[
            SizedBox(height: Rv.s12 * k),
            Container(
              padding: EdgeInsets.all(Rv.cardPad * k),
              decoration: Rv.cardBox(k),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [usage, SizedBox(width: Rv.s12 * k), Expanded(child: meter)]),
                SizedBox(height: Rv.s8 * k),
                rule,
              ]),
            ),
          ],
          SizedBox(height: Rv.gap * k),
          Expanded(
            child: all == null
                ? const SizedBox.shrink()
                : shown.isEmpty
                    ? _empty(k, all.isEmpty)
                    : LayoutBuilder(builder: (context, c) {
                        final across = max(2, (c.maxWidth / (_thumbMin * k)).floor());
                        final w = (c.maxWidth - Rv.gap * k * (across - 1)) / across;
                        return GridView.builder(
                          // to the screen's edge sideways: the last row clear of the home bar
                          padding: EdgeInsets.only(bottom: Rv.edge * k + MediaQuery.paddingOf(context).bottom),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: across,
                            mainAxisSpacing: Rv.gap * k,
                            crossAxisSpacing: Rv.gap * k,
                            // a 16:9 thumbnail over the title and its line
                            mainAxisExtent: w * 9 / 16 + (Rv.s12 * 2 + Rv.s2) * k + _line(Rv.headline, k) + _line(Rv.subtitle, k),
                          ),
                          itemCount: shown.length,
                          itemBuilder: (context, i) => _card(shown[i], now, k),
                        );
                      }),
          ),
        ],
      ),
    );
  }

  /// a thumbnail's narrowest width: sets how many cards go across
  static const _thumbMin = 180.0;

  /// one line of [s] × [k] at the system text size, so a larger font isn't shrunk back to fit
  double _line(TextStyle s, double k) => MediaQuery.textScalerOf(context).scale(s.fontSize! * k) * s.height!;

  /// nothing to show: an icon in a circle, a title, a line
  Widget _empty(double k, bool none) => Center(
        child: SingleChildScrollView(
          child: Column(key: const ValueKey('galleryEmpty'), mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: Rv.circle * k,
              height: Rv.circle * k,
              decoration: const BoxDecoration(color: Rv.circleFill, shape: BoxShape.circle),
              child: Icon(none ? Icons.video_library_outlined : Icons.filter_alt_outlined, color: Rv.text, size: Rv.icon * k),
            ),
            SizedBox(height: Rv.s16 * k),
            Text(none ? 'No clips yet' : 'No clips here', style: rvScaled(Rv.headline, k)),
            SizedBox(height: Rv.s4 * k),
            Text(none ? 'Tap Record to save the last minute and what follows' : 'None match ${clipFilterLabel(_filter)}',
                textAlign: TextAlign.center, style: rvScaled(Rv.subtitle, k)),
          ]),
        ),
      );

  /// a small dark pill on a thumbnail
  Widget _badge(String? text, Color bg, double k, {Key? key, Color color = Rv.text, IconData? icon}) => Container(
        key: key,
        padding: EdgeInsets.symmetric(horizontal: Rv.s8 * k, vertical: Rv.s4 * k),
        decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
        child: icon != null ? Icon(icon, color: color, size: Rv.chipText.fontSize! * k) : Text(text!, style: rvScaled(Rv.chipText, k).copyWith(color: color)),
      );

  Widget _card(Clip clip, DateTime now, double k) {
    final selected = _selected.contains(clip.id);
    final placeholder = Container(
      color: Rv.raised,
      child: Icon(Icons.movie_outlined, color: Rv.text3, size: Rv.icon * k),
    );
    // "Yesterday" over "9:15 PM · 30 MB": the day fits the card's width at the title's size
    final date = formatClipDate(clip.start, now);
    final split = date.lastIndexOf(' ', date.length - 4);
    final inset = Rv.s8 * k;
    const shade = Color(0xB3000000);
    return Material(
      color: Rv.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rv.rCard * k),
        side: BorderSide(color: selected ? Rv.accent : Rv.line, width: selected ? 2 * k : 1),
      ),
      clipBehavior: ui.Clip.antiAlias,
      child: InkWell(
        key: ValueKey('clip_${clip.id}'),
        onTap: () {
          if (_selecting) {
            setState(() => selected ? _selected.remove(clip.id) : _selected.add(clip.id));
          } else {
            _openClip(clip);
          }
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              // the web: made from the clip's video once and kept in IndexedDB (its paths aren't real files)
              kIsWeb
                  ? FutureBuilder(
                      future: webClipThumbnail(clip.video.path),
                      builder: (_, s) => s.data == null ? placeholder : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
                    )
                  : Image.file(clip.thumbnail, fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder),
              Positioned(right: inset, bottom: inset, child: _badge(formatRecordingTime(clip.duration), shade, k)),
              if (clip.inVideos)
                Positioned(
                    left: inset, bottom: inset, child: _badge('⤓ in Videos', shade, k, key: ValueKey('inVideos_${clip.id}'), color: Rv.accent)),
              if (clip.hasAlert) Positioned(left: inset, top: inset, child: _badge('ALERT', Rv.red, k)),
              if (clip.starred)
                Positioned(right: inset, top: inset, child: _badge(null, shade, k, key: ValueKey('star_${clip.id}'), color: const Color(0xFFFFC83D), icon: Icons.star_rounded)),
              if (_selecting)
                Container(
                  color: selected ? const Color(0x333ADB6D) : const Color(0x33000000),
                  alignment: Alignment.center,
                  child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: selected ? Rv.accent : Rv.text, size: Rv.icon * 1.5 * k),
                ),
            ]),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(Rv.s12 * k, Rv.s12 * k, Rv.s12 * k, Rv.s12 * k),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                  height: _line(Rv.headline, k),
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(date.substring(0, split), style: rvScaled(Rv.headline, k)))),
              SizedBox(height: Rv.s2 * k),
              SizedBox(
                height: _line(Rv.subtitle, k),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('${date.substring(split + 1)} · ${formatBytes(clip.bytes)}', style: rvScaled(Rv.subtitle, k)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
