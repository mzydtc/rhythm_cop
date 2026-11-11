import '../models/practice_plan.dart';
import 'practice_log.dart';
import 'practice_quality.dart';

class PracticePlanExecution {
  PracticePlanExecution(Iterable<PracticeSession> sessions) {
    for (final session in sessions) {
      final plan = session.planSnapshot;
      if (plan == null) continue;
      final day = practiceSessionDay(session);
      final key = (
        day,
        plan.period,
        plan.start,
        plan.method,
        plan.bpm,
        plan.targetBpm,
        plan.dailyMinutes,
        plan.accuracyGoal,
      );
      (_sessions[key] ??= []).add(session);
    }
  }

  final _sessions =
      <
        (
          DateTime,
          PracticePeriod,
          DateTime,
          PracticeMethod,
          int,
          int,
          int,
          int,
        ),
        List<PracticeSession>
      >{};

  Iterable<
    ({
      DateTime date,
      PracticePlan plan,
      PracticeDayReport report,
      int changedRounds,
      double peakBpm,
    })
  >
  get tasks sync* {
    final keys = _sessions.keys.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    for (final key in keys) {
      final sessions = _sessions[key]!;
      final plan = sessions.first.planSnapshot!;
      var peak = 0.0;
      var changed = 0;
      for (final session in sessions) {
        if (session.method != plan.method || session.settings.bpm != plan.bpm) {
          changed++;
        }
        if (session.endBpm > peak) peak = session.endBpm;
      }
      yield (
        date: key.$1,
        plan: plan,
        report: PracticeDayReport(sessions, plan),
        changedRounds: changed,
        peakBpm: peak,
      );
    }
  }
}
