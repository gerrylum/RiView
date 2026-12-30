// Export to Videos in the Gallery (design: claude/riview-export-to-videos-design.md): the sheet
// that picks what to export, the note that follows it (progress, then a Saved toast with Open in
// Gallery app) and the picker when both versions are in Videos. Sizes are Rv tokens × Rv.scale

import 'dart:async';
import 'dart:math' show min;
import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/gallery/gallery_view.dart' show formatClipDate, galleryButton, galleryChip, rvScaled;
import 'package:opview/selfdrive/ui/shell/menu_rail.dart' show formatRecordingTime;
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/services/recorder/clip_export.dart';
import 'package:opview/services/recorder/clip_store.dart';

/// the app the exports land in: the iPhone's Photos on the web
final String _videosApp = kIsWeb ? 'Photos' : 'Videos';

/// how long the Saved toast stays
const exportToastTime = Duration(seconds: 5);

// the Saved toast: a subtle green (white text 14:1 on it, its edge 3:1 against the page)
const _successFill = Color(0xFF14301F);
const _successEdge = Color(0xFF2F6B47);
const _successButton = Color(0xFF1E4A31);

/// a row to tick (or pick) in the sheets
Widget _option(double k, {required Key key, required bool on, required bool radio, required String title, String? detail, String? tag, required VoidCallback onTap}) {
  return Padding(
    padding: EdgeInsets.only(bottom: Rv.s12 * k),
    child: Material(
      color: Rv.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Rv.rControl * k),
        side: BorderSide(color: on ? Rv.accent : Colors.transparent, width: 2 * k),
      ),
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(Rv.rControl * k),
        child: Padding(
          padding: EdgeInsets.all(Rv.cardPad * k),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
              radio ? (on ? Icons.radio_button_checked : Icons.radio_button_unchecked) : (on ? Icons.check_box : Icons.check_box_outline_blank),
              color: on ? Rv.accent : Rv.text3,
              size: Rv.icon * k,
            ),
            SizedBox(width: Rv.s12 * k),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: Rv.s8 * k, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(title, style: rvScaled(Rv.headline, k)),
                  if (tag != null) Text(tag, style: rvScaled(Rv.subtitle, k).copyWith(color: Rv.text3)),
                ]),
                if (detail != null) ...[
                  SizedBox(height: Rv.s4 * k),
                  Text(detail, style: rvScaled(Rv.subtitle, k)),
                ],
              ]),
            ),
          ]),
        ),
      ),
    ),
  );
}

Widget _sheet(double k, {required Key key, required List<Widget> children}) => Dialog(
      key: key,
      backgroundColor: Rv.card,
      insetPadding: EdgeInsets.symmetric(horizontal: Rv.edge * k, vertical: Rv.s24 * k),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.around(Rv.s24) * k), side: const BorderSide(color: Rv.line)),
      // narrow space: the whole width; wide: at most 60% of it
      child: LayoutBuilder(
        builder: (context, c) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: c.maxWidth < 2 * Rv.cardMin * k ? c.maxWidth : min(560 * k, c.maxWidth * 0.6)),
          // a short screen (a phone sideways) scrolls the sheet rather than cutting it
          child: SingleChildScrollView(
            padding: EdgeInsets.all(Rv.s24 * k),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ),
    );

/// what to export of a "Camera + drive data" clip: the kinds ticked and the overlay's size
class ExportChoice {
  final List<ExportKind> kinds;
  final Size size;
  const ExportChoice(this.kinds, this.size);
}

/// the sheet for a clip with drive data (a screen recording has nothing to choose)
Future<ExportChoice?> showExportSheet(BuildContext context, Clip clip) => showDialog<ExportChoice>(
      context: context,
      builder: (context) => _ExportSheet(clip: clip),
    );

class _ExportSheet extends StatefulWidget {
  final Clip clip;
  const _ExportSheet({required this.clip});

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  // what's in Videos already starts unticked
  late final _kinds = <ExportKind>{
    if (!widget.clip.exports.containsKey(ExportKind.overlay)) ExportKind.overlay,
    if (widget.clip.exports.containsKey(ExportKind.overlay) && !widget.clip.exports.containsKey(ExportKind.camera)) ExportKind.camera,
  };
  Size _size = exportSizes.first;

  void _toggle(ExportKind k) => setState(() => _kinds.contains(k) ? _kinds.remove(k) : _kinds.add(k));

  String _minutes(Duration d) {
    // about 1 to 1.5 times the clip's length on the head unit
    final lo = (d.inSeconds / 60).ceil(), hi = (d.inSeconds * 1.5 / 60).ceil();
    return lo >= hi ? '≈ $lo min to prepare' : '≈ $lo–$hi min to prepare';
  }

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context), clip = widget.clip;
    final names = [for (final x in ExportKind.values) if (_kinds.contains(x)) exportName(clip, x)];
    String? inVideos(ExportKind x) => clip.exports.containsKey(x) ? 'in $_videosApp ✓' : null;
    return _sheet(k, key: const ValueKey('exportSheet'), children: [
      Text('Export to $_videosApp', style: rvScaled(Rv.title, k)),
      SizedBox(height: Rv.s4 * k),
      Text('${formatClipDate(clip.start, DateTime.now())} · ${formatRecordingTime(clip.duration)} · saved to ${kIsWeb ? 'Photos' : 'the Android Gallery'}, ready to share from there',
          style: rvScaled(Rv.subtitle, k)),
      SizedBox(height: Rv.s20 * k),
      _option(k,
          key: const ValueKey('exportOverlay'),
          on: _kinds.contains(ExportKind.overlay),
          radio: false,
          title: exportKindLabel(ExportKind.overlay),
          detail: 'Path, lead car, speed, max and speed limit drawn into the video, as in the player.',
          tag: inVideos(ExportKind.overlay) ?? _minutes(clip.duration),
          onTap: () => _toggle(ExportKind.overlay)),
      _option(k,
          key: const ValueKey('exportCamera'),
          on: _kinds.contains(ExportKind.camera),
          radio: false,
          title: exportKindLabel(ExportKind.camera),
          detail: 'Just the road, a copy of the recording.',
          tag: inVideos(ExportKind.camera) ?? 'ready in seconds',
          onTap: () => _toggle(ExportKind.camera)),
      Wrap(spacing: Rv.s8 * k, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Overlay size', style: rvScaled(Rv.subtitle, k)),
        for (final s in exportSizes)
          galleryChip(k, exportSizeLabel(s), _size == s, () => setState(() => _size = s), key: ValueKey('exportSize_${s.width.round()}')),
      ]),
      SizedBox(height: Rv.s12 * k),
      // the same line whatever is ticked, so the buttons don't move
      Text(names.isEmpty ? 'Tick what to export' : 'Saved in ${kIsWeb ? 'Photos' : 'Videos › RiView'} as ${names.join(', ')}',
          style: rvScaled(Rv.subtitle, k).copyWith(color: Rv.text3)),
      SizedBox(height: Rv.s20 * k),
      Wrap(alignment: WrapAlignment.end, spacing: Rv.s12 * k, runSpacing: Rv.s8 * k, children: [
        galleryButton(k, 'Cancel', () => Navigator.of(context).pop(), key: const ValueKey('exportSheetCancel')),
        Opacity(
          opacity: _kinds.isEmpty ? 0.4 : 1,
          child: galleryButton(k, 'Export', () {
            if (_kinds.isEmpty) return;
            Navigator.of(context).pop(ExportChoice([for (final x in ExportKind.values) if (_kinds.contains(x)) x], _size));
          }, key: const ValueKey('exportStart'), primary: true),
        ),
      ]),
    ]);
  }
}

/// which exported version to share, when there's more than one
Future<ExportKind?> showSharePicker(BuildContext context, Clip clip) {
  final kinds = [for (final k in ExportKind.values) if (clip.exports.containsKey(k)) k];
  if (kinds.isEmpty) return Future.value(null);
  if (kinds.length == 1) return Future.value(kinds.single);
  return showDialog<ExportKind>(
    context: context,
    builder: (context) {
      final k = Rv.scale(context);
      var pick = kinds.first;  // the overlay one, when there is one
      return StatefulBuilder(
        builder: (context, setState) => _sheet(k, key: const ValueKey('sharePicker'), children: [
          Text('Share which video?', style: rvScaled(Rv.title, k)),
          SizedBox(height: Rv.s4 * k),
          Text(kIsWeb ? 'Both are in Photos' : 'Both are in Videos › RiView', style: rvScaled(Rv.subtitle, k)),
          SizedBox(height: Rv.s20 * k),
          for (final x in kinds)
            _option(k,
                key: ValueKey('share_${x.name}'),
                on: pick == x,
                radio: true,
                title: exportKindLabel(x),
                detail: exportName(clip, x),
                onTap: () => setState(() => pick = x)),
          SizedBox(height: Rv.s8 * k),
          Wrap(alignment: WrapAlignment.end, spacing: Rv.s12 * k, runSpacing: Rv.s8 * k, children: [
            galleryButton(k, 'Cancel', () => Navigator.of(context).pop(), key: const ValueKey('sharePickerCancel')),
            galleryButton(k, 'Share…', () => Navigator.of(context).pop(pick), key: const ValueKey('sharePickerGo'), primary: true),
          ]),
        ]),
      );
    },
  );
}

/// the note at the bottom right while an export runs, and the toast when it's done
class ExportNote extends StatefulWidget {
  final ClipExporter exporter;
  final void Function(String uri) onOpen;

  const ExportNote({super.key, required this.exporter, required this.onOpen});

  @override
  State<ExportNote> createState() => _ExportNoteState();
}

class _ExportNoteState extends State<ExportNote> {
  Timer? _timer;
  ExportJob? _timed;

  ClipExporter get exporter => widget.exporter;

  @override
  void initState() {
    super.initState();
    exporter.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    exporter.removeListener(_sync);
    _timer?.cancel();
    // leaving the Gallery closes a finished note for good (after this frame: the tree is locked now)
    final j = exporter.job;
    if (j != null && !j.running) scheduleMicrotask(() => exporter.job == j ? exporter.dismiss() : null);
    super.dispose();
  }

  /// a toast (saved, or not saved) goes by itself after a while; a new job (or none) drops the old timer
  void _sync() {
    final j = exporter.job;
    final done = j != null && (j.phase == ExportPhase.done || j.backedOut) ? j : null;
    if (done == _timed) return;
    _timer?.cancel();
    _timed = done;
    _timer = done == null
        ? null
        : Timer(exportToastTime, () {
            if (exporter.job == done) exporter.dismiss();
          });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: exporter,
      builder: (context, _) {
        final j = exporter.job;
        // the iPhone's share sheet opens at once: no saving note before it
        final shown = j != null && (j.phase == ExportPhase.cancelled ? j.backedOut : !(kIsWeb && j.running));
        // gallery_view.dart gives the Gallery's width inside its margins: narrow, all of it; wide, half of it at the
        // right. Sized here, outside the switcher, so the slide is a fraction of the note, not of the Gallery
        final k = Rv.scale(context);
        return LayoutBuilder(builder: (context, c) => Align(
          alignment: Alignment.bottomRight,
          heightFactor: 1,
          child: SizedBox(
            width: c.maxWidth < 2 * Rv.cardMin * k ? c.maxWidth : min(480 * k, c.maxWidth * 0.5),
            child: AnimatedSwitcher(
          // a short slide in from the right with a fade, and back out the same way; none with Reduce Motion
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0.12, 0), end: Offset.zero).animate(a), child: child),
          ),
          layoutBuilder: (current, previous) =>
              Stack(alignment: Alignment.bottomRight, fit: StackFit.passthrough, children: [...previous, if (current != null) current]),
          // one key per job: saving turns into saved in place, without sliding again
          child: shown ? KeyedSubtree(key: ObjectKey(j), child: _note(context, j)) : const SizedBox.shrink(),
        ))));
      },
    );
  }

  Widget _note(BuildContext context, ExportJob j) {
    final k = Rv.scale(context);
    final saved = j.phase == ExportPhase.done;
    final radius = BorderRadius.circular(Rv.rCard * k);
    return Container(
      key: const ValueKey('exportNote'),
      padding: EdgeInsets.all(Rv.cardPad * k),
      decoration: BoxDecoration(
        color: saved ? _successFill : Rv.raised,
        borderRadius: radius,
        border: Border.all(color: saved ? _successEdge : Rv.line),
        boxShadow: [BoxShadow(color: Colors.black54, blurRadius: Rv.s24 * k)],
      ),
      child: j.backedOut
          ? _notSaved(k)
          : switch (j.phase) {
              ExportPhase.running => _running(j, k),
              ExportPhase.done => _done(j, k),
              _ => _failed(j, k),
            },
    );
  }

  /// the share sheet was closed without saving: a small note, no button, as tall as the saved toast
  Widget _notSaved(double k) => ConstrainedBox(
        constraints: BoxConstraints(minHeight: Rv.touch * k),
        child: Row(children: [
          Icon(Icons.info_outline, color: Rv.text2, size: Rv.icon * k),
          SizedBox(width: Rv.s12 * k),
          Expanded(child: Text('Not saved to $_videosApp', key: const ValueKey('exportNotSaved'), style: rvScaled(Rv.headline, k))),
        ]),
      );

  /// the title and Cancel over a thin bar, what it's doing under it
  Widget _running(ExportJob j, double k) {
    final x = j.current;
    final title = j.waiting
        ? 'Waiting for Record to finish the clip'
        : x == ExportKind.overlay
            ? 'Exporting with the overlay'
            : 'Saving to $_videosApp';
    final status = [
      if (!j.waiting && x == ExportKind.overlay)
        j.left == null ? 'Starting…' : '${formatRecordingTime(j.done)} of ${formatRecordingTime(j.clip.duration)} · about ${formatTimeLeft(j.left!)} left',
      if (!j.waiting && x != ExportKind.overlay) 'Copying…',
      for (final s in j.saved.keys) '${exportKindLabel(s)}: saved ✓',
    ].join(' · ');
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: rvScaled(Rv.headline, k)),
            // one line kept even when empty, so the note doesn't change height as it goes
            Text(status.isEmpty ? ' ' : status, style: rvScaled(Rv.subtitle, k)),
          ]),
        ),
        SizedBox(width: Rv.s12 * k),
        galleryButton(k, 'Cancel', exporter.cancel, key: const ValueKey('exportCancel')),
      ]),
      SizedBox(height: Rv.s12 * k),
      ClipRRect(
        borderRadius: BorderRadius.circular(Rv.rPill),
        child: LinearProgressIndicator(
          key: const ValueKey('exportProgress'),
          value: j.progress,
          minHeight: Rv.s4 * k,
          color: Rv.accent,
          backgroundColor: Rv.circleFill,
        ),
      ),
    ]);
  }

  Widget _done(ExportJob j, double k) {
    // the overlay one first, as in the share picker
    final first = j.saved[ExportKind.overlay] ?? j.saved.values.first;
    return Row(children: [
      Container(
        width: Rv.icon * k,
        height: Rv.icon * k,
        decoration: const BoxDecoration(color: Rv.accent, shape: BoxShape.circle),
        child: Icon(Icons.check, color: _successFill, size: Rv.iconSmall * k),
      ),
      SizedBox(width: Rv.s12 * k),
      Expanded(child: Text(kIsWeb ? 'Saved to Photos' : 'Saved to Videos › RiView', style: rvScaled(Rv.headline, k))),
      SizedBox(width: Rv.s12 * k),
      // at most half the toast, its label on two lines if it must be (a narrow phone upright)
      Flexible(
        child: Material(
          color: _successButton,
          shape: const StadiumBorder(),
          child: InkWell(
            key: const ValueKey('exportOpen'),
            onTap: () {
              widget.onOpen(first);
              exporter.dismiss();
            },
            customBorder: const StadiumBorder(),
            child: Container(
              constraints: BoxConstraints(minHeight: Rv.touch * k),
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k, vertical: Rv.s4 * k),
              child: Text(kIsWeb ? 'Open in Photos' : 'Open in Gallery app',
                  textAlign: TextAlign.center, style: rvScaled(Rv.body, k).copyWith(fontWeight: FontWeight.w600, height: 1.15)),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _failed(ExportJob j, double k) {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Export didn\'t finish', style: rvScaled(Rv.headline, k)),
      SizedBox(height: Rv.s4 * k),
      Text(
        [j.error ?? 'Something went wrong', if (j.saved.isNotEmpty) '${j.saved.keys.map(exportKindLabel).join(', ')}: saved ✓'].join(' · '),
        style: rvScaled(Rv.subtitle, k),
      ),
      SizedBox(height: Rv.s12 * k),
      Align(alignment: Alignment.centerRight, child: galleryButton(k, 'OK', exporter.dismiss, key: const ValueKey('exportOk'))),
    ]);
  }
}
