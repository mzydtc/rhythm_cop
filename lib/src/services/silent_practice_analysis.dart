import '../models/practice_plan.dart';
import 'practice_log.dart';

class SilentPracticeSample {
  int segments = 0;
  int driftSamples = 0;
  int recoverySamples = 0;
  int recovered = 0;
  int beatsToRecover = 0;
  double driftMs = 0;
  double recoveryAbsoluteMs = 0;
}

class SilentPracticeAnalysis {
  SilentPracticeAnalysis(Iterable<PracticeSession> sessions) {
    for (final session in sessions) {
      if (session.method != PracticeMethod.silent) continue;
      final trace = session.scoringTrace;
      if (trace == null || trace.clickBeats.isEmpty) {
        missingRounds++;
        continue;
      }
      final beats = trace.clickBeats;
      final attacks = <int, List<({double offset, bool onTime})>>{};
      for (final event in trace.events) {
        if (event.offsetMs case final offset?) {
          final beat = (session.settings.beatAt(event.targetMs) + 1e-8).floor();
          if (beat < session.settings.beatsPerBar || beat >= beats.length) {
            continue;
          }
          (attacks[beat] ??= []).add((offset: offset, onTime: event.onTime));
          switch (beats[beat]) {
            case 1:
              audibleSamples++;
              audibleAbsoluteMs += offset.abs();
            case 2:
              silentSamples++;
              silentAbsoluteMs += offset.abs();
          }
        }
      }
      for (var start = session.settings.beatsPerBar; start < beats.length;) {
        if (beats[start] != 2) {
          start++;
          continue;
        }
        var end = start + 1;
        while (end < beats.length && beats[end] == 2) {
          end++;
        }
        if (beats[start - 1] == 1 && end < beats.length && beats[end] == 1) {
          final sample = byLength[end - start] ??= SilentPracticeSample();
          sample.segments++;
          final inside = [
            for (var beat = start; beat < end; beat++) ...?attacks[beat],
          ];
          if (inside.length >= 2) {
            sample.driftSamples++;
            sample.driftMs += inside.last.offset - inside.first.offset;
          }
          if (attacks[end]?.firstOrNull case final first?) {
            sample.recoverySamples++;
            sample.recoveryAbsoluteMs += first.offset.abs();
          }
          for (
            var beat = end;
            beat < beats.length && beats[beat] == 1;
            beat++
          ) {
            if (attacks[beat]?.any((attack) => attack.onTime) == true) {
              sample.recovered++;
              sample.beatsToRecover += beat - end + 1;
              break;
            }
          }
        }
        start = end;
      }
    }
  }

  final byLength = <int, SilentPracticeSample>{};
  int missingRounds = 0;
  int audibleSamples = 0;
  int silentSamples = 0;
  double audibleAbsoluteMs = 0;
  double silentAbsoluteMs = 0;
}
