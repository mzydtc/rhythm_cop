import 'dart:math' as math;

import '../models/generated_practice_plan.dart';
import '../models/practice_plan.dart';
import 'global_practice_data.dart';
import 'practice_forecast.dart';
import 'practice_position_analysis.dart';
import 'practice_quality.dart';
import 'practice_speed_assessment.dart';
import 'silent_practice_analysis.dart';

typedef PracticePlanSubject = ({
  GlobalPracticeEntry entry,
  int familiarBpm,
  int targetBpm,
  int accuracyGoal,
});

GeneratedPracticePlan generatePracticePlan({
  required Iterable<PracticePlanSubject> subjects,
  required Iterable<DateTime> availableDays,
  required int dailyMinutes,
}) {
  final days =
      availableDays
          .map((d) => DateTime(d.year, d.month, d.day))
          .toSet()
          .toList()
        ..sort();
  if (days.isEmpty || dailyMinutes < 1 || dailyMinutes > 180) {
    throw const FormatException('请选择练习日期并填写 1–180 分钟。');
  }
  final random = math.Random.secure();
  final id = List.generate(
    12,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final ranked =
      subjects.map((subject) => _diagnose(subject, days.first)).toList()
        ..sort((a, b) => b.priority.compareTo(a.priority));
  if (ranked.isEmpty) throw const FormatException('请选择至少一个练习条目。');

  final tasks = <PlannedPracticeTask>[];
  final budget = {for (final day in days) day: dailyMinutes};

  PlannedPracticeTask? add(
    _Diagnosis evidence,
    DateTime date,
    PracticeTaskPurpose purpose,
    int bpm,
    int minutes,
    String reason, {
    PracticeMethod method = PracticeMethod.steady,
    int? target,
    int? firstBar,
    int? lastBar,
    DateTime? followUpOn,
    String? retestOf,
  }) {
    final available = budget[date]!;
    if (available < minutes || tasks.length >= 50) return null;
    final subject = evidence.subject;
    final entry = subject.entry;
    final task = PlannedPracticeTask(
      projectId: entry.id.$1,
      itemId: entry.id.$2,
      plan: PracticePlan(
        period: PracticePeriod.day,
        date: date,
        dailyMinutes: minutes,
        bpm: bpm,
        targetBpm: target ?? subject.targetBpm.clamp(40, 220),
        method: method,
        accuracyGoal: subject.accuracyGoal,
        taskId: '$id-${tasks.length}',
        assessment: purpose.isAssessment,
        firstBar: firstBar,
        lastBar: lastBar,
        scoreRevision: firstBar == null ? null : evidence.scoreRevision,
      ),
      purpose: purpose,
      recommendedBpm: bpm,
      recommendedMinutes: minutes,
      reason: reason,
      evidence: evidence.roundIds,
      fallbackBpm: math.max(40, bpm - 3),
      followUpOn: followUpOn,
      retestOf: retestOf,
    );
    budget[date] = available - minutes;
    tasks.add(task);
    return task;
  }

  final slots = <(DateTime, _Diagnosis)>[];
  for (final (index, subject) in ranked.indexed) {
    final indexInWeek = index % days.length;
    slots.add((days[indexInWeek], subject));
  }
  for (final (date, diagnosis) in slots) {
    final remaining = budget[date]!;
    if (remaining == 0) continue;
    final sameDay = slots.where((slot) => slot.$1 == date).length;
    final allocation = math.min(
      60,
      math.min(remaining, math.max(1, dailyMinutes ~/ sameDay)),
    );
    final baseline = diagnosis.base;
    final nextDay = days.where((day) => day.isAfter(date)).firstOrNull;
    if (diagnosis.verified == null) {
      final minutes = math.min(allocation, 4);
      final first = add(
        diagnosis,
        date,
        PracticeTaskPurpose.assessment,
        baseline,
        minutes,
        diagnosis.forecastBpm != null
            ? '先复测通过按日期留出验证的候选档。'
            : diagnosis.retest == null
            ? '先用熟悉速度建立同条件基线。'
            : '已有达标样本，先在同档补测。',
        followUpOn: nextDay ?? DateTime(date.year, date.month, date.day + 1),
      );
      if (allocation > minutes) {
        final bar = diagnosis.weakBar;
        add(
          diagnosis,
          date,
          PracticeTaskPurpose.correction,
          bar != null || diagnosis.silentWeak
              ? baseline
              : math.max(40, baseline - 3),
          allocation - minutes,
          bar != null
              ? '重复弱点小节，保持评分条件。'
              : diagnosis.silentWeak
              ? '保持速度，用短空拍练回拍。'
              : '降一档练均匀细分，先减少超差。',
          method: bar == null && diagnosis.silentWeak
              ? PracticeMethod.silent
              : PracticeMethod.steady,
          firstBar: bar,
          lastBar: bar,
        );
      }
      if (first != null && nextDay != null) {
        add(
          diagnosis,
          nextDay,
          PracticeTaskPurpose.retest,
          baseline,
          math.min(4, dailyMinutes),
          '在下一次练习开始时复测基准速度。',
          retestOf: first.id,
        );
      }
      continue;
    }
    final weak = diagnosis.weakBar;
    final correction = weak != null && allocation >= 8 ? allocation ~/ 3 : 0;
    if (correction > 0) {
      add(
        diagnosis,
        date,
        PracticeTaskPurpose.correction,
        baseline,
        correction,
        '先练有重复漏弹或偏差的谱面小节。',
        firstBar: weak,
        lastBar: weak,
      );
    }
    final target = diagnosis.subject.targetBpm.clamp(40, 220);
    final challenge = diagnosis.recentFailure
        ? baseline
        : math.min(target, baseline + 3);
    final challengeMinutes =
        challenge > baseline && allocation - correction >= 6 ? 3 : 0;
    final consolidation = add(
      diagnosis,
      date,
      PracticeTaskPurpose.consolidation,
      baseline,
      allocation - correction - challengeMinutes,
      '以跨天已通过的档位巩固整段。',
    );
    if (challengeMinutes == 0) continue;
    final task = add(
      diagnosis,
      date,
      PracticeTaskPurpose.challenge,
      challenge,
      challengeMinutes,
      '只提高速度一档，保持谱面和评分设置。',
      followUpOn: nextDay ?? DateTime(date.year, date.month, date.day + 1),
    );
    if (task != null && nextDay != null && consolidation != null) {
      add(
        diagnosis,
        nextDay,
        PracticeTaskPurpose.retest,
        challenge,
        math.min(4, dailyMinutes),
        '同条件确认挑战档是否保持。',
        retestOf: task.id,
      );
    }
  }
  tasks.sort((a, b) {
    final date = a.plan.start.compareTo(b.plan.start);
    if (date != 0) return date;
    if (a.purpose == PracticeTaskPurpose.retest &&
        b.purpose != PracticeTaskPurpose.retest) {
      return -1;
    }
    if (b.purpose == PracticeTaskPurpose.retest &&
        a.purpose != PracticeTaskPurpose.retest) {
      return 1;
    }
    return int.parse(
      a.id.split('-').last,
    ).compareTo(int.parse(b.id.split('-').last));
  });
  final result = GeneratedPracticePlan(
    id: id,
    dailyMinutes: dailyMinutes,
    tasks: tasks,
  );
  result.validate();
  return result;
}

typedef _Diagnosis = ({
  PracticePlanSubject subject,
  int priority,
  int base,
  PracticeTempoEvidence? verified,
  PracticeTempoEvidence? retest,
  int? weakBar,
  bool recentFailure,
  bool silentWeak,
  double? forecastBpm,
  List<String> roundIds,
  String? scoreRevision,
});

_Diagnosis _diagnose(PracticePlanSubject subject, DateTime date) {
  final all = subject.entry.sessions.toList()
    ..sort((a, b) => a.endedAt.compareTo(b.endedAt));
  final recent = all.reversed.take(24).toList();
  final latest = recent.firstOrNull;
  final recentCondition = recent
      .where(
        (round) =>
            round.scoringTrace != null && round.planSnapshot?.firstBar == null,
      )
      .firstOrNull;
  final condition = recentCondition == null
      ? null
      : scoringCondition(recentCondition);
  final comparable = recent.where(
    (round) => condition == null || scoringCondition(round) == condition,
  );
  final assessment = PracticeSpeedAssessment(
    PracticeQuality(
      comparable.where(
        (round) =>
            (round.scoringTrace?.assessmentGoal ?? subject.accuracyGoal) ==
            subject.accuracyGoal,
      ),
    ),
    ordinaryGoal: subject.accuracyGoal,
  );
  final verified = assessment.verifiedBpm;
  final retest = assessment.retestBpm;
  final forecast =
      PracticeForecast(
            all.where(
              (round) =>
                  condition == null || scoringCondition(round) == condition,
            ),
          ).results
          .where((row) => row.goal == subject.accuracyGoal)
          .expand((row) => row.forecasts)
          .where((row) => row.lower >= .6 && row.bpm <= subject.targetBpm)
          .map((row) => row.bpm)
          .fold<double?>(
            null,
            (best, bpm) => best == null || bpm > best ? bpm : best,
          );
  final base = (verified?.bpm ?? forecast ?? retest?.bpm ?? subject.familiarBpm)
      .round()
      .clamp(40, 220);
  int? weakBar;
  if (recentCondition?.scoringTrace?.scoreMode == true) {
    final fullScore = comparable.where(
      (round) => round.planSnapshot?.firstBar == null,
    );
    final positions =
        PracticePositionAnalysis(
            fullScore,
          ).bars.entries.where((row) => row.value.expected >= 8).toList()
          ..sort((a, b) {
            final miss = (b.value.misses / b.value.expected).compareTo(
              a.value.misses / a.value.expected,
            );
            return miss != 0
                ? miss
                : (b.value.meanAbsolute ?? 0).compareTo(
                    a.value.meanAbsolute ?? 0,
                  );
          });
    final worst = positions.firstOrNull;
    if (worst != null &&
        (worst.value.misses > 0 || (worst.value.meanAbsolute ?? 0) > 10)) {
      weakBar = worst.key;
    }
  }
  final recentFailure =
      latest?.timing != null &&
      latest!.timing!.total >= 32 &&
      latest.settings.bpm >= base &&
      latest.timing!.accuracyPercent < subject.accuracyGoal;
  final silent = SilentPracticeAnalysis(comparable);
  final silentWeak =
      silent.silentSamples >= 8 &&
      silent.audibleSamples >= 8 &&
      silent.silentAbsoluteMs / silent.silentSamples >
          silent.audibleAbsoluteMs / silent.audibleSamples + 8;
  final idleDays = latest == null
      ? 14
      : date.difference(practiceSessionDay(latest)).inDays.clamp(0, 14);
  return (
    subject: subject,
    priority:
        (verified == null ? 100 : 0) +
        math.max(0, subject.targetBpm - base).toInt() +
        (weakBar != null ? 20 : 0) +
        idleDays,
    base: base,
    verified: verified,
    retest: retest,
    weakBar: weakBar,
    recentFailure: recentFailure,
    silentWeak: silentWeak,
    forecastBpm: forecast,
    scoreRevision: recentCondition?.scoringTrace?.scoreRevision,
    roundIds: comparable
        .where((round) => round.timing != null)
        .map((round) => round.id)
        .whereType<String>()
        .take(6)
        .toList(),
  );
}
