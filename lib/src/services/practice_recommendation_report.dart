import '../models/generated_practice_plan.dart';
import 'global_practice_data.dart';
import 'practice_log.dart';
import 'practice_quality.dart';

typedef GeneratedPracticeHistory = ({
  List<GeneratedPracticePlan> bundles,
  Set<String> skipped,
});

class PracticeRecommendationReport {
  PracticeRecommendationReport(
    GlobalPracticeEntry entry,
    GeneratedPracticeHistory history, {
    required DateTime start,
    required DateTime end,
    required DateTime today,
  }) {
    bool inRange(DateTime date) => !date.isBefore(start) && !date.isAfter(end);
    bool matches(String project, String? item) =>
        entry.id.$2 == item && (item != null || entry.id.$1 == project);
    final all = [
      for (final bundle in history.bundles)
        for (final task in bundle.tasks)
          if (matches(task.projectId, task.itemId)) task,
    ];
    final byId = {for (final task in all) task.id: task};
    final proposedDates = {
      for (final bundle in history.bundles)
        for (final proposal in bundle.proposed) proposal.taskId: proposal.date,
    };
    final sessions = entry.sessions.toList()
      ..sort((a, b) => a.endedAt.compareTo(b.endedAt));
    final byTask = <String, List<PracticeSession>>{};
    for (final round in sessions) {
      if (round.planSnapshot?.taskId case final id?) {
        (byTask[id] ??= []).add(round);
      }
    }

    for (final bundle in history.bundles) {
      final acceptedIds = bundle.tasks.map((task) => task.id).toSet();
      omitted += bundle.proposed
          .where(
            (task) =>
                matches(task.projectId, task.itemId) &&
                inRange(task.date) &&
                !acceptedIds.contains(task.taskId),
          )
          .length;
    }

    var consecutiveBackoffs = 0;
    final ordered = all.where((task) => inRange(task.plan.start)).toList()
      ..sort((a, b) => a.plan.start.compareTo(b.plan.start));
    for (final task in ordered) {
      final plan = task.plan;
      accepted++;
      plannedMinutes += plan.dailyMinutes;
      if (task.edited || (proposedDates[task.id] ?? plan.start) != plan.start) {
        edited++;
      }
      final rounds = byTask[task.id] ?? const <PracticeSession>[];
      if (rounds.isEmpty) {
        if (history.skipped.contains(task.id)) {
          skipped++;
        } else if (!plan.start.isAfter(today)) {
          notStarted++;
        } else {
          scheduled++;
        }
        continue;
      }
      final report = PracticeDayReport(rounds, plan);
      final backoff =
          plan.bpm < task.recommendedBpm ||
          rounds.any((s) => s.settings.bpm < plan.bpm);
      consecutiveBackoffs = backoff ? consecutiveBackoffs + 1 : 0;
      if (consecutiveBackoffs == 2) repeatedBackoffs++;
      final modified = rounds.any(
        (s) => s.settings.bpm != plan.bpm || s.method != plan.method,
      );
      if (modified) changed++;
      actualMinutes += report.durationMs / 60000;
      if (report.canCheckIn &&
          (!plan.assessment ||
              rounds.any((round) => (round.timing?.total ?? 0) >= 32))) {
        completed++;
      } else {
        started++;
      }

      final prior = byId[task.retestOf];
      if (prior != null && task.purpose == PracticeTaskPurpose.retest) {
        final before = byTask[prior.id]?.lastOrNull;
        final after = rounds.firstWhereOrNull(
          (round) => (round.timing?.total ?? 0) >= 32,
        );
        if (before != null &&
            (before.timing?.total ?? 0) >= 32 &&
            after != null &&
            before.settings.bpm == after.settings.bpm &&
            scoringCondition(before) == scoringCondition(after) &&
            practiceSessionDay(after) ==
                _tomorrow(practiceSessionDay(before))) {
          nextDayTests++;
          if (after.timing!.accuracyPercent >= plan.accuracyGoal) {
            nextDayPassed++;
          }
        }
      }
    }
    for (final round in sessions) {
      if (!inRange(practiceSessionDay(round)) ||
          round.scoringTrace?.assessmentGoal == null ||
          (round.timing?.total ?? 0) < 32) {
        continue;
      }
      final task = byId[round.planSnapshot?.taskId];
      if (task == null) continue;
      roundsBeforeGoal++;
      if (round.settings.bpm >= task.plan.targetBpm &&
          round.timing!.accuracyPercent >= task.plan.accuracyGoal) {
        reachedGoal = true;
        break;
      }
    }
  }

  int accepted = 0, omitted = 0, edited = 0;
  int completed = 0,
      started = 0,
      notStarted = 0,
      skipped = 0,
      scheduled = 0,
      changed = 0;
  int nextDayTests = 0,
      nextDayPassed = 0,
      roundsBeforeGoal = 0,
      repeatedBackoffs = 0;
  bool reachedGoal = false;
  int plannedMinutes = 0;
  double actualMinutes = 0;
}

DateTime _tomorrow(DateTime day) => DateTime(day.year, day.month, day.day + 1);

extension<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T) predicate) =>
      where(predicate).firstOrNull;
}
