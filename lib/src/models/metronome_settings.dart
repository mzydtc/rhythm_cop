import 'package:flutter/foundation.dart';

import 'subdivision.dart';

@immutable
class MetronomeSettings {
  static const maxToleranceMs = 100;

  const MetronomeSettings({
    required this.bpm,
    required this.subdivision,
    required this.toleranceMs,
    required this.calibrationMs,
    required this.beatsPerBar,
    required this.beatUnit,
    this.tempoChanges = const [],
    this.tempoLoop,
  });

  final double bpm;
  final Subdivision subdivision;
  final double toleranceMs;
  final double calibrationMs;
  final int beatsPerBar;
  final int beatUnit;
  final List<TempoChange> tempoChanges;
  final TempoLoop? tempoLoop;

  double get beatDurationMs => 60000 / bpm * (4 / beatUnit);

  double get subdivisionDurationMs => beatDurationMs * subdivision.factor;

  double beatDurationAt(double tempo) => 60000 / tempo * (4 / beatUnit);

  double bpmAt(double timeMs) {
    final loop = tempoLoop;
    final local = loop == null
        ? timeMs
        : timeMs - loop.cycleAtTime(timeMs) * loop.durationMs;
    return _tempoAt(local)?.bpm ?? bpm;
  }

  double beatAt(double timeMs) {
    final loop = tempoLoop;
    final cycle = loop?.cycleAtTime(timeMs) ?? 0;
    final local = loop == null ? timeMs : timeMs - cycle * loop.durationMs;
    final change = _tempoAt(local);
    final beat = change == null
        ? local / beatDurationMs
        : change.beat.toDouble() +
              (local - change.timeMs) / beatDurationAt(change.bpm);
    return beat + cycle * (loop?.durationBeats ?? 0);
  }

  double timeAtBeat(double beat) {
    final loop = tempoLoop;
    final cycle = loop?.cycleAtBeat(beat) ?? 0;
    final local = loop == null ? beat : beat - cycle * loop.durationBeats;
    final change = _tempoAt(local, byBeat: true);
    final time = change == null
        ? local * beatDurationMs
        : change.timeMs + (local - change.beat) * beatDurationAt(change.bpm);
    return time + cycle * (loop?.durationMs ?? 0);
  }

  TempoChange? _tempoAt(double position, {bool byBeat = false}) {
    int low = 0, high = tempoChanges.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      final change = tempoChanges[middle];
      if (position >= (byBeat ? change.beat : change.timeMs)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low == 0 ? null : tempoChanges[low - 1];
  }

  MetronomeSettings copyWith({
    double? bpm,
    Subdivision? subdivision,
    double? toleranceMs,
    double? calibrationMs,
    int? beatsPerBar,
    int? beatUnit,
    List<TempoChange>? tempoChanges,
    TempoLoop? tempoLoop,
  }) {
    return MetronomeSettings(
      bpm: bpm ?? this.bpm,
      subdivision: subdivision ?? this.subdivision,
      toleranceMs: toleranceMs ?? this.toleranceMs,
      calibrationMs: calibrationMs ?? this.calibrationMs,
      beatsPerBar: beatsPerBar ?? this.beatsPerBar,
      beatUnit: beatUnit ?? this.beatUnit,
      tempoChanges: tempoChanges ?? this.tempoChanges,
      tempoLoop: tempoLoop ?? this.tempoLoop,
    );
  }
}

/// Reuses the tempo stages in one pass of the score on a continuous timeline.
@immutable
class TempoLoop {
  const TempoLoop(
    this.startMs,
    this.startBeat,
    this.durationMs,
    this.durationBeats,
  );

  final double startMs, startBeat, durationMs, durationBeats;

  int cycleAtTime(double timeMs) => _cycle(timeMs, startMs, durationMs);
  int cycleAtBeat(double beat) => _cycle(beat, startBeat, durationBeats);

  int _cycle(double value, double start, double duration) =>
      value.isFinite && value > start
      ? ((value - start) / duration).floor()
      : 0;
}

@immutable
class TempoChange {
  const TempoChange(this.timeMs, this.beat, this.bpm);

  final double timeMs;
  final num beat;
  final double bpm;
}
