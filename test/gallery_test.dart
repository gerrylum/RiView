// the Gallery and the clip player

import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/gallery/clip_playback.dart';
import 'package:opview/selfdrive/ui/gallery/clip_player.dart';
import 'package:opview/selfdrive/ui/gallery/export_ui.dart' show exportToastTime;
import 'package:opview/selfdrive/ui/gallery/gallery_view.dart';
import 'package:opview/selfdrive/ui/onroad/augmented_road_view.dart';
import 'package:opview/selfdrive/ui/shell/menu_rail.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';
import 'package:opview/services/recorder/clip_export.dart';
import 'package:opview/services/recorder/clip_store.dart';
import 'package:opview/services/recorder/drive_data.dart';
import 'package:opview/services/recorder/recorder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_recorder.dart';

class FakePlayback extends ChangeNotifier implements ClipPlayback {
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(seconds: 134);
  @override
  bool playing = false;
  @override
  bool ready = false;
  final seeks = <Duration>[];

  @override
  Future<void> init() async {
    ready = true;
    notifyListeners();
  }

  @override
  double aspectRatio = 1770 / 1000;

  @override
  Future<void> play() async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration d) async {
    seeks.add(d);
    position = d;
    notifyListeners();
  }

  @override
  Widget view() => const ColoredBox(key: ValueKey('fakeVideo'), color: Colors.grey);

  @override
  Future<void> dispose() async => super.dispose();
}

/// overlay frames for Export, without painting
class _StillFrames implements OverlayFrames {
  @override
  Future<OverlayFrame> at(Duration t) async => OverlayFrame(Uint8List(16), 2, 2, const Rect.fromLTWH(0, 0, 2, 2));

  @override
  void dispose() {}
}

/// let the (in-memory) clip store's futures finish
Future<void> _io(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
}

/// a toast's slide in or out, and a little over
const _slide = Duration(milliseconds: 300);

void _screen(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  test('clip dates', () {
    final now = DateTime(2026, 11, 4, 18, 0);
    expect(formatClipDate(DateTime(2026, 11, 4, 17, 43), now), 'Today 5:43 PM');
    expect(formatClipDate(DateTime(2026, 11, 3, 21, 15), now), 'Yesterday 9:15 PM');
    expect(formatClipDate(DateTime(2026, 10, 30, 7, 44), now), 'Oct 30 7:44 AM');
    expect(formatClipDate(DateTime(2026, 10, 30, 0, 5), now), 'Oct 30 12:05 AM');
    expect(formatClipDate(DateTime(2026, 10, 30, 12, 5), now), 'Oct 30 12:05 PM');
  });

  test('filters', () {
    final now = DateTime(2026, 11, 4);
    Clip c(int daysAgo, {bool alert = false, bool starred = false}) => Clip(
          video: File('/x/$daysAgo.mp4'),
          start: now.subtract(Duration(days: daysAgo)),
          duration: Duration.zero,
          starred: starred,
          events: alert ? const [DriveEvent(Duration.zero, DriveEventKind.alert)] : const [],
        );
    final clips = [c(0, alert: true), c(3, starred: true), c(10)];
    expect(filterClips(clips, ClipFilter.all, now).length, 3);
    expect(filterClips(clips, ClipFilter.week, now).length, 2);
    expect(filterClips(clips, ClipFilter.alerts, now).single.start, clips[0].start);
    expect(filterClips(clips, ClipFilter.starred, now).single.start, clips[1].start);
  });

  test('scrubber positions', () {
    const len = Duration(seconds: 100);
    expect(ScrubberPainter.xFor(Duration.zero, len, 500), 0);
    expect(ScrubberPainter.xFor(const Duration(seconds: 50), len, 500), 250);
    expect(ScrubberPainter.xFor(const Duration(seconds: 200), len, 500), 500);
    expect(ScrubberPainter.xFor(const Duration(seconds: 5), Duration.zero, 500), 0);
  });

  group('rail', () {
    for (final (badge, text) in [
      (const BufferBadge(Duration(seconds: 60)), '1:00'),  // the column: 'last' over '1:00'
      (const RecordingBadge(Duration(seconds: 134), Duration(minutes: 5)), '2:14'),
      (const SavedBadge(Duration(seconds: 134)), '✓ Saved'),
    ]) {
      testWidgets('Record shows $text', (tester) async {
        _screen(tester, 1920, 1000);
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: Row(children: [MenuRail(record: badge, onSelect: (_) {})])),
        ));
        expect(find.text(text), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  // (a running clip's 'of 5:00' is wider than the column in the test font's square glyphs, so only these two here)
  for (final badge in const <RecordBadge?>[null, BufferBadge(Duration(seconds: 60))]) {
    testWidgets('the menu column: the same gap after every entry (Record badge: $badge)', (tester) async {
      for (final (w, h) in const [(1024.0, 600.0), (1920.0, 1080.0), (852.0, 393.0)]) {
        _screen(tester, w, h);
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: Row(children: [MenuRail(record: badge, onSelect: (_) {})]))));
        // what shows: from the last line of an entry (its name, or Record's badge) to the next entry's icon
        final tabs = [for (final i in MenuItem.values.where((i) => i != MenuItem.exit)) find.byKey(ValueKey('menu_${i.name}'))];
        double lastLine(Finder tab) =>
            find.descendant(of: tab, matching: find.byType(RichText)).evaluate().map((e) => tester.getRect(find.byElementPredicate((x) => x == e)).bottom).reduce(max);
        double icon(Finder tab) => tester.getRect(find.descendant(of: tab, matching: find.byWidgetPredicate((w) => w is Icon || w is RoadIcon)).first).top;
        final gaps = [for (var i = 1; i < tabs.length; i++) icon(tabs[i]) - lastLine(tabs[i - 1])];
        for (final g in gaps) {
          expect(g, closeTo(gaps.first, 0.5), reason: '${w}x$h $gaps');
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  group('gallery', () {
    late FakeRecorderPlatform platform;
    late MemoryClipStore store;
    late Recorder recorder;
    late FakePlayback playback;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      platform = FakeRecorderPlatform(dir: '/memory');
      store = MemoryClipStore();
      recorder = Recorder(platform: platform, settings: AppSettings(), uiState: UIState(), store: store);
      playback = FakePlayback();
      final now = DateTime.now();
      for (final (i, alert, starred) in [(0, true, false), (1, false, true), (2, false, false)]) {
        final start = now.subtract(Duration(hours: i * 30));
        await store.save(Clip(
          video: File('/memory/${start.millisecondsSinceEpoch}.mp4'),
          start: start,
          duration: Duration(seconds: 60 + i * 30),
          buffered: const Duration(seconds: 60),
          starred: starred,
          events: alert ? const [DriveEvent(Duration(seconds: 70), DriveEventKind.alert)] : const [],
          bytes: 1000 * (i + 1),
        ));
      }
    });
    tearDown(() => recorder.dispose());

    Future<void> show(WidgetTester tester, {double w = 1770, double h = 916}) async {
      _screen(tester, w, h);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: GalleryView(recorder: recorder, playback: (_) => playback)),
      ));
      // the clips are read from disk
      await _io(tester);
    }

    testWidgets('clips newest first, with alert, star, length and usage', (tester) async {
      await show(tester);
      expect(find.textContaining('3 clips'), findsOneWidget);
      final cards = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_'));
      expect(cards, findsNWidgets(3));
      expect(find.text('ALERT'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.text('1:00'), findsOneWidget);
      expect(find.text('2:00'), findsOneWidget);
      expect(find.textContaining('of 10 GB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone held upright: two across on the 16 pt margin, 44 pt buttons; the player\'s actions at the bottom', (tester) async {
      await show(tester, w: 393, h: 700);
      final cards = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_'));
      final first = tester.getRect(cards.at(0)), second = tester.getRect(cards.at(1));
      expect(first.left, 16);
      expect(second.right, closeTo(393 - 16, 0.5));
      expect(second.top, first.top);
      expect(tester.getRect(find.byKey(const ValueKey('gallerySelect'))).height, greaterThanOrEqualTo(44));
      await tester.tap(cards.first);
      await _io(tester);
      final video = tester.getRect(find.byKey(const ValueKey('clipScrubber')));
      final delete = tester.getRect(find.byKey(const ValueKey('clipDelete')));
      for (final k in ['clipBack', 'clipStar', 'clipExport', 'clipDelete']) {
        expect(tester.getRect(find.byKey(ValueKey(k))).height, greaterThanOrEqualTo(44), reason: k);
      }
      expect(delete.top, greaterThan(video.bottom));
      expect(delete.bottom, closeTo(700 - 16, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone held upright, a whole-screen iPhone clip: the video shrinks so the actions stay on screen', (tester) async {
      playback.aspectRatio = 1290 / 2796;
      await show(tester, w: 393, h: 700);
      await tester.tap(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).first);
      await _io(tester);
      final scrubber = tester.getRect(find.byKey(const ValueKey('clipScrubber')));
      final delete = tester.getRect(find.byKey(const ValueKey('clipDelete')));
      expect(delete.top, greaterThan(scrubber.bottom));
      expect(delete.bottom, closeTo(700 - 16, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone: Star, Share and Delete round icon buttons beside Export, the legend clear of them', (tester) async {
      // the longest labels: starred, and in Videos (so Share shows)
      final start = DateTime.now();
      await store.save(Clip(
          video: File('/memory/${start.millisecondsSinceEpoch}.mp4'),
          start: start,
          duration: const Duration(seconds: 60),
          starred: true,
          exports: const {ExportKind.recorded: 'content://videos/1'}));
      for (final saved in [false, true]) {
        for (final aspect in [16 / 9, 1290 / 2796]) {
          for (final (w, h) in const [(375.0, 667.0), (393.0, 700.0), (844.0, 390.0)]) {
            final why = 'saved $saved, aspect ${aspect.toStringAsFixed(2)}, ${w}x$h';
            await tester.pumpWidget(const SizedBox());  // a fresh gallery, the player closed
            playback = FakePlayback()..aspectRatio = aspect;
            await show(tester, w: w, h: h);
            final cards = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_'));
            await tester.tap(saved ? find.byKey(ValueKey('clip_${start.millisecondsSinceEpoch}')) : cards.at(1));
            await _io(tester);
            expect(tester.takeException(), isNull, reason: why);
            expect(find.text(saved ? 'Saved' : 'Export'), findsOneWidget, reason: why);
            expect(find.byIcon(saved ? Icons.check_rounded : Icons.download_rounded), findsOneWidget, reason: why);
            final star = tester.getRect(find.byKey(const ValueKey('clipStar')));
            final export = tester.getRect(find.byKey(const ValueKey('clipExport')));
            final delete = tester.getRect(find.byKey(const ValueKey('clipDelete')));
            expect(delete.size, const Size(Rv.circle, Rv.circle), reason: why);
            expect(find.byIcon(Icons.delete_outline), findsOneWidget, reason: why);
            expect(find.byTooltip('Delete'), findsOneWidget, reason: why);
            expect(star.height, Rv.circle, reason: why);
            // Export beside Star, either way up
            expect(export.left - star.right, Rv.gap, reason: why);
            // (sideways they're in the top row, not shrunk to fit: still 44 pt)
            expect(delete.right, lessThanOrEqualTo(w - 16 + 0.5), reason: why);
            if (saved) {
              final share = tester.getRect(find.byKey(const ValueKey('clipShare')));
              expect(share.size, const Size(Rv.circle, Rv.circle), reason: why);
              expect(find.byTooltip('Share'), findsOneWidget, reason: why);
              expect(delete.left - share.right, Rv.gap, reason: why);
              expect(share.left, greaterThanOrEqualTo(export.right + 12), reason: why);
            } else {
              expect(find.byKey(const ValueKey('clipShare')), findsNothing, reason: why);
            }
            final legend = tester.getRect(find.ancestor(of: find.text('from before Record'), matching: find.byType(Wrap)));
            final scrubber = tester.getRect(find.byKey(const ValueKey('clipScrubber')));
            // upright the legend is under the scrubber; sideways it's in the column beside it
            if (h > w) expect(legend.top - scrubber.bottom, greaterThanOrEqualTo(12), reason: why);
            if (h > w) {
              // upright: the actions along the bottom, the legend well above them
              expect(delete.bottom, closeTo(h - 16, 0.5), reason: why);
              expect(delete.right, closeTo(w - 16, 0.5), reason: why);
              expect(star.left, 16, reason: why);
              expect(delete.top - legend.bottom, greaterThanOrEqualTo(24), reason: why);
            } else {
              // sideways nothing scrolls: the legend, Export and the round buttons on the left; the video and its scrubber
              // on the right, all on the screen
              expect(find.byType(Scrollable), findsNothing, reason: why);
              expect(scrubber.bottom, lessThanOrEqualTo(h + 0.5), reason: why);
              expect(delete.bottom, lessThanOrEqualTo(h + 0.5), reason: why);
              expect(scrubber.left, greaterThan(export.right), reason: why);
              expect(export.top - legend.bottom, greaterThanOrEqualTo(12), reason: why);
            }
          }
        }
      }
    });

    testWidgets('filters', (tester) async {
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('galleryFilter_alerts')));
      await tester.pump();
      expect(find.text('ALERT'), findsOneWidget);
      expect(find.text('1:30'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('galleryFilter_starred')));
      await tester.pump();
      expect(find.text('1:30'), findsOneWidget);
      expect(find.text('1:00'), findsNothing);
    });

    testWidgets('select and delete', (tester) async {
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('gallerySelect')));
      await tester.pump();
      final first = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).first;
      await tester.tap(first);
      await tester.pump();
      expect(find.text('Delete (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('galleryDeleteSelected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('deleteConfirm')));
      await tester.pump();
      await _io(tester);
      await tester.pumpAndSettle();
      expect(store.clips.length, 2);
      expect(find.textContaining('2 clips'), findsOneWidget);
    });

    testWidgets('the player: plays, seeks on the scrubber, stars, shares, goes back', (tester) async {
      await show(tester);
      await tester.tap(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).first);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('clipPlayer')), findsOneWidget);
      expect(find.byKey(const ValueKey('fakeVideo')), findsOneWidget);
      expect(playback.playing, isTrue);
      // tap the middle of the scrubber
      await tester.tap(find.byKey(const ValueKey('clipScrubber')));
      expect(playback.seeks.single.inSeconds, closeTo(67, 2));
      // not in Videos yet: no Share
      expect(find.byKey(const ValueKey('clipShare')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('clipStar')));
      await _io(tester);
      expect(find.byTooltip('Starred'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('clipBack')));
      await tester.pump();
      expect(find.byKey(const ValueKey('galleryView')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a camera + drive data clip: the overlay drawn over the video follows it, and turns off', (tester) async {
      _screen(tester, 1770, 916);
      final start = DateTime(2026, 11, 18, 9);
      final lines = [
        for (var i = 0; i < 100; i++)
          DriveLine(start.millisecondsSinceEpoch + i * 100, 'carState', '{"type": "carState", "data": {"vEgo": ${i / 10}}}'),
      ];
      final clip = Clip(video: File('/memory/1.mp4'), start: start, duration: const Duration(seconds: 10), hasDriveData: true);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ClipPlayer(
            clip: clip,
            playback: (_) => playback,
            settings: AppSettings(),
            loadDriveData: (_) async => lines,
            mapTiles: false,
            onBack: () {},
            onStar: (_) {},
            onExport: () {},
            onDelete: () {},
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      final overlay = find.byKey(const ValueKey('clipOverlay'));
      expect(overlay, findsOneWidget);
      expect(find.byKey(const ValueKey('fakeVideo')), findsOneWidget);
      expect(playback.playing, isTrue);
      // the player has not said where it is yet: the overlay goes by the time since it started
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(tester.widget<AugmentedRoadView>(overlay).uiState.vEgo, closeTo(2.0, 0.15));
      // paused and scrubbed back: the overlay goes with it
      await playback.pause();
      await playback.seekTo(const Duration(seconds: 5));
      await tester.pump();
      expect(tester.widget<AugmentedRoadView>(overlay).uiState.vEgo, 5.0);
      await tester.tap(find.byKey(const ValueKey('clipOverlayToggle')));
      await tester.pump();
      expect(overlay, findsNothing);
      expect(find.byTooltip('Camera only'), findsOneWidget);
      expect(find.byKey(const ValueKey('fakeVideo')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Export: a screen recording goes straight into Videos, then Share… sends that copy', (tester) async {
      await show(tester);
      await tester.tap(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).first);
      await _io(tester);
      expect(find.text('Export'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('clipExport')));
      await _io(tester);
      await _io(tester);
      expect(find.byKey(const ValueKey('exportSheet')), findsNothing);  // nothing to choose
      expect(platform.calls.where((c) => c.startsWith('saveToVideos')).length, 1);
      expect(find.text('Saved to Videos › RiView'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('clipShare')));
      await _io(tester);
      expect(platform.calls.last, startsWith('shareVideo content://'));
      // the toast: no OK or Share… of its own (Share… is in the player)
      expect(find.byKey(const ValueKey('exportOk')), findsNothing);
      expect(find.byKey(const ValueKey('exportShare')), findsNothing);
      expect(find.text('Open in Gallery app'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exportOpen')));
      expect(platform.calls.last, startsWith('openVideo content://'));
      await tester.pump();
      await tester.pump(_slide);
      expect(find.byKey(const ValueKey('exportNote')), findsNothing);  // Open closes it too
      // back in the grid: marked
      await tester.tap(find.byKey(const ValueKey('clipBack')));
      await _io(tester);
      expect(find.text('⤓ in Videos'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Export: a camera + drive data clip asks what to make; Share… asks which', (tester) async {
      recorder.dispose();
      recorder = Recorder(
        platform: platform,
        settings: AppSettings(),
        uiState: UIState(),
        store: store,
        overlayFrames: (c, size, settings) async => _StillFrames(),
      );
      final start = DateTime.now().subtract(const Duration(minutes: 5));
      await store.save(Clip(video: File('/memory/${start.millisecondsSinceEpoch}.mp4'), start: start, duration: const Duration(seconds: 2), hasDriveData: true));
      await show(tester);
      await tester.tap(find.byKey(ValueKey('clip_${start.millisecondsSinceEpoch}')));
      await _io(tester);
      await tester.tap(find.byKey(const ValueKey('clipExport')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exportSheet')), findsOneWidget);
      expect(find.text('1280×720'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exportCamera')));  // the overlay is ticked already
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('exportStart')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 10; i++) {
        await _io(tester);
      }
      expect(platform.calls.where((c) => c.startsWith('export') || c.startsWith('saveToVideos')).toList(), [
        'exportBegin 1280x720@20',
        startsWith('exportEnd RiView'),
        startsWith('saveToVideos RiView'),
      ]);
      expect(platform.frames.length, 40);
      expect(find.text('Saved to Videos › RiView'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('clipShare')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sharePicker')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sharePickerGo')));
      await tester.pumpAndSettle();
      expect(platform.calls.last, startsWith('shareVideo content://'));
      // the Saved toast goes by itself
      expect(find.byKey(const ValueKey('exportNote')), findsOneWidget);
      await tester.pump(exportToastTime);
      await tester.pump(_slide);
      expect(find.byKey(const ValueKey('exportNote')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the Saved toast fits a phone either way up and a head unit, by the Gallery width', (tester) async {
      // a different clip each time: one in Videos already would just open
      for (final (i, (w, h)) in const [(375.0, 667.0), (1770.0, 916.0), (844.0, 390.0)].indexed) {
        final why = '${w}x$h';
        // narrower than two cards inside its 16 pt margins: across the Gallery; wider: half of it at the right
        final across = w - 32 < 2 * Rv.cardMin;
        await tester.pumpWidget(const SizedBox());
        playback = FakePlayback();
        await show(tester, w: w, h: h);
        await tester.tap(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).at(i));
        await _io(tester);
        await tester.tap(find.byKey(const ValueKey('clipExport')));
        await _io(tester);
        await _io(tester);
        await tester.pump(_slide);  // in place once it has slid in
        expect(find.text('Saved to Videos › RiView'), findsOneWidget, reason: why);
        expect(tester.takeException(), isNull, reason: why);
        final note = tester.getRect(find.byKey(const ValueKey('exportNote')));
        final open = tester.getRect(find.byKey(const ValueKey('exportOpen')));
        expect(note.left, greaterThanOrEqualTo(0), reason: why);
        expect(open.right, lessThanOrEqualTo(note.right), reason: why);
        if (across) {
          // across the Gallery inside its 16 pt margins
          expect(note.left, 16, reason: why);
          expect(note.right, w - 16, reason: why);
          expect(open.height, greaterThanOrEqualTo(44), reason: why);
          // room around Open: 12 pt from the title and from the toast's edges
          final title = tester.getRect(find.text('Saved to Videos › RiView'));
          expect(open.left - title.right, greaterThanOrEqualTo(12), reason: why);
          expect(note.right - open.right, greaterThanOrEqualTo(12), reason: why);
          expect(open.top - note.top, greaterThanOrEqualTo(12), reason: why);
          expect(note.bottom - open.bottom, greaterThanOrEqualTo(12), reason: why);
        } else {
          expect(note.right, w - 16, reason: why);
          expect(note.width, closeTo(min(480, (w - 32) / 2), 0.01), reason: why);
        }
        await tester.tap(find.byKey(const ValueKey('exportOpen')));
        await tester.pump();
        await tester.pump(_slide);
        expect(find.byKey(const ValueKey('exportNote')), findsNothing, reason: why);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('toasts: Not saved after backing out, gone after 5 s, and never back once the page changes', (tester) async {
      Finder clip(int i) => find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('clip_')).at(i);
      Future<void> export() async {
        await tester.tap(find.byKey(const ValueKey('clipExport')));
        await _io(tester);
        await _io(tester);
        await tester.pump(_slide);
      }
      final note = find.byKey(const ValueKey('exportNote'));
      await show(tester, w: 393, h: 700);

      // the share sheet closed without saving: a small note, then gone by itself
      platform.backOut = true;
      await tester.tap(clip(0));
      await _io(tester);
      await export();
      expect(find.byKey(const ValueKey('exportNotSaved')), findsOneWidget);
      expect(find.text('Not saved to Videos'), findsOneWidget);
      expect(find.byKey(const ValueKey('exportOpen')), findsNothing);
      await tester.pump(exportToastTime);
      await tester.pump(_slide);
      expect(note, findsNothing);

      // saved, then back to the grid: it goes, and opening a clip doesn't bring it back
      platform.backOut = false;
      await export();
      expect(find.text('Saved to Videos › RiView'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('clipBack')));
      await tester.pump();
      await tester.pump(_slide);
      expect(note, findsNothing);
      playback = FakePlayback();  // the first was disposed with its player
      await tester.tap(clip(1));
      await _io(tester);
      await tester.pump(_slide);
      expect(note, findsNothing);

      // saved, then the Gallery closes: not there when it opens again
      await export();
      expect(note, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await show(tester, w: 393, h: 700);
      await tester.pump(_slide);
      expect(note, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('lays out on the small head unit shapes', (tester) async {
      for (final (w, h) in const [(1770.0, 916.0), (1208.0, 440.0), (944.0, 555.0)]) {
        await show(tester, w: w, h: h);
        expect(tester.takeException(), isNull, reason: '${w}x$h');
      }
    });

    testWidgets('no clips yet', (tester) async {
      store.clips.clear();
      await show(tester);
      expect(find.byKey(const ValueKey('galleryEmpty')), findsOneWidget);
    });
  });
}
