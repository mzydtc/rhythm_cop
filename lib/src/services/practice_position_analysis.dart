import '../models/onset_event.dart';
import '../models/practice_scoring_trace.dart';
import 'practice_log.dart';

class PracticePositionSample {
  int matches = 0;
  int onTime = 0;
  int misses = 0;
  double signedMs = 0;
  double absoluteMs = 0;
  int comboBreaks = 0;

  double? get mean => matches == 0 ? null : signedMs / matches;
  double? get meanAbsolute => matches == 0 ? null : absoluteMs / matches;
  int get expected => matches + misses;

  void add(PracticeScoringEvent event, {required bool brokeCombo}) {
    if (brokeCombo) comboBreaks++;
    if (event.kind == OnsetKind.missed) misses++;
    if (event.onTime) onTime++;
    if (event.offsetMs case final offset?) {
      matches++;
      signedMs += offset;
      absoluteMs += offset.abs();
    }
  }
}

class PracticePositionAnalysis {
  PracticePositionAnalysis(Iterable<PracticeSession> sessions) {
    for (final session in sessions) {
      final trace = session.scoringTrace;
      if (trace == null) {
        if (session.timing == null) {
          incomplete++;
        } else {
          legacy++;
        }
        continue;
      }
      analyzedRounds++;
      var combo = 0;
      PracticeScoringEvent? previous;
      for (final event in trace.events) {
        final position = event.position(session.settings);
        if (position.bar < 1) continue;
        if (session.recordingId != null && event.kind != OnsetKind.extra) {
          final rounds = locations[position.bar] ??= {};
          final previous = rounds[session];
          if (previous == null || event.targetMs < previous) {
            rounds[session] = event.targetMs;
          }
        }
        final brokeCombo = combo > 0 && event.combo == 0;
        combo = event.combo;
        if (brokeCombo) comboBreaks++;
        bestCombo = event.combo > bestCombo ? event.combo : bestCombo;
        if (trace.scoreMode) {
          if (event.kind == OnsetKind.extra) {
            extras++;
          } else {
            expected++;
            if (event.kind == OnsetKind.missed) misses++;
            if (event.onTime) onTime++;
          }
        }
        if (event.kind != OnsetKind.extra) {
          (bars[position.bar] ??= PracticePositionSample()).add(
            event,
            brokeCombo: brokeCombo,
          );
          (beats[position] ??= PracticePositionSample()).add(
            event,
            brokeCombo: brokeCombo,
          );
        }
        final before = previous;
        final offset = event.offsetMs;
        if (offset != null &&
            before?.offsetMs != null &&
            event.targetMs > before!.targetMs) {
          intervalErrors++;
          absoluteIntervalErrorMs += (offset - before.offsetMs!).abs();
        }
        previous = event;
      }
    }
  }

  final bars = <int, PracticePositionSample>{};
  final beats = <PracticeBeatPosition, PracticePositionSample>{};
  final locations = <int, Map<PracticeSession, double>>{};
  int analyzedRounds = 0;
  int legacy = 0;
  int incomplete = 0;
  int expected = 0;
  int onTime = 0;
  int misses = 0;
  int extras = 0;
  int comboBreaks = 0;
  int bestCombo = 0;
  int intervalErrors = 0;
  double absoluteIntervalErrorMs = 0;

  double? get driftMs {
    final measures = bars.keys.where((bar) => bars[bar]!.matches > 0).toList()
      ..sort();
    return measures.length < 2
        ? null
        : bars[measures.last]!.mean! - bars[measures.first]!.mean!;
  }
}
