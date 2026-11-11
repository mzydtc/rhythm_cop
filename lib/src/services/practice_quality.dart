import '../models/practice_plan.dart';
import '../models/onset_event.dart';
import '../models/practice_timing.dart';
import '../models/subdivision.dart';
import 'practice_log.dart';

typedef PracticeScoringCondition = ({
  Subdivision subdivision,
  int beats,
  int unit,
  double tolerance,
  double calibration,
  bool? scoreMode,
  String? scoreRevision,
  String? inputConfiguration,
  int? firstBar,
  int? lastBar,
});

PracticeScoringCondition scoringCondition(
  PracticeSession session, {
  bool includeSection = true,
}) => (
  subdivision: session.settings.subdivision,
  beats: session.settings.beatsPerBar,
  unit: session.settings.beatUnit,
  tolerance: session.settings.toleranceMs,
  calibration: session.settings.calibrationMs,
  scoreMode: session.scoringTrace?.scoreMode,
  scoreRevision: session.scoringTrace?.scoreRevision,
  inputConfiguration: session.scoringTrace?.inputConfiguration,
  firstBar: includeSection ? session.planSnapshot?.firstBar : null,
  lastBar: includeSection ? session.planSnapshot?.lastBar : null,
);

DateTime practiceSessionDay(PracticeSession session) {
  final local = session.endedAt.toLocal();
  return DateTime(local.year, local.month, local.day);
}

class PracticeQuality {
  PracticeQuality(Iterable<PracticeSession> sessions, {double? stabilityBpm}) {
    for (final session in sessions) {
      if (session.timing == null) {
        incomplete++;
        continue;
      }
      if (session.timing!.total == 0) {
        empty++;
        continue;
      }
      final timing = session.comparableTiming;
      if (timing.isEmpty) unallocated.add(session);
      final offsets = <double, List<double>>{};
      final expected = <double, int>{};
      final missed = <double, int>{};
      final scoreMode = session.scoringTrace?.scoreMode == true;
      for (final event in session.scoringTrace?.events ?? const []) {
        final bpm = session.settings.bpmAt(event.targetMs);
        if (scoreMode && event.kind != OnsetKind.extra) {
          expected.update(bpm, (value) => value + 1, ifAbsent: () => 1);
          if (event.kind == OnsetKind.missed) {
            missed.update(bpm, (value) => value + 1, ifAbsent: () => 1);
          }
        }
        if (event.offsetMs case final offset?) {
          (offsets[bpm] ??= []).add(offset);
        }
      }
      for (final MapEntry(key: bpm, value: result) in timing.entries) {
        if (result.total == 0) continue;
        final tempo = byBpm[bpm] ??= QualitySample();
        tempo.add(session, result, offsets[bpm]);
        tempo.expected += expected[bpm] ?? 0;
        tempo.missed += missed[bpm] ?? 0;
        if (stabilityBpm == null || bpm == stabilityBpm) {
          (byDay[practiceSessionDay(session)] ??= QualitySample()).add(
            session,
            result,
            offsets[bpm],
          );
        }
      }
    }
  }

  final byBpm = <double, QualitySample>{};
  final byDay = <DateTime, QualitySample>{};
  final unallocated = <PracticeSession>[];
  int incomplete = 0;
  int empty = 0;
}

class QualitySample {
  final timing = PracticeTimingBreakdown();
  final rounds = <PracticeSession, PracticeTimingBreakdown>{};
  final days = <DateTime>{};
  final _offsets = <double>[];
  int expected = 0;
  int missed = 0;
  double? get missPercent => expected == 0 ? null : 100 * missed / expected;
  int get offsetRounds => rounds.values.where((r) => r.offsetCount > 0).length;
  PracticeStability get stability =>
      PracticeStability(timing, offsets: _offsets);

  void add(
    PracticeSession session,
    PracticeTimingBreakdown result,
    List<double>? offsets,
  ) {
    if (offsets != null) _offsets.addAll(offsets);
    timing.add(result);
    (rounds[session] ??= PracticeTimingBreakdown()).add(result);
    days.add(practiceSessionDay(session));
  }

  bool get sparse => timing.total < 32 || rounds.length < 3 || days.length < 2;
}

class PracticeStability {
  PracticeStability(this.timing, {List<double> offsets = const []})
    : _exact = offsets.isNotEmpty && offsets.length == timing.offsetCount
          ? (List<double>.of(offsets)..sort())
          : null;

  final List<double>? _exact;
  bool get isExact => _exact != null;
  late final List<double>? _exactAbsolute =
      _exact?.map((value) => value.abs()).toList()?..sort();

  double _exactQuantile(List<double> values, double fraction) =>
      values[(values.length * fraction).ceil() - 1];

  static const minimumOffsets = 8;
  static const _outer = PracticeTimingBreakdown.outerBin;
  static const _width = PracticeTimingBreakdown.binWidthMs;
  static const _edge = PracticeTimingBreakdown.outerEdgeMs;

  final PracticeTimingBreakdown timing;

  int get count => timing.offsetCount;
  bool get hasEnough => count >= minimumOffsets;
  int get tailCount => timing.countInBin(-_outer) + timing.countInBin(_outer);

  // Nearest rank from the stored histogram. Tail bins have no upper magnitude.
  int _quantileBin(double fraction, {bool absolute = false}) {
    var remaining = (count * fraction).ceil();
    for (var bin = absolute ? 0 : -_outer; bin <= _outer; bin++) {
      remaining -= timing.countInBin(bin);
      if (absolute && bin > 0) remaining -= timing.countInBin(-bin);
      if (remaining <= 0) return bin;
    }
    return _outer;
  }

  double? get iqr {
    if (!hasEnough) return null;
    if (_exact case final values?) {
      return _exactQuantile(values, .75) - _exactQuantile(values, .25);
    }
    final low = _quantileBin(.25);
    final high = _quantileBin(.75);
    return low == -_outer || high == _outer
        ? null
        : (high - low) * _width.toDouble();
  }

  String? get iqrBoundary {
    if (!hasEnough || iqr != null) return null;
    final low = _quantileBin(.25);
    final high = _quantileBin(.75);
    if (low == high) return null;
    final lowUpper = low == -_outer ? -_edge : (low + .5) * _width;
    final highLower = high == _outer ? _edge : (high - .5) * _width;
    return '≥${(highLower - lowUpper).toStringAsFixed(0)} ms';
  }

  String get median => _exact == null
      ? _label(_quantileBin(.5))
      : _format(_exactQuantile(_exact, .5));
  String get absoluteP90 => _exactAbsolute == null
      ? _label(_quantileBin(.9, absolute: true))
      : _format(_exactQuantile(_exactAbsolute, .9));

  double? get absoluteP90Value {
    if (!hasEnough) return null;
    if (_exactAbsolute case final values?) return _exactQuantile(values, .9);
    final bin = _quantileBin(.9, absolute: true);
    return bin == _outer ? null : (bin * _width).toDouble();
  }

  ({int early, int late, bool bounded}) outside(double tolerance) {
    if (_exact case final values?) {
      return (
        early: values.where((value) => value < -tolerance).length,
        late: values.where((value) => value > tolerance).length,
        bounded: false,
      );
    }
    var early = 0;
    var late = 0;
    var bounded = false;
    for (var bin = 1; bin <= _outer; bin++) {
      final lower = (bin - .5) * _width;
      final upper = bin == _outer ? double.infinity : (bin + .5) * _width;
      if (lower > tolerance) {
        early += timing.countInBin(-bin);
        late += timing.countInBin(bin);
      } else if (upper > tolerance &&
          (timing.countInBin(-bin) > 0 || timing.countInBin(bin) > 0)) {
        bounded = true;
      }
    }
    if (tolerance < _width / 2 && timing.countInBin(0) > 0) bounded = true;
    return (early: early, late: late, bounded: bounded);
  }

  String _format(double value) => '${value.toStringAsFixed(1)} ms';

  String _label(int bin) => switch (bin) {
    final value when value == -_outer => '≤−${_edge.toInt()} ms',
    _outer => '≥${_edge.toInt()} ms',
    _ => '约 ${bin * _width} ms',
  };
}

bool matchesPracticeMethod(PracticeSession session, String? method) =>
    method == null || (session.method?.name ?? 'unknown') == method;

String practiceMethodLabel(String method) =>
    method == 'unknown' ? '练法未记录' : PracticeMethod.values.byName(method).label;
