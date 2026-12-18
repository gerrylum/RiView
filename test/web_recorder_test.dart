import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/recorder/web_recorder.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);
  DateTime at(int s) => t0.add(Duration(seconds: s));

  test('the older of two recorders makes the clip, reported as the buffer, stopping at 5:00 on the rail', () {
    final p = webClipPlan(at(0), at(90), const Duration(seconds: 60));
    expect(p.report, const Duration(seconds: 60));
    expect(p.actual, const Duration(seconds: 90));
    expect(p.stopAt, at(90 + 240));
  });

  test('no buffer: the recorder started at the tap, a full 5:00 ahead', () {
    final p = webClipPlan(at(10), at(10), Duration.zero);
    expect(p.report, Duration.zero);
    expect(p.actual, Duration.zero);
    expect(p.stopAt, at(10 + 300));
  });

  test('one recorder younger than the buffer: reports what it holds', () {
    final p = webClipPlan(at(0), at(30), const Duration(seconds: 60));
    expect(p.report, const Duration(seconds: 30));
    expect(p.actual, const Duration(seconds: 30));
    expect(p.stopAt, at(30 + 270));
  });
}
