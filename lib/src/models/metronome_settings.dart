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
  });

  final double bpm;
  final Subdivision subdivision;
  final double toleranceMs;
  final double calibrationMs;
  final int beatsPerBar;
  final int beatUnit;

  double get beatDurationMs => 60000 / bpm * (4 / beatUnit);

  double get subdivisionDurationMs => beatDurationMs * subdivision.factor;

  MetronomeSettings copyWith({
    double? bpm,
    Subdivision? subdivision,
    double? toleranceMs,
    double? calibrationMs,
    int? beatsPerBar,
    int? beatUnit,
  }) {
    return MetronomeSettings(
      bpm: bpm ?? this.bpm,
      subdivision: subdivision ?? this.subdivision,
      toleranceMs: toleranceMs ?? this.toleranceMs,
      calibrationMs: calibrationMs ?? this.calibrationMs,
      beatsPerBar: beatsPerBar ?? this.beatsPerBar,
      beatUnit: beatUnit ?? this.beatUnit,
    );
  }
}
