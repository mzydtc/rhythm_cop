import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../models/metronome_settings.dart';
import '../models/onset_event.dart';

@immutable
class TimingStatistics {
  const TimingStatistics({
    this.total = 0,
    this.onTime = 0,
    this.early = 0,
    this.late = 0,
    this.lastCombo = 0,
    this.bestCombo = 0,
  });

  const TimingStatistics.empty() : this();

  final int total;
  final int onTime;
  final int early;
  final int late;
  /// The most recent nonzero streak ended by an early or late hit.
  final int lastCombo;
  final int bestCombo;

  double get accuracyPercent => total == 0 ? 0 : onTime * 100 / total;
}

/// Scores only observed attacks. Silent intervals never create missed notes.
///
/// The grid stays anchored to capture time zero, including across rests. A
/// positive calibration compensates input latency by moving attacks earlier.
class RhythmAnalyzer {
  RhythmAnalyzer({
    required MetronomeSettings settings,
    this.recentLimit = 200,
    this.practiceStartMs = 0,
  }) : _settings = settings {
    if (recentLimit < 1) {
      throw ArgumentError.value(recentLimit, 'recentLimit', 'Must be positive');
    }
    _validateSettings(settings);
  }

  final int recentLimit;
  final double practiceStartMs;
  final List<OnsetEvent> _all = [];
  final Set<int> _hitTargets = {};
  int combo = 0;
  int get bestCombo => _statistics.bestCombo;
  List<OnsetEvent> get allOnsets => List.unmodifiable(_all);
  MetronomeSettings _settings;
  final List<double> _rawTimestamps = [];
  final ListQueue<OnsetEvent> _recent = ListQueue<OnsetEvent>();
  TimingStatistics _statistics = const TimingStatistics();

  List<OnsetEvent> get recentOnsets => List<OnsetEvent>.unmodifiable(_recent);

  TimingStatistics get statistics => _statistics;

  OnsetEvent addOnset(double rawTimestampMs) {
    if (!rawTimestampMs.isFinite || rawTimestampMs < 0) {
      throw ArgumentError.value(
        rawTimestampMs,
        'rawTimestampMs',
        'Must be a finite nonnegative capture time',
      );
    }
    final event = _evaluate(rawTimestampMs);
    _rawTimestamps.add(rawTimestampMs);
    _record(event);
    return event;
  }

  /// Re-scores the current session, keeping its original capture timestamps.
  void updateSettings(MetronomeSettings settings) {
    _validateSettings(settings);
    _settings = settings;
    _clearResults();
    for (final rawTimestamp in _rawTimestamps) {
      _record(_evaluate(rawTimestamp));
    }
  }

  void reset() {
    _rawTimestamps.clear();
    _clearResults();
  }

  OnsetEvent _evaluate(double rawTimestamp) {
    final corrected = rawTimestamp - practiceStartMs - _settings.calibrationMs;
    final interval = _settings.subdivisionDurationMs;
    final gridPosition = corrected / interval;
    if (!corrected.isFinite || !gridPosition.isFinite) {
      throw ArgumentError.value(
        rawTimestamp,
        'rawTimestampMs',
        'Time is outside the supported range',
      );
    }
    final nearestIndex = gridPosition.round();
    final target = (nearestIndex < 0 ? 0 : nearestIndex) * interval;
    final delta = corrected - target;
    // Avoid misclassifying an exact boundary due to triplet floating-point math.
    final onTime = delta.abs() <= _settings.toleranceMs + 1e-7;
    final targetIndex = nearestIndex < 0 ? 0 : nearestIndex;
    final merged = onTime && !_hitTargets.add(targetIndex);
    if (!merged) {
      combo = onTime ? combo + 1 : 0;
    }
    return OnsetEvent(
      isMerged: merged,
      combo: combo,
      timestampMs: corrected + practiceStartMs,
      rawTimestampMs: rawTimestamp,
      targetTimestampMs: target + practiceStartMs,
      deltaMs: delta,
      isOnTime: onTime,
    );
  }

  void _record(OnsetEvent event) {
    final previousCombo = _all.lastOrNull?.combo ?? 0;
    _all.add(event);
    _recent.addLast(event);
    if (_recent.length > recentLimit) _recent.removeFirst();
    if (event.isMerged) return;
    final previous = _statistics;
    _statistics = TimingStatistics(
      total: previous.total + 1,
      onTime: previous.onTime + (event.isOnTime ? 1 : 0),
      early: previous.early + (!event.isOnTime && event.deltaMs < 0 ? 1 : 0),
      late: previous.late + (!event.isOnTime && event.deltaMs > 0 ? 1 : 0),
      lastCombo: !event.isOnTime && previousCombo > 0
          ? previousCombo
          : previous.lastCombo,
      bestCombo: event.combo > previous.bestCombo
          ? event.combo
          : previous.bestCombo,
    );
  }

  void _clearResults() {
    _all.clear();
    _hitTargets.clear();
    combo = 0;
    _recent.clear();
    _statistics = const TimingStatistics();
  }

  static void _validateSettings(MetronomeSettings settings) {
    if (!settings.bpm.isFinite ||
        settings.bpm <= 0 ||
        !settings.toleranceMs.isFinite ||
        settings.toleranceMs < 0 ||
        !settings.calibrationMs.isFinite ||
        !settings.subdivisionDurationMs.isFinite ||
        settings.subdivisionDurationMs <= 0 ||
        settings.beatsPerBar <= 0 ||
        settings.beatUnit <= 0) {
      throw ArgumentError(
        'Metronome settings must contain valid finite values',
      );
    }
  }
}
