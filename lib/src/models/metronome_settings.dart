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
  });

  final double bpm;
  final Subdivision subdivision;
  final double toleranceMs;
  final double calibrationMs;
  final int beatsPerBar;
  final int beatUnit;
  final List<TempoChange> tempoChanges;

  double get beatDurationMs => 60000 / bpm * (4 / beatUnit);

  double get subdivisionDurationMs => beatDurationMs * subdivision.factor;

  double beatDurationAt(double tempo) => 60000 / tempo * (4 / beatUnit);

  double bpmAt(double timeMs) => _tempoAt(timeMs)?.bpm ?? bpm;

  double beatAt(double timeMs) {
    final change = _tempoAt(timeMs);
    return change == null
        ? timeMs / beatDurationMs
        : change.beat.toDouble() +
              (timeMs - change.timeMs) / beatDurationAt(change.bpm);
  }

  double timeAtBeat(double beat) {
    final change = _tempoAt(beat, byBeat: true);
    return change == null
        ? beat * beatDurationMs
        : change.timeMs + (beat - change.beat) * beatDurationAt(change.bpm);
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
  }) {
    return MetronomeSettings(
      bpm: bpm ?? this.bpm,
      subdivision: subdivision ?? this.subdivision,
      toleranceMs: toleranceMs ?? this.toleranceMs,
      calibrationMs: calibrationMs ?? this.calibrationMs,
      beatsPerBar: beatsPerBar ?? this.beatsPerBar,
      beatUnit: beatUnit ?? this.beatUnit,
      tempoChanges: tempoChanges ?? this.tempoChanges,
    );
  }
}

@immutable
class TempoChange {
  const TempoChange(this.timeMs, this.beat, this.bpm);

  final double timeMs;
  final num beat;
  final double bpm;
}
