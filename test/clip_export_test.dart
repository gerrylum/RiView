// Export to Videos: names, the clip's sidecar, and the exporter's runs (the Android side is a fake)

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/recorder/clip_export.dart';
import 'package:opview/services/recorder/clip_store.dart';
import 'support/fake_recorder.dart';

class _FakeFrames implements OverlayFrames {
  final seen = <Duration>[];
  bool disposed = false;

  /// set: each frame waits for it (to catch an export part way)
  Completer<void>? hold;

  @override
  Future<OverlayFrame> at(Duration t) async {
    seen.add(t);
    await hold?.future;
    return OverlayFrame(Uint8List(16), 2, 2, const Rect.fromLTWH(-10, 5, 300, 200));
  }

  @override
  void dispose() => disposed = true;
}

/// the user closes the share sheet
class _BackedOut extends FakeRecorderPlatform {
  _BackedOut() : super(dir: '/memory');

  @override
  Future<String?> saveToVideos(String path, String name) async {
    calls.add('saveToVideos $name');
    return '';
  }
}

Future<void> _finish(ClipExporter x) async {
  for (var i = 0; i < 2000 && x.running; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  final start = DateTime(2026, 12, 6, 17, 41, 30);
  Clip clip({bool drive = true, Duration length = const Duration(seconds: 3)}) =>
      Clip(video: File('/memory/${start.millisecondsSinceEpoch}.mp4'), start: start, duration: length, hasDriveData: drive);

  test('names and labels', () {
    expect(exportName(clip(), ExportKind.overlay), 'RiView 2026-12-06 17-41 overlay.mp4');
    expect(exportName(clip(), ExportKind.camera), 'RiView 2026-12-06 17-41 camera.mp4');
    expect(exportName(clip(drive: false), ExportKind.recorded), 'RiView 2026-12-06 17-41.mp4');
    expect(clip().exportKinds, [ExportKind.overlay, ExportKind.camera]);
    expect(clip(drive: false).exportKinds, [ExportKind.recorded]);
    expect(exportSizeLabel(exportSizes.first), '1280×720');
    expect(formatTimeLeft(const Duration(seconds: 100)), '1 min 40 s');
    expect(formatTimeLeft(const Duration(seconds: 35)), '35 s');
    expect(formatTimeLeft(const Duration(minutes: 2)), '2 min');
  });

  test('exports are kept in the sidecar', () {
    final c = clip().copyWith(exports: {ExportKind.overlay: 'content://media/1'});
    final j = c.toJson();
    expect(j['exports'], {'overlay': 'content://media/1'});
    expect(parseExports(j['exports']), {ExportKind.overlay: 'content://media/1'});
    expect(parseExports({'overlay': 3, 'nonsense': 'x', 'camera': 'content://media/2'}), {ExportKind.camera: 'content://media/2'});
    expect(parseExports(null), isEmpty);
    expect(clip().toJson().containsKey('exports'), isFalse);
    expect(c.copyWith(starred: true).exports, c.exports);
  });

  group('exporter', () {
    late FakeRecorderPlatform platform;
    late MemoryClipStore store;
    late _FakeFrames frames;
    late bool busy;
    late int changed;

    ClipExporter make() => ClipExporter(
          platform: platform,
          store: () async => store,
          busy: () => busy,
          overlayFrames: (c, size, settings) async => frames,
          onClipChanged: () => changed++,
        );

    setUp(() {
      platform = FakeRecorderPlatform(dir: '/memory');
      store = MemoryClipStore();
      frames = _FakeFrames();
      busy = false;
      changed = 0;
    });

    test('with the overlay and camera only: every frame drawn, both saved into the clip', () async {
      final c = clip();
      await store.save(c);
      final x = make();
      expect(x.start(c, [ExportKind.camera, ExportKind.overlay]), isTrue);
      expect(x.start(c, [ExportKind.camera]), isFalse);  // one at a time
      await _finish(x);
      final j = x.job!;
      expect(j.phase, ExportPhase.done);
      expect(j.progress, 1.0);
      // the overlay first, at 20 a second for the clip's 3 s
      expect(platform.calls, [
        'exportBegin 1280x720@20',
        'exportEnd RiView 2026-12-06 17-41 overlay.mp4',
        'saveToVideos RiView 2026-12-06 17-41 camera.mp4',
      ]);
      expect(frames.seen.length, 60);
      expect(frames.seen[1], const Duration(milliseconds: 50));
      expect(platform.frames, frames.seen);
      expect(frames.disposed, isTrue);
      expect(j.saved.keys, [ExportKind.overlay, ExportKind.camera]);
      final saved = (await store.list()).single;
      expect(saved.exports, j.saved);
      expect(saved.inVideos, isTrue);
      expect(changed, 2);
      x.dismiss();
      expect(x.job, isNull);
    });

    test('a screen recording is copied in as it is', () async {
      final c = clip(drive: false);
      await store.save(c);
      final x = make();
      x.start(c, [ExportKind.recorded]);
      await _finish(x);
      expect(platform.calls, ['saveToVideos RiView 2026-12-06 17-41.mp4']);
      expect((await store.list()).single.exports.keys, [ExportKind.recorded]);
    });

    test('cancel throws the overlay export away', () async {
      final c = clip(length: const Duration(seconds: 60));
      await store.save(c);
      // the fakes answer at once: hold the export at its first frame, so it's still running
      frames.hold = Completer<void>();
      final x = make();
      x.start(c, [ExportKind.overlay, ExportKind.camera]);
      for (var i = 0; i < 100 && frames.seen.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(frames.seen, [Duration.zero]);
      expect(x.running, isTrue);
      x.cancel();
      frames.hold!.complete();
      await _finish(x);
      expect(x.job!.phase, ExportPhase.cancelled);
      expect(platform.calls.last, 'exportEnd cancel');
      expect(platform.calls.where((c) => c.startsWith('saveToVideos')), isEmpty);
      expect((await store.list()).single.exports, isEmpty);
    });

    test('backing out of the share sheet cancels, with no note', () async {
      final c = clip(drive: false);
      await store.save(c);
      platform = _BackedOut();
      final x = make();
      x.start(c, [ExportKind.recorded]);
      await _finish(x);
      expect(x.job!.phase, ExportPhase.cancelled);
      expect(x.job!.error, isNull);
      expect(x.job!.saved, isEmpty);
      expect((await store.list()).single.exports, isEmpty);
    });

    test('the Android side failing ends it with a note', () async {
      final c = clip();
      await store.save(c);
      platform.exportOk = false;
      final x = make();
      x.start(c, [ExportKind.overlay]);
      await _finish(x);
      expect(x.job!.phase, ExportPhase.failed);
      expect(x.job!.error, isNotNull);
      expect(platform.calls.last, 'exportEnd cancel');
    });

    test('waits while Record records', () async {
      final c = clip();
      await store.save(c);
      busy = true;
      final x = make();
      x.start(c, [ExportKind.overlay]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(x.job!.waiting, isTrue);
      expect(frames.seen, isEmpty);
      busy = false;
      await _finish(x);
      expect(x.job!.phase, ExportPhase.done);
      expect(frames.seen.length, 60);
    });

    test('check forgets what was deleted from Videos', () async {
      final c = clip().copyWith(exports: {ExportKind.overlay: 'content://media/1', ExportKind.camera: 'content://media/2'});
      await store.save(c);
      platform.gone.add('content://media/1');
      final x = make();
      final checked = await x.check(c);
      expect(checked.exports, {ExportKind.camera: 'content://media/2'});
      expect((await store.list()).single.exports, checked.exports);
      expect(changed, 1);
      // nothing gone: the same clip back
      expect(identical(await x.check(checked), checked), isTrue);
    });
  });
}
