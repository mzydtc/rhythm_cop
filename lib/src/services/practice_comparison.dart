import '../models/practice_plan.dart';
import 'practice_log.dart';
import 'practice_quality.dart';

class PracticeComparisonSummary {
  PracticeComparisonSummary(Iterable<PracticeSession> sessions) {
    final recordsByDay = <DateTime, List<PracticeSession>>{};
    final groups = <(PracticeScoringCondition, int), List<PracticeSession>>{};
    for (final session in sessions) {
      (recordsByDay[practiceSessionDay(session)] ??= []).add(session);
      final trace = session.scoringTrace;
      final goal = trace?.assessmentGoal;
      if (goal == null ||
          (session.timing?.total ?? 0) < 32 ||
          session.settings.tempoChanges.isNotEmpty) {
        continue;
      }
      (groups[(scoringCondition(session), goal)] ??= []).add(session);
    }

    for (final MapEntry(key: (_, goal), value: rounds) in groups.entries) {
      rounds.sort((a, b) => a.endedAt.compareTo(b.endedAt));
      final bySpeed = <double, Map<DateTime, List<PracticeSession>>>{};
      for (final session in rounds) {
        final days = bySpeed[session.settings.bpm] ??= {};
        (days[practiceSessionDay(session)] ??= []).add(session);
      }
      for (final days in bySpeed.values) {
        for (final MapEntry(key: day, value: repeats) in days.entries) {
          if (repeats.length > 1) {
            sameDay.add(repeats.first, repeats.last, goal);
            _compareMethods(
              recordsByDay[day]!,
              repeats.first,
              repeats.last,
              goal,
            );
          }
          final tomorrow = DateTime(day.year, day.month, day.day + 1);
          if (days[tomorrow]?.firstOrNull case final next?) {
            overnight.add(repeats.last, next, goal);
          }
        }
      }
      final speeds = bySpeed.keys.toList()..sort();
      for (var i = 1; i < rounds.length; i++) {
        final before = rounds[i - 1];
        final after = rounds[i];
        if (before.timing!.accuracyPercent < goal) continue;
        final distance =
            speeds.indexOf(after.settings.bpm) -
            speeds.indexOf(before.settings.bpm);
        if (distance.abs() == 1) {
          adjacentTransfers++;
          if (after.timing!.accuracyPercent >= goal) transfersPassed++;
        }
      }
    }
  }

  final sameDay = PracticeAssessmentPairs();
  final overnight = PracticeAssessmentPairs();
  int adjacentTransfers = 0;
  int transfersPassed = 0;

  final methods =
      <
        ({
          PracticeScoringCondition condition,
          double bpm,
          int goal,
          int initialAccuracyBand,
          int minutesBand,
        }),
        Map<PracticeMethod, PracticeAssessmentPairs>
      >{};

  void _compareMethods(
    List<PracticeSession> records,
    PracticeSession before,
    PracticeSession after,
    int goal,
  ) {
    final condition = scoringCondition(before);
    final bpm = before.settings.bpm;
    final methodsUsed = <PracticeMethod>{};
    var practiceMs = 0.0;
    for (final round in records) {
      if (round.scoringTrace?.assessmentGoal != null ||
          !round.endedAt.isAfter(before.endedAt) ||
          !round.endedAt.isBefore(after.endedAt)) {
        continue;
      }
      final method = round.method;
      if (method == null ||
          scoringCondition(round) != condition ||
          round.settings.bpm != bpm) {
        return;
      }
      methodsUsed.add(method);
      practiceMs += round.durationMs;
    }
    if (methodsUsed.length != 1 || practiceMs <= 0) return;
    final cohort = (
      condition: condition,
      bpm: bpm,
      goal: goal,
      initialAccuracyBand: (before.timing!.accuracyPercent / 10).floor(),
      minutesBand: (practiceMs / 300000).floor(),
    );
    final comparison = methods[cohort] ??= {};
    (comparison[methodsUsed.single] ??= PracticeAssessmentPairs()).add(
      before,
      after,
      goal,
    );
  }
}

class PracticeAssessmentPairs {
  int pairs = 0;
  int bothPass = 0;
  int regressions = 0;
  int offsetPairs = 0;
  double accuracyChange = 0;
  double absoluteErrorChange = 0;

  void add(PracticeSession before, PracticeSession after, int goal) {
    final first = before.timing!.accuracyPercent;
    final second = after.timing!.accuracyPercent;
    pairs++;
    accuracyChange += second - first;
    if (first >= goal) {
      if (second >= goal) {
        bothPass++;
      } else {
        regressions++;
      }
    }
    final firstError = _absoluteError(before);
    final secondError = _absoluteError(after);
    if (firstError != null && secondError != null) {
      offsetPairs++;
      absoluteErrorChange += secondError - firstError;
    }
  }

  double? _absoluteError(PracticeSession session) {
    var count = 0;
    var total = 0.0;
    for (final event in session.scoringTrace!.events) {
      if (event.offsetMs case final offset?) {
        count++;
        total += offset.abs();
      }
    }
    return count == 0 ? null : total / count;
  }
}

typedef PracticeMethodSample = ({
  PracticeMethod method,
  int hits,
  int onTime,
  int rounds,
});

Iterable<
  ({
    double bpm,
    PracticeScoringCondition condition,
    List<PracticeMethodSample> methods,
  })
>
practiceMethodComparisons(PracticeQuality quality) sync* {
  for (final MapEntry(key: bpm, value: sample) in quality.byBpm.entries) {
    final groups =
        <PracticeScoringCondition, Map<PracticeMethod, PracticeMethodSample>>{};
    for (final MapEntry(key: round, value: timing) in sample.rounds.entries) {
      final condition = scoringCondition(round);
      final method = round.method;
      if (condition.scoreMode == null ||
          method == null ||
          round.scoringTrace?.assessmentGoal != null) {
        continue;
      }
      final methods = groups[condition] ??= {};
      final previous = methods[method];
      methods[method] = (
        method: method,
        hits: (previous?.hits ?? 0) + timing.total,
        onTime: (previous?.onTime ?? 0) + timing.onTime,
        rounds: (previous?.rounds ?? 0) + 1,
      );
    }
    for (final MapEntry(:key, :value) in groups.entries) {
      if (value.length >= 2) {
        yield (bpm: bpm, condition: key, methods: value.values.toList());
      }
    }
  }
}
