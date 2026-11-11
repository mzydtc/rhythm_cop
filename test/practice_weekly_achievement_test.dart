import 'package:flutter_test/flutter_test.dart';
import 'package:rhythm_cop/src/models/metronome_settings.dart';
import 'package:rhythm_cop/src/models/practice_plan.dart';
import 'package:rhythm_cop/src/models/subdivision.dart';
import 'package:rhythm_cop/src/services/practice_log.dart';
import 'package:rhythm_cop/src/services/practice_weekly_achievement.dart';
import 'package:rhythm_cop/src/services/rhythm_analyzer.dart';

DateTime _date(int day) => DateTime(2026, 11, day);

PracticePlan _plan(PracticePeriod period, int day) => PracticePlan(
  period: period,
  date: _date(day),
  dailyMinutes: 1,
  bpm: 100,
  method: PracticeMethod.steady,
  accuracyGoal: 80,
);

PracticeSession _session(
  int day,
  double durationMs,
  TimingStatistics? timing,
) => PracticeSession(
  endedAt: DateTime(2026, 11, day, 12).toUtc(),
  durationMs: durationMs,
  settings: const MetronomeSettings(
    bpm: 100,
    subdivision: Subdivision.triplet,
    toleranceMs: 20,
    calibrationMs: 0,
    beatsPerBar: 4,
    beatUnit: 4,
  ),
  currentBpm: 90,
  targetBpm: 120,
  timing: timing,
);

const _accurate = TimingStatistics(total: 1, onTime: 1);

void main() {
  test(
    'counts effective weekly days in the selected date range through today',
    () {
      final scope = (
        agenda: PracticeAgenda([
          _plan(PracticePeriod.week, 9),
          _plan(PracticePeriod.day, 11),
          _plan(PracticePeriod.month, 9),
          _plan(PracticePeriod.week, 16),
        ], {}),
        sessions: [
          _session(9, 60000, _accurate),
          _session(10, 30000, const TimingStatistics(total: 10, onTime: 9)),
          _session(10, 30000, const TimingStatistics(total: 1, onTime: 0)),
          _session(11, 60000, _accurate),
          _session(12, 60000, null),
          _session(13, 30000, _accurate),
          _session(15, 60000, _accurate),
        ],
      );

      expect(
        weeklyPlanAchievement(
          [scope],
          start: _date(10),
          end: _date(16),
          today: _date(14),
        ),
        (metDays: 1, plannedDays: 4),
      );
    },
  );

  test(
    'pools eligible scope-days and skips disabled and monthly-only plans',
    () {
      final weekly = _plan(PracticePeriod.week, 9);
      final scopes = <WeeklyPlanScope>[
        (
          agenda: PracticeAgenda([weekly], {}),
          sessions: [_session(9, 60000, _accurate)],
        ),
        (
          agenda: PracticeAgenda([
            weekly,
            _plan(PracticePeriod.day, 9),
            _plan(PracticePeriod.day, 10),
          ], {}),
          sessions: [_session(11, 60000, _accurate)],
        ),
        (agenda: PracticeAgenda([weekly], {}, enabled: false), sessions: []),
        (
          agenda: PracticeAgenda([_plan(PracticePeriod.month, 9)], {}),
          sessions: [],
        ),
      ];

      expect(
        weeklyPlanAchievement(
          scopes,
          start: _date(9),
          end: _date(11),
          today: _date(14),
        ),
        (metDays: 2, plannedDays: 4),
      );
    },
  );
}
