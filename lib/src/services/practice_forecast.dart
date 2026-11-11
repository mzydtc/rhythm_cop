import 'dart:math' as math;

import 'practice_log.dart';
import 'practice_quality.dart';

typedef PracticeTempoForecast = ({
  double bpm,
  double probability,
  double lower,
  double upper,
  int days,
});

class PracticeForecast {
  PracticeForecast(Iterable<PracticeSession> sessions) {
    final groups =
        <
          (PracticeScoringCondition, int),
          Map<(DateTime, double), PracticeSession>
        >{};
    for (final session in sessions) {
      final goal = session.scoringTrace?.assessmentGoal;
      if (goal == null ||
          session.settings.tempoChanges.isNotEmpty ||
          (session.timing?.total ?? 0) < 32) {
        continue;
      }
      final group = groups[(scoringCondition(session), goal)] ??= {};
      final key = (practiceSessionDay(session), session.settings.bpm);
      final first = group[key];
      if (first == null || session.endedAt.isBefore(first.endedAt)) {
        group[key] = session;
      }
    }
    for (final MapEntry(key: (condition, goal), value: group)
        in groups.entries) {
      final days = group.keys.map((key) => key.$1).toSet().toList()..sort();
      if (days.length < 16) continue;
      final cutoff = days[(days.length * .7).floor()];
      final training = <double, List<bool>>{};
      final validation = <(double, bool)>[];
      for (final MapEntry(key: (day, bpm), value: session) in group.entries) {
        final pass = session.timing!.accuracyPercent >= goal;
        if (day.isBefore(cutoff)) {
          (training[bpm] ??= []).add(pass);
        } else {
          validation.add((bpm, pass));
        }
      }
      if (training.length < 2 ||
          training.values.any((values) => values.length < 6) ||
          validation.length < 8) {
        continue;
      }
      final overall = _probability(
        training.values.expand((values) => values).toList(),
      );
      var error = 0.0;
      var baseline = 0.0;
      final validationByBpm = <double, List<bool>>{};
      for (final (bpm, result) in validation) {
        final samples = training[bpm];
        if (samples == null) continue;
        final actual = result ? 1 : 0;
        final difference = _probability(samples) - actual;
        final baselineDifference = overall - actual;
        error += difference * difference;
        baseline += baselineDifference * baselineDifference;
        (validationByBpm[bpm] ??= []).add(result);
      }
      final compared = validationByBpm.values.fold(
        0,
        (total, values) => total + values.length,
      );
      if (compared < 8 || error >= baseline) continue;
      final forecasts = [
        for (final MapEntry(key: bpm, value: values) in training.entries)
          if ((validationByBpm[bpm]?.length ?? 0) >= 3)
            _forecast(bpm, [...values, ...validationByBpm[bpm]!]),
      ]..sort((a, b) => a.bpm.compareTo(b.bpm));
      if (forecasts.length < 2) continue;
      results.add((
        condition: condition,
        goal: goal,
        validationDays: days.where((day) => !day.isBefore(cutoff)).length,
        validationRounds: compared,
        brier: error / compared,
        baselineBrier: baseline / compared,
        forecasts: forecasts,
      ));
    }
  }

  final results =
      <
        ({
          PracticeScoringCondition condition,
          int goal,
          int validationDays,
          int validationRounds,
          double brier,
          double baselineBrier,
          List<PracticeTempoForecast> forecasts,
        })
      >[];

  double _probability(List<bool> samples) =>
      (samples.where((value) => value).length + 1) / (samples.length + 2);

  PracticeTempoForecast _forecast(double bpm, List<bool> samples) {
    const z = 1.96;
    final n = samples.length;
    final p = samples.where((value) => value).length / n;
    final divisor = 1 + z * z / n;
    final center = (p + z * z / (2 * n)) / divisor;
    final margin = z * math.sqrt((p * (1 - p) + z * z / (4 * n)) / n) / divisor;
    return (
      bpm: bpm,
      probability: p,
      lower: math.max(0, center - margin),
      upper: math.min(1, center + margin),
      days: n,
    );
  }
}
