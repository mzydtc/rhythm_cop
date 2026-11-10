import 'package:flutter/foundation.dart';

/// A detected attack on the uncalibrated capture timeline.
@immutable
class DetectedOnset {
  const DetectedOnset({required this.timestampMs});

  final double timestampMs;
}

@immutable
class OnsetEvent {
  const OnsetEvent({
    required this.timestampMs,
    required this.deltaMs,
    required this.isOnTime,
    this.isMerged = false,
    this.combo = 0,
    double? rawTimestampMs,
    double? targetTimestampMs,
  }) : rawTimestampMs = rawTimestampMs ?? timestampMs,
       targetTimestampMs = targetTimestampMs ?? timestampMs - deltaMs;

  /// Capture time after subtracting the configured input latency.
  final double timestampMs;

  /// Original sample time, retained so changing settings can re-score it.
  final double rawTimestampMs;

  final double targetTimestampMs;

  /// Negative means early and positive means late relative to the target.
  final double deltaMs;
  final bool isOnTime;
  final bool isMerged;
  final int combo;
}
