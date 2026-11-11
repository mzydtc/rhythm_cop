import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/practice_plan.dart';
import 'package:rhythm_cop/src/models/practice_timing.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/practice_log.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';
import 'package:rhythm_cop/src/ui/practice_timing_analysis.dart';

const _settings = MetronomeSettings(
  bpm: 100,
  subdivision: Subdivision.triplet,
  toleranceMs: 20,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);

PracticeSession _session(
  MetronomeSettings settings,
  TimingStatistics timing, {
  Map<double, PracticeTimingBreakdown> byBpm = const {},
  PracticeMethod? method,
}) => PracticeSession(
  endedAt: DateTime(2026, 11, 10),
  durationMs: 5000,
  settings: settings,
  currentBpm: 90,
  targetBpm: 120,
  timing: timing,
  timingByBpm: byBpm,
  method: method,
);

void main() {
  test(
    'signed histogram keeps zero, both tails and actual offset magnitude',
    () {
      final result = PracticeTimingBreakdown.byTempo(_settings, const [
        OnsetEvent(timestampMs: 1000, deltaMs: 0, isOnTime: true),
        OnsetEvent(timestampMs: 2000, deltaMs: -130, isOnTime: false),
        OnsetEvent(timestampMs: 3000, deltaMs: 105, isOnTime: false),
        OnsetEvent(timestampMs: 4000, deltaMs: -5, isOnTime: true),
      ]).values.single;
      expect(result.offsetCount, 4);
      expect(result.early, 2);
      expect(result.late, 1);
      expect(result.countInBin(-PracticeTimingBreakdown.outerBin), 1);
      expect(result.countInBin(PracticeTimingBreakdown.outerBin), 1);
      expect(result.countInBin(-1), 1);
      expect(result.countInBin(0), 1);
      expect(result.meanMs, -7.5);
      expect(result.meanAbsoluteMs, 60);
    },
  );

  testWidgets(
    'weights BPM accuracy, filters scoring settings and isolates offsets',
    (tester) async {
      final byBpm = PracticeTimingBreakdown.byTempo(_settings, const [
        OnsetEvent(timestampMs: 1000, deltaMs: -12, isOnTime: true),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PracticeTimingAnalysis(
                sessions: [
                  _session(
                    _settings,
                    const TimingStatistics(total: 1, onTime: 1),
                    byBpm: byBpm,
                  ),
                  _session(
                    _settings,
                    const TimingStatistics(total: 9, onTime: 6),
                  ),
                  _session(
                    _settings.copyWith(bpm: 110, toleranceMs: 10),
                    const TimingStatistics(total: 2, onTime: 1),
                  ),
                  _session(
                    _settings,
                    const TimingStatistics(total: 3, onTime: 3),
                    method: PracticeMethod.ramp,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('70.0%'), findsOneWidget);
      expect(find.text('10 次'), findsOneWidget);
      expect(find.textContaining('偏差样本 1 / 12'), findsOneWidget);
      expect(find.text('历史提速记录中有 3 次击弦缺少分档数据。'), findsOneWidget);
      await tester.tap(find.text('100 BPM'));
      await tester.pump();
      expect(find.text('平均偏差 −12.0 ms'), findsOneWidget);
      expect(find.textContaining('偏差样本 1 / 10'), findsOneWidget);
      await tester.tap(find.text('110 BPM'));
      await tester.pump();
      expect(find.textContaining('暂无毫秒级偏差数据'), findsOneWidget);
      await tester.tap(find.text('全部评分条件'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('±20 ms').last);
      await tester.pumpAndSettle();
      expect(find.text('110 BPM'), findsNothing);
      expect(find.text('70.0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
