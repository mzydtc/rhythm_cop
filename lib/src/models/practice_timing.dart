import 'metronome_settings.dart';
import 'onset_event.dart';

/// Aggregates scored attacks without saving their individual timestamps.
class PracticeTimingBreakdown {
  PracticeTimingBreakdown({int total = 0, int onTime = 0})
    : _total = total,
      _onTime = onTime;

  static const binWidthMs = 10;
  static const outerBin = 11;
  static const outerEdgeMs = (outerBin - .5) * binWidthMs;

  int _total, _onTime;
  int _early = 0, _late = 0;
  double _sumMs = 0, _sumAbsoluteMs = 0;
  final _bins = <int, int>{};

  int get total => _total;
  int get onTime => _onTime;
  double? get accuracy => total == 0 ? null : onTime * 100 / total;
  int get offsetCount => _bins.values.fold(0, (sum, count) => sum + count);
  int get early => _early;
  int get late => _late;
  double get meanMs => _sumMs / offsetCount;
  double get meanAbsoluteMs => _sumAbsoluteMs / offsetCount;
  int countInBin(int index) => _bins[index] ?? 0;

  static Map<double, PracticeTimingBreakdown> byTempo(
    MetronomeSettings settings,
    Iterable<OnsetEvent> events,
  ) {
    final results = <double, PracticeTimingBreakdown>{};
    for (final event in events) {
      if (event.isMerged) continue;
      final bpm = settings.bpmAt(event.targetTimestampMs);
      (results[bpm] ??= PracticeTimingBreakdown())._record(event);
    }
    return results;
  }

  void _record(OnsetEvent event) {
    _total++;
    if (event.isOnTime) _onTime++;
    if (event.kind != OnsetKind.attack) return;
    final delta = event.deltaMs;
    if (delta < -1e-7) _early++;
    if (delta > 1e-7) _late++;
    _sumMs += delta;
    _sumAbsoluteMs += delta.abs();
    final index = (delta / binWidthMs).round().clamp(-outerBin, outerBin);
    _bins.update(index, (count) => count + 1, ifAbsent: () => 1);
  }

  void add(PracticeTimingBreakdown other) {
    _total += other._total;
    _onTime += other._onTime;
    _early += other._early;
    _late += other._late;
    _sumMs += other._sumMs;
    _sumAbsoluteMs += other._sumAbsoluteMs;
    for (final MapEntry(:key, :value) in other._bins.entries) {
      _bins.update(key, (count) => count + value, ifAbsent: () => value);
    }
  }

  Map<String, dynamic> toJson() => {
    'total': total,
    'onTime': onTime,
    'early': early,
    'late': late,
    'sumMs': _sumMs,
    'sumAbsoluteMs': _sumAbsoluteMs,
    'bins': _bins.map((key, value) => MapEntry('$key', value)),
  };

  factory PracticeTimingBreakdown.fromJson(Map<String, dynamic> data) {
    final result = PracticeTimingBreakdown(
      total: data['total'] as int,
      onTime: data['onTime'] as int,
    );
    result._early = data['early'] as int;
    result._late = data['late'] as int;
    result._sumMs = (data['sumMs'] as num).toDouble();
    result._sumAbsoluteMs = (data['sumAbsoluteMs'] as num).toDouble();
    final bins = data['bins'] as Map<String, dynamic>;
    result._bins.addAll(
      bins.map((key, value) => MapEntry(int.parse(key), value as int)),
    );
    return result;
  }
}
