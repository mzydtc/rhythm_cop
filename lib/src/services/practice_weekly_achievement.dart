import '../models/practice_plan.dart';
import 'practice_log.dart';

typedef WeeklyPlanScope = ({
  PracticeAgenda agenda,
  Iterable<PracticeSession> sessions,
});

/// Counts each eligible scope and calendar date once, up to and including today.
/// Sessions are supplied at the scope of the plan: all project sessions for
/// project plans, and the item's sessions for item plans.
({int metDays, int plannedDays}) weeklyPlanAchievement(
  Iterable<WeeklyPlanScope> scopes, {
  required DateTime start,
  required DateTime end,
  required DateTime today,
}) {
  final outcomes = weeklyPlanOutcomes(
    scopes,
    start: start,
    end: end,
    today: today,
  );
  return (
    metDays: outcomes[PracticePlanOutcome.met] ?? 0,
    plannedDays: outcomes.values.fold(0, (sum, count) => sum + count),
  );
}

enum PracticePlanOutcome {
  met('达标'),
  noPractice('未开始'),
  skipped('已跳过'),
  volume('仅时长不足'),
  quality('仅质量不足'),
  both('时长及质量均不足'),
  qualityMissing('时长达标但缺质量数据'),
  volumeAndQualityMissing('时长不足且缺质量数据');

  const PracticePlanOutcome(this.label);
  final String label;

  static PracticePlanOutcome fromReport(PracticeDayReport report) => switch ((
    report.sessions.isEmpty,
    report.volumeMet,
    report.accuracy,
    report.qualityMet,
  )) {
    (true, _, _, _) => noPractice,
    (_, true, _, true) => met,
    (_, false, _, true) => volume,
    (_, true, null, _) => qualityMissing,
    (_, false, null, _) => volumeAndQualityMissing,
    (_, true, _, false) => quality,
    _ => both,
  };
}

Map<PracticePlanOutcome, int> weeklyPlanOutcomes(
  Iterable<WeeklyPlanScope> scopes, {
  required DateTime start,
  required DateTime end,
  required DateTime today,
}) {
  final firstDay = _dateOnly(start);
  final endDay = _dateOnly(end);
  final todayDate = _dateOnly(today);
  final lastDay = endDay.isBefore(todayDate) ? endDay : todayDate;
  final outcomes = <PracticePlanOutcome, int>{};
  if (lastDay.isBefore(firstDay)) return outcomes;
  final firstWeek = PracticePeriod.week.startOf(firstDay);
  for (final (:agenda, :sessions) in scopes) {
    if (!agenda.enabled) continue;
    final weeks = {
      for (final plan in agenda.plans)
        if (plan.period == PracticePeriod.week &&
            !plan.start.isBefore(firstWeek) &&
            !plan.start.isAfter(lastDay))
          plan.start,
    };
    if (weeks.isEmpty) continue;

    final sessionsByDate = <DateTime, List<PracticeSession>>{};
    for (final session in sessions) {
      final day = _dateOnly(session.endedAt.toLocal());
      if (day.isBefore(firstDay) || day.isAfter(lastDay)) continue;
      (sessionsByDate[day] ??= []).add(session);
    }
    for (final week in weeks) {
      for (var offset = 0; offset < 7; offset++) {
        final day = DateTime(week.year, week.month, week.day + offset);
        if (day.isBefore(firstDay) || day.isAfter(lastDay)) continue;
        final plan = agenda.planFor(day);
        if (plan == null || plan.period != PracticePeriod.week) continue;
        final report = PracticeDayReport(sessionsByDate[day] ?? const [], plan);
        final outcome =
            report.sessions.isEmpty &&
                agenda.skips.contains(practiceDateKey(day))
            ? PracticePlanOutcome.skipped
            : PracticePlanOutcome.fromReport(report);
        outcomes.update(outcome, (count) => count + 1, ifAbsent: () => 1);
      }
    }
  }
  return outcomes;
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);
