import 'practice_log.dart';
import 'practice_quality.dart';

typedef PracticeTempoEvidence = ({
  double bpm,
  int rounds,
  int days,
  int goal,
  DateTime latest,
  PracticeScoringCondition condition,
});

class PracticeSpeedAssessment {
  PracticeSpeedAssessment(
    PracticeQuality quality, {
    required int ordinaryGoal,
  }) {
    final retest = <PracticeTempoEvidence>[];
    final observed = <PracticeTempoEvidence>[];
    final verified = <PracticeTempoEvidence>[];
    for (final MapEntry(key: bpm, value: sample) in quality.byBpm.entries) {
      final groups =
          <(PracticeScoringCondition, String?, int?), List<PracticeSession>>{};
      for (final round in sample.rounds.keys) {
        final condition = scoringCondition(round);
        final goal = round.scoringTrace?.assessmentGoal;
        (groups[(condition, round.method?.name, goal)] ??= []).add(round);
      }
      for (final MapEntry(key: (condition, _, goal), value: rounds)
          in groups.entries) {
        final target = goal ?? ordinaryGoal;
        final adequate =
            rounds.where((s) => sample.rounds[s]!.total >= 32).toList()
              ..sort((a, b) => b.endedAt.compareTo(a.endedAt));
        final passing = adequate
            .takeWhile((s) => sample.rounds[s]!.accuracy! >= target)
            .toList();
        if (passing.isEmpty) continue;
        final days = passing.map(practiceSessionDay).toSet();
        final item = (
          bpm: bpm,
          rounds: passing.length,
          days: days.length,
          goal: target,
          latest: passing.first.endedAt,
          condition: condition,
        );
        retest.add(item);
        if (condition.scoreMode == null ||
            passing.length < 3 ||
            days.length < 2) {
          continue;
        }
        (goal == null ? observed : verified).add(item);
      }
    }
    observed.sort(_fastest);
    verified.sort(_fastest);
    retest.sort(_fastest);
    observedBpm = observed.firstOrNull;
    verifiedBpm = verified.firstOrNull;
    retestBpm = retest.firstOrNull;
  }

  late final PracticeTempoEvidence? observedBpm, verifiedBpm, retestBpm;

  static int _fastest(PracticeTempoEvidence a, PracticeTempoEvidence b) {
    final byTempo = b.bpm.compareTo(a.bpm);
    return byTempo == 0 ? b.latest.compareTo(a.latest) : byTempo;
  }
}
