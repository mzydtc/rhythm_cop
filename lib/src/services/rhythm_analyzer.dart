import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/metronome_settings.dart';
import '../models/onset_event.dart';
import '../models/rhythm_score.dart';

@immutable
class TimingStatistics {
  const TimingStatistics({
    this.total = 0,
    this.onTime = 0,
    this.early = 0,
    this.late = 0,
    this.missed = 0,
    this.extra = 0,
    this.lastCombo = 0,
    this.bestCombo = 0,
  });

  const TimingStatistics.empty() : this();

  final int total;
  final int onTime;
  final int early;
  final int late;
  final int missed;
  final int extra;

  /// The most recent nonzero streak ended by a scoring error.
  final int lastCombo;
  final int bestCombo;

  double get accuracyPercent => total == 0 ? 0 : onTime * 100 / total;
}

/// Scores attacks against the practice grid or the supplied rhythm score.
class RhythmAnalyzer {
  RhythmAnalyzer({
    required MetronomeSettings settings,
    this.recentLimit = 200,
    this.practiceStartMs = 0,
    this.score,
    this.loopScore = false,
  }) : _settings = settings {
    if (recentLimit < 1) {
      throw ArgumentError.value(recentLimit, 'recentLimit', 'Must be positive');
    }
    _validateSettings(settings);
    _configureScore(settings);
  }

  final int recentLimit;
  final double practiceStartMs;
  final RhythmScore? score;
  final bool loopScore;
  final List<OnsetEvent> _all = [];
  final Set<int> _hitTargets = {};
  int combo = 0;
  int get bestCombo => _statistics.bestCombo;
  List<OnsetEvent> get allOnsets => List.unmodifiable(_all);
  MetronomeSettings _settings;
  final List<double> _rawTimestamps = [];
  ({List<double> targetsMs, double endMs})? _scoreTimeline;
  ({List<double> targetsMs, double endMs})? get scoreTimeline => _scoreTimeline;
  RhythmScoreLoop? _scoreLoop;
  int _scoreRepeats = 0;
  int get scoreRepeats => _scoreRepeats;
  int _nextScoreTarget = 0;
  final List<double> _earlyCandidates = [];
  double? _processedEndMs;
  final ListQueue<OnsetEvent> _recent = ListQueue<OnsetEvent>();
  TimingStatistics _statistics = const TimingStatistics();

  List<OnsetEvent> get recentOnsets => List<OnsetEvent>.unmodifiable(_recent);

  TimingStatistics get statistics => _statistics;

  void _configureScore(MetronomeSettings settings) {
    final score = this.score;
    if (score == null) return;
    if (loopScore) {
      final loopSettings = score.loopSettings(settings, practiceStartMs);
      _scoreLoop = RhythmScoreLoop(score, loopSettings, practiceStartMs);
      _scoreRepeats = 0;
      _setScoreRepeats(2);
    } else {
      _scoreTimeline = score.compile(settings, practiceStartMs);
      _scoreRepeats = score.repeats;
    }
  }

  void _setScoreRepeats(int repeats) {
    if (repeats == _scoreRepeats) return;
    _scoreTimeline = _scoreLoop!.through(repeats);
    _scoreRepeats = repeats;
  }

  /// Keeps the current pass and the next pass visible while capture proceeds.
  void advanceScoreLoop(double rawTimeMs) {
    final loop = _scoreLoop;
    if (loop == null || _processedEndMs != null || !rawTimeMs.isFinite) return;
    final currentPass = loop.passAt(rawTimeMs - _settings.calibrationMs);
    if (currentPass + 2 > _scoreRepeats) _setScoreRepeats(currentPass + 2);
  }

  /// Drops the extra preview pass and keeps any pass containing scored notes.
  void trimScoreLoop(double rawEndMs) {
    final loop = _scoreLoop;
    if (loop == null || _processedEndMs != null) return;
    _validateTimestamp(rawEndMs);
    final count = loop.score.attacks.length;
    final matchedPasses = count == 0
        ? 0
        : (_nextScoreTarget + count - 1) ~/ count;
    final capturedPasses =
        loop.passAt(rawEndMs - _settings.calibrationMs - _timeEpsilon) + 1;
    _setScoreRepeats(math.max(capturedPasses, matchedPasses));
  }

  /// Null while the take has not reached the end of the score and its windows.
  bool? get scoreCorrect {
    final timeline = _scoreTimeline;
    final end = _processedEndMs;
    if (timeline == null ||
        end == null ||
        end - _settings.calibrationMs + _timeEpsilon < timeline.endMs ||
        _nextScoreTarget < timeline.targetsMs.length) {
      return null;
    }
    return _statistics.total == _statistics.onTime;
  }

  /// Feeds a capture timestamp. A score may defer an ambiguous early attack.
  void processOnset(double rawTimestampMs) {
    if (score == null) {
      addOnset(rawTimestampMs);
      return;
    }
    _validateTimestamp(rawTimestampMs);
    if (_processedEndMs != null ||
        (_rawTimestamps.isNotEmpty && rawTimestampMs < _rawTimestamps.last)) {
      throw StateError(
        'Score attacks must arrive in capture order before finish',
      );
    }
    advanceScoreLoop(rawTimestampMs);
    _processScoreOnset(rawTimestampMs);
    _rawTimestamps.add(rawTimestampMs);
  }

  /// Immediately scores a single attack on the metronome grid.
  OnsetEvent addOnset(double rawTimestampMs) {
    if (score != null) {
      throw StateError('Use processOnset to feed a rhythm score');
    }
    _validateTimestamp(rawTimestampMs);
    final event = _evaluateGrid(rawTimestampMs);
    _rawTimestamps.add(rawTimestampMs);
    return event;
  }

  /// Settles windows once every onset before this capture time was delivered.
  bool advanceAnalysis(double rawThroughMs) {
    if (_scoreTimeline == null || _processedEndMs != null) return false;
    _validateTimestamp(rawThroughMs);
    advanceScoreLoop(rawThroughMs);
    final timeline = _scoreTimeline!;
    final correctedThrough = rawThroughMs - _settings.calibrationMs;
    final first = _nextScoreTarget;
    // The watermark is exclusive. A hit exactly on the late boundary can
    // still arrive when the detector has only reached that boundary.
    while (_nextScoreTarget < timeline.targetsMs.length &&
        _lateLimit(timeline) + _timeEpsilon < correctedThrough) {
      _settleTarget(timeline);
    }
    return _nextScoreTarget != first;
  }

  /// Closes score windows through the end of audio processed by the detector.
  void finish(double rawEndMs) {
    if (_scoreTimeline != null) {
      _validateTimestamp(rawEndMs);
      if (_processedEndMs != null) return;
      trimScoreLoop(rawEndMs);
      final timeline = _scoreTimeline!;
      _processedEndMs = rawEndMs;
      final correctedEnd = rawEndMs - _settings.calibrationMs;
      final reachedScoreEnd = correctedEnd + _timeEpsilon >= timeline.endMs;
      while (_nextScoreTarget < timeline.targetsMs.length &&
          (reachedScoreEnd ||
              _lateLimit(timeline) <= correctedEnd + _timeEpsilon)) {
        _settleTarget(timeline, rawEndMs: rawEndMs);
      }
    }
  }

  RhythmAnalyzer rescored(MetronomeSettings settings) {
    final result = RhythmAnalyzer(
      settings: settings,
      recentLimit: recentLimit,
      practiceStartMs: practiceStartMs,
      score: score,
      loopScore: loopScore,
    );
    for (final rawTimestamp in _rawTimestamps) {
      result.processOnset(rawTimestamp);
    }
    if (_processedEndMs case final end?) result.finish(end);
    return result;
  }

  /// Re-scores the current session, keeping its original capture timestamps.
  void updateSettings(MetronomeSettings settings) {
    _validateSettings(settings);
    _configureScore(settings);
    _settings = settings;
    final end = _processedEndMs;
    _clearResults();
    for (final rawTimestamp in _rawTimestamps) {
      if (score == null) {
        _evaluateGrid(rawTimestamp);
      } else {
        advanceScoreLoop(rawTimestamp);
        _processScoreOnset(rawTimestamp);
      }
    }
    if (end != null) finish(end);
  }

  void reset() {
    _rawTimestamps.clear();
    _clearResults();
    if (_scoreLoop != null) _setScoreRepeats(2);
  }

  OnsetEvent _evaluateGrid(double rawTimestamp) {
    final corrected = rawTimestamp - practiceStartMs - _settings.calibrationMs;
    final interval = _settings.subdivisionDurationMs;
    final variableTempo = _settings.tempoChanges.isNotEmpty;
    final originBeat = _settings.beatAt(practiceStartMs);
    final gridPosition = variableTempo
        ? (_settings.beatAt(corrected + practiceStartMs) - originBeat) /
              _settings.subdivision.factor
        : corrected / interval;
    if (!corrected.isFinite || !gridPosition.isFinite) {
      throw ArgumentError.value(
        rawTimestamp,
        'rawTimestampMs',
        'Time is outside the supported range',
      );
    }
    final nearestIndex = gridPosition.round();
    final targetIndex = nearestIndex < 0 ? 0 : nearestIndex;
    final target = variableTempo
        ? _settings.timeAtBeat(
                originBeat + targetIndex * _settings.subdivision.factor,
              ) -
              practiceStartMs
        : targetIndex * interval;
    final delta = corrected - target;
    return _record(
      rawTimestamp,
      target + practiceStartMs,
      deltaMs: delta,
      merged: _isOnTime(delta) && !_hitTargets.add(targetIndex),
    );
  }

  static const _timeEpsilon = 1e-7;
  static const offTimeMarginMs = 30.0;

  bool _isOnTime(double delta) =>
      delta.abs() <= _settings.toleranceMs + _timeEpsilon;

  void _processScoreOnset(double raw) {
    final timeline = _scoreTimeline!;
    final corrected = raw - _settings.calibrationMs;
    final inScore = corrected >= practiceStartMs && corrected < timeline.endMs;
    while (_nextScoreTarget < timeline.targetsMs.length) {
      final target = timeline.targetsMs[_nextScoreTarget];
      final delta = corrected - target;
      if (_isOnTime(delta)) {
        // When on-time windows overlap, assign to the earliest open target.
        _flushEarly();
        _record(raw, target);
        _nextScoreTarget++;
        return;
      }
      if (delta < 0) break;
      final early = _earlyCandidates.lastOrNull;
      if (corrected <= _lateLimit(timeline) + _timeEpsilon &&
          (early == null ||
              delta < target - (early - _settings.calibrationMs))) {
        _flushEarly();
        _record(raw, target);
        _nextScoreTarget++;
        return;
      }
      _settleTarget(timeline);
    }
    if (inScore) {
      if (_nextScoreTarget < timeline.targetsMs.length &&
          corrected >= _earlyLimit(timeline) - _timeEpsilon) {
        _earlyCandidates.add(raw);
      } else {
        _recordExtra(raw);
      }
    }
  }

  // Off-time associations stop at the midpoint to the neighboring target.
  // The full user tolerance still applies when on-time windows overlap.
  double _earlyLimit(({List<double> targetsMs, double endMs}) timeline) {
    final target = timeline.targetsMs[_nextScoreTarget];
    final prior = _nextScoreTarget == 0
        ? practiceStartMs
        : (target + timeline.targetsMs[_nextScoreTarget - 1]) / 2;
    return math.max(prior, target - _settings.toleranceMs - offTimeMarginMs);
  }

  double _lateLimit(({List<double> targetsMs, double endMs}) timeline) {
    final target = timeline.targetsMs[_nextScoreTarget];
    final next = _nextScoreTarget + 1 == timeline.targetsMs.length
        ? timeline.endMs
        : (target + timeline.targetsMs[_nextScoreTarget + 1]) / 2;
    final onTimeEnd = target + _settings.toleranceMs;
    return math.max(onTimeEnd, math.min(next, onTimeEnd + offTimeMarginMs));
  }

  void _settleTarget(
    ({List<double> targetsMs, double endMs}) timeline, {
    double rawEndMs = double.infinity,
  }) {
    final target = timeline.targetsMs[_nextScoreTarget];
    if (_earlyCandidates.isEmpty) {
      final rawClose = math.max(
        0.0,
        _lateLimit(timeline) + _settings.calibrationMs,
      );
      _record(math.min(rawClose, rawEndMs), target, kind: OnsetKind.missed);
    } else {
      final early = _earlyCandidates.removeLast();
      _flushEarly();
      _record(early, target);
    }
    _nextScoreTarget++;
  }

  void _flushEarly() {
    for (final raw in _earlyCandidates) {
      _recordExtra(raw);
    }
    _earlyCandidates.clear();
  }

  void _recordExtra(double raw) =>
      _record(raw, raw - _settings.calibrationMs, kind: OnsetKind.extra);

  OnsetEvent _record(
    double rawTimestamp,
    double target, {
    double? deltaMs,
    bool merged = false,
    OnsetKind kind = OnsetKind.attack,
  }) {
    final corrected = rawTimestamp - _settings.calibrationMs;
    final delta = kind == OnsetKind.attack
        ? deltaMs ?? corrected - target
        : 0.0;
    final onTime = kind == OnsetKind.attack && _isOnTime(delta);
    final previousCombo = combo;
    if (!merged) combo = onTime ? combo + 1 : 0;
    final event = OnsetEvent(
      isMerged: merged,
      combo: combo,
      timestampMs: corrected,
      rawTimestampMs: rawTimestamp,
      targetTimestampMs: target,
      deltaMs: delta,
      isOnTime: onTime,
      kind: kind,
    );
    _all.add(event);
    _recent.addLast(event);
    if (_recent.length > recentLimit) _recent.removeFirst();
    if (merged) return event;
    final previous = _statistics;
    _statistics = TimingStatistics(
      total: previous.total + 1,
      onTime: previous.onTime + (event.isOnTime ? 1 : 0),
      early: previous.early + (!event.isOnTime && event.deltaMs < 0 ? 1 : 0),
      late: previous.late + (!event.isOnTime && event.deltaMs > 0 ? 1 : 0),
      missed: previous.missed + (kind == OnsetKind.missed ? 1 : 0),
      extra: previous.extra + (kind == OnsetKind.extra ? 1 : 0),
      lastCombo: !event.isOnTime && previousCombo > 0
          ? previousCombo
          : previous.lastCombo,
      bestCombo: event.combo > previous.bestCombo
          ? event.combo
          : previous.bestCombo,
    );
    return event;
  }

  void _clearResults() {
    _all.clear();
    _hitTargets.clear();
    _nextScoreTarget = 0;
    _earlyCandidates.clear();
    _processedEndMs = null;
    combo = 0;
    _recent.clear();
    _statistics = const TimingStatistics();
  }

  static void _validateTimestamp(double raw) {
    if (!raw.isFinite || raw < 0) {
      throw ArgumentError.value(raw, 'rawTimestampMs', 'Invalid capture time');
    }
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
