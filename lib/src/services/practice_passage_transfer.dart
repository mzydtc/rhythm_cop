import 'practice_log.dart';
import 'practice_position_analysis.dart';
import 'practice_quality.dart';

class PracticePassageTransfer {
  PracticePassageTransfer(
    Iterable<PracticeSession> sessions, {
    required int defaultGoal,
  }) {
    final groups =
        <(PracticeScoringCondition, double), List<PracticeSession>>{};
    for (final round in sessions) {
      final trace = round.scoringTrace;
      if (trace?.scoreMode != true ||
          trace?.scoreRevision == null ||
          round.settings.tempoChanges.isNotEmpty ||
          round.timing == null) {
        continue;
      }
      (groups[(
                scoringCondition(round, includeSection: false),
                round.settings.bpm,
              )] ??=
              [])
          .add(round);
    }
    for (final rounds in groups.values) {
      rounds.sort((a, b) => a.endedAt.compareTo(b.endedAt));
      final cached = <PracticeSession, PracticePositionAnalysis>{};
      PracticePositionAnalysis stats(PracticeSession round) =>
          cached[round] ??= PracticePositionAnalysis([round]);

      PracticeSession? nextWhole;
      final previousByBar = <int, (int, double)>{};
      for (final round in rounds) {
        if (round.planSnapshot?.firstBar != null) continue;
        final goal =
            round.scoringTrace?.assessmentGoal ??
            round.planSnapshot?.accuracyGoal ??
            defaultGoal;
        for (final MapEntry(key: bar, value: sample) in stats(
          round,
        ).bars.entries) {
          if (sample.expected < 8) continue;
          final rate = 100 * sample.onTime / sample.expected;
          final previous = previousByBar[bar];
          if (previous != null && previous.$1 == goal && previous.$2 >= goal) {
            recurrenceChecks++;
            if (rate < goal) {
              recurrences.update(bar, (count) => count + 1, ifAbsent: () => 1);
            }
          }
          previousByBar[bar] = (goal, rate);
        }
      }
      for (final local in rounds.reversed) {
        final range = local.planSnapshot;
        final first = range?.firstBar;
        final last = range?.lastBar;
        if (first == null || last == null) {
          nextWhole = local;
          continue;
        }
        final whole = nextWhole;
        if (whole == null ||
            whole.endedAt.difference(local.endedAt) > const Duration(days: 7)) {
          continue;
        }
        final localStats = stats(local);
        final wholeStats = stats(whole);
        final before = _range(localStats, first, last);
        final after = _range(wholeStats, first, last);
        if (before == null || after == null || before < range!.accuracyGoal) {
          continue;
        }
        transfers.add((
          firstBar: first,
          lastBar: last,
          bpm: local.settings.bpm,
          localAccuracy: before,
          wholeAccuracy: after,
          localDate: local.endedAt,
          wholeDate: whole.endedAt,
          passed: after >= range.accuracyGoal,
        ));
      }
    }
    transfers.sort((a, b) => b.wholeDate.compareTo(a.wholeDate));
  }

  final transfers =
      <
        ({
          int firstBar,
          int lastBar,
          double bpm,
          double localAccuracy,
          double wholeAccuracy,
          DateTime localDate,
          DateTime wholeDate,
          bool passed,
        })
      >[];
  int recurrenceChecks = 0;
  final recurrences = <int, int>{};

  double? _range(PracticePositionAnalysis result, int first, int last) {
    var count = 0;
    var onTime = 0;
    for (final MapEntry(key: bar, value: sample) in result.bars.entries) {
      if (bar < first || bar > last) continue;
      count += sample.expected;
      onTime += sample.onTime;
    }
    return count < 8 ? null : 100 * onTime / count;
  }
}
