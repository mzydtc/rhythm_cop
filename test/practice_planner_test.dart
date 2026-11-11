import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/generated_practice_plan.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/onset_event.dart';
import 'package:rhythm_cop/src/models/practice_plan.dart';
import 'package:rhythm_cop/src/models/practice_scoring_trace.dart';
import 'package:rhythm_cop/src/models/rhythm_score.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/global_practice_data.dart';
import 'package:rhythm_cop/src/services/practice_ai_arrangement.dart';
import 'package:rhythm_cop/src/services/practice_log.dart';
import 'package:rhythm_cop/src/services/practice_passage_transfer.dart';
import 'package:rhythm_cop/src/services/practice_plan_generator.dart';
import 'package:rhythm_cop/src/services/practice_recommendation_report.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';
import 'package:rhythm_cop/src/ui/practice_planner.dart';

final day = DateTime(2026, 11, 10);
final nextDay = DateTime(2026, 11, 11);
const settings = MetronomeSettings(
  bpm: 90,
  subdivision: Subdivision.quarter,
  toleranceMs: 20,
  calibrationMs: 0,
  beatsPerBar: 4,
  beatUnit: 4,
);

PracticePlanSubject subject({
  String project = 'project-1',
  String? item = 'item-1',
}) => (
  entry: GlobalPracticeEntry(
    id: (project, item),
    label: '右手练习',
    sessions: const [],
  ),
  familiarBpm: 90,
  targetBpm: 120,
  accuracyGoal: 90,
);

GeneratedPracticePlan makePlan(PracticePlanSubject subject) =>
    generatePracticePlan(
      subjects: [subject],
      availableDays: [day, nextDay],
      dailyMinutes: 20,
    );

PracticeSession round(
  PracticePlan plan, {
  DateTime? date,
  int hits = 32,
  int onTime = 32,
  double? bpm,
  List<PracticeScoringEvent> events = const [],
}) => PracticeSession(
  endedAt: date ?? plan.start.add(const Duration(hours: 12)),
  durationMs: plan.dailyMinutes * 60000.0,
  settings: settings.copyWith(bpm: bpm ?? plan.bpm.toDouble()),
  currentBpm: 90,
  targetBpm: plan.targetBpm,
  method: plan.method,
  timing: TimingStatistics(total: hits, onTime: onTime),
  planSnapshot: plan,
  scoringTrace: PracticeScoringTrace(
    scoreMode: true,
    scoreRevision: 'score-revision',
    assessmentGoal: plan.assessment ? plan.accuracyGoal : null,
    events: events,
  ),
);

void main() {
  test('rule plan fits a 20-minute daily budget and links a later retest', () {
    final draft = makePlan(subject());
    expect(draft.tasks.map((task) => task.purpose), [
      PracticeTaskPurpose.assessment,
      PracticeTaskPurpose.correction,
      PracticeTaskPurpose.retest,
    ]);
    final first = draft.tasks.first;
    final retest = draft.tasks.last;
    expect(first.plan.bpm, 90);
    expect(first.plan.assessment, isTrue);
    expect(retest.retestOf, first.id);
    expect(retest.plan.start, nextDay);
    expect(
      draft.tasks
          .where((task) => task.plan.start == day)
          .fold(0, (minutes, task) => minutes + task.plan.dailyMinutes),
      20,
    );
    expect(
      GeneratedPracticePlan.fromJson(draft.toJson()).toJson(),
      draft.toJson(),
    );
  });

  test(
    'AI can reorder tasks but cannot duplicate them or exceed the budget',
    () {
      final draft = makePlan(subject());
      final ai = PracticeAiArrangement(draft, [day, nextDay]);
      Map<String, dynamic> row(int index, int date, int minutes) => {
        'task': index,
        'day': date,
        'minutes': minutes,
        'reason': '同档复测',
      };
      final valid = ai.validateResponse({
        'tasks': [row(1, 0, 12), row(0, 0, 8), row(2, 1, 4)],
      });
      expect(valid.aiArranged, isTrue);
      expect(valid.tasks.first.id, draft.tasks[1].id);
      expect(valid.tasks.first.plan.bpm, draft.tasks[1].plan.bpm);
      expect(ai.summary.toString(), isNot(contains('右手练习')));
      expect(
        () => ai.validateResponse({
          'tasks': [row(0, 0, 4), row(0, 0, 4), row(2, 1, 4)],
        }),
        throwsFormatException,
      );
      expect(
        () => ai.validateResponse({
          'tasks': [row(0, 0, 10), row(1, 0, 15), row(2, 1, 4)],
        }),
        throwsFormatException,
      );
      expect(
        () => ai.validateResponse({
          'tasks': [row(0, 1, 4), row(1, 0, 10), row(2, 0, 4)],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'confirming twice makes one bundle and task records survive item moves',
    () async {
      final root = await Directory.systemTemp.createTemp('rhythm-planner-');
      addTearDown(() => root.delete(recursive: true));
      final log = PracticeLog(root);
      final project = await log.saveProject(
        name: '练习',
        currentBpm: 90,
        targetBpm: 120,
      );
      final dest = await log.saveProject(
        name: '移入项目',
        currentBpm: 90,
        targetBpm: 120,
      );
      final item = await log.saveItem(project, '右手练习');
      final draft = makePlan(subject(project: project.id, item: item.id));
      expect(await log.generatedPlans(), isEmpty);
      await Future.wait([
        log.saveGeneratedPlan(draft),
        PracticeLog(root).saveGeneratedPlan(draft),
      ]);
      expect(await log.generatedPlans(), hasLength(1));
      final first = draft.tasks.first;
      final correction = draft.tasks[1];
      await log.updateGeneratedTask(
        correction,
        minutes: 12,
        bpm: correction.plan.bpm,
      );
      final saved = (await log.generatedPlans()).single;
      expect(saved.tasks[1].plan.dailyMinutes, 12);
      expect(saved.revisions.single.plan.dailyMinutes, 16);
      await log.record(project, round(first.plan));
      await log.record(
        project,
        PracticeSession.fromJson(
          round(first.plan).toJson()..['itemId'] = item.id,
        ),
      );
      await expectLater(
        log.updateGeneratedTask(first, minutes: 2, bpm: 90),
        throwsStateError,
      );
      // Only records from the exact item should follow the item on move.
      await log.setGeneratedTaskSkipped(correction, true);
      await log.moveItems([(project: project, item: item)], dest);
      final schedule = (await log.schedule(
        day,
      )).where((entry) => entry.generatedTask != null).toList();
      expect(schedule, hasLength(2));
      expect(schedule.first.project.id, dest.id);
      expect(schedule.first.report.sessions, hasLength(1));
      expect(schedule.last.skipped, isTrue);
    },
  );

  test(
    'report joins actual executions with their original recommendation and retest',
    () {
      final owner = subject();
      final draft = makePlan(owner);
      final task = draft.tasks.first;
      final retest = draft.tasks.last;
      final revised = draft.edit([task, retest]);
      final entry = GlobalPracticeEntry(
        id: owner.entry.id,
        label: owner.entry.label,
        sessions: [
          round(task.plan),
          round(retest.plan, date: nextDay.add(const Duration(hours: 10))),
        ],
      );
      final result = PracticeRecommendationReport(
        entry,
        (bundles: [revised], skipped: {}),
        start: day,
        end: nextDay,
        today: nextDay,
      );
      expect(result.accepted, 2);
      expect(result.omitted, 1);
      expect(result.completed, 2);
      expect(result.nextDayTests, 1);
      expect(result.nextDayPassed, 1);
    },
  );

  test(
    'local loop retains source bar numbering and identifies failed transfer',
    () {
      final score = RhythmScore(
        attacks: [
          (numerator: 0, denominator: 1),
          (numerator: 4, denominator: 1),
        ],
        duration: (numerator: 8, denominator: 1),
        measures: [
          for (var i = 0; i < 2; i++)
            RhythmMeasure(
              start: (numerator: i * 4, denominator: 1),
              duration: (numerator: 4, denominator: 1),
              beats: 4,
              beatUnit: 4,
              number: '${i + 1}',
            ),
        ],
      );
      final local = score.repeatAtFixedTempo(
        settings,
        minutes: 1,
        firstBar: 2,
        lastBar: 2,
      );
      expect(local.attacks.single.asDouble, 0);
      expect(local.measures.single.number, '2');
      expect(local.repeats, greaterThan(1));
      final localPosition = locateScoreBeat(
        local,
        settings,
        settings.beatDurationMs * 4,
        firstBar: 2,
      )!;
      expect(localPosition.bar, 2);
      List<PracticeScoringEvent> events(bool pass) => List.generate(
        8,
        (i) => PracticeScoringEvent(
          targetMs: 3200 + 300.0 * i,
          offsetMs: pass ? 0 : 40,
          kind: OnsetKind.attack,
          onTime: pass,
          combo: 0,
          scorePosition: localPosition,
        ),
      );
      PracticePlan plan({bool part = false}) => PracticePlan(
        period: PracticePeriod.day,
        date: day,
        dailyMinutes: 4,
        bpm: 90,
        targetBpm: 120,
        method: PracticeMethod.steady,
        accuracyGoal: 90,
        firstBar: part ? 2 : null,
        lastBar: part ? 2 : null,
      );
      final result = PracticePassageTransfer([
        round(
          plan(),
          date: day.add(const Duration(hours: 10)),
          events: events(true),
        ),
        round(
          plan(part: true),
          date: day.add(const Duration(hours: 11)),
          events: events(true),
        ),
        round(
          plan(),
          date: day.add(const Duration(hours: 12)),
          events: events(false),
        ),
      ], defaultGoal: 90);
      expect(result.transfers.single.passed, isFalse);
      expect(result.recurrences, {2: 1});
    },
  );

  testWidgets(
    'planner cancel returns nothing and confirm returns an editable plan',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      GeneratedPracticePlan? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showPracticePlanner(context, [subject()]);
                },
                child: const Text('打开计划'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开计划'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('生成草案'));
      await tester.pumpAndSettle();
      expect(find.text('核对计划草案'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      await tester.tap(find.text('打开计划'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('生成草案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认并加入日程'));
      await tester.pumpAndSettle();
      expect(result!.tasks, isNotEmpty);
    },
  );
}
