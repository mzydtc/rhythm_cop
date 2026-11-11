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
  final firstDay = _dateOnly(start);
  final endDay = _dateOnly(end);
  final todayDate = _dateOnly(today);
  final lastDay = endDay.isBefore(todayDate) ? endDay : todayDate;
  var metDays = 0;
  var plannedDays = 0;
  if (lastDay.isBefore(firstDay)) {
    return (metDays: metDays, plannedDays: plannedDays);
  }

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
        plannedDays++;
        if (PracticeDayReport(
          sessionsByDate[day] ?? const [],
          plan,
        ).canCheckIn) {
          metDays++;
        }
      }
    }
  }
  return (metDays: metDays, plannedDays: plannedDays);
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);
