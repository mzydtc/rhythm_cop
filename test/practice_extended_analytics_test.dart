import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/practice_plan.dart';
import 'package:rhythm_cop/src/models/practice_scoring_trace.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/global_practice_data.dart';
import 'package:rhythm_cop/src/services/practice_comparison.dart';
import 'package:rhythm_cop/src/services/practice_forecast.dart';
import 'package:rhythm_cop/src/services/practice_log.dart';
import 'package:rhythm_cop/src/ui/global_practice_statistics.dart';
import 'package:rhythm_cop/src/services/practice_position_analysis.dart';
import 'package:rhythm_cop/src/services/practice_quality.dart';
import 'package:rhythm_cop/src/services/practice_speed_assessment.dart';
import 'package:rhythm_cop/src/services/practice_weekly_achievement.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';
import 'package:rhythm_cop/src/services/silent_practice_analysis.dart';

const settings = MetronomeSettings(
  bpm: 120,
  subdivision: Subdivision.quarter,
  toleranceMs: 20,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);

PracticeScoringEvent attack(double target, double offset) =>
    PracticeScoringEvent(
      targetMs: target,
      offsetMs: offset,
      kind: OnsetKind.attack,
      onTime: offset.abs() <= 20,
      combo: 0,
    );

PracticeSession session({
  int day = 1,
  double bpm = 120,
  int hour = 12,
  int? goal,
  int? onTime = 30,
  double duration = 120000,
  PracticeMethod method = PracticeMethod.steady,
  List<PracticeScoringEvent> events = const [],
  List<int> clickBeats = const [],
}) => PracticeSession(
  endedAt: DateTime(2026, 11, day, hour),
  durationMs: duration,
  settings: settings.copyWith(bpm: bpm),
  currentBpm: 120,
  targetBpm: 150,
  timing: onTime == null ? null : TimingStatistics(total: 32, onTime: onTime),
  method: method,
  scoringTrace: PracticeScoringTrace(
    scoreMode: true,
    scoreRevision: 'score-revision',
    inputConfiguration: 'input-config',
    assessmentGoal: goal,
    events: events,
    clickBeats: clickBeats,
  ),
);

void main() {
  test(
    'method comparison pairs practice with matched before and after tests',
    () {
      final result = PracticeComparisonSummary([
        session(day: 1, hour: 12, goal: 90, onTime: 24),
        session(day: 1, hour: 13, method: PracticeMethod.steady),
        session(day: 1, hour: 14, goal: 90, onTime: 32),
        session(day: 2, hour: 12, goal: 90, onTime: 24),
        session(day: 2, hour: 13, method: PracticeMethod.silent),
        session(day: 2, hour: 14, goal: 90, onTime: 28),
      ]);
      final methods = result.methods.values.single;
      expect(methods[PracticeMethod.steady]?.accuracyChange, 25);
      expect(methods[PracticeMethod.silent]?.accuracyChange, 12.5);
    },
  );

  test(
    'saved scoring trace locates attacks, misses and extras after count-in',
    () {
      final record = session(
        events: [
          attack(1500, 10),
          attack(2000, -10),
          const PracticeScoringEvent(
            targetMs: 2500,
            offsetMs: null,
            kind: OnsetKind.missed,
            onTime: false,
            combo: 0,
          ),
          const PracticeScoringEvent(
            targetMs: 2600,
            offsetMs: null,
            kind: OnsetKind.extra,
            onTime: false,
            combo: 0,
          ),
          attack(4000, 5),
        ],
      );
      final restored = PracticeSession.fromJson(record.toJson());
      final result = PracticePositionAnalysis([restored]);
      expect(result.bars.keys, unorderedEquals([1, 2]));
      expect(result.beats[(bar: 1, beat: 2.0)]!.misses, 1);
      expect(result.expected, 3);
      expect(result.onTime, 2);
      expect(result.extras, 1);
      expect(result.driftMs, 15);
      expect(
        PracticeSession.fromJson(
          record.toJson()..remove('scoringTrace'),
        ).scoringTrace,
        isNull,
      );
    },
  );

  test(
    'empty beats use actual muted segments and ignore unknown boundaries',
    () {
      final record = session(
        method: PracticeMethod.silent,
        clickBeats: [1, 1, 1, 1, 1, 2, 2, 1, 1, 0, 2, 1],
        events: [
          attack(2500, 10),
          attack(3000, 30),
          attack(3500, 25),
          attack(4000, 10),
        ],
      );
      final result = SilentPracticeAnalysis([
        PracticeSession.fromJson(record.toJson()),
      ]);
      final sample = result.byLength[2]!;
      expect(result.byLength.keys, [2]);
      expect(sample.segments, 1);
      expect(sample.driftMs, 20);
      expect(sample.recoveryAbsoluteMs, 25);
      expect(sample.beatsToRecover, 2);
      expect(result.silentSamples, 2);
      expect(result.audibleSamples, 2);
    },
  );

  test(
    'standard assessment requires sufficient passing rounds on separate dates',
    () {
      PracticeSpeedAssessment assess(List<PracticeSession> rounds) =>
          PracticeSpeedAssessment(PracticeQuality(rounds), ordinaryGoal: 90);
      final rounds = [
        session(goal: 90),
        session(goal: 90, hour: 13),
        session(goal: 90, hour: 14),
      ];
      expect(assess(rounds).verifiedBpm, isNull);
      rounds[2] = session(goal: 90, day: 2);
      expect(assess(rounds).verifiedBpm?.bpm, 120);
      rounds.add(session(goal: 90, day: 3, onTime: 20));
      expect(assess(rounds).verifiedBpm, isNull);
    },
  );

  test('plan outcomes distinguish zero accuracy and missing quality', () {
    final plan = PracticePlan(
      period: PracticePeriod.week,
      date: DateTime(2026, 11, 2),
      dailyMinutes: 1,
      bpm: 120,
      method: PracticeMethod.steady,
      accuracyGoal: 90,
    );
    final result = weeklyPlanOutcomes(
      [
        (
          agenda: PracticeAgenda([plan], {}),
          sessions: [
            session(day: 2, onTime: 0),
            session(day: 3, onTime: null),
            session(day: 4, onTime: 30, duration: 1000),
            session(day: 5, onTime: 0, duration: 1000),
          ],
        ),
      ],
      start: DateTime(2026, 11, 2),
      end: DateTime(2026, 11, 8),
      today: DateTime(2026, 11, 6),
    );
    expect(result, {
      PracticePlanOutcome.quality: 1,
      PracticePlanOutcome.qualityMissing: 1,
      PracticePlanOutcome.volume: 1,
      PracticePlanOutcome.both: 1,
      PracticePlanOutcome.noPractice: 1,
    });
  });
  test(
    'forecast requires dated validation and distinguishes observed speeds',
    () {
      final rounds = [
        for (var day = 1; day <= 20; day++) ...[
          session(day: day, bpm: 110, goal: 90),
          session(day: day, bpm: 130, goal: 90, onTime: 10),
        ],
      ];
      expect(PracticeForecast(rounds.take(12)).results, isEmpty);
      final forecast = PracticeForecast(rounds).results.single;
      expect(forecast.forecasts.map((tempo) => tempo.probability), [1, 0]);
      expect(forecast.brier, lessThan(forecast.baselineBrier));
      expect(forecast.forecasts.first.lower, lessThan(1));
    },
  );

  test(
    'assessment pairs only use the first qualifying round on the following day',
    () {
      final result = PracticeComparisonSummary([
        session(day: 1, hour: 12, goal: 90, onTime: 24),
        session(day: 1, hour: 13, goal: 90, onTime: 32),
        session(day: 2, hour: 12, goal: 90, onTime: 24),
        session(day: 2, hour: 13, goal: 90, onTime: 32),
      ]);
      expect(result.sameDay.pairs, 2);
      expect(result.sameDay.accuracyChange, 50);
      expect(result.overnight.pairs, 1);
      expect(result.overnight.regressions, 1);
      expect(result.overnight.accuracyChange, -25);
    },
  );

  testWidgets('period controls and position heatmap use selected scope', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1300, 1050));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final current = session(events: [attack(2000, 6)]).toJson()
      ..['endedAt'] = DateTime.now().toIso8601String();
    final entries = [
      GlobalPracticeEntry(
        id: ('test', null),
        label: '练习 A',
        sessions: [PracticeSession.fromJson(current)],
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlobalPracticeStatistics(
            entries: Future.value(entries),
            scope: (null, null),
            title: '统计',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '按周'));
    await tester.pumpAndSettle();
    expect(find.text('按周时长 · 分钟'), findsOneWidget);
    final weekly = tester.widget<BarChart>(find.byType(BarChart)).data;
    expect(weekly.barGroups.length, inInclusiveRange(5, 6));
    expect(weekly.barGroups.last.barRods.single.toY, 2);
    await tester.tap(find.widgetWithText(Tab, '拍位与段落'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScatterChart>(find.byType(ScatterChart))
          .data
          .scatterSpots
          .single
          .x,
      1,
    );
    await tester.tap(find.widgetWithText(Tab, '计划复盘'));
    await tester.pumpAndSettle();
    expect(find.text('所选条目在此日期范围内无生效周计划。'), findsOneWidget);
  });
  test('plan edits keep prior versions and skip state can be undone', () async {
    final root = await Directory.systemTemp.createTemp('rhythm-analytics-');
    addTearDown(() => root.delete(recursive: true));
    final log = PracticeLog(root);
    final project = await log.saveProject(
      name: '测评',
      currentBpm: 90,
      targetBpm: 120,
    );
    final today = DateTime.now();
    final older = DateTime(today.year, today.month, 0);
    PracticePlan plan(DateTime date, int minutes) => PracticePlan(
      period: PracticePeriod.month,
      date: date,
      dailyMinutes: minutes,
      bpm: 90,
      method: PracticeMethod.steady,
      accuracyGoal: 90,
    );
    await log.savePlan(project, null, plan(older, 4));
    await log.savePlan(project, null, plan(older, 8));
    await log.savePlan(project, null, plan(today, 6));
    final agenda = await log.agenda(project, null);
    expect(agenda.planFor(older)?.dailyMinutes, 4);
    expect(agenda.planFor(today)?.dailyMinutes, 6);
    expect(
      agenda.revisions[(PracticePeriod.month, plan(older, 4).start)]?.length,
      2,
    );
    await log.setPlanSkipped(project, null, today, true);
    expect((await log.schedule(today)).single.skipped, isTrue);
    await log.setPlanSkipped(project, null, today, false);
    expect((await log.schedule(today)).single.skipped, isFalse);
  });
}
